//
// Wire
// Copyright (C) 2026 Wire Swiss GmbH
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program. If not, see http://www.gnu.org/licenses/.
//

import Combine
import Foundation
import WireCoreCrypto
import WireFoundation
import WireLogging
import WireNetwork

// This is only used in tests, so it should be removed.
public protocol MLSServiceDelegate: AnyObject {

    func mlsServiceDidCommitPendingProposal(for groupID: MLSGroupID)
    func mlsServiceDidUpdateKeyMaterialForAllGroups()

}

/// This class is responsible for handling several MLS operations. See <doc:MLS> for more informations about MLS
///
/// The MLS operations covered by this class include:
/// - managing groups and subgroups (creating, joining, leaving)
/// - adding and removing members
/// - updating key material
/// - uploading key packages
/// - encrypting and decrypting messages
/// - processing welcome messages
/// - generating conference information for subconversations
/// - handling out-of-sync conversations
/// - observing epoch changes
/// - committing pending proposals
///
/// It uses the CoreCrypto framework to perform cryptographic operations, and interacts with core data and the backend

public final class MLSService: MLSServiceInterface {

    // MARK: - Properties

    private weak var context: NSManagedObjectContext?
    private var notificationContext: any NotificationContext
    private let coreCryptoProvider: CoreCryptoProviderProtocol

    private let encryptionService: MLSEncryptionServiceInterface
    private let decryptionService: MLSDecryptionServiceInterface

    private let mlsActionExecutor: MLSActionExecutorProtocol
    private let staleKeyMaterialDetector: StaleMLSKeyDetectorProtocol
    private let userDefaults: PrivateUserDefaults<Keys>
    private let logger = WireLogger.mls
    private let groupsBeingRepaired = GroupsBeingRepaired()
    private let pendingConversationRecoveryLock = NSLock()
    private var isRecoveringPendingConversations = false
    private let featureRepository: LegacyFeatureRepositoryInterface
    private weak var resetBrokenMLSConversationDelegate: (any ResetBrokenMLSConversationDelegate)?
    private let onEpochChangedSubject = PassthroughSubject<MLSGroupID, Never>()
    public let localDomain: String

    private var coreCrypto: SafeCoreCrypto {
        get async throws {
            try await coreCryptoProvider.coreCrypto()
        }
    }

    enum Keys: String, DefaultsKey {
        case keyPackageQueriedTime
    }

    /// The number of key packages kept on the backend while no MLS migration is upcoming or ongoing.
    static let defaultTargetUnclaimedKeyPackageCount = 100

    /// The number of key packages kept on the backend while an MLS migration is upcoming or ongoing,
    /// so that the client can be added to the many groups created when conversations migrate.
    static let migrationTargetUnclaimedKeyPackageCount = 1000

    /// The maximum number of key packages uploaded per request. Larger requests may exceed
    /// the request size limit of the backend.
    static let maxKeyPackagesPerUpload = 100

    /// The number of key packages to keep available on the backend.
    var targetUnclaimedKeyPackageCount: Int {
        get async {
            if DeveloperFlag.lowKeyPackageCount.isOn {
                return 1
            }

            return await isMLSMigrationUpcomingOrOngoing
                ? Self.migrationTargetUnclaimedKeyPackageCount
                : Self.defaultTargetUnclaimedKeyPackageCount
        }
    }

    /// Key packages are refilled once the backend has this many or fewer (half of the target).
    static func keyPackageRefillThreshold(forTarget target: Int) -> Int {
        target / 2
    }

    /// Ensures only one key package refill runs at a time, so that two refills can't
    /// read the same count and both top up.
    private let keyPackageRefillQueue = SerialOperationQueue()

    let actionsProvider: MLSActionsProviderProtocol

    private let subconversationGroupIDRepository: SubconversationGroupIDRepositoryInterface
    private let maxConcurrentKeyPackageClaims: Int

    var lastKeyMaterialUpdateCheck = Date.distantPast
    var keyMaterialUpdateCheckTimer: Timer?

    // The number of days to wait until refreshing the key material for a group.

    private static let epochChangeBufferSize: Int = 1000
    private static let pendingConversationRecoveryBatchSize = 10

    private typealias PendingConversationRecovery = (
        groupID: MLSGroupID,
        qualifiedID: QualifiedID,
        shouldResync: Bool
    )

    private let maxRetryAttempts = 3

    weak var delegate: MLSServiceDelegate?

    // MARK: - Life cycle

    public convenience init(
        context: NSManagedObjectContext,
        notificationContext: any NotificationContext,
        coreCryptoProvider: CoreCryptoProviderProtocol,
        featureRepository: LegacyFeatureRepositoryInterface,
        userDefaults: UserDefaults,
        userID: UUID,
        localDomain: String
    ) {
        self.init(
            context: context,
            notificationContext: notificationContext,
            coreCryptoProvider: coreCryptoProvider,
            staleKeyMaterialDetector: StaleMLSKeyDetector(context: context),
            userDefaults: userDefaults,
            actionsProvider: MLSActionsProvider(),
            userID: userID,
            featureRepository: featureRepository,
            localDomain: localDomain
        )
    }

    init(
        context: NSManagedObjectContext,
        notificationContext: any NotificationContext,
        coreCryptoProvider: CoreCryptoProviderProtocol,
        encryptionService: MLSEncryptionServiceInterface? = nil,
        decryptionService: MLSDecryptionServiceInterface? = nil,
        mlsActionExecutor: MLSActionExecutorProtocol? = nil,
        staleKeyMaterialDetector: StaleMLSKeyDetectorProtocol,
        userDefaults: UserDefaults,
        actionsProvider: MLSActionsProviderProtocol = MLSActionsProvider(),
        delegate: MLSServiceDelegate? = nil,
        userID: UUID,
        featureRepository: LegacyFeatureRepositoryInterface,
        subconversationGroupIDRepository: SubconversationGroupIDRepositoryInterface =
            SubconversationGroupIDRepository(),
        maxConcurrentKeyPackageClaims: Int = 4,
        localDomain: String
    ) {
        precondition(maxConcurrentKeyPackageClaims > 0, "maxConcurrentKeyPackageClaims must be greater than zero")

        self.context = context
        self.notificationContext = notificationContext
        self.coreCryptoProvider = coreCryptoProvider
        self.featureRepository = featureRepository
        self.mlsActionExecutor = mlsActionExecutor ?? MLSActionExecutor(
            coreCryptoProvider: coreCryptoProvider,
            featureRepository: featureRepository
        )
        self.staleKeyMaterialDetector = staleKeyMaterialDetector
        self.actionsProvider = actionsProvider
        self.userDefaults = PrivateUserDefaults(userID: userID, storage: userDefaults)
        self.delegate = delegate
        self.subconversationGroupIDRepository = subconversationGroupIDRepository
        self.maxConcurrentKeyPackageClaims = maxConcurrentKeyPackageClaims

        self.encryptionService = encryptionService ?? MLSEncryptionService(
            coreCryptoProvider: coreCryptoProvider
        )

        self.decryptionService = decryptionService ?? MLSDecryptionService(
            context: context,
            mlsActionExecutor: self.mlsActionExecutor,
            subconversationGroupIDRepository: subconversationGroupIDRepository
        )

        self.localDomain = localDomain
        schedulePeriodicKeyMaterialUpdateCheck()
        startObservingEpochs()
    }

    deinit {
        keyMaterialUpdateCheckTimer?.invalidate()
    }

    // MARK: - Sync delegate

    public func setResetBrokenMLSConversationDelegate(
        _ delegate: any ResetBrokenMLSConversationDelegate
    ) {
        resetBrokenMLSConversationDelegate = delegate
    }

    public func epoch(for groupID: MLSGroupID) async throws -> UInt64 {
        try await coreCrypto.transaction {
            let exists = try? await $0.conversationExists(conversationId: groupID.conversationId)
            if exists == true {
                return try await $0.conversationEpoch(conversationId: groupID.conversationId)
            } else {
                return 0
            }
        }
    }

    // MARK: - Conference info for subconversations

    public func generateConferenceInfo(
        parentGroupID: MLSGroupID,
        subconversationGroupID: MLSGroupID
    ) async throws -> MLSConferenceInfo {
        do {
            logger.info("generating conference info")

            let keyLength: UInt32 = 32

            return try await coreCrypto.transaction {
                let epoch = try await $0.conversationEpoch(conversationId: subconversationGroupID.conversationId)

                let secretKey = try await $0.exportSecretKey(
                    conversationId: subconversationGroupID.conversationId,
                    keyLength: keyLength
                )

                let conversationMembers = try await $0.getClientIds(conversationId: parentGroupID.conversationId)
                    .compactMap { MLSClientID(data: $0.copyBytes()) }

                let subconversationMembers = try await $0
                    .getClientIds(conversationId: subconversationGroupID.conversationId)
                    .compactMap { MLSClientID(data: $0.copyBytes()) }

                let members = conversationMembers.map {
                    MLSConferenceInfo.Member(
                        id: $0,
                        isInSubconversation: subconversationMembers.contains($0)
                    )
                }

                return MLSConferenceInfo(
                    epoch: epoch,
                    keyData: secretKey.copyBytes(),
                    members: members
                )
            }
        } catch {
            logger.warn("failed to generate conference info: \(String(describing: error))")
            throw MLSConferenceInfoError.failedToGenerateConferenceInfo
        }
    }

    public func subconversationMembers(for subconversationGroupID: MLSGroupID) async throws -> [MLSClientID] {
        do {
            return try await coreCrypto.transaction {
                try await $0.getClientIds(conversationId: subconversationGroupID.conversationId).compactMap {
                    MLSClientID(data: $0.copyBytes())
                }
            }
        } catch {
            logger.warn("failed to get subconversation client ids: \(String(describing: error))")
            throw MLSSubconversationMembersError.failedToGetSubconversationMembers
        }
    }

    public enum MLSSubconversationMembersError: Error, Equatable {
        case failedToGetSubconversationMembers
    }

    public enum MLSConferenceInfoError: Error, Equatable {
        case failedToGenerateConferenceInfo
    }

    public func onConferenceInfoChange(
        parentGroupID: MLSGroupID,
        subConversationGroupID: MLSGroupID
    ) -> AsyncThrowingStream<MLSConferenceInfo, Error> {
        var sequence = onEpochChanged()
            .buffer(size: Self.epochChangeBufferSize, prefetch: .keepFull, whenFull: .dropOldest)
            .filter { $0.isOne(of: parentGroupID, subConversationGroupID) }
            .values
            .compactMap { [weak self] _ in
                try await self?.generateConferenceInfo(
                    parentGroupID: parentGroupID,
                    subconversationGroupID: subConversationGroupID
                )
            }.makeAsyncIterator()

        return AsyncThrowingStream {
            try await sequence.next()
        }
    }

    public func epochChanges() -> AsyncStream<MLSGroupID> {
        var sequence = onEpochChanged()
            .buffer(size: Self.epochChangeBufferSize, prefetch: .keepFull, whenFull: .dropOldest)
            .values
            .makeAsyncIterator()

        return AsyncStream {
            await sequence.next()
        }
    }

    // MARK: - Update key material

    private func schedulePeriodicKeyMaterialUpdateCheck() {
        keyMaterialUpdateCheckTimer?.invalidate()
        keyMaterialUpdateCheckTimer = Timer.scheduledTimer(
            withTimeInterval: .oneDay,
            repeats: true
        ) { [weak self] _ in
            guard
                let self,
                let context else {
                return
            }

            Task { [context] in
                let hasRegisteredMLSClient = await context
                    .perform { ZMUser.selfUser(in: context).selfClient()?.hasRegisteredMLSClient == true }

                guard hasRegisteredMLSClient else {
                    self.logger.info("Skip periodic key material check since MLS is not enabled")
                    return
                }

                await self.updateKeyMaterialForAllStaleGroupsIfNeeded()
            }
        }
    }

    public func updateKeyMaterialForAllStaleGroupsIfNeeded() async {
        guard lastKeyMaterialUpdateCheck.ageInDays >= 1 else { return }

        await updateKeyMaterialForAllStaleGroups()
        lastKeyMaterialUpdateCheck = Date()
        delegate?.mlsServiceDidUpdateKeyMaterialForAllGroups()
    }

    private func updateKeyMaterialForAllStaleGroups() async {
        WireLogger.mls.info("beginning to update key material for all stale groups")

        let staleGroups = staleKeyMaterialDetector.groupsWithStaleKeyingMaterial

        WireLogger.mls.info("found \(staleGroups.count) groups with stale key material")

        for staleGroup in staleGroups {
            try? await updateKeyMaterial(for: staleGroup)
        }
    }

    func updateKeyMaterial(for groupID: MLSGroupID) async throws {
        guard await !hasInvalidMLSState(for: groupID) else {
            WireLogger.mls.warn(
                "skipping key material update for group with invalid MLS state (\(groupID.safeForLoggingDescription))"
            )
            return
        }

        try await commitPendingProposals(in: groupID)
        try await retryOnCommitFailure(for: groupID) { [weak self] in
            try await self?.internalUpdateKeyMaterial(for: groupID)
        }
    }

    /// Checks whether this group is in an invalid MLS state: either its backing conversation
    /// has been explicitly marked as having an invalid MLS group (e.g. after the other party in
    /// a 1:1 was deleted), or it has no backing conversation at all and isn't a known subgroup.
    /// A parent group's `mlsGroupID` is always persisted on its `ZMConversation` before any
    /// CoreCrypto setup happens, so a missing conversation for a non-subgroup id is a real anomaly.
    private func hasInvalidMLSState(for groupID: MLSGroupID) async -> Bool {
        guard let context else { return false }

        let (conversationFound, mlsStatus) = await context.perform {
            let conversation = ZMConversation.fetch(with: groupID, in: context)
            return (conversation != nil, conversation?.mlsStatus)
        }

        guard conversationFound else {
            let isSubgroup = await subconversationGroupIDRepository.findSubgroupTypeAndParentID(for: groupID) != nil
            return !isSubgroup
        }

        return mlsStatus == .invalid
    }

    private func internalUpdateKeyMaterial(for groupID: MLSGroupID) async throws {
        do {
            WireLogger.mls.info("updating key material for group (\(groupID.safeForLoggingDescription))")
            try await mlsActionExecutor.updateKeyMaterial(for: groupID)
            staleKeyMaterialDetector.keyingMaterialUpdated(for: groupID)
        } catch {
            WireLogger.mls
                .warn(
                    "failed to update key material for group (\(groupID.safeForLoggingDescription)): \(String(describing: error))"
                )
            throw error
        }
    }

    // MARK: - Group creation

    public enum MLSGroupCreationError: Error, Equatable {
        case failedToGetExternalSenders
        case failedToCreateGroup
        case invalidCiphersuite
    }

    public func establishGroup(
        for groupID: MLSGroupID,
        with users: [MLSUser],
        removalKeys: BackendMLSPublicKeys? = nil
    ) async throws -> MLSCipherSuite {
        guard let context else { throw MLSGroupCreationError.failedToCreateGroup }

        do {
            let ciphersuite = try await createGroup(for: groupID, removalKeys: removalKeys)
            let mlsSelfUser = await context.perform {
                let selfUser = ZMUser.selfUser(in: context)
                return MLSUser(from: selfUser, localDomain: self.localDomain)
            }
            // make sure we have the selfUser but only once
            // add self in last position so - if the other user doesn't have key packages for 1-1 - we don't deplete our
            // keyPackages
            // for nothing
            let usersWithSelfUser = users.filter { $0 != mlsSelfUser } + [mlsSelfUser]
            try await addMembersToConversation(with: usersWithSelfUser, for: groupID)
            return ciphersuite
        } catch {
            try await wipeGroup(groupID)
            throw error
        }
    }

    public func createGroup(
        for groupID: MLSGroupID,
        parentGroupID: MLSGroupID
    ) async throws -> MLSCipherSuite {
        let useCase = CreateMLSGroupUseCase(
            parentGroupID: parentGroupID,
            removalKeys: nil,
            defaultCipherSuite: await featureRepository.fetchMLS().config.defaultCipherSuite,
            coreCrypto: try await coreCrypto,
            staleKeyMaterialDetector: staleKeyMaterialDetector,
            actionsProvider: actionsProvider,
            notificationContext: notificationContext
        )
        return try await useCase.invoke(groupID: groupID)
    }

    public func createGroup(
        for groupID: MLSGroupID,
        removalKeys: BackendMLSPublicKeys? = nil
    ) async throws -> MLSCipherSuite {
        let useCase = CreateMLSGroupUseCase(
            parentGroupID: nil,
            removalKeys: removalKeys,
            defaultCipherSuite: await featureRepository.fetchMLS().config.defaultCipherSuite,
            coreCrypto: try await coreCrypto,
            staleKeyMaterialDetector: staleKeyMaterialDetector,
            actionsProvider: actionsProvider,
            notificationContext: notificationContext
        )
        return try await useCase.invoke(groupID: groupID)
    }

    public func createSelfGroup(for groupID: MLSGroupID) async throws -> MLSCipherSuite {
        do {
            guard let context else { throw MLSAddMembersError.noManagedObjectContext }
            let ciphersuite = try await createGroup(for: groupID)
            let mlsSelfUser = await context.perform {
                let selfUser = ZMUser.selfUser(in: context)
                return MLSUser(from: selfUser, localDomain: self.localDomain)
            }

            do {
                try await addMembersToConversation(with: [mlsSelfUser], for: groupID)
            } catch MLSAddMembersError.noInviteesToAdd {
                logger.debug("createConversation noInviteesToAdd, updateKeyMaterial")
                try await updateKeyMaterial(for: groupID)
            }
            return ciphersuite
        } catch {
            logger.error("create group for self conversation failed: \(error.localizedDescription)")
            throw error
        }
    }

    // MARK: - Add member

    public enum MLSAddMembersError: Error, Equatable {

        case noMembersToAdd
        case noInviteesToAdd
        case noManagedObjectContext
        case failedToClaimKeyPackages(users: [MLSUser])
        case invalidCiphersuite
    }

    private struct KeyPackageClaim {
        let index: Int
        let user: MLSUser
        let result: Result<[KeyPackage], Error>

        var fatalFailure: Error? {
            guard case let .failure(error) = result,
                  MLSService.isFatalKeyPackageClaimFailure(error) else {
                return nil
            }

            return error
        }
    }

    /// Values passed to a key-package claim child task.
    ///
    /// `MLSActionsProvider` is stateless and the notification context is backed by a thread-safe
    /// `NSPersistentStoreCoordinator` or `Account`, so both can be used by concurrent claim tasks.
    private struct KeyPackageClaimTask: @unchecked Sendable {
        let index: Int
        let user: MLSUser
        let ciphersuite: MLSCipherSuite
        let actionsProvider: MLSActionsProviderProtocol
        let notificationContext: NotificationContext

        func execute() async -> KeyPackageClaim {
            guard !Task.isCancelled else {
                return KeyPackageClaim(index: index, user: user, result: .failure(CancellationError()))
            }

            do {
                let keyPackages = try await actionsProvider.claimKeyPackages(
                    userID: user.id,
                    domain: user.domain,
                    ciphersuite: ciphersuite,
                    excludedSelfClientID: user.selfClientID,
                    in: notificationContext
                )
                return KeyPackageClaim(index: index, user: user, result: .success(keyPackages))
            } catch {
                return KeyPackageClaim(index: index, user: user, result: .failure(error))
            }
        }
    }

    public func addMembersToConversation(with users: [MLSUser], for groupID: MLSGroupID) async throws {
        try await commitPendingProposals(in: groupID)
        try await retryOnCommitFailure(for: groupID) { [weak self] in
            try await self?.internalAddMembersToConversation(with: users, for: groupID)
        }
    }

    private func internalAddMembersToConversation(
        with users: [MLSUser],
        for groupID: MLSGroupID
    ) async throws {
        do {
            logger.info("adding members to group (\(groupID.safeForLoggingDescription)) with users: \(users)")
            guard !users.isEmpty else { throw MLSAddMembersError.noMembersToAdd }
            let mlsConfig = await featureRepository.fetchMLS().config
            guard let ciphersuite = MLSCipherSuite(rawValue: mlsConfig.defaultCipherSuite.rawValue) else {
                throw MLSAddMembersError.invalidCiphersuite
            }
            let keyPackages = try await claimKeyPackages(for: users, ciphersuite: ciphersuite)

            if keyPackages.isEmpty {
                // CC does not accept empty keyPackages in addMembers, but
                // when creating a group we still need to send a commit to backend
                // to inform we are in the group
                try await mlsActionExecutor.updateKeyMaterial(for: groupID)
            } else {
                try await mlsActionExecutor.addMembers(keyPackages, to: groupID)
            }
        } catch {
            logger
                .warn(
                    "failed to add members to group (\(groupID.safeForLoggingDescription)): \(String(describing: error))"
                )
            throw error
        }
    }

    private func claimKeyPackages(
        for users: [MLSUser],
        ciphersuite: MLSCipherSuite
    ) async throws -> [KeyPackage] {

        guard let context else {
            assertionFailure("MLSService.context is nil")
            return []
        }

        try Task.checkCancellation()

        let notificationContext = context.notificationContext
        let (claims, fatalFailure) = await withTaskGroup(of: KeyPackageClaim.self) { group in
            var claims = [KeyPackageClaim]()
            var nextUserIndex = 0
            var fatalFailure: Error?

            while nextUserIndex < min(maxConcurrentKeyPackageClaims, users.count) {
                let task = KeyPackageClaimTask(
                    index: nextUserIndex,
                    user: users[nextUserIndex],
                    ciphersuite: ciphersuite,
                    actionsProvider: actionsProvider,
                    notificationContext: notificationContext
                )
                group.addTask {
                    await task.execute()
                }
                nextUserIndex += 1
            }

            while let claim = await group.next() {
                claims.append(claim)

                if fatalFailure == nil, let claimFailure = claim.fatalFailure {
                    fatalFailure = claimFailure
                    group.cancelAll()
                } else if Task.isCancelled {
                    group.cancelAll()
                }

                if fatalFailure == nil, !Task.isCancelled, nextUserIndex < users.count {
                    let task = KeyPackageClaimTask(
                        index: nextUserIndex,
                        user: users[nextUserIndex],
                        ciphersuite: ciphersuite,
                        actionsProvider: actionsProvider,
                        notificationContext: notificationContext
                    )
                    group.addTask {
                        await task.execute()
                    }
                    nextUserIndex += 1
                }
            }

            return (claims, fatalFailure)
        }

        try Task.checkCancellation()

        if let fatalFailure {
            throw fatalFailure
        }

        var keyPackages = [KeyPackage]()
        var failedUsers = [MLSUser]()

        for claim in claims.sorted(by: { $0.index < $1.index }) {
            switch claim.result {
            case let .success(claimedKeyPackages):
                keyPackages.append(contentsOf: claimedKeyPackages)
            case let .failure(error):
                if let fatalFailure = claim.fatalFailure {
                    throw fatalFailure
                }

                failedUsers.append(claim.user)
                logger.warn(
                    "failed to claim key packages for user (\(claim.user.id)): \(String(describing: error))"
                )
            }
        }

        if !failedUsers.isEmpty {
            throw MLSAddMembersError.failedToClaimKeyPackages(users: failedUsers)
        }

        return keyPackages
    }

    private static func isFatalKeyPackageClaimFailure(_ error: Error) -> Bool {
        switch error {
        case is CancellationError:
            true

        case let actionFailure as ClaimMLSKeyPackageAction.Failure:
            // The legacy action layer represents transport failures with status 0
            // and proxy authentication failures with HTTP status 407.
            switch actionFailure {
            case let .unknown(status) where status == 0 || status == 407:
                true
            default:
                false
            }

        case let urlError as URLError:
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                true
            default:
                false
            }

        case let networkStackError as NetworkStackError:
            switch networkStackError {
            case .proxyCredentialsRequired:
                true
            default:
                false
            }

        default:
            false
        }
    }

    // MARK: - Remove participants from mls group

    enum MLSRemoveParticipantsError: Error {
        case noClientsToRemove
    }

    public func removeMembersFromConversation(
        with clientIds: [MLSClientID],
        for groupID: MLSGroupID
    ) async throws {
        try await commitPendingProposals(in: groupID)
        try await retryOnCommitFailure(for: groupID) { [weak self] in
            try await self?.internalRemoveMembersFromConversation(with: clientIds, for: groupID)
        }
    }

    private func internalRemoveMembersFromConversation(
        with clientIds: [MLSClientID],
        for groupID: MLSGroupID
    ) async throws {
        do {
            logger.info("removing members from group (\(groupID.safeForLoggingDescription)), members: \(clientIds)")
            guard !clientIds.isEmpty else { throw MLSRemoveParticipantsError.noClientsToRemove }
            let clientIds = try clientIds.map { try $0.cryptoId() }
            try await mlsActionExecutor.removeClients(clientIds, from: groupID)
        } catch {
            logger
                .warn(
                    "failed to remove members from group (\(groupID.safeForLoggingDescription)): \(String(describing: error))"
                )
            throw error
        }
    }

    // MARK: - Remove group

    public func wipeGroup(_ groupID: MLSGroupID) async throws {
        logger.info("wiping group", attributes: groupID.safeAttributes)

        do {
            try await coreCrypto.transaction { [self] in
                guard try await $0.conversationExists(
                    conversationId: groupID.conversationId
                ) else {
                    return logger.info(
                        "conversation doesn't exist, nothing to wipe..",
                        attributes: groupID.safeAttributes
                    )
                }
                try await $0.wipeConversation(
                    conversationId: groupID.conversationId
                )

                logger.info("wiped group", attributes: groupID.safeAttributes)
            }
        } catch {
            logger.warn("failed to wipe group: \(String(describing: error))", attributes: groupID.safeAttributes)
            throw error
        }
    }

    // MARK: - Key packages

    enum MLSKeyPackagesError: Error {

        case failedToGenerateKeyPackages
        case failedToUploadKeyPackages
        case failedToCountUnclaimedKeyPackages
    }

    public func uploadKeyPackagesIfNeeded() async {
        await keyPackageRefillQueue.run { [weak self] in
            await self?.refillKeyPackagesIfNeeded()
        }
    }

    public func scheduleKeyPackageRefill() {
        Task { [weak self] in
            await self?.uploadKeyPackagesIfNeeded()
        }
    }

    private func refillKeyPackagesIfNeeded() async {
        logger.info("uploading key packages if needed")

        func logWarn(abortedWithReason reason: String) {
            logger.warn("aborting key packages upload: \(reason)")
        }

        let targetCount = await targetUnclaimedKeyPackageCount
        let refillThreshold = Self.keyPackageRefillThreshold(forTarget: targetCount)

        guard await shouldQueryUnclaimedKeyPackagesCount(refillThreshold: refillThreshold) else { return }

        guard let context else {
            return logWarn(abortedWithReason: "missing context")
        }

        guard let clientID = await context.perform({ ZMUser.selfUser(in: context).selfClient()?.remoteIdentifier })
        else {
            return logWarn(abortedWithReason: "failed to get client ID")
        }

        do {
            let ciphersuite = await featureRepository.fetchMLS().config.defaultCipherSuite
            let unclaimedKeyPackageCount = try await countUnclaimedKeyPackages(
                clientID: clientID,
                ciphersuite: MLSCipherSuite(rawValue: ciphersuite.rawValue),
                context: context.notificationContext
            )
            logger.info("there are \(unclaimedKeyPackageCount) unclaimed key packages")

            guard unclaimedKeyPackageCount <= refillThreshold else {
                logger.info("no need to upload new key packages yet")
                userDefaults.set(.now, forKey: .keyPackageQueriedTime)
                return
            }

<<<<<<< HEAD
            guard let mlsClientID = await context.perform({
                MLSClientID(
                    user: ZMUser.selfUser(in: context),
                    localDomain: self.localDomain
                )
            }) else {
                return logWarn(abortedWithReason: "failed to get MLS client ID")
            }

            let amount = UInt32(targetUnclaimedKeyPackageCount)
            let keyPackages = try await generateKeyPackages(
                clientID: mlsClientID.cryptoId(),
                amountRequested: amount
            )
            try await uploadKeyPackages(
=======
            // CoreCrypto returns the existing valid key packages first and only generates the missing ones,
            // so all of them are requested at once rather than per upload batch.
            // They are persisted when the transaction completes, before any of them is uploaded.
            let keyPackages = try await generateKeyPackages(amountRequested: UInt32(targetCount))
            try await uploadKeyPackagesInBatches(
>>>>>>> 7ba0c5fada (feat: increase MLS key packages to 1000 during MLS migration - WPB-29838 (#5679))
                clientID: clientID,
                keyPackages: keyPackages,
                context: context.notificationContext
            )
            logger.info("success: uploaded \(keyPackages.count) key packages for client \(clientID)")

            userDefaults.set(.now, forKey: .keyPackageQueriedTime)
        } catch {
            userDefaults.removeObject(forKey: .keyPackageQueriedTime)
            logger.warn("failed to upload key packages for client \(clientID). \(String(describing: error))")
        }
    }

    private func shouldQueryUnclaimedKeyPackagesCount(refillThreshold: Int) async -> Bool {
        do {
            guard await featureRepository.fetchMLS().isEnabled else {
                logger.info("shouldn't query unclaimed key packages count: MLS is not enabled")
                return false
            }

            if let context, try await !pendingConversationsToRecover(in: context).isEmpty {
                logger.info("pending conversations require checking the backend key-package count")
                return true
            }

            let ciphersuite = await featureRepository.fetchMLS().config.defaultCipherSuite.coreCryptoCipherSuite
            let estimatedLocalKeyPackageCount = try await coreCrypto.transaction {
                try await $0.getKeyPackages().filter { $0.cipherSuite() == ciphersuite }.count
            }
            let shouldCountRemainingKeyPackages = estimatedLocalKeyPackageCount < refillThreshold

            guard hasMoreThan24HoursPassedSinceLastCheck || shouldCountRemainingKeyPackages else {
                logger.info("last check was recent and there are enough unclaimed key packages. not uploading.")
                return false
            }

            return true

        } catch {
            logger.warn("failed to get valid key packages count with error: \(String(describing: error))")
            return true
        }
    }

    private var hasMoreThan24HoursPassedSinceLastCheck: Bool {
        guard let storedDate = userDefaults.date(forKey: .keyPackageQueriedTime) else { return true }

        if let hour = Calendar.current.dateComponents([.hour], from: storedDate, to: Date()).hour, hour > 24 {
            return true
        } else {
            return false
        }
    }

    private var isMLSMigrationUpcomingOrOngoing: Bool {
        get async {
            guard let context else { return false }
            let featureRepository = featureRepository
            return await context.perform {
                featureRepository.fetchMLSMigration().isUpcomingOrOngoing()
            }
        }
    }

    private func countUnclaimedKeyPackages(
        clientID: String,
        ciphersuite: MLSCipherSuite?,
        context: NotificationContext
    ) async throws -> Int {
        do {
            return try await actionsProvider.countUnclaimedKeyPackages(
                clientID: clientID,
                ciphersuite: ciphersuite,
                context: context
            )

        } catch {
            logger.warn("failed to fetch unclaimed key packages count with error: \(String(describing: error))")
            throw MLSKeyPackagesError.failedToCountUnclaimedKeyPackages
        }
    }

    private func generateKeyPackages(clientID: ClientId, amountRequested: UInt32) async throws -> [String] {
        logger.info("generating \(amountRequested) key packages")

        var keyPackages = [WireCoreCryptoUniffi.KeyPackage]()

        do {
            let ciphersuite = await featureRepository.fetchMLS().config.defaultCipherSuite.coreCryptoCipherSuite
            keyPackages = try await coreCrypto.transaction { [self] in
                let e2eiIsEnabled = try await $0.e2eiIsEnabled(cipherSuite: ciphersuite)
                guard let credentialRef = try await coreCrypto.coreCrypto.findCredentials(
                    clientId: nil,
                    publicKey: nil,
                    cipherSuite: ciphersuite,
                    credentialType: e2eiIsEnabled ? .x509 : .basic,
                    earliestValidity: nil
                ).first else {
                    throw MLSKeyPackagesError.failedToGenerateKeyPackages
                }

                var keyPackages: [WireCoreCryptoUniffi.KeyPackage] = []
                for _ in 0 ..< amountRequested {
                    try await keyPackages.append($0.generateKeyPackage(credentialRef: credentialRef, lifetime: nil))
                }
                return keyPackages
            }

        } catch {
            logger.warn("failed to generate new key packages: \(String(describing: error))")
            throw MLSKeyPackagesError.failedToGenerateKeyPackages
        }

        if keyPackages.isEmpty {
            logger.warn("CoreCrypto generated empty key packages array")
            throw MLSKeyPackagesError.failedToGenerateKeyPackages
        }

        return try keyPackages.map { try $0.serialize().base64EncodedString() }
    }

    /// Uploads the key packages sequentially, in batches the backend accepts.
    /// Stops at the first failure; the next refill tops up what is missing.
    private func uploadKeyPackagesInBatches(
        clientID: String,
        keyPackages: [String],
        context: NotificationContext
    ) async throws {
        for start in stride(from: 0, to: keyPackages.count, by: Self.maxKeyPackagesPerUpload) {
            let end = min(start + Self.maxKeyPackagesPerUpload, keyPackages.count)
            do {
                try await uploadKeyPackages(
                    clientID: clientID,
                    keyPackages: Array(keyPackages[start ..< end]),
                    context: context
                )
            } catch {
                logger.warn("stopped uploading key packages: \(start) of \(keyPackages.count) uploaded before failure")
                throw error
            }
        }
    }

    private func uploadKeyPackages(
        clientID: String,
        keyPackages: [String],
        context: NotificationContext
    ) async throws {

        do {
            try await actionsProvider.uploadKeyPackages(
                clientID: clientID,
                keyPackages: keyPackages,
                context: context
            )

        } catch {
            logger.warn("failed to upload key packages for client (\(clientID)): \(String(describing: error))")
            throw MLSKeyPackagesError.failedToUploadKeyPackages
        }
    }

    // MARK: - Process welcome message

    public enum MLSWelcomeMessageProcessingError: Error {

        case failedToConvertMessageToBytes
        case failedToProcessMessage

    }

    public func externalSenderKey(groupID: MLSGroupID) async throws -> Data {
        try await coreCrypto.transaction { coreCrypto in
            try await coreCrypto.getExternalSender(conversationId: groupID.conversationId)
        }.serialize()
    }

    public func conversationExists(groupID: MLSGroupID) async throws -> Bool {

        logger.info("checking if group (\(groupID)) exists...")
        let result = try await coreCrypto.transaction { coreCrypto in
            try await coreCrypto.conversationExists(conversationId: groupID.conversationId)
        }
        logger.info("... group (\(groupID)) " + (result ? "exists!" : "does not exist!"))
        return result
    }

    public func processWelcomeMessage(
        welcomeMessage: String,
        context: CoreCryptoContextProtocol?
    ) async throws -> MLSGroupID {
        try await decryptionService.processWelcomeMessage(
            welcomeMessage: welcomeMessage,
            context: context
        )
    }

    // MARK: - Joining conversations

    public func joinNewGroup(with groupID: MLSGroupID) async throws {
        guard let context else {
            logger.warn("MLSService is missing sync context")
            return
        }

        // TODO: [WPB-9029] jacob this looks wrong,
        // why would we create the MLS group if doesn't exist? We are about
        // to join it via external commit.
        if try await !conversationExists(groupID: groupID) {
            try await _ = createGroup(for: groupID)
        }

        let mlsUser = await context.perform {
            let selfUser = ZMUser.selfUser(in: context)
            return MLSUser(from: selfUser, localDomain: self.localDomain)
        }

        try await joinGroup(with: groupID)
        try await addMembersToConversation(with: [mlsUser], for: groupID)
    }

    public func joinGroup(with groupID: MLSGroupID) async throws {
        try await joinByExternalCommit(groupID: groupID)
    }

    typealias PendingJoin = (groupID: MLSGroupID, epoch: UInt64)

    public func establishPendingGroup(groupID: MLSGroupID) async throws {
        guard let context else {
            return
        }

        let conversation = await context.perform {
            ZMConversation.fetch(with: groupID, in: context)
        }

        guard let conversation else {
            throw MLSServiceError.conversationNotFound
        }

        try await internalEstablishPendingGroup(
            groupID: groupID,
            pendingGroup: conversation,
            context: context
        )

        await save(context)
    }

    private func internalEstablishPendingGroup(
        groupID: MLSGroupID,
        pendingGroup: ZMConversation,
        context: NSManagedObjectContext
    ) async throws {
        let mlsUsers = await context.perform {
            pendingGroup.localParticipants.map {
                MLSUser(from: $0, localDomain: self.localDomain)
            }
        }

        let ciphersuite = try await establishGroup(
            for: groupID,
            with: mlsUsers
        )

        await context.perform {
            pendingGroup.ciphersuite = ciphersuite
            pendingGroup.mlsStatus = .ready
        }
    }

    public func performPendingJoins() async throws {
        guard let context else {
            return
        }

        let pendingGroupConversations = try await context.perform {
            try ZMConversation.fetchConversationsWithMLSGroupStatus(
                mlsGroupStatus: .pendingJoin,
                in: context
            )
        }

        logger.info("joining \(pendingGroupConversations.count) group(s)")

        let needToSave = await withTaskGroup(of: Bool.self) { group in
            for pendingGroupConversation in pendingGroupConversations {
                group.addTask {
                    let (mlsGroupID, conversationQualifiedID, epoch, isOneOnOne) = await context.perform {
                        (
                            pendingGroupConversation.mlsGroupID,
                            pendingGroupConversation.qualifiedID,
                            pendingGroupConversation.epoch,
                            pendingGroupConversation.conversationType == .oneOnOne
                        )
                    }

                    guard let mlsGroupID,
                          let conversationQualifiedID else {
                        return false
                    }

                    do {
                        let conversationExists = try await self.conversationExists(
                            groupID: mlsGroupID
                        )

                        let shouldEstablish = (epoch == 0 && !conversationExists)
                        let isLocalGroup = (!isOneOnOne && conversationQualifiedID
                            .domain == self.localDomain)

                        // don't establishGroup for federatedGroup
                        let shouldEstablishMLSGroup = shouldEstablish && (isLocalGroup || isOneOnOne)

                        if shouldEstablishMLSGroup {
                            try await self.internalEstablishPendingGroup(
                                groupID: mlsGroupID,
                                pendingGroup: pendingGroupConversation,
                                context: context
                            )
                            return true
                        } else {
                            try await self.joinByExternalCommit(groupID: mlsGroupID)
                            return true // save change of ZMConversation
                        }
                    } catch {
                        WireLogger.mls.error(
                            "Failed to join pending group: \(error)",
                            attributes: [
                                .mlsGroupID: mlsGroupID.safeForLoggingDescription,
                                .conversationId: conversationQualifiedID.safeForLoggingDescription
                            ]
                        )
                        return false
                    }
                }
            }

            var needToSave = false
            for await groupResult in group {
                needToSave = needToSave || groupResult
            }
            return needToSave
        }
        if needToSave {
            await save(context)
        }
    }

    public func recoverPendingConversationBatchIfNeeded() async -> Bool {
        guard pendingConversationRecoveryLock.withLock({
            guard !isRecoveringPendingConversations else { return false }
            isRecoveringPendingConversations = true
            return true
        }) else {
            return false
        }
        defer {
            pendingConversationRecoveryLock.withLock {
                isRecoveringPendingConversations = false
            }
        }

        guard let context else { return false }

        do {
            let pendingConversations = try await pendingConversationsToRecover(in: context)
            let batch = pendingConversations.prefix(Self.pendingConversationRecoveryBatchSize)

            var recovered = 0
            for conversation in batch {
                do {
                    if conversation.shouldResync {
                        try await reEstablishPendingGroup(groupID: conversation.groupID)
                    } else {
                        try await joinGroup(with: conversation.groupID)
                    }
                    recovered += 1
                } catch {
                    logger.error(
                        "failed to recover pending conversation: \(error)",
                        attributes: [
                            .mlsGroupID: conversation.groupID.safeForLoggingDescription,
                            .conversationId: conversation.qualifiedID.safeForLoggingDescription
                        ]
                    )
                }
            }

            if recovered > 0 {
                await save(context)
            }

            if !batch.isEmpty {
                logger.info("pending conversation recovery batch: recovered \(recovered) of \(batch.count)")
            }

            // Return whether another batch should be processed immediately.
            return recovered == batch.count && pendingConversations.count > batch.count
        } catch {
            logger.error("failed pending conversation recovery batch: \(String(reflecting: error))")
            return false
        }
    }

    private func pendingConversationsToRecover(in context: NSManagedObjectContext) async throws
        -> [PendingConversationRecovery] {
        try await context.perform {
            let pendingConversations = try ZMConversation.fetchConversationsWithMLSGroupStatus(
                mlsGroupStatus: .pendingJoin,
                messageProtocols: [.mls, .mixed],
                in: context
            ) + ZMConversation.fetchConversationsWithMLSGroupStatus(
                mlsGroupStatus: .pendingJoinAfterReset,
                domain: self.localDomain,
                messageProtocols: [.mls, .mixed],
                in: context
            )

            return pendingConversations.compactMap { conversation in
                guard conversation.conversationType != .group || conversation.isSelfAnActiveMember,
                      let groupID = conversation.mlsGroupID,
                      let qualifiedID = conversation.qualifiedID else {
                    return nil
                }

                return (
                    groupID,
                    qualifiedID,
                    conversation.mlsStatus == .pendingJoinAfterReset ||
                        conversation.conversationType == .oneOnOne ||
                        qualifiedID.domain == self.localDomain
                )
            }
        }
    }

    private func save(_ context: NSManagedObjectContext) async {
        _ = await context.perform { [context] in
            context.saveOrRollback()
        }
    }

    public func reEstablishPendingGroup(groupID: MLSGroupID) async throws {
        guard let context else { return }

        let conversationInfo = await fetchConversationInfo(with: groupID, in: context)

        guard let conversationInfo else {
            throw MLSServiceError.conversationNotFound
        }

        try await actionsProvider.syncConversation(
            qualifiedID: conversationInfo.qualifiedID,
            context: context.notificationContext
        )

        let (conversation, epoch, lastGroupID) = await context.perform {
            let conversation = ZMConversation.fetch(
                with: conversationInfo.qualifiedID.uuid,
                domain: conversationInfo.qualifiedID.domain,
                in: context
            )
            return (conversation, conversation?.epoch, conversation?.mlsGroupID)
        }

        guard let conversation, let lastGroupID, let epoch else {
            throw MLSServiceError.conversationNotFound
        }

        let conversationExists = try await conversationExists(
            groupID: lastGroupID
        )

        let shouldEstablishGroup = epoch == 0 && !conversationExists

        if shouldEstablishGroup {
            try await internalEstablishPendingGroup(groupID: lastGroupID, pendingGroup: conversation, context: context)
        } else {
            try await joinByExternalCommit(groupID: lastGroupID)
        }

        await save(context)
    }

    // MARK: - Out-of-sync conversations

    public func repairOutOfSyncConversations() async throws {
        guard let context else { return }

        let outOfSyncConversationInfos = try await outOfSyncConversations(in: context)

        logger.info("found \(outOfSyncConversationInfos.count) conversations out of sync")
        for conversationInfo in outOfSyncConversationInfos {

            await launchGroupRepairTaskIfNotInProgress(for: conversationInfo.mlsGroupId) {
                do {
                    try await self.joinGroupAndAppendGapSystemMessage(
                        groupID: conversationInfo.mlsGroupId,
                        conversation: conversationInfo.conversation,
                        context: context
                    )
                } catch {
                    self.logger
                        .warn(
                            "failed to repair out of sync conversation: \(String(reflecting: error))",
                            attributes: conversationInfo.mlsGroupId.safeAttributes
                        )
                }
            }
        }
    }

    public func fetchAndRepairGroup(with groupID: MLSGroupID) async {
        if let subgroupInfo = await subconversationGroupIDRepository.findSubgroupTypeAndParentID(for: groupID) {
            await fetchAndRepairSubgroup(parentGroupID: subgroupInfo.parentID)
        } else {
            await fetchAndRepairParentGroup(with: groupID)
        }
    }

    private func fetchAndRepairParentGroup(with groupID: MLSGroupID) async {
        guard let context else {
            return
        }

        do {
            logger.info("repairing out of sync conversation...", attributes: groupID.safeAttributes)

            guard let conversationInfo = await fetchConversationInfo(
                with: groupID,
                in: context
            ) else {
                logger.warn("conversation not found", attributes: groupID.safeAttributes)
                return
            }

            try await actionsProvider.syncConversation(
                qualifiedID: conversationInfo.qualifiedID,
                context: context.notificationContext
            )

            guard try await isConversationOutOfSync(
                conversationInfo.conversation,
                subgroup: nil,
                context: context
            ) else {
                logger.info("conversation is not out of sync", attributes: groupID.safeAttributes)
                return
            }

            try await joinGroupAndAppendGapSystemMessage(
                groupID: groupID,
                conversation: conversationInfo.conversation,
                context: context
            )
        } catch {
            logger.warn(
                "failed to repair conversation: \(String(describing: error))",
                attributes: groupID.safeAttributes
            )
        }
    }

    private func joinGroupAndAppendGapSystemMessage(
        groupID: MLSGroupID,
        conversation: ZMConversation,
        context: NSManagedObjectContext
    ) async throws {
        try await joinGroup(with: groupID)

        logger.info("repaired out of sync conversation!", attributes: groupID.safeAttributes)

        await appendGapSystemMessage(
            in: conversation,
            context: context
        )

        logger.info("inserted gap system message in conversation", attributes: groupID.safeAttributes)
    }

    private func appendGapSystemMessage(
        in conversation: ZMConversation,
        context: NSManagedObjectContext
    ) async {
        await context.perform {
            conversation.appendNewPotentialGapSystemMessage(
                users: conversation.localParticipants,
                timestamp: Date()
            )
        }
    }

    private func fetchAndRepairSubgroup(parentGroupID: MLSGroupID) async {
        guard let context else { return }

        do {
            logger.info("repairing out of sync subgroup...", attributes: parentGroupID.safeAttributes)

            guard let conversationInfo = await fetchConversationInfo(
                with: parentGroupID,
                in: context
            ) else {
                logger.warn("conversation not found", attributes: parentGroupID.safeAttributes)
                return
            }

            let subgroup = try await fetchSubgroup(
                parentID: conversationInfo.qualifiedID,
                context: context.notificationContext
            )

            guard try await isConversationOutOfSync(
                conversationInfo.conversation,
                subgroup: subgroup,
                context: context
            ) else {
                logger
                    .info(
                        "subgroup is not out of sync (parent: \(parentGroupID.safeForLoggingDescription), subgroup: \(subgroup.groupID.safeForLoggingDescription))"
                    )
                return
            }

            try await joinSubgroup(
                parentID: parentGroupID,
                subgroupID: subgroup.groupID
            )

            logger
                .info(
                    "repaired out of sync subgroup! (parent: \(parentGroupID.safeForLoggingDescription), subgroup: \(subgroup.groupID.safeForLoggingDescription))"
                )
        } catch {
            logger
                .warn(
                    "failed to repair subgroup (parent: \(parentGroupID.safeForLoggingDescription)). error: \(String(describing: error))"
                )
        }
    }

    private func launchGroupRepairTaskIfNotInProgress(
        for groupID: MLSGroupID,
        repairOperation: @escaping () async -> Void
    ) async {
        guard await !groupsBeingRepaired.contains(group: groupID) else {
            return
        }

        await groupsBeingRepaired.insert(group: groupID)
        await repairOperation()
        await groupsBeingRepaired.remove(group: groupID)
    }

    typealias OutOfSyncConversationInfo = (mlsGroupId: MLSGroupID, conversation: ZMConversation)

    private func outOfSyncConversations(in context: NSManagedObjectContext) async throws
        -> [OutOfSyncConversationInfo] {

        let conversations = try await coreCrypto.transaction { coreCrypto in

            let allMLSConversations = await context.perform { ZMConversation.fetchMLSConversations(in: context) }

            var outOfSyncConversations = [ZMConversation]()
            for conversation in allMLSConversations where await self.isConversationOutOfSync(
                conversation,
                coreCrypto: coreCrypto,
                context: context
            ) {
                outOfSyncConversations.append(conversation)
            }
            return outOfSyncConversations
        }
        return await context.perform {
            conversations.compactMap {
                if let groupId = $0.mlsGroupID {
                    (groupId, $0)
                } else {
                    nil
                }
            }
        }
    }

    private func isConversationOutOfSync(
        _ conversation: ZMConversation,
        subgroup: MLSSubgroup? = nil,
        coreCrypto: CoreCryptoContextProtocol,
        context: NSManagedObjectContext
    ) async -> Bool {
        var groupID: MLSGroupID?
        var epoch: UInt64?
        var conversationID: UUID?
        await context.perform {
            if let subgroup {
                groupID = subgroup.groupID
                epoch = UInt64(subgroup.epoch)
            } else {
                groupID = conversation.mlsGroupID
                epoch = conversation.epoch
            }
            conversationID = conversation.remoteIdentifier
        }
        guard let groupID, let epoch else { return false }

        do {
            let localEpoch = try await coreCrypto.conversationEpoch(conversationId: groupID.conversationId)

            logger.info(
                "remote epoch: \(epoch) - local epoch: \(localEpoch)",
                attributes: groupID.safeAttributes,
                [.conversationId: conversationID?.safeForLoggingDescription ?? "<nil>"]
            )
            return localEpoch < epoch
        } catch {
            logger
                .error(
                    "cannot resolve conversation epoch \(String(describing: error))",
                    attributes: groupID.safeAttributes,
                    [.conversationId: conversationID?.safeForLoggingDescription ?? "<nil>"]
                )
            return false
        }
    }

    private func isConversationOutOfSync(
        _ conversation: ZMConversation,
        subgroup: MLSSubgroup?,
        context: NSManagedObjectContext
    ) async throws -> Bool {
        try await coreCrypto.transaction {
            await self.isConversationOutOfSync(
                conversation,
                subgroup: subgroup,
                coreCrypto: $0,
                context: context
            )
        }
    }

    // MARK: - External Commits

    private func joinByExternalCommit(groupID: MLSGroupID) async throws {
        try await joinByExternalCommit(parentID: groupID)
    }

    private func joinSubgroupByExternalCommit(
        parentID: MLSGroupID,
        subgroupID: MLSGroupID,
        subgroupType: SubgroupType
    ) async throws {
        try await joinByExternalCommit(
            parentID: parentID,
            subgroupIDAndType: (subgroupID, subgroupType)
        )
    }

    private func joinByExternalCommit(
        parentID: MLSGroupID,
        subgroupIDAndType: (MLSGroupID, SubgroupType)? = nil
    ) async throws {
        try await retryOnCommitFailure(for: parentID, operation: { [weak self] in
            try await self?.internalJoinByExternalCommit(
                parentID: parentID,
                subgroupIDAndType: subgroupIDAndType
            )
        })
    }

    enum MLSServiceError: Error {
        case conversationNotFound
    }

    private func internalJoinByExternalCommit(
        parentID: MLSGroupID,
        subgroupIDAndType: (MLSGroupID, SubgroupType)?
    ) async throws {
        let subgroupID = subgroupIDAndType?.0
        let subgroupType = subgroupIDAndType?.1

        let logInfo =
            "parent: \(parentID.safeForLoggingDescription), subgroup: \(String(describing: subgroupID?.safeForLoggingDescription)), subgroup type: \(String(describing: subgroupType))"

        do {
            logger.info("sending external commit to join group (\(logInfo))")

            guard let context else { return }

            guard let parentConversationInfo = await fetchConversationInfo(
                with: parentID,
                in: context
            ) else {
                throw MLSServiceError.conversationNotFound
            }

            let groupInfo = try await actionsProvider.fetchConversationGroupInfo(
                conversationId: parentConversationInfo.qualifiedID.uuid,
                domain: parentConversationInfo.qualifiedID.domain,
                subgroupType: subgroupType,
                context: context.notificationContext
            )

            if let subgroupID {
                try await mlsActionExecutor.joinGroup(
                    subgroupID,
                    groupInfo: groupInfo
                )
            } else {
                try await mlsActionExecutor.joinGroup(
                    parentID,
                    groupInfo: groupInfo
                )

                await context.perform {
                    parentConversationInfo.conversation.mlsStatus = .ready
                }
            }

            logger.info("success: joined group with external commit (\(logInfo))")

        } catch {
            logger.warn("failed to send external commit to join group (\(logInfo)): \(String(describing: error))")
            throw error
        }
    }

    private func fetchConversationInfo(
        with groupID: MLSGroupID,
        in context: NSManagedObjectContext
    ) async -> (conversation: ZMConversation, qualifiedID: QualifiedID, groupID: MLSGroupID, epoch: UInt64)? {

        var conversation: ZMConversation?
        var qualifiedID: QualifiedID?
        var epoch: UInt64 = 0
        await context.perform {
            conversation = ZMConversation.fetch(with: groupID, in: context)
            qualifiedID = conversation?.qualifiedID
            epoch = conversation?.epoch ?? 0
        }

        guard
            let conversation,
            let qualifiedID
        else {
            return nil
        }

        return (conversation, qualifiedID, groupID, epoch)
    }

    // MARK: - Encrypt message

    public func encrypt(
        message: Data,
        for groupID: MLSGroupID
    ) async throws -> Data {
        try await encryptionService.encrypt(
            message: message,
            for: groupID
        )
    }

    // MARK: - Decrypting Message

    public func decrypt(
        message: String,
        for groupID: MLSGroupID,
        subconversationType: SubgroupType?,
        context: CoreCryptoContextProtocol?
    ) async throws -> [MLSDecryptResult] {
        try await decryptionService.decrypt(
            message: message,
            for: groupID,
            subconversationType: subconversationType,
            context: context
        )
    }

    // MARK: - Pending proposals

    public func commitPendingProposals(in groupID: MLSGroupID) async throws {
        try await commitPendingProposals(in: groupID, skipRetry: false)
    }

    public func commitPendingProposals(in groupID: MLSGroupID, skipRetry: Bool) async throws {
        if skipRetry {
            try await internalCommitPendingProposals(in: groupID)
        } else {
            try await retryOnCommitFailure(for: groupID) { [weak self] in
                try await self?.internalCommitPendingProposals(in: groupID)
            }
        }
    }

    private func internalCommitPendingProposals(in groupID: MLSGroupID) async throws {
        do {
            logger.info("committing pending proposals in: \(groupID.safeForLoggingDescription)")
            try await mlsActionExecutor.commitPendingProposals(in: groupID)
            await clearPendingProposalCommitDate(for: groupID)
            delegate?.mlsServiceDidCommitPendingProposal(for: groupID)
        } catch {
            logger
                .info(
                    "failed to commit pending proposals in \(groupID.safeForLoggingDescription): \(String(describing: error))"
                )
            throw error
        }
    }

    private func clearPendingProposalCommitDate(for groupID: MLSGroupID) async {
        guard let context else {
            return
        }

        await context.perform {
            let conversation = ZMConversation.fetch(with: groupID, in: context)
            conversation?.commitPendingProposalDate = nil
        }
    }

    // MARK: - Error recovery

    enum MLSRetryError: Error, Equatable {
        case retryLimitReached
        case nonRecoverableError(_ reason: String)
    }

    enum RecoveryStrategy: Equatable {

        /// Retry the action in its entirety.
        ///
        case retryAfterBackoff

        /// Add the missing users to the group, then retry the action in
        /// its entirety.
        ///
        /// It's possible that the membership of the local group does not
        /// match the membership of the conversation according to the backend.
        /// This needs correcting so that all members will receive the commit.

        case retryAfterAddingMissingUsers(Set<QualifiedID>)

        /// Reset the mls group.
        ///
        /// Some bugs led to MLS getting broken which then required
        /// an explicit fix.

        case resetBrokenMLSConversation

        /// Abort the action and inform the user.
        ///
        /// There is no way to automatically recover from the error.

        case giveUp

        init(from reason: String) {
            guard let error = try? JSONDecoder().decode(
                MLSTransportError.self,
                from: Data(reason.utf8)
            ) else {
                self = .giveUp
                return
            }

            switch error {
            case .mlsClientMismatch, .mlsCommitMissingReferences, .mlsStaleMessage:
                self = .retryAfterBackoff
            case .mlsInvalidLeafNodeIndex, .mlsInvalidLeafNodeSignature:
                self = .resetBrokenMLSConversation
            case let .groupOutOfSync(missingUsers):
                self = .retryAfterAddingMissingUsers(missingUsers)
            default:
                self = .giveUp
            }
        }

    }

    private func retryOnCommitFailure(
        for groupID: MLSGroupID,
        operation: @escaping () async throws -> Void,
        retryCount: Int = 0
    ) async throws {
        let logAttributes: LogAttributes = [
            .public: true,
            .mlsGroupID: groupID.safeForLoggingDescription
        ]

        do {
            try await operation()
        } catch let CoreCryptoError.Mls(.MessageRejected(reason: reason)) {
            switch RecoveryStrategy(from: reason) {
            case .retryAfterBackoff:
                var attempt = 1

                try await BackoffRetrier(policy: .init(maxRetries: 2), monitoringNetwork: false).retry { [logger] in
                    defer {
                        attempt += 1
                    }
                    logger.warn(
                        "failed to send commit due to \(reason). retrying operation with backoff - attempt: \(attempt)...",
                        attributes: logAttributes
                    )
                    try await operation()
                }

            case let .retryAfterAddingMissingUsers(missingUsers):
                guard retryCount <= maxRetryAttempts else {
                    logger.error(
                        "failed to send commit due to missing users and reached max attempts",
                        attributes: logAttributes
                    )
                    throw MLSRetryError.retryLimitReached
                }

                logger.warn(
                    "failed to send commit due to missing users. Adding users then retrying operation - attempt: \(retryCount)...",
                    attributes: logAttributes
                )

                let users = missingUsers.map {
                    MLSUser($0, selfClientID: nil)
                }

                // It's important to call the internal method because
                // we don't want to re-enter the commit failure handling
                // again for this action, otherwise we may end up in a loop.
                try await internalAddMembersToConversation(
                    with: users,
                    for: groupID
                )

                try await retryOnCommitFailure(
                    for: groupID,
                    operation: operation,
                    retryCount: retryCount + 1
                )

            case .resetBrokenMLSConversation:
                let feature = await featureRepository.fetchAllowedGlobalOperations()
                guard feature.status == .enabled,
                      feature.config.mlsConversationReset == true
                else {
                    logger.info(
                        "no need to apply recovery strategy for reset broken MLS conversation, FF is OFF",
                        attributes: logAttributes
                    )
                    throw MLSRetryError.nonRecoverableError(reason)
                }

                logger.info(
                    "Handling reset broken MLS conversation recovery strategy...",
                    attributes: logAttributes
                )
                var epoch: UInt64 = 0
                if let context {
                    epoch = await fetchConversationInfo(with: groupID, in: context)?.epoch ?? 0
                }
                await resetBrokenMLSConversationDelegate?.didCatchBrokenMLSConversation(groupID: groupID, epoch: epoch)

            case .giveUp:
                logger.warn(
                    "failed to send commit, giving up...",
                    attributes: logAttributes
                )
                throw MLSRetryError.nonRecoverableError(reason)
            }
        }
    }

    // MARK: - Subgroup

    public enum SubgroupFailure: Error {

        case missingNotificationContext
        case failedToFetchSubgroup
        case failedToCreateSubgroup
        case failedToDeleteSubgroup
        case failedToJoinSubgroup
        case missingSubgroupID

    }

    public func createOrJoinSubgroup(
        parentQualifiedID: QualifiedID,
        parentID: MLSGroupID
    ) async throws -> MLSGroupID {
        do {
            logger.info("create or join subgroup in parent conversation (\(parentQualifiedID))")

            guard let notificationContext = context?.notificationContext else {
                logger.error("failed to create or join subgroup: missing notification context")
                throw SubgroupFailure.missingNotificationContext
            }

            let subgroup = try await fetchSubgroup(
                parentID: parentQualifiedID,
                context: notificationContext
            )

            await subconversationGroupIDRepository.storeSubconversationGroupID(
                subgroup.groupID,
                forType: .conference,
                parentGroupID: parentID
            )

            if subgroup.epoch <= 0 {
                try await createSubgroup(
                    with: subgroup.groupID,
                    parentID: parentID
                )
            } else if let epochAge = subgroup.epochTimestamp?.ageInDays, epochAge >= 1 {
                try await deleteSubgroup(
                    parentID: parentQualifiedID,
                    subgroup: subgroup,
                    context: notificationContext
                )
                try await createSubgroup(
                    with: subgroup.groupID,
                    parentID: parentID
                )
            } else {
                try await joinSubgroup(
                    parentID: parentID,
                    subgroupID: subgroup.groupID
                )
            }

            return subgroup.groupID
        } catch {
            logger
                .error(
                    "failed to create or join subgroup in parent conversation (\(parentQualifiedID)): \(String(describing: error))"
                )
            throw error
        }
    }

    private func fetchSubgroup(
        parentID: QualifiedID,
        context: NotificationContext
    ) async throws -> MLSSubgroup {
        do {
            logger.info("fetching subgroup with parent id (\(parentID))")
            return try await actionsProvider.fetchSubgroup(
                conversationID: parentID.uuid,
                domain: parentID.domain,
                type: .conference,
                context: context
            )
        } catch {
            logger.error("failed to fetch subgroup with parent id (\(parentID)): \(String(describing: error))")
            throw SubgroupFailure.failedToFetchSubgroup
        }
    }

    private func createSubgroup(
        with id: MLSGroupID,
        parentID: MLSGroupID
    ) async throws {
        do {
            logger.info("creating subgroup with id (\(id.safeForLoggingDescription))")
            _ = try await createGroup(for: id, parentGroupID: parentID)
            try await updateKeyMaterial(for: id)
        } catch {
            logger
                .error(
                    "failed to create subgroup with id (\(id.safeForLoggingDescription)): \(String(describing: error))"
                )
            throw SubgroupFailure.failedToCreateSubgroup
        }
    }

    public func deleteSubgroup(parentQualifiedID: QualifiedID) async throws {
        guard let notificationContext = context?.notificationContext else {
            logger.error("failed to delete subgroup: missing notification context")
            throw SubgroupFailure.missingNotificationContext
        }
        let subgroup = try await fetchSubgroup(
            parentID: parentQualifiedID,
            context: notificationContext
        )

        try await deleteSubgroup(
            parentID: parentQualifiedID,
            subgroup: subgroup,
            context: notificationContext
        )
    }

    private func deleteSubgroup(
        parentID: QualifiedID,
        subgroup: MLSSubgroup,
        context: NotificationContext
    ) async throws {
        do {
            logger.info("deleting subgroup with parent id (\(parentID))")
            try await actionsProvider.deleteSubgroup(
                conversationID: parentID.uuid,
                domain: parentID.domain,
                subgroupType: .conference,
                epoch: subgroup.epoch,
                groupID: subgroup.groupID,
                context: context
            )
        } catch {
            logger.error("failed to delete subgroup with parent id (\(parentID)): \(String(describing: error))")
            throw SubgroupFailure.failedToDeleteSubgroup
        }
    }

    private func joinSubgroup(
        parentID: MLSGroupID,
        subgroupID: MLSGroupID
    ) async throws {
        do {
            logger
                .info(
                    "joining subgroup (parent: \(parentID.safeForLoggingDescription), subgroup: \(subgroupID.safeForLoggingDescription))"
                )
            try await joinSubgroupByExternalCommit(
                parentID: parentID,
                subgroupID: subgroupID,
                subgroupType: .conference
            )
        } catch {
            logger
                .error(
                    "failed to join subgroup (parent: \(parentID.safeForLoggingDescription), subgroup: \(subgroupID.safeForLoggingDescription)): \(String(describing: error))"
                )
            throw SubgroupFailure.failedToJoinSubgroup
        }
    }

    public func leaveSubconversationIfNeeded(
        parentQualifiedID: QualifiedID,
        parentGroupID: MLSGroupID,
        subconversationType: SubgroupType,
        selfClientID: MLSClientID
    ) async throws {
        func leaveSubconversation(id: MLSGroupID) async throws {
            try await self.leaveSubconversation(
                subconversationGroupID: id,
                parentQualifiedID: parentQualifiedID,
                parentGroupID: parentGroupID,
                subconversationType: subconversationType
            )
        }

        if let subConversationGroupID = await subconversationGroupIDRepository.fetchSubconversationGroupID(
               forType: subconversationType,
               parentGroupID: parentGroupID
           ),
           try await conversationExists(groupID: subConversationGroupID) {
            try await leaveSubconversation(id: subConversationGroupID)
        } else if let context = context?.notificationContext {
            let subconversation = try await actionsProvider.fetchSubgroup(
                conversationID: parentQualifiedID.uuid,
                domain: parentQualifiedID.domain,
                type: subconversationType,
                context: context
            )

            guard subconversation.members.contains(selfClientID) else { return }
            try await leaveSubconversation(id: subconversation.groupID)
        }
    }

    public func leaveSubconversation(
        parentQualifiedID: QualifiedID,
        parentGroupID: MLSGroupID,
        subconversationType: SubgroupType
    ) async throws {
        guard let subconversationGroupID = await subconversationGroupIDRepository.fetchSubconversationGroupID(
            forType: subconversationType,
            parentGroupID: parentGroupID
        ) else {
            throw SubgroupFailure.missingSubgroupID
        }

        try await leaveSubconversation(
            subconversationGroupID: subconversationGroupID,
            parentQualifiedID: parentQualifiedID,
            parentGroupID: parentGroupID,
            subconversationType: subconversationType
        )
    }

    public func conferenceSubconversation(parentGroupID: MLSGroupID) async -> MLSGroupID? {
        await subconversationGroupIDRepository.fetchSubconversationGroupID(
            forType: .conference,
            parentGroupID: parentGroupID
        )
    }

    private func leaveSubconversation(
        subconversationGroupID: MLSGroupID,
        parentQualifiedID: QualifiedID,
        parentGroupID: MLSGroupID,
        subconversationType: SubgroupType
    ) async throws {
        do {
            logger.info("leaving subconversation (\(subconversationType)) with parent (\(parentQualifiedID))")

            guard let context = context?.notificationContext else {
                throw SubgroupFailure.missingNotificationContext
            }

            try await actionsProvider.leaveSubconversation(
                conversationID: parentQualifiedID.uuid,
                domain: parentQualifiedID.domain,
                subconversationType: subconversationType,
                context: context
            )

            await subconversationGroupIDRepository.storeSubconversationGroupID(
                nil,
                forType: subconversationType,
                parentGroupID: parentGroupID
            )

            try await coreCrypto.transaction {
                try await $0.wipeConversation(conversationId: subconversationGroupID.conversationId)
            }
        } catch {
            logger
                .error(
                    "failed to leave subconversation (\(subconversationType)) with parent (\(parentQualifiedID)): \(String(describing: error))"
                )
            throw error
        }
    }

    // MARK: - Epoch

    public func startObservingEpochs() {
        Task {
            await coreCryptoProvider.registerEpochObserver(self)
        }
    }

    public func onEpochChanged() -> AnyPublisher<MLSGroupID, Never> {
        onEpochChangedSubject.eraseToAnyPublisher()
    }

    public func epochChanged(conversationId: WireCoreCryptoUniffi.ConversationId, epoch: UInt64) async throws {
        onEpochChangedSubject.send(MLSGroupID(conversationId))
    }

    // MARK: - Proteus to MLS Migration

    public func startProteusToMLSMigration() async throws {
        guard let context else {
            assertionFailure("MLSService.context is nil")
            return
        }

        let groupConversations = try await context.perform {
            try ZMConversation.fetchAllTeamGroupConversations(messageProtocol: .proteus, in: context)
        }
        for conversation in groupConversations {

            let (qualifiedID, members) = await context.perform {
                (
                    conversation.qualifiedID,
                    conversation.localParticipants.map { MLSUser(from: $0, localDomain: self.localDomain) }
                )
            }

            guard let qualifiedID else {
                logger.warn("skipping migration of conversation \(conversation), `qualifiedID` is `nil`")
                assertionFailure("the group conversation has no `qualifiedID` set")
                continue
            }

            do {
                // update message protocol to `mixed`
                try await actionsProvider.updateConversationProtocol(
                    qualifiedID: qualifiedID,
                    messageProtocol: .mixed,
                    context: context.notificationContext
                )

                try await actionsProvider.syncConversation(
                    qualifiedID: qualifiedID,
                    context: context.notificationContext
                )

                // create MLS group and update keying material
                let mlsGroupID = await context.perform { conversation.mlsGroupID }
                guard let mlsGroupID else {
                    logger.warn("failed to convert conversation \(qualifiedID), `mlsGroupID` is `nil`")
                    assertionFailure("the group conversation has no `mlsGroupID` set")
                    continue
                }

                _ = try await createGroup(for: mlsGroupID)

                do {

                    // update keying material and send commit bundle to the backend
                    try await internalUpdateKeyMaterial(for: mlsGroupID)

                    // add all participants (all clients) to the group
                    try await addMembersToConversation(with: members, for: mlsGroupID)

                } catch SendMLSMessageFailure.mlsStaleMessage {

                    logger.error("failed to migrate conversation \(qualifiedID): stale message")

                    // rollback: destroy/wipe group
                    try await wipeGroup(mlsGroupID)

                }

            } catch {
                logger.error("failed to migrate conversation \(qualifiedID): \(String(describing: error))")
                continue
            }
        }
    }
}

extension MLSService: EpochObserver {}

// MARK: - Helper types

public struct MLSUser: Equatable, Hashable {

    public let id: UUID
    public let domain: String
    public let selfClientID: String?

    public init(
        _ qualifiedID: QualifiedID,
        selfClientID: String? = nil
    ) {
        self.id = qualifiedID.uuid
        self.domain = qualifiedID.domain
        self.selfClientID = selfClientID
    }

    public init(
        id: UUID,
        domain: String,
        selfClientID: String? = nil
    ) {
        self.id = id
        self.domain = domain
        self.selfClientID = selfClientID
    }

    public init(
        from user: ZMUser,
        localDomain: String?
    ) {
        self.id = user.remoteIdentifier
        self.domain = if let domain = user.domain, !domain.isEmpty { domain } else { localDomain! }

        if user.isSelfUser, let selfClientID = user.selfClient()?.remoteIdentifier {
            self.selfClientID = selfClientID
        } else {
            self.selfClientID = nil
        }
    }

}

extension MLSUser: CustomStringConvertible {

    public var description: String {
        "\(id)@\(domain)"
    }

}

// MARK: - Helper Extensions

private extension TimeInterval {

    var nanoseconds: UInt64 {
        UInt64(self * 1_000_000_000)
    }

}

// sourcery: AutoMockable
public protocol LegacyConversationEventProcessorProtocol {

    /// Decodes event's payload and transform it to local model
    func processConversationEvents(_ events: [ZMUpdateEvent]) async
    /// Process the events and perform a save on syncContext
    func processAndSaveConversationEvents(_ events: [ZMUpdateEvent]) async
}

actor GroupsBeingRepaired {
    var values = Set<MLSGroupID>()

    func contains(group: MLSGroupID) -> Bool {
        values.contains(group)
    }

    func insert(group: MLSGroupID) {
        values.insert(group)
    }

    func remove(group: MLSGroupID) {
        values.remove(group)
    }
}

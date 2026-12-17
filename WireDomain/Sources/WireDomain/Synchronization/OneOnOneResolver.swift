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

import CoreData
@preconcurrency import WireDataModel
import WireLogging
import WireNetwork

public struct OneOnOneResolver: OneOnOneResolverProtocol {

    private enum Error: Swift.Error {
        case failedToActivateConversation
        case failedToFetchConversation
        case failedToEstablishGroup(Swift.Error)
    }

    // MARK: - Properties

    private let context: NSManagedObjectContext
    private let userLocalStore: any UserLocalStoreProtocol
    private let conversationLocalStore: any ConversationLocalStoreProtocol
    private let pullMLSOneOnOneSync: any PullMLSOneOnOneSyncProtocol
    private let mlsProvider: MLSProvider
    private let backgroundTaskExecuter: any BackgroundTaskExecuter

    // MARK: - Object lifecycle

    public init(
        context: NSManagedObjectContext,
        userLocalStore: any UserLocalStoreProtocol,
        conversationLocalStore: any ConversationLocalStoreProtocol,
        pullMLSOneOnOneSync: any PullMLSOneOnOneSyncProtocol,
        mlsProvider: MLSProvider,
        backgroundTaskExecuter: any BackgroundTaskExecuter
    ) {
        self.context = context
        self.userLocalStore = userLocalStore
        self.conversationLocalStore = conversationLocalStore
        self.pullMLSOneOnOneSync = pullMLSOneOnOneSync
        self.mlsProvider = mlsProvider
        self.backgroundTaskExecuter = backgroundTaskExecuter
    }

    public func resolveAllOneOnOneConversations() async throws {
        let userIDs = try await userLocalStore.fetchAllUserIDsWithOneOnOneConversation()

        try await withBackgroundTask(name: "resolve all 1-1s", executer: backgroundTaskExecuter) {
            await withTaskGroup(of: Void.self) { group in
                var iterator = userIDs.makeIterator()

                func addNextTaskIfAvailable() {
                    guard let userID = iterator.next() else { return }

                    _ = group.addTaskUnlessCancelled {
                        do {
                            try await resolveOneOnOneConversation(with: userID)
                        } catch {
                            /// skip conversation migration for this user
                            WireLogger.conversation.error(
                                "resolve 1-1 conversation with userID \(userID) failed: \(error)",
                                attributes: [.senderUserId: userID.safeForLoggingDescription]
                            )
                        }
                    }
                }

                // Start the first batch of up to `concurrentLimit`.
                let concurrentLimit = 4
                for _ in 0 ..< min(concurrentLimit, userIDs.count) {
                    addNextTaskIfAvailable()
                }

                // Each time a task finishes, start one more if available.
                while await group.next() != nil {
                    addNextTaskIfAvailable()
                }
            }
        }
    }

    @discardableResult
    public func resolveOneOnOneConversation(
        with userID: WireDataModel.QualifiedID
    ) async throws -> OneOnOneConversationResolution {
        WireLogger.conversation.debug(
            "Resolving 1-1 conversation for userID",
            attributes: [.senderUserId: userID.safeForLoggingDescription]
        )
        var action: OneOnOneConversationResolution = .noAction

        let user = try await userLocalStore.fetchUser(
            id: userID.uuid, domain: userID.domain
        )

        let selfUser = await userLocalStore.fetchSelfUser()
        let commonProtocol = await getCommonProtocol(between: selfUser, and: user)

        // If MLS is enabled and there are no common protocols, then
        // there is no possibility to communicate and the 1-1 will be marked
        // read only (follow case below). However in all other cases
        // the conversation should be unmarked so that if they were
        // previously blocked they are now unblocked.
        if !(mlsProvider.isMLSEnabled && commonProtocol == nil) {
            await setReadOnly(
                to: false,
                forOneOnOneWithUser: userID,
                in: context
            )
        }

        if mlsProvider.isMLSEnabled, commonProtocol == .mls {
            let groupId = try await resolveMLSConversation(
                for: user
            )
            action = .migratedToMLSGroup(identifier: groupId)
        }

        if mlsProvider.isMLSEnabled, commonProtocol == nil {
            await resolveNoCommonProtocolConversation(
                between: selfUser,
                and: user
            )
            action = .archivedAsReadOnly
        }

        if commonProtocol == .proteus {
            await resolveProteusConversation(
                for: user
            )
        }

        await context.perform { [context] in
            _ = context.saveOrRollback()
        }

        return action
    }

    @discardableResult
    private func resolveMLSConversation(for user: ZMUser) async throws -> MLSGroupID {
        WireLogger.conversation.debug("Should resolve to mls 1-1 conversation")
        let userID = try await context.unpack(user) { $0.qualifiedID }

        guard let userID else {
            throw Error.failedToActivateConversation
        }

        // Sync the user MLS conversation from backend.
        let (mlsGroupID, mlsPublicKeys) = try await pullMLSOneOnOneSync.pull(
            userID: userID.uuid,
            userDomain: userID.domain
        )

        // Then, fetch the synced MLS conversation.
        let mlsConversation = await conversationLocalStore.fetchMLSConversation(groupID: mlsGroupID)

        guard let mlsConversation else {
            throw Error.failedToFetchConversation
        }

        try await migrateToMLS(
            mlsConversation: mlsConversation,
            mlsGroupID: mlsGroupID,
            mlsPublicKeys: mlsPublicKeys,
            user: user,
            userID: userID
        )

        return mlsGroupID
    }

    private func migrateToMLS(
        mlsConversation: ZMConversation,
        mlsGroupID: MLSGroupID,
        mlsPublicKeys: MLSPublicKeys?,
        user: ZMUser,
        userID: WireDataModel.QualifiedID
    ) async throws {

        // Establish the group if needed.
        if try await !mlsProvider.service.conversationExists(groupID: mlsGroupID) {
            let keys = mlsPublicKeys.flatMap {
                WireDataModel.BackendMLSPublicKeys(removal: $0.toDataModel())
            }

            do {
                try await setupMLSGroup(
                    mlsConversation: mlsConversation,
                    groupID: mlsGroupID,
                    mlsPublicKeys: keys,
                    userID: userID
                )
            } catch {
                WireLogger.conversation.error(
                    "Failed to setup MLS group with ID", attributes: [.mlsGroupID: mlsGroupID.safeForLoggingDescription]
                )
                throw error
            }
        }

        try await switchLocalConversationToMLS(
            mlsConversation: mlsConversation,
            for: user,
            userID: userID
        )
    }

    /// Establish a new MLS group (when epoch is 0) or join an existing group.
    /// - parameters:
    ///     - mlsConversation: The 1:1 MLS conversation.
    ///     - groupID: The MLS group ID.
    ///     - userID: The user ID that will be part of the MLS group.

    private func setupMLSGroup(
        mlsConversation: ZMConversation,
        groupID: MLSGroupID,
        mlsPublicKeys: WireDataModel.BackendMLSPublicKeys?,
        userID: WireDataModel.QualifiedID
    ) async throws {
        let mlsService = mlsProvider.service
        let epoch = await context.perform {
            mlsConversation.epoch
        }

        if epoch == 0 {
            let users = [MLSUser(userID)]

            do {
                let ciphersuite = try await mlsService.establishGroup(
                    for: groupID,
                    with: users,
                    removalKeys: mlsPublicKeys
                )

                await context.perform {
                    mlsConversation.ciphersuite = ciphersuite
                    mlsConversation.mlsStatus = .ready
                }
                WireLogger.mls.info(
                    "mls 1-1 conversation established",
                    attributes: .safePublic,
                    [.mlsGroupID: groupID.safeForLoggingDescription]
                )

            } catch {
                throw Error.failedToEstablishGroup(error)
            }
        } else {
            try await mlsService.joinGroup(with: groupID)
        }
    }

    /// Migrates Proteus messages to the MLS conversation and sets the MLS conversation for the user.
    /// - Parameter mlsConversation: The MLS conversation.
    /// - Parameter user: The user to set the MLS conversation for.

    private func switchLocalConversationToMLS(
        mlsConversation: ZMConversation,
        for user: ZMUser,
        userID: WireDataModel.QualifiedID
    ) async throws {
        try await context.perform {
            guard !(mlsConversation.migratedToMLS && user.oneOnOneConversation == mlsConversation) else {
                // no op
                return
            }

            try OneOnOneSource.migrate(
                toMLSConversation: mlsConversation,
                for: user,
                in: context
            )
        }
    }

    private func setReadOnly(
        to readOnly: Bool,
        forOneOnOneWithUser userID: WireDataModel.QualifiedID,
        in context: NSManagedObjectContext
    ) async {
        await context.perform {
            guard
                let otherUser = ZMUser.fetch(with: userID, in: context),
                let conversation = otherUser.oneOnOneConversation,
                readOnly || !otherUser.isAccountDeleted,
                conversation.isForcedReadOnly != readOnly
            else {
                return
            }

            conversation.isForcedReadOnly = readOnly
        }
    }

    private func fetchAllTeamOneOnOneProteusConversations(
        otherUserID: WireDataModel.QualifiedID,
        in context: NSManagedObjectContext
    ) -> [ZMConversation] {
        guard let otherUser = ZMUser.fetch(with: otherUserID, in: context) else {
            return []
        }
        let selfUser = ZMUser.selfUser(in: context)
        guard selfUser.team != nil else {
            return []
        }

        let request = NSFetchRequest<ZMConversation>(entityName: ZMConversation.entityName())
        let teamOneOnOnePredicate = ZMConversation.predicateForTeamOneToOneConversation()

        let sameParticipant = NSPredicate(
            format: "ANY %K.user == %@ AND ANY %K.user == %@",
            ZMConversationParticipantRolesKey,
            otherUser,
            ZMConversationParticipantRolesKey,
            selfUser
        )

        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            teamOneOnOnePredicate,
            sameParticipant
        ])

        return context.fetchOrAssert(request: request)
    }

    /// Resolves a Proteus 1:1 conversation.
    /// - Parameter user: The user to resolve the conversation for.

    private func resolveProteusConversation(
        for user: ZMUser
    ) async {
        try? await context.unpack(user) { user in
            WireLogger.conversation.debug(
                "Should resolve to Proteus 1-1 conversation",
                attributes: [.senderUserId: user.remoteIdentifier.safeForLoggingDescription]
            )

            guard let conversation = user.oneOnOneConversation else {
                return WireLogger.conversation.warn(
                    "Failed to resolve Proteus conversation: missing 1:1 conversation for user with id \(user.remoteIdentifier.safeForLoggingDescription)"
                )
            }

            conversation.isForcedReadOnly = false
        }
    }

    /// Resolves a 1:1 conversation with no common protocols between self user and user.
    /// - Parameter selfUser: The self user.
    /// - Parameter user: The other user.
    ///
    /// When no common protocols are found, the 1:1 conversation is marked as read only and a system
    /// message is append to the conversation to inform the self user or the user.

    private func resolveNoCommonProtocolConversation(
        between selfUser: ZMUser,
        and user: ZMUser
    ) async {

        await context.perform {
            WireLogger.conversation.debug(
                "No common protocols found",
                attributes: [.senderUserId: user.qualifiedID?.safeForLoggingDescription ?? "<nil>"]
            )

            guard let conversation = user.oneOnOneConversation else {
                WireLogger.conversation.warn(
                    "Failed to resolve 1:1 conversation with no common protocol: missing 1:1 conversation for user with id",
                    attributes: [.senderUserId: user.qualifiedID?.safeForLoggingDescription ?? "<nil>"]
                )
                return
            }

            if !conversation.isForcedReadOnly {
                if !selfUser.supportedProtocols.contains(.mls) {
                    conversation.appendMLSMigrationMLSNotSupportedForSelfUser(user: selfUser)
                } else if !user.supportedProtocols.contains(.mls) {
                    conversation.appendMLSMigrationMLSNotSupportedForOtherUser(user: user)
                }

                conversation.isForcedReadOnly = true
                if user.isAccountDeleted {
                    conversation.mlsStatus = .invalid
                }
            }
        }
    }

    private func getCommonProtocol(
        between selfUser: ZMUser,
        and otherUser: ZMUser
    ) async -> ConversationMessageProtocol? {
        await context.perform {
            let selfUserProtocols = selfUser.supportedProtocols
            let otherUserProtocols = otherUser.supportedProtocols.isEmpty ?
                [.proteus] : otherUser.supportedProtocols /// default to Proteus if empty.

            if otherUser.isAccountDeleted {
                return nil
            }
            let commonProtocols = selfUserProtocols.intersection(otherUserProtocols)

            if commonProtocols.contains(.mls) {
                return .mls
            } else if commonProtocols.contains(.proteus) {
                return .proteus
            } else {
                return nil
            }
        }
    }
}

extension WireNetwork.MLSPublicKeys {
    func toDataModel() -> WireDataModel.BackendMLSPublicKeys.MLSPublicKeys {
        .init(
            ed25519: ed25519?.base64DecodedData,
            p256: p256?.base64DecodedData,
            p384: p384?.base64DecodedData,
            p521: p521?.base64DecodedData
        )
    }
}

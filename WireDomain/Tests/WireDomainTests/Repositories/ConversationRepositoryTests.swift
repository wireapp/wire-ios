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

import WireDataModel
import WireDataModelSupport
import WireDomainSupport
import WireNetworkSupport
import XCTest
@testable import WireDomain
@testable import WireNetwork

final class ConversationRepositoryTests: XCTestCase {

    private var sut: ConversationRepository!
    private var conversationsAPI: MockConversationsAPI!
    private var conversationsLocalStore: MockConversationLocalStoreProtocol!
    private var userLocalStore: MockUserLocalStoreProtocol!
    private var teamRepository: MockTeamRepositoryProtocol!
    private var messageRepository: MockMessageRepositoryProtocol!
    private var mlsService: MockMLSServiceInterface!
    private var mlsProvider: MLSProvider!
    private var modelHelper: ModelHelper!

    private var stack: CoreDataStack!
    private var coreDataStackHelper: CoreDataStackHelper!

    private var context: NSManagedObjectContext {
        stack.syncContext
    }

    override func setUp() async throws {
        mlsService = MockMLSServiceInterface()
        mlsProvider = MLSProvider(service: mlsService, isMLSEnabled: true)
        userLocalStore = MockUserLocalStoreProtocol()
        teamRepository = MockTeamRepositoryProtocol()
        modelHelper = ModelHelper()
        conversationsLocalStore = MockConversationLocalStoreProtocol()
        conversationsAPI = MockConversationsAPI()
        messageRepository = MockMessageRepositoryProtocol()

        coreDataStackHelper = CoreDataStackHelper()
        stack = try await coreDataStackHelper.createStack()

        sut = ConversationRepository(
            conversationsAPI: conversationsAPI,
            conversationsLocalStore: conversationsLocalStore,
            userLocalStore: userLocalStore,
            teamRepository: teamRepository,
            messageRepository: messageRepository,
            localDomain: "example.com",
            isFederationEnabled: false,
            isMLSEnabled: true,
            mlsProvider: mlsProvider
        )
    }

    override func tearDown() async throws {
        userLocalStore = nil
        teamRepository = nil
        mlsProvider = nil
        mlsService = nil
        conversationsLocalStore = nil
        messageRepository = nil
        conversationsAPI = nil
        sut = nil
        modelHelper = nil
        stack = nil
        try coreDataStackHelper.cleanupDirectory()
        coreDataStackHelper = nil
    }

    // MARK: - Tests

    func testPullMLSOneToOneConversation_It_Invokes_Local_Store_And_API_Methods() async throws {
        // Mock

        conversationsAPI.getMLSOneToOneConversationUserIDIn_MockValue = (
            Scaffolding.conversation,
            Scaffolding.mlsPublicKeys
        )
        conversationsLocalStore
            .storeConversationTimestampIsFederationEnabledIsMLSEnabledMarkAsRead_MockMethod = { _, _, _, _, _ in }

        // When

        let (mlsGroupID, pubKeys) = try await sut.pullMLSOneToOneConversation(
            userID: Scaffolding.id.uuidString,
            userDomain: Scaffolding.domain
        )

        // Then

        XCTAssertEqual(mlsGroupID, Scaffolding.conversation.mlsGroupID)
        XCTAssertEqual(pubKeys, Scaffolding.mlsPublicKeys)
        XCTAssertEqual(conversationsAPI.getMLSOneToOneConversationUserIDIn_Invocations.count, 1)
        XCTAssertEqual(
            conversationsLocalStore.storeConversationTimestampIsFederationEnabledIsMLSEnabledMarkAsRead_Invocations
                .count,
            1
        )
    }

    func testRemoveParticipantFromAllGroupConversations_It_Invokes_Local_Store_And_User_Repo_Methods() async throws {
        // Mock

        conversationsLocalStore
            .removeParticipantFromAllGroupConversationsParticipantIDParticipantDomainDate_MockMethod = { _, _, _ in }

        // When

        try await sut.removeParticipantFromAllGroupConversations(
            participantID: Scaffolding.id,
            participantDomain: Scaffolding.domain,
            removedAt: .distantPast
        )

        // Then

        XCTAssertEqual(
            conversationsLocalStore
                .removeParticipantFromAllGroupConversationsParticipantIDParticipantDomainDate_Invocations.count,
            1
        )
    }

    func testPullConversation_It_Invokes_Local_Store_And_Conversation_API_Methods() async throws {
        // Mock

        conversationsAPI.getConversationsFor_MockValue = ConversationList(
            found: [Scaffolding.conversation],
            notFound: [],
            failed: []
        )

        conversationsLocalStore
            .storeConversationTimestampIsFederationEnabledIsMLSEnabledMarkAsRead_MockMethod = { _, _, _, _, _ in }

        // When

        try await sut.pullConversation(
            id: Scaffolding.id,
            domain: Scaffolding.domain
        )

        // Then

        XCTAssertEqual(conversationsAPI.getConversationsFor_Invocations.count, 1)
        XCTAssertEqual(
            conversationsLocalStore.storeConversationTimestampIsFederationEnabledIsMLSEnabledMarkAsRead_Invocations
                .count,
            1
        )
    }

    func testPullConversation_It_Throws_Error() async throws {
        // Mock

        conversationsAPI.getConversationsFor_MockValue = ConversationList(
            found: [],
            notFound: [],
            failed: []
        )

        do {
            // When
            try await sut.pullConversation(
                id: Scaffolding.id,
                domain: Scaffolding.domain
            )

            XCTFail("It should have failed")
        } catch {
            // Then
            XCTAssertTrue(error is ConversationRepositoryError)
        }
    }

    func testRefreshConversation_WhenGroupIsMissing_PreservesHistoryAndClearsSelfMembership() async throws {
        let conversation = try await makeConversationForRefresh(isSelfMember: true)
        let id = Scaffolding.qualifiedID
        conversationsAPI.getConversationsFor_MockMethod = { ids in
            XCTAssertEqual(ids, [id])
            return .init(found: [], notFound: [id], failed: [])
        }

        do {
            try await sut.refreshConversation(id: id.id, domain: id.domain)
            XCTFail("Expected conversationNotFound")
        } catch ConversationRepositoryError.conversationNotFound {}

        await context.perform {
            XCTAssertFalse(conversation.isDeletedRemotely)
            XCTAssertFalse(conversation.isSelfAnActiveMember)
            XCTAssertFalse(conversation.needsToBeUpdatedFromBackend)
            XCTAssertNotNil(conversation.mlsGroupID)
        }
        XCTAssertTrue(mlsService.wipeGroup_Invocations.isEmpty)
    }

    func testRefreshConversation_WhenChannelIsMissing_RequiresMLSCleanupBeforeDeletion() async throws {
        enum CleanupError: Error { case failed }
        let conversation = try await makeConversationForRefresh(isSelfMember: true, groupType: .channel)
        let id = Scaffolding.qualifiedID
        conversationsAPI.getConversationsFor_MockValue = .init(found: [], notFound: [id], failed: [])
        mlsService.wipeGroup_MockMethod = { _ in throw CleanupError.failed }

        do {
            try await sut.refreshConversation(id: id.id, domain: id.domain)
            XCTFail("Expected cleanup error")
        } catch CleanupError.failed {}

        await context.perform {
            XCTAssertFalse(conversation.isDeletedRemotely)
            XCTAssertTrue(conversation.needsToBeUpdatedFromBackend)
        }

        mlsService.wipeGroup_MockMethod = { _ in }
        do {
            try await sut.refreshConversation(id: id.id, domain: id.domain)
            XCTFail("Expected conversationNotFound")
        } catch ConversationRepositoryError.conversationNotFound {}

        await context.perform {
            XCTAssertTrue(conversation.isDeletedRemotely)
            XCTAssertFalse(conversation.needsToBeUpdatedFromBackend)
        }
    }

    func testRefreshConversation_WhenHiddenGroupIsFound_ClearsRemoteDeletion() async throws {
        let conversation = try await makeConversationForRefresh(isSelfMember: false, isDeletedRemotely: true)
        let id = Scaffolding.qualifiedID
        conversationsAPI.getConversationsFor_MockValue = .init(found: [], notFound: [id], failed: [])

        do {
            try await sut.refreshConversation(id: id.id, domain: id.domain)
            XCTFail("Expected conversationNotFound")
        } catch ConversationRepositoryError.conversationNotFound {}

        await context.perform {
            XCTAssertTrue(conversation.isDeletedRemotely)
            conversation.needsToBeUpdatedFromBackend = true
        }
        var otherConversation = Scaffolding.conversation
        otherConversation.qualifiedID = .init(id: id.id, domain: "other.example.com")
        conversationsAPI.getConversationsFor_MockValue = .init(found: [otherConversation], notFound: [], failed: [])

        do {
            try await sut.refreshConversation(id: id.id, domain: id.domain)
            XCTFail("Expected retrievalFailed")
        } catch ConversationRepositoryError.retrievalFailed {}

        await context.perform {
            XCTAssertTrue(conversation.isDeletedRemotely)
        }
        conversationsAPI.getConversationsFor_MockValue = .init(
            found: [Scaffolding.conversation],
            notFound: [],
            failed: []
        )

        try await sut.refreshConversation(id: id.id, domain: id.domain)

        await context.perform {
            XCTAssertFalse(conversation.isDeletedRemotely)
        }
        XCTAssertEqual(
            conversationsLocalStore.storeRefreshedGroupIdIsFederationEnabledIsMLSEnabledShouldApply_Invocations
                .count,
            1
        )
        XCTAssertTrue(mlsService.wipeGroup_Invocations.isEmpty)
    }

    func testRefreshConversation_WhenHiddenChannelIsReaddedDuringFailedCleanup_RestoresAfterRefresh() async throws {
        enum CleanupError: Error { case failed }
        let conversation = try await makeConversationForRefresh(
            isSelfMember: true,
            isDeletedRemotely: true,
            groupType: .channel
        )
        let id = Scaffolding.qualifiedID
        let context = context
        let api = try XCTUnwrap(conversationsAPI)
        api.getConversationsFor_MockValue = .init(found: [], notFound: [id], failed: [])
        mlsService.wipeGroup_MockMethod = { _ in
            await context.perform {
                conversation.applyMemberJoin(usersAndRoles: [(ZMUser.selfUser(in: context), nil)])
                XCTAssertTrue(conversation.isDeletedRemotely)
            }
            var channel = Scaffolding.conversation
            channel.groupType = .channel
            api.getConversationsFor_MockValue = .init(found: [channel], notFound: [], failed: [])
            throw CleanupError.failed
        }

        try await sut.refreshConversation(id: id.id, domain: id.domain)

        await context.perform {
            XCTAssertTrue(conversation.isChannel)
            XCTAssertTrue(conversation.isSelfAnActiveMember)
            XCTAssertFalse(conversation.isDeletedRemotely)
            XCTAssertFalse(conversation.needsToBeUpdatedFromBackend)
        }
        XCTAssertEqual(api.getConversationsFor_Invocations, [[id], [id]])
        XCTAssertEqual(mlsService.wipeGroup_Invocations.count, 1)
    }

    func testRefreshConversation_WhenSelfRejoinsDuringRequest_PreservesNewMembership() async throws {
        let conversation = try await makeConversationForRefresh(isSelfMember: false)
        let id = Scaffolding.qualifiedID
        let context = context
        conversationsAPI.getConversationsFor_MockMethod = { _ in
            let selfJoined = await context.perform {
                guard !conversation.isSelfAnActiveMember else { return false }
                conversation.addParticipantAndUpdateConversationState(user: ZMUser.selfUser(in: context))
                return true
            }
            if selfJoined {
                return .init(found: [], notFound: [id], failed: [])
            }
            return .init(found: [Scaffolding.conversation], notFound: [], failed: [])
        }

        try await sut.refreshConversation(id: id.id, domain: id.domain)

        await context.perform {
            XCTAssertTrue(conversation.isSelfAnActiveMember)
            XCTAssertFalse(conversation.isDeletedRemotely)
        }
        XCTAssertEqual(conversationsAPI.getConversationsFor_Invocations, [[id], [id]])
        XCTAssertTrue(mlsService.wipeGroup_Invocations.isEmpty)
    }

    func testRefreshConversation_WhenSelfJoinReusesRole_RetriesStaleNotFound() async throws {
        let conversation = try await makeConversationForRefresh(isSelfMember: true, isDeletedRemotely: true)
        let id = Scaffolding.qualifiedID
        let context = context
        let roleID = try await context.perform {
            try XCTUnwrap(ZMUser.selfUser(in: context).participantRole(in: conversation)?.objectID)
        }
        var shouldReplayJoin = true
        conversationsAPI.getConversationsFor_MockMethod = { _ in
            if shouldReplayJoin {
                shouldReplayJoin = false
                await context.perform {
                    conversation.applyMemberJoin(usersAndRoles: [(ZMUser.selfUser(in: context), nil)])
                }
                return .init(found: [], notFound: [id], failed: [])
            }

            await context.perform {
                let currentRole = ZMUser.selfUser(in: context).participantRole(in: conversation)
                XCTAssertEqual(currentRole?.objectID, roleID)
                XCTAssertTrue(conversation.needsToBeUpdatedFromBackend)
            }
            return .init(found: [Scaffolding.conversation], notFound: [], failed: [])
        }

        try await sut.refreshConversation(id: id.id, domain: id.domain)

        await context.perform {
            XCTAssertTrue(conversation.isSelfAnActiveMember)
            XCTAssertFalse(conversation.isDeletedRemotely)
            XCTAssertFalse(conversation.needsToBeUpdatedFromBackend)
        }
        XCTAssertEqual(conversationsAPI.getConversationsFor_Invocations, [[id], [id]])
    }

    func testRefreshConversation_WhenSelfLeavesBeforeGroupIsStored_DiscardsResponse() async throws {
        let conversation = try await makeConversationForRefresh(isSelfMember: true)
        let id = Scaffolding.qualifiedID
        conversationsAPI.getConversationsFor_MockValue = .init(
            found: [Scaffolding.conversation],
            notFound: [],
            failed: []
        )
        let context = context
        let store = try XCTUnwrap(
            conversationsLocalStore.storeRefreshedGroupIdIsFederationEnabledIsMLSEnabledShouldApply_MockMethod
        )
        conversationsLocalStore.storeRefreshedGroupIdIsFederationEnabledIsMLSEnabledShouldApply_MockMethod =
            { response, id, isFederationEnabled, isMLSEnabled, shouldApply in
                await context.perform {
                    conversation.removeParticipantAndUpdateConversationState(user: ZMUser.selfUser(in: context))
                }
                await store(response, id, isFederationEnabled, isMLSEnabled, shouldApply)
            }

        try await sut.refreshConversation(id: id.id, domain: id.domain)

        await context.perform {
            XCTAssertFalse(conversation.isSelfAnActiveMember)
            XCTAssertFalse(conversation.needsToBeUpdatedFromBackend)
        }
        XCTAssertEqual(conversationsAPI.getConversationsFor_Invocations, [[id]])
    }

    private func makeConversationForRefresh(
        isSelfMember: Bool,
        isDeletedRemotely: Bool = false,
        groupType: WireDataModel.ConversationGroupType = .none
    ) async throws -> ZMConversation {
        let context = context
        let groupID = try XCTUnwrap(MLSGroupID(base64Encoded: Scaffolding.base64EncodedString))
        let conversation = try await context.perform { [self] in
            let selfUser = modelHelper.createSelfUser(in: context)
            let conversation = modelHelper.createMLSConversation(
                id: Scaffolding.id,
                domain: Scaffolding.domain,
                mlsGroupID: groupID,
                with: isSelfMember ? [selfUser] : [],
                in: context
            )
            conversation.groupType = groupType
            conversation.isPendingInitialFetch = false
            conversation.needsToBeUpdatedFromBackend = true
            conversation.isDeletedRemotely = isDeletedRemotely
            try context.save()
            return conversation
        }
        conversationsLocalStore.executeConversationIDBlock_MockMethod = { id, block in
            await context.perform {
                block(ZMConversation.fetch(with: id, in: context), context)
            }
        }
        let store = ConversationLocalStore(
            context: context,
            mlsService: nil,
            messageLocalStore: MockMessageLocalStoreProtocol(),
            localDomain: Scaffolding.domain,
            isFederationEnabled: true
        )
        conversationsLocalStore.deleteConversation_MockMethod = { await store.deleteConversation($0) }
        conversationsLocalStore.mlsConversationInfoConversation_MockMethod = {
            await store.mlsConversationInfo(conversation: $0)
        }
        conversationsLocalStore.storeRefreshedGroupIdIsFederationEnabledIsMLSEnabledShouldApply_MockMethod =
            { response, id, _, isMLSEnabled, shouldApply in
                await store.storeRefreshedGroup(
                    response,
                    id: id,
                    isFederationEnabled: true,
                    isMLSEnabled: isMLSEnabled,
                    shouldApply: shouldApply
                )
            }
        return conversation
    }

    func testFetchConversation_It_Invokes_Local_Store_Method() async {
        // Mock

        let conversation = await context.perform { [self] in
            modelHelper.createGroupConversation(
                id: Scaffolding.id,
                domain: Scaffolding.domain,
                in: context
            )
        }

        conversationsLocalStore.fetchConversationIdDomain_MockValue = conversation

        // When

        let localConversation = await sut.fetchConversation(
            id: Scaffolding.id,
            domain: Scaffolding.domain
        )

        // Then

        XCTAssertEqual(conversation, localConversation)
        XCTAssertEqual(conversationsLocalStore.fetchConversationIdDomain_Invocations.count, 1)
    }

    func testDeleteMLSConversation_It_Invokes_Local_Store_Methods() async throws {
        // Mock

        let conversation = await context.perform { [self] in
            modelHelper.createMLSConversation(
                id: Scaffolding.id,
                domain: Scaffolding.domain,
                mlsGroupID: MLSGroupID(base64Encoded: Scaffolding.base64EncodedString),
                mlsStatus: .ready,
                conversationType: .group,
                epoch: 0,
                in: context
            )
        }

        conversationsLocalStore.mlsConversationInfoConversation_MockValue = (
            try XCTUnwrap(MLSGroupID(base64Encoded: Scaffolding.base64EncodedString)),
            true
        )
        conversationsLocalStore.fetchConversationIdDomain_MockValue = conversation
        mlsService.wipeGroup_MockMethod = { _ in }
        conversationsLocalStore.deleteConversation_MockMethod = { _ in }

        // When

        try await sut.deleteConversation(
            id: Scaffolding.id,
            domain: Scaffolding.domain
        )

        // Then

        XCTAssertEqual(conversationsLocalStore.mlsConversationInfoConversation_Invocations.count, 1)
        XCTAssertEqual(conversationsLocalStore.fetchConversationIdDomain_Invocations.count, 1)
        XCTAssertEqual(mlsService.wipeGroup_Invocations.count, 1)
        XCTAssertEqual(conversationsLocalStore.deleteConversation_Invocations.count, 1)
    }

    func testDeleteProteusConversation_It_Invokes_Local_Store_Methods() async throws {
        // Mock

        let conversation = await context.perform { [self] in
            modelHelper.createGroupConversation(
                id: Scaffolding.id,
                in: context
            )
        }

        conversationsLocalStore.fetchConversationIdDomain_MockValue = conversation
        conversationsLocalStore.mlsConversationInfoConversation_MockValue = (
            try XCTUnwrap(MLSGroupID(base64Encoded: Scaffolding.base64EncodedString)),
            false
        )
        conversationsLocalStore.deleteConversation_MockMethod = { _ in }
        mlsService.wipeGroup_MockMethod = { _ in }

        // When

        try await sut.deleteConversation(
            id: Scaffolding.id,
            domain: Scaffolding.domain
        )

        // Then

        XCTAssertEqual(conversationsLocalStore.fetchConversationIdDomain_Invocations.count, 1)
        XCTAssertEqual(conversationsLocalStore.mlsConversationInfoConversation_Invocations.count, 1)
        XCTAssertEqual(conversationsLocalStore.deleteConversation_Invocations.count, 1)
        XCTAssertEqual(mlsService.wipeGroup_Invocations.count, 1)
    }

    func testStoreConversation_It_Invokes_Local_Store_Method() async {
        // Mock

        conversationsLocalStore
            .storeConversationTimestampIsFederationEnabledIsMLSEnabledMarkAsRead_MockMethod = { _, _, _, _, _ in }

        // When

        await sut.storeConversation(
            Scaffolding.conversation.toDomainModel(),
            timestamp: .now
        )

        // Then

        XCTAssertEqual(
            conversationsLocalStore.storeConversationTimestampIsFederationEnabledIsMLSEnabledMarkAsRead_Invocations
                .count,
            1
        )
    }

    func testRemoveMembers_It_Invokes_Local_Store_User_Repo_Team_Repo_And_MLS_Service_Methods() async throws {
        try await checkRemovingMember(isGroupConversation: true)
    }

    func testRemoveDeletedMemberFromOneOnOne_DoesNotInsertTeamRemovalMessage() async throws {
        try await checkRemovingMember(isGroupConversation: false)
    }

    func testRemoveMemberFromOneOnOne_GivenUserLeft_ItInsertsRemovalMessage() async throws {
        try await checkRemovingMember(isGroupConversation: false, reason: .userLeft)
    }

    func testRemoveDeletedMemberFromUnlinkedOneOnOne_ItInsertsDeletionMessage() async throws {
        try await checkRemovingMember(isGroupConversation: false, linkedOneOnOne: false)
    }

    func testRemoveDeletedConnectedUser_GivenNoTeamMembership_ItHandlesDeletion() async throws {
        try await checkRemovingMember(
            isGroupConversation: false,
            missingTeamMembership: true,
            deletedUserDomain: "example.com"
        )
    }

    func testRemoveDeletedFederatedUser_GivenNoTeamMembership_ItHandlesDeletion() async throws {
        try await checkRemovingMember(
            isGroupConversation: false,
            missingTeamMembership: true,
            deletedUserDomain: "remote.example.com"
        )
    }

    private func checkRemovingMember(
        isGroupConversation: Bool,
        reason: ConversationMemberLeaveReason = .userDeleted,
        linkedOneOnOne: Bool = true,
        missingTeamMembership: Bool = false,
        deletedUserDomain: String = Scaffolding.domain
    ) async throws {
        // Mock

        let (conversation, selfUser, senderUser, removedUser) = await context.perform { [self] in
            let selfUser = modelHelper.createSelfUser(in: context)
            let senderUser = modelHelper.createUser(in: context)
            let removedUser = modelHelper.createUser(
                id: Scaffolding.id,
                domain: deletedUserDomain,
                in: context
            )
            let mlsGroupID = MLSGroupID(base64Encoded: Scaffolding.base64EncodedString)

            let mlsConversation = modelHelper.createMLSConversation(
                id: Scaffolding.id,
                mlsGroupID: mlsGroupID,
                with: isGroupConversation ? [senderUser, selfUser, removedUser] : [selfUser, removedUser],
                in: context
            )

            if !isGroupConversation {
                if missingTeamMembership {
                    mlsConversation.conversationType = .oneOnOne
                } else {
                    mlsConversation.team = modelHelper.createTeam(in: context)
                }
                XCTAssertEqual(mlsConversation.conversationType, .oneOnOne)
                if linkedOneOnOne {
                    mlsConversation.oneOnOneUser = removedUser
                }
            }
            return (mlsConversation, selfUser, senderUser, removedUser)
        }

        conversationsLocalStore.messageProtocolFor_MockValue = .mls
        conversationsLocalStore.executeConversationIDBlock_MockMethod = { [context] _, block in
            await context.perform { block(conversation, context) }
        }
        messageRepository
            .addSystemMessageMessageTypeConversationIDConversationDomain_MockMethod = { _, _, _ in }
        conversationsLocalStore.fetchOrCreateConversationIdDomain_MockValue = conversation
        conversationsLocalStore.localParticipantsIn_MockValue = [selfUser, senderUser, removedUser]
        conversationsLocalStore
            .removeParticipantsAndUpdateConversationStateConversationUsersInitiatingUser_MockMethod = { _, _, _ in }
        conversationsLocalStore.mlsConversationInfoConversation_MockValue = (
            try XCTUnwrap(MLSGroupID(base64Encoded: Scaffolding.base64EncodedString)),
            true
        )
        userLocalStore.fetchOrCreateUserIdDomain_MockValue = removedUser
        userLocalStore.fetchUserIdDomain_MockValue = senderUser
        userLocalStore.isSelfUserIdDomain_MockValue = (user: selfUser, isSelfUser: isGroupConversation)
        let realUserLocalStore = UserLocalStore(
            context: context,
            messageLocalStore: MessageLocalStore(context: context),
            userDefaults: .standard
        )
        userLocalStore.markAccountAsDeletedFor_MockMethod = { user in
            await realUserLocalStore.markAccountAsDeleted(for: user)
        }
        userLocalStore.removeUserFromAllConversationsIdDomainDate_MockMethod = { id, domain, date in
            await realUserLocalStore.removeUserFromAllConversations(id: id, domain: domain, date: date)
        }
        mlsService.wipeGroup_MockMethod = { _ in }
        messageRepository
            .addSystemMessageMessageTypeConversationIDConversationDomain_MockMethod = { _, _, _ in }
        teamRepository.deleteMembershipUserIDDomainDate_MockMethod = { id, _, _ in
            if missingTeamMembership {
                throw TeamRepositoryError.userNotAMemberInTeam(user: id)
            }
        }

        // When

        try await sut.removeMembers(
            Set([.init(id: Scaffolding.id, domain: deletedUserDomain)]),
            from: .init(id: Scaffolding.id, domain: Scaffolding.domain),
            initiatedBy: .init(id: Scaffolding.id, domain: Scaffolding.domain),
            at: .now,
            reason: reason
        )

        // Then

        XCTAssertEqual(conversationsLocalStore.messageProtocolFor_Invocations.count, 1)
        XCTAssertEqual(
            messageRepository.addSystemMessageMessageTypeConversationIDConversationDomain_Invocations.count,
            isGroupConversation || reason != .userDeleted ? 1 : 0
        )
        if isGroupConversation || reason != .userDeleted {
            let message = try XCTUnwrap(
                messageRepository.addSystemMessageMessageTypeConversationIDConversationDomain_Invocations.first
            )
            switch (reason, message.messageType) {
            case (.userDeleted, .teamMemberRemoved), (.userLeft, .participantsRemoved):
                break
            default:
                XCTFail("Unexpected removal system message")
            }
        }
        XCTAssertEqual(conversationsLocalStore.fetchOrCreateConversationIdDomain_Invocations.count, 1)
        XCTAssertEqual(conversationsLocalStore.localParticipantsIn_Invocations.count, 1)
        XCTAssertEqual(
            conversationsLocalStore
                .removeParticipantsAndUpdateConversationStateConversationUsersInitiatingUser_Invocations.count,
            1
        )
        XCTAssertEqual(conversationsLocalStore.mlsConversationInfoConversation_Invocations.count, 1)
        XCTAssertEqual(mlsService.wipeGroup_Invocations.count, isGroupConversation ? 1 : 0)
        XCTAssertEqual(userLocalStore.fetchOrCreateUserIdDomain_Invocations.count, 1)
        XCTAssertEqual(userLocalStore.fetchUserIdDomain_Invocations.count, 1)
        XCTAssertEqual(userLocalStore.isSelfUserIdDomain_Invocations.count, 1)
        XCTAssertEqual(
            teamRepository.deleteMembershipUserIDDomainDate_Invocations.count,
            reason == .userDeleted ? 1 : 0
        )

        let handlesOneOnOneDeletion = !isGroupConversation && reason == .userDeleted
        XCTAssertEqual(userLocalStore.markAccountAsDeletedFor_Invocations.count, handlesOneOnOneDeletion ? 1 : 0)
        XCTAssertEqual(
            userLocalStore.removeUserFromAllConversationsIdDomainDate_Invocations.count,
            handlesOneOnOneDeletion ? 1 : 0
        )
        if handlesOneOnOneDeletion {
            // A later user.delete must not duplicate the notice inserted by member-leave.
            await realUserLocalStore.removeUserFromAllConversations(
                id: Scaffolding.id,
                domain: deletedUserDomain,
                date: .now
            )
            await context.perform {
                XCTAssertTrue(removedUser.isAccountDeleted)
                XCTAssertTrue(conversation.isForcedReadOnly)
                XCTAssertTrue(conversation.isReadOnly)
                XCTAssertEqual(conversation.mlsStatus, .invalid)
                let notices = conversation.allMessages.compactMap { $0 as? ZMSystemMessage }
                    .filter { $0.systemMessageType == .userRemovedFromTeam }
                XCTAssertEqual(notices.count, 1)
                XCTAssertEqual(notices.first?.sender, removedUser)
            }
        }
    }

    func testAddOrUpdateParticipant_It_Invokes_Local_Store_And_User_Repo_Methods() async {
        // Mock

        let (updatedUser, conversation) = await context.perform { [self] in
            let updatedUser = modelHelper.createUser(id: Scaffolding.id, in: context)

            let conversation = modelHelper.createGroupConversation(
                id: Scaffolding.id,
                with: [updatedUser],
                in: context
            )

            return (updatedUser, conversation)
        }

        conversationsLocalStore.fetchOrCreateConversationIdDomain_MockValue = conversation
        conversationsLocalStore.addOrUpdateParticipantWithRoleIn_MockMethod = { _, _, _ in }
        userLocalStore.fetchOrCreateUserIdDomain_MockValue = updatedUser

        // When

        await sut.addOrUpdateParticipant(
            participantID: UUID(),
            participantDomain: nil,
            participantRole: ZMConversation.defaultAdminRoleName,
            conversationID: Scaffolding.id,
            conversationDomain: nil
        )

        // Then

        XCTAssertEqual(conversationsLocalStore.fetchOrCreateConversationIdDomain_Invocations.count, 1)
        XCTAssertEqual(conversationsLocalStore.addOrUpdateParticipantWithRoleIn_Invocations.count, 1)
        XCTAssertEqual(userLocalStore.fetchOrCreateUserIdDomain_Invocations.count, 1)
    }

    func testAddParticipants_It_Invokes_Local_Store_Methods() async throws {
        // Mock

        let conversation = await context.perform { [self] in
            return modelHelper.createGroupConversation(
                id: Scaffolding.id,
                domain: Scaffolding.domain,
                in: context
            )
        }

        conversationsLocalStore.fetchConversationIdDomain_MockValue = conversation
        conversationsLocalStore.addParticipantsAddedByAtDateConversation_MockMethod = { _, _, _, _ in }

        // When

        try await sut.addParticipants(
            [(
                Scaffolding.id,
                Scaffolding.domain,
                ZMConversation.defaultMemberRoleName
            )],
            sender: (Scaffolding.id, Scaffolding.domain),
            date: .distantPast,
            conversationID: Scaffolding.id,
            conversationDomain: Scaffolding.domain
        )

        // Then

        XCTAssertEqual(conversationsLocalStore.fetchConversationIdDomain_Invocations.count, 1)
        XCTAssertEqual(conversationsLocalStore.addParticipantsAddedByAtDateConversation_Invocations.count, 1)
    }

    func testFetchConversationGuestLink_It_Invokes_Conversation_API_Method() async throws {

        // Mock

        conversationsAPI.getConversationGuestLinkConversationID_MockValue = Scaffolding.guestLink

        // When

        let guestLink = try await sut.fetchConversationGuestLink(
            conversationID: Scaffolding.id.uuidString
        )

        // Then

        XCTAssertEqual(conversationsAPI.getConversationGuestLinkConversationID_Invocations.count, 1)
        XCTAssertEqual(guestLink, Scaffolding.guestLink)

    }

    func testFetchConversationGuestLink_It_Throws_Error() async throws {

        // Mock

        enum MockAPIError: Error {
            case error
        }

        conversationsAPI.getConversationGuestLinkConversationID_MockError = MockAPIError.error

        // Then
        await XCTAssertThrowsErrorAsync {
            // When
            try await sut.fetchConversationGuestLink(
                conversationID: Scaffolding.id.uuidString
            )
        }
    }

    private enum Scaffolding {

        static let id = UUID.mockID1

        static let domain = "domain.com"
        static let qualifiedID = WireNetwork.QualifiedID(id: id, domain: domain)
        static let guestLink = "https://www.example.com"

        static let conversation = Conversation(
            id: id,
            qualifiedID: .init(id: id, domain: domain),
            teamID: id,
            type: .group,
            messageProtocol: .proteus,
            mlsGroupID: "",
            cipherSuite: .MLS_128_DHKEMP256_AES128GCM_SHA256_P256,
            epoch: 0,
            epochTimestamp: nil,
            creator: id,
            members: nil,
            name: nil,
            messageTimer: 0,
            readReceiptMode: 0,
            access: [.invite],
            accessRoles: [.teamMember],
            legacyAccessRole: .team,
            lastEvent: "",
            lastEventTime: nil
        )

        static let base64EncodedString =
            "pQABARn//wKhAFggHsa0CszLXYLFcOzg8AA//E1+Dl1rDHQ5iuk44X0/PNYDoQChAFgg309rkhG6SglemG6kWae81P1HtQPx9lyb6wExTovhU4cE9g=="

        static let mlsPublicKeys = WireNetwork.MLSPublicKeys(
            ed25519: .randomAlphanumerical(length: 5),
            p256: .randomAlphanumerical(length: 5),
            p384: .randomAlphanumerical(length: 5),
            p521: .randomAlphanumerical(length: 5)
        )
    }

}

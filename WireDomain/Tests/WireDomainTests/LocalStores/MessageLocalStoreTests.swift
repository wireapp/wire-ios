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

import GenericMessageProtocol
import WireDataModel
import WireDataModelSupport
import WireDomainSupport
import WireTestingPackage
import XCTest

@testable import WireDomain

final class MessageLocalStoreTests: XCTestCase {

    private var sut: MessageLocalStore!
    private var stack: CoreDataStack!
    private var coreDataStackHelper: CoreDataStackHelper!
    private var modelHelper: ModelHelper!

    private var context: NSManagedObjectContext {
        stack.syncContext
    }

    override func setUp() async throws {
        coreDataStackHelper = CoreDataStackHelper()
        modelHelper = ModelHelper()
        stack = try await coreDataStackHelper.createStack()

        sut = MessageLocalStore(
            context: context
        )
    }

    override func tearDown() async throws {
        sut = nil
        stack = nil
        try coreDataStackHelper.cleanupDirectory()
        coreDataStackHelper = nil
        modelHelper = nil
    }

    // MARK: - Tests

    func testAddSystemMessage_PromotedToGroupAdmin_StoresSender() async throws {
        // Given

        let (selfUser, sender) = await context.perform { [self] in
            let selfUser = modelHelper.createSelfUser(id: Scaffolding.userID, in: context)
            let sender = modelHelper.createUser(id: Scaffolding.otherUserID, domain: Scaffolding.domain1, in: context)
            return (selfUser, sender)
        }

        let conversation = await makeConversation(
            id: Scaffolding.conversationID,
            domain: Scaffolding.domain1,
            creator: selfUser
        )

        // When

        await sut.addSystemMessage(
            messageType: .promotedToGroupAdmin(
                user: (id: Scaffolding.userID, domain: Scaffolding.domain1),
                sender: (id: Scaffolding.otherUserID, domain: Scaffolding.domain1),
                date: Scaffolding.date
            ),
            conversationID: Scaffolding.conversationID,
            conversationDomain: Scaffolding.domain1
        )

        // Then

        await context.perform {
            let systemMessage = conversation.lastMessage as? ZMSystemMessage
            XCTAssertEqual(systemMessage?.sender?.remoteIdentifier, Scaffolding.otherUserID)
        }
    }

    func testAddSystemMessage_PromotedToGroupAdmin_StoresPromotedUserInUsersSet() async throws {
        // Given

        let selfUser = await context.perform { [self] in
            let selfUser = modelHelper.createSelfUser(id: Scaffolding.userID, in: context)
            modelHelper.createUser(id: Scaffolding.otherUserID, domain: Scaffolding.domain1, in: context)
            return selfUser
        }

        let conversation = await makeConversation(
            id: Scaffolding.conversationID,
            domain: Scaffolding.domain1,
            creator: selfUser
        )

        // When

        await sut.addSystemMessage(
            messageType: .promotedToGroupAdmin(
                user: (id: Scaffolding.userID, domain: Scaffolding.domain1),
                sender: (id: Scaffolding.otherUserID, domain: Scaffolding.domain1),
                date: Scaffolding.date
            ),
            conversationID: Scaffolding.conversationID,
            conversationDomain: Scaffolding.domain1
        )

        // Then

        await context.perform {
            let systemMessage = conversation.lastMessage as? ZMSystemMessage
            let userIDs = systemMessage?.users.compactMap(\.remoteIdentifier)
            XCTAssertEqual(userIDs, [Scaffolding.userID])
        }
    }

    func testAddSystemMessage_ParticipantsRemoved_GivenUserStoredWithoutDomain_StoresRemovedUser() async {
        // Given

        let (selfUser, user) = await context.perform { [self] in
            let selfUser = modelHelper.createSelfUser(id: Scaffolding.userID, in: context)
            let user = modelHelper.createUser(id: Scaffolding.otherUserID, domain: nil, in: context)
            return (selfUser, user)
        }

        let conversation = await makeConversation(
            id: Scaffolding.conversationID,
            domain: Scaffolding.domain1,
            creator: selfUser
        )

        await context.perform {
            conversation.addParticipantAndUpdateConversationState(user: user, role: nil)
        }

        // When

        await sut.addSystemMessage(
            messageType: .participantsRemoved(
                participants: [(id: Scaffolding.otherUserID, domain: Scaffolding.domain1)],
                sender: (id: Scaffolding.userID, domain: Scaffolding.domain1),
                date: Scaffolding.date
            ),
            conversationID: Scaffolding.conversationID,
            conversationDomain: Scaffolding.domain1
        )

        // Then

        await context.perform {
            let systemMessage = conversation.lastMessage as? ZMSystemMessage
            XCTAssertEqual(systemMessage?.systemMessageType, .participantsRemoved)
            XCTAssertEqual(systemMessage?.users, [user])
        }
    }

    func testAddSystemMessage_ParticipantsRemoved_GivenUserAlreadyRemoved_DoesNotAddMessage() async {
        // Given

        let selfUser = await context.perform { [self] in
            let selfUser = modelHelper.createSelfUser(id: Scaffolding.userID, in: context)
            modelHelper.createUser(id: Scaffolding.otherUserID, domain: Scaffolding.domain1, in: context)
            return selfUser
        }

        let conversation = await makeConversation(
            id: Scaffolding.conversationID,
            domain: Scaffolding.domain1,
            creator: selfUser
        )

        // When

        await sut.addSystemMessage(
            messageType: .participantsRemoved(
                participants: [(id: Scaffolding.otherUserID, domain: Scaffolding.domain1)],
                sender: (id: Scaffolding.userID, domain: Scaffolding.domain1),
                date: Scaffolding.date
            ),
            conversationID: Scaffolding.conversationID,
            conversationDomain: Scaffolding.domain1
        )

        // Then

        await context.perform {
            XCTAssertTrue(conversation.allMessages.isEmpty)
        }
    }

    func testAddSystemMessage_GivenRemovalAndAdditionAreReplayed_DoesNotAddDuplicates() async {
        // Given

        let (conversation, users) = await makeConversationWithParticipants(ids: [Scaffolding.otherUserID])

        // When the same events are processed twice

        for _ in 0 ..< 2 {
            await processRemoval(of: users, from: conversation, date: Scaffolding.date)
            await processAddition(of: users, to: conversation, date: Scaffolding.date.addingTimeInterval(1))
        }

        // Then

        await context.perform {
            let messages = conversation.allMessages.compactMap { $0 as? ZMSystemMessage }
            XCTAssertEqual(messages.count, 2)
            XCTAssertEqual(messages.filter { $0.systemMessageType == .participantsRemoved }.map(\.users), [users])
            XCTAssertEqual(messages.filter { $0.systemMessageType == .participantsAdded }.map(\.users), [users])
        }
    }

    func testAddSystemMessage_GivenEventsAreReplayedAfterSavingToDisk_DoesNotAddDuplicates() async throws {
        // Given a database on disk

        stack = try await coreDataStackHelper.createStack(inMemoryStore: false)
        sut = MessageLocalStore(context: context)

        let (conversation, users) = await makeConversationWithParticipants(ids: [Scaffolding.otherUserID])

        // When the same events are processed twice and the changes are saved in between

        for _ in 0 ..< 2 {
            await processRemoval(of: users, from: conversation, date: Scaffolding.date)
            await processAddition(of: users, to: conversation, date: Scaffolding.date.addingTimeInterval(1))

            try await context.perform { [context] in
                try context.save()
                // Discard the values in memory, so that they are read from disk again.
                context.refreshAllObjects()
            }
        }

        // Then

        await context.perform {
            let messages = conversation.allMessages.compactMap { $0 as? ZMSystemMessage }
            XCTAssertEqual(messages.count, 2)
            XCTAssertEqual(messages.filter { $0.systemMessageType == .participantsRemoved }.map(\.users), [users])
            XCTAssertEqual(messages.filter { $0.systemMessageType == .participantsAdded }.map(\.users), [users])
        }
    }

    func testAddSystemMessage_GivenReplayedRemovalContainsFewerUsers_DoesNotAddDuplicates() async {
        // Given two removed users of which only one is added again

        let (conversation, users) = await makeConversationWithParticipants(ids: [Scaffolding.otherUserID, UUID()])
        let addedUsers = await context.perform {
            users.filter { $0.remoteIdentifier == Scaffolding.otherUserID }
        }

        // When the same events are processed twice

        for _ in 0 ..< 2 {
            await processRemoval(of: users, from: conversation, date: Scaffolding.date)
            await processAddition(of: addedUsers, to: conversation, date: Scaffolding.date.addingTimeInterval(1))
        }

        // Then

        await context.perform {
            let messages = conversation.allMessages.compactMap { $0 as? ZMSystemMessage }
            XCTAssertEqual(messages.count, 2)
            XCTAssertEqual(messages.filter { $0.systemMessageType == .participantsRemoved }.map(\.users), [users])
            XCTAssertEqual(messages.filter { $0.systemMessageType == .participantsAdded }.map(\.users), [addedUsers])
        }
    }

    func testAddSystemMessage_GivenSameUserIsRemovedAndAddedAgainLater_AddsAllMessages() async {
        // Given

        let (conversation, users) = await makeConversationWithParticipants(ids: [Scaffolding.otherUserID])

        // When

        for offset in [0.0, 10.0] {
            let date = Scaffolding.date.addingTimeInterval(offset)
            await processRemoval(of: users, from: conversation, date: date)
            await processAddition(of: users, to: conversation, date: date.addingTimeInterval(1))
        }

        // Then

        await context.perform {
            XCTAssertEqual(conversation.allMessages.count, 4)
        }
    }

    private func makeConversationWithParticipants(
        ids: [UUID]
    ) async -> (conversation: ZMConversation, users: Set<ZMUser>) {
        let (selfUser, users) = await context.perform { [self] in
            let selfUser = modelHelper.createSelfUser(id: Scaffolding.userID, in: context)
            let users = ids.map { modelHelper.createUser(id: $0, domain: Scaffolding.domain1, in: context) }
            return (selfUser, Set(users))
        }

        let conversation = await makeConversation(
            id: Scaffolding.conversationID,
            domain: Scaffolding.domain1,
            creator: selfUser
        )

        await context.perform {
            conversation.addParticipantsAndUpdateConversationState(users: users, role: nil)
        }

        return (conversation, users)
    }

    private func processRemoval(
        of users: Set<ZMUser>,
        from conversation: ZMConversation,
        date: Date
    ) async {
        let ids = await context.perform { users.map { (id: $0.remoteIdentifier as UUID, domain: $0.domain) } }

        await sut.addSystemMessage(
            messageType: .participantsRemoved(
                participants: ids,
                sender: (id: Scaffolding.userID, domain: Scaffolding.domain1),
                date: date
            ),
            conversationID: Scaffolding.conversationID,
            conversationDomain: Scaffolding.domain1
        )

        await context.perform {
            conversation.removeParticipantsAndUpdateConversationState(users: users, initiatingUser: nil)
        }
    }

    private func processAddition(
        of users: Set<ZMUser>,
        to conversation: ZMConversation,
        date: Date
    ) async {
        let ids = await context.perform { users.map { (id: $0.remoteIdentifier as UUID, domain: $0.domain) } }

        await sut.addSystemMessage(
            messageType: .participantsAdded(
                participants: ids,
                sender: (id: Scaffolding.userID, domain: Scaffolding.domain1),
                date: date
            ),
            conversationID: Scaffolding.conversationID,
            conversationDomain: Scaffolding.domain1
        )

        await context.perform {
            conversation.addParticipantsAndUpdateConversationState(users: users, role: nil)
        }
    }

    func testAddTextMessage_It_Adds_Message_To_Conversation() async throws {
        // Mock

        let (clientMessage, groupConversation, _, _) = await context.perform { [self] in
            let conversation = modelHelper.createGroupConversation(
                in: context
            )

            conversation.isForcedReadOnly = false

            let selfUser = modelHelper.createSelfUser(
                id: .mockID1,
                domain: nil,
                in: context
            )

            let user = modelHelper.createUser(in: context)

            let clientMessage = ZMClientMessage(context: context)

            return (clientMessage, conversation, selfUser, user)
        }

        // Given a regular message to add to a conversation
        let genericMessage = try XCTUnwrap(GenericMessage(from: Scaffolding.base64EncodedString, validate: true))

        // When

        await sut.addClientMessage(
            clientMessage,
            isNewMessage: true,
            genericMessage: genericMessage,
            conversation: groupConversation,
            senderID: .mockID1,
            senderDomain: Scaffolding.domain
        )

        // Then

        let expectedMessageText = "Everything"

        await internalTest_assertConversationLastMessage(
            expectedMessageText: expectedMessageText,
            conversation: groupConversation
        )
    }

    private func internalTest_assertConversationLastMessage(
        expectedMessageText: String,
        conversation: ZMConversation
    ) async {
        await context.perform {
            XCTAssertEqual(
                conversation.lastMessage?.textMessageData?.messageText,
                expectedMessageText
            )
        }
    }

    func testAddMessageToConversation_It_Adds_Correct_Message_To_Conversation() async {
        // Mock

        let user = await context.perform { [self] in
            modelHelper.createSelfUser(in: context)
            return modelHelper.createUser(id: Scaffolding.userID, in: context)
        }

        let conversation = await makeConversation(
            id: Scaffolding.conversationID,
            domain: Scaffolding.domain,
            creator: user
        )

        await context.perform {
            conversation.addParticipantAndUpdateConversationState(user: user, role: nil)
        }

        for messageType in Scaffolding.allSystemMessageTypes {
            await context.perform {
                conversation.removeAllMessages(conversation.allMessages)
            }

            // When

            await sut.addSystemMessage(
                messageType: messageType,
                conversationID: Scaffolding.conversationID,
                conversationDomain: Scaffolding.domain1
            )

            // Then

            await internalTest_assertConversationLastSystemMessages(
                messageType: messageType,
                conversation: conversation
            )
        }
    }

    private func internalTest_assertConversationLastSystemMessages(
        messageType: SystemMessageType,
        conversation: ZMConversation
    ) async {
        let lastMessagesTypes = await context.perform {
            conversation.allMessages
                .compactMap { $0 as? ZMSystemMessage }
                .map(\.systemMessageType)
                .sorted(by: { $0.rawValue < $1.rawValue })
        }

        let expectedResults = expectedResults(given: messageType)

        XCTAssertEqual(lastMessagesTypes.count, expectedResults.messagesCount)
        XCTAssertEqual(lastMessagesTypes, expectedResults.zmMessages)

    }

    private func makeConversation(
        id: UUID,
        domain: String?,
        creator: ZMUser
    ) async -> ZMConversation {
        await context.perform { [self] in
            let conversation = modelHelper.createGroupConversation(
                id: Scaffolding.conversationID,
                domain: Scaffolding.domain1,
                in: context
            )
            conversation.creator = creator
            conversation.hasReadReceiptsEnabled = true

            return conversation
        }
    }

    private func expectedResults(
        given messageType: SystemMessageType
    ) -> (messagesCount: Int, zmMessages: [ZMSystemMessageType]) {
        switch messageType {
        case .federationTermination:
            (messagesCount: 1, [.domainsStoppedFederating])
        case .participantsRemovedAnonymously:
            (messagesCount: 1, [.participantsRemoved])
        case .mlsMigrationMLSNotSupportedForSelfUser:
            (messagesCount: 1, [.mlsNotSupportedSelfUser])
        case .mlsMigrationMLSNotSupportedForOtherUser:
            (messagesCount: 1, [.mlsNotSupportedOtherUser])
        case .teamMemberRemoved:
            (messagesCount: 1, [.teamMemberLeave])
        case .participantsRemoved:
            (messagesCount: 1, [.participantsRemoved])
        case .newConversationCreated:
            (messagesCount: 2, [.newConversation, .readReceiptsOn])
        case .mlsMigrationStarted:
            (messagesCount: 1, [.mlsMigrationStarted])
        case .mlsMigrationPotentialGap:
            (messagesCount: 1, [.mlsMigrationPotentialGap])
        case .mlsMigrationFinalized:
            (messagesCount: 1, [.mlsMigrationFinalized])
        case .receiptModeIsOn:
            (messagesCount: 1, [.readReceiptsOn])
        case .messageTimerUpdate:
            (messagesCount: 1, [.messageTimerUpdate])
        case .participantsAdded:
            (messagesCount: 1, [.participantsAdded])
        case .conversationNameChanged:
            (messagesCount: 1, [.conversationNameChanged])
        case let .readReceiptsStatus(isEnabled, _, _):
            (messagesCount: 1, [isEnabled ? .readReceiptsEnabled : .readReceiptsDisabled])
        case .unknownMessageContentTypeReceived:
            (messagesCount: 1, [.unknownMessageContentTypeReceived])
        case .invalid:
            (messagesCount: 1, [.invalid])
        case .decryptionFailed:
            (messagesCount: 1, [.decryptionFailed_RemoteIdentityChanged])
        case .sessionReset:
            (messagesCount: 1, [.sessionReset])
        case .channelHistoryDepthModified:
            (messagesCount: 1, [.channelHistoryDepthModified])
        case let .userDeleted(sender: sender):
            (messagesCount: 1, [.userRemovedFromTeam])
        case .promotedToGroupAdmin:
            (messagesCount: 1, [.promotedToGroupAdmin])
        case .conversationScheduledForDeletion:
            (messagesCount: 1, [.conversationScheduledForDeletion])
        }
    }

    enum Scaffolding {
        static let conversationID = UUID()
        static let userID = UUID()
        static let otherUserID = UUID()
        static let domain1 = "domain1.com"
        static let domain2 = "domain2.com"
        static let date = Date.now
        static let base64EncodedString = "CiQ5ZTU2NTQwOS0xODZiLTRlN2YtYTE4NC05NzE4MGE0MDAwMDQSDAoKRXZlcnl0aGluZw=="
        static let domain = "domain.com"
        static let senderClientID = UUID()

        static let allSystemMessageTypes: [SystemMessageType] = [
            .federationTermination(domains: [domain1, domain2], date: date),
            .mlsMigrationFinalized(sender: (id: userID, domain: domain1), date: date),
            .mlsMigrationMLSNotSupportedForOtherUser(otherUser: (id: userID, domain: domain1)),
            .mlsMigrationMLSNotSupportedForSelfUser,
            .mlsMigrationPotentialGap(sender: (id: userID, domain: domain1), date: date),
            .mlsMigrationStarted(sender: (id: userID, domain: domain1), date: date),
            .teamMemberRemoved(member: (id: userID, domain: domain1), date: date),
            .receiptModeIsOn(date: date),
            .newConversationCreated(date: date),
            .participantsRemoved(
                participants: [(id: userID, domain: domain1)],
                sender: (id: userID, domain: domain1),
                date: date
            ),
            .participantsRemovedAnonymously(participants: [(id: userID, domain: domain1)], date: date),
            .invalid(sender: (id: userID, domain: domain1), date: date),
            .decryptionFailed(
                sender: (id: userID, domain: domain1),
                senderClientID: otherUserID.uuidString,
                remoteIdentityChanged: true,
                date: date
            ),
            .sessionReset(sender: (id: userID, domain: domain), senderClientID: otherUserID.uuidString, date: date),
            .participantsAdded(
                participants: [(id: userID, domain: domain1)],
                sender: (id: userID, domain: domain1),
                date: date
            ),
            .conversationNameChanged(newName: "newName", sender: (userID, domain1), date: date),
            .readReceiptsStatus(isEnabled: Bool.random(), sender: (userID, domain1), date: date),
            .channelHistoryDepthModified(sender: .init(id: userID, domain: domain1)),
            .promotedToGroupAdmin(
                user: (id: userID, domain: domain1),
                sender: (id: userID, domain: domain1),
                date: date
            ),
            .conversationScheduledForDeletion(
                scheduledDeletionDate: date,
                date: date
            )
        ]
    }

}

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

import Foundation
import WireBackup
import WireFoundation
import XCTest
@testable import Wire
@testable import WireDataModel

final class BackupLocalStoreMessagesTests: XCTestCase {

    private typealias QualifiedID = WireFoundation.QualifiedID

    // MARK: - Properties

    private var sut: BackupLocalStore!
    private var coreDataStack: CoreDataStack!
    private var senderID: QualifiedID!
    private var conversationID: QualifiedID!
    private var context: NSManagedObjectContext!

    // MARK: - Setup & Teardown

    override func setUp() async throws {
        try await super.setUp()
        try await setUpSUT(isFederationEnabled: true)
    }

    private func setUpSUT(isFederationEnabled: Bool) async throws {
        // Create Core Data stack with temporary SQLite store
        let account = Account(userName: "", userIdentifier: UUID())
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)

        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        coreDataStack = CoreDataStack(
            account: account,
            applicationContainer: tempDirectory,
            inMemoryStore: false,
            localDomain: "wire.com",
            isFederationEnabled: isFederationEnabled
        )
        try await coreDataStack.load()

        sut = BackupLocalStore(contextProvider: coreDataStack)
        context = coreDataStack.syncContext

        // Create test fixtures
        conversationID = QualifiedID(id: UUID(), domain: "wire.com")
        senderID = QualifiedID(id: UUID(), domain: "wire.com")

        try await context.perform { [context, senderID, conversationID] in
            let selfUser = ZMUser.selfUser(in: context!)
            selfUser.domain = "wire.com"

            let sender = ZMUser.fetchOrCreate(
                with: senderID!.id,
                domain: senderID!.domain,
                in: context!
            )
            sender.name = "Bob"

            let conversation = ZMConversation.fetchOrCreate(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            )
            conversation.conversationType = .group

            try context!.save()
        }
    }

    override func tearDown() {
        sut = nil
        coreDataStack = nil
        context = nil
        senderID = nil
        conversationID = nil
        super.tearDown()
    }

    // MARK: - Success Cases

    func test_AddMessages_ImportsValidTextMessages() async throws {
        // GIVEN
        let messages = [
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID
            ),
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID
            )
        ]

        // WHEN
        let result = try await sut.addMessages(messages)

        // THEN
        XCTAssertEqual(result.validationCount.successCount, 2)
        XCTAssertEqual(result.insertionCount.successCount, 2)
        XCTAssertEqual(result.rehydrationCount.successCount, 2)

        try await context.perform { [senderID, conversationID, fetchMessages] in

            // Verify messages in database
            let fetchedMessages = try fetchMessages()
            XCTAssertEqual(fetchedMessages.count, 2)

            // Verify relationships
            for message in fetchedMessages {
                XCTAssertNotNil(message.sender)
                XCTAssertEqual(message.sender?.remoteIdentifier, senderID?.id)
                XCTAssertNotNil(message.visibleInConversation)
                XCTAssertEqual(message.visibleInConversation?.remoteIdentifier, conversationID?.id)
            }
        }
    }

    func test_AddMessages_ImportsValidAssetMessages() async throws {
        // GIVEN
        let messages = [
            makeValidAssetMessage(
                conversationID: conversationID,
                senderID: senderID
            )
        ]

        // WHEN
        let result = try await sut.addMessages(messages)

        // THEN
        XCTAssertEqual(result.validationCount.successCount, 1)
        XCTAssertEqual(result.insertionCount.successCount, 1)
        XCTAssertEqual(result.rehydrationCount.successCount, 1)

        try await context.perform { [senderID, conversationID, fetchMessages] in

            // Verify asset message in database
            let fetchedMessages = try fetchMessages()
            XCTAssertEqual(fetchedMessages.count, 1)

            guard let assetMessage = fetchedMessages.first as? ZMAssetClientMessage else {
                XCTFail("Expected ZMAssetClientMessage")
                return
            }

            XCTAssertNotNil(assetMessage.sender)
            XCTAssertEqual(assetMessage.sender?.remoteIdentifier, senderID?.id)
            XCTAssertNotNil(assetMessage.visibleInConversation)
            XCTAssertEqual(assetMessage.visibleInConversation?.remoteIdentifier, conversationID?.id)
            XCTAssertNotNil(assetMessage.underlyingMessage)
        }

    }

    func test_AddMessages_ImportsValidLocationMessages() async throws {
        // GIVEN
        let messages = [
            makeValidLocationMessage(
                conversationID: conversationID,
                senderID: senderID
            )
        ]

        // WHEN
        let result = try await sut.addMessages(messages)

        // THEN
        XCTAssertEqual(result.validationCount.successCount, 1)
        XCTAssertEqual(result.insertionCount.successCount, 1)
        XCTAssertEqual(result.rehydrationCount.successCount, 1)

        try await context.perform { [senderID, conversationID, fetchMessages] in

            // Verify message in database
            let fetchedMessages = try fetchMessages()
            XCTAssertEqual(fetchedMessages.count, 1)

            guard let message = fetchedMessages.first else { return XCTFail() }
            XCTAssertNotNil(message.sender)
            XCTAssertEqual(message.sender?.remoteIdentifier, senderID?.id)
            XCTAssertNotNil(message.visibleInConversation)
            XCTAssertEqual(message.visibleInConversation?.remoteIdentifier, conversationID?.id)
        }
    }

    func test_AddMessages_HandlesMixedMessageTypes() async throws {
        // GIVEN
        let messages = [
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID
            ),
            makeValidAssetMessage(
                conversationID: conversationID,
                senderID: senderID
            ),
            makeValidLocationMessage(
                conversationID: conversationID,
                senderID: senderID
            )
        ]

        // WHEN
        let result = try await sut.addMessages(messages)

        // THEN
        XCTAssertEqual(result.validationCount.successCount, 3)
        XCTAssertEqual(result.insertionCount.successCount, 3)
        XCTAssertEqual(result.rehydrationCount.successCount, 3)

        // Verify that all messages are in database
        try await context.perform { [fetchMessages] in
            let fetchedMessages = try fetchMessages()
            XCTAssertEqual(fetchedMessages.count, 3)
        }
    }

    // MARK: - Federation disabled

    func test_AddMessages_ImportsMessages_WhenFederationDisabled() async throws {
        // GIVEN
        try await setUpSUT(isFederationEnabled: false)

        let messages = [
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID
            )
        ]

        // WHEN
        let result = try await sut.addMessages(messages)

        // THEN
        XCTAssertEqual(result.validationCount.successCount, 1)
        XCTAssertEqual(result.insertionCount.successCount, 1)
        XCTAssertEqual(result.rehydrationCount.successCount, 1)

        // Verify that all messages are in database
        try await context.perform { [fetchMessages] in
            let fetchedMessages = try fetchMessages()
            XCTAssertEqual(fetchedMessages.count, 1)
        }
    }

    // MARK: - Validation Failure Cases

    func test_AddMessages_ReportsValidationFailure_ForInvalidNonce() async throws {
        // GIVEN
        let messages = [
            makeMessageWithInvalidNonce(),
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID
            )
        ]

        // WHEN
        let result = try await sut.addMessages(messages)

        // THEN
        XCTAssertEqual(result.validationCount.successCount, 1)
        XCTAssertEqual(result.validationCount.failureCount, 1)

        // Only valid message should be in database
        try await context.perform { [fetchMessages] in
            let fetchedMessages = try fetchMessages()
            XCTAssertEqual(fetchedMessages.count, 1)
        }
    }

    func test_AddMessages_ReportsValidationFailure_ForUnsupportedContentType() async throws {
        // GIVEN

        // Create a message with text content but manually create the model
        // to simulate unsupported content that doesn't pass validation
        let invalidMessage = MessageBackupModel(
            id: "invalid-id-format",  // Invalid UUID format
            conversationID: conversationID,
            senderUserID: senderID,
            senderClientID: "client-id",
            creationDate: Date(),
            content: .text("test")
        )

        let validMessage = makeValidTextMessage(
            conversationID: conversationID,
            senderID: senderID
        )

        // WHEN
        let result = try await sut.addMessages([invalidMessage, validMessage])

        // THEN
        XCTAssertEqual(result.validationCount.successCount, 1)
        XCTAssertEqual(result.validationCount.failureCount, 1)

        // Only valid message should be in database
        try await context.perform { [fetchMessages] in
            let fetchedMessages = try fetchMessages()
            XCTAssertEqual(fetchedMessages.count, 1)
        }
    }

    // MARK: - Rehydration cases with missing sender

    func test_AddMessages_SucceedsWithMissingSender() async throws {
        // GIVEN
        // Create message with non-existent sender
        let nonExistentSenderID = QualifiedID(id: UUID(), domain: "wire.com")
        let messages = [
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: nonExistentSenderID
            )
        ]

        // WHEN
        let result = try await sut.addMessages(messages)

        // THEN
        XCTAssertEqual(result.validationCount.successCount, 1)
        XCTAssertEqual(result.insertionCount.successCount, 1)
        XCTAssertEqual(result.rehydrationCount.successCount, 1)

        // Message should exist with nil sender
        try await context.perform { [fetchMessages] in
            let fetchedMessages = try fetchMessages()
            XCTAssertEqual(fetchedMessages.count, 1)

            guard let message = fetchedMessages.first else {
                return XCTFail()
            }
            XCTAssertNil(message.sender)
            XCTAssertNotNil(message.visibleInConversation)
        }
    }

    // MARK: - Rehydration Failure

    func test_AddMessages_HandlesRehydrationFailure_ForMissingConversation() async throws {
        // GIVEN
        // Create message with non-existent conversation
        let nonExistentConversationID = QualifiedID(id: UUID(), domain: "wire.com")
        let messages = [
            makeValidTextMessage(
                conversationID: nonExistentConversationID,
                senderID: senderID
            )
        ]

        // WHEN
        let result = try await sut.addMessages(messages)

        // THEN
        XCTAssertEqual(result.validationCount.successCount, 1)
        XCTAssertEqual(result.insertionCount.successCount, 1)
        XCTAssertEqual(result.rehydrationCount.successCount, 0)
        XCTAssertEqual(result.rehydrationCount.failureCount, 1)

        // Zombie message should be cleaned up
        try await context.perform { [fetchMessages] in
            let fetchedMessages = try fetchMessages()
            XCTAssertEqual(fetchedMessages.count, 0)
        }
    }

    // MARK: - Performance & Scale

    func testThatAddMessagesHandlesLargeBatch() async throws {
        // GIVEN - 1000 messages
        let messages = (0 ..< 1000).map { _ in
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID
            )
        }

        // WHEN
        let result = try await sut.addMessages(messages)

        // THEN
        XCTAssertEqual(result.validationCount.successCount, 1000)
        XCTAssertEqual(result.insertionCount.successCount, 1000)
        XCTAssertEqual(result.rehydrationCount.successCount, 1000)

        try await context.perform { [fetchMessages] in
            let fetchedMessages = try fetchMessages()
            XCTAssertEqual(fetchedMessages.count, 1000)
        }
    }

    // MARK: - lastReadServerTimeStamp

    func test_AddMessages_AdvancesLastReadServerTimeStampToLatestRestoredMessage() async throws {
        // GIVEN: a freshly-synced conversation whose lastReadServerTimeStamp
        // was seeded from an old conversation.lastEventTime (or .distantPast)
        let oldLastRead = Date(timeIntervalSince1970: 1000)
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            conversation.lastReadServerTimeStamp = oldLastRead
            try context!.save()
        }

        let latestMessageDate = Date(timeIntervalSince1970: 2_000_000)
        let messages = [
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID,
                creationDate: Date(timeIntervalSince1970: 1_000_000)
            ),
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID,
                creationDate: latestMessageDate
            )
        ]

        // WHEN
        _ = try await sut.addMessages(messages)

        // THEN
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            XCTAssertEqual(conversation.lastReadServerTimeStamp, latestMessageDate)
            // The advance must not mark the key as locally modified,
            // otherwise ConversationStatusStrategy would broadcast it via
            // the self-conversation sync.
            XCTAssertFalse(conversation.hasLocalModifications(forKey: ZMConversationLastReadServerTimeStampKey))
        }
    }

    func test_AddMessages_AdvancesLastReadServerTimeStampToLatestEvenWithIntermediateLastRead() async throws {
        // GIVEN: lastReadServerTimeStamp sits between two imported timestamps.
        let middleLastRead = Date(timeIntervalSince1970: 1_500_000)
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            conversation.lastReadServerTimeStamp = middleLastRead
            try context!.save()
        }

        let latestMessageDate = Date(timeIntervalSince1970: 2_000_000)
        let messages = [
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID,
                creationDate: Date(timeIntervalSince1970: 1_000_000)
            ),
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID,
                creationDate: latestMessageDate
            )
        ]

        // WHEN
        _ = try await sut.addMessages(messages)

        // THEN: advances to the newest imported, not the middle marker.
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            XCTAssertEqual(conversation.lastReadServerTimeStamp, latestMessageDate)
            XCTAssertFalse(conversation.hasLocalModifications(forKey: ZMConversationLastReadServerTimeStampKey))
        }
    }

    func test_AddMessages_DoesNotMoveLastReadServerTimeStampBackward() async throws {
        // GIVEN: lastReadServerTimeStamp already ahead of restored history
        // (e.g. self-conversation sync brought a fresher value from another device).
        let futureLastRead = Date(timeIntervalSince1970: 5_000_000)
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            conversation.lastReadServerTimeStamp = futureLastRead
            try context!.save()
        }

        let messages = [
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID,
                creationDate: Date(timeIntervalSince1970: 1_000_000)
            )
        ]

        // WHEN
        _ = try await sut.addMessages(messages)

        // THEN
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            XCTAssertEqual(conversation.lastReadServerTimeStamp, futureLastRead)
            XCTAssertFalse(conversation.hasLocalModifications(forKey: ZMConversationLastReadServerTimeStampKey))
        }
    }

    // MARK: - clearedTimeStamp

    func test_AddMessages_ResetsClearedTimeStamp_WhenRestoringMessagesOlderThanClear() async throws {
        // GIVEN: the conversation content was cleared after the messages were sent
        let clearedTimeStamp = Date(timeIntervalSince1970: 3_000_000)
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            conversation.clearedTimeStamp = clearedTimeStamp
            try context!.save()
        }

        let messages = [
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID,
                creationDate: Date(timeIntervalSince1970: 1_000_000)
            ),
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID,
                creationDate: Date(timeIntervalSince1970: 2_000_000)
            )
        ]

        // WHEN
        _ = try await sut.addMessages(messages)

        // THEN: the restored messages are visible in the conversation
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            XCTAssertNil(conversation.clearedTimeStamp)
            XCTAssertFalse(conversation.hasLocalModifications(forKey: ZMConversationClearedTimeStampKey))

            let fetchRequest = ZMMessage.fetchRequest()
            fetchRequest.predicate = conversation.visibleMessagesPredicate
            XCTAssertEqual(try context!.count(for: fetchRequest), 2)
        }
    }

    func test_AddMessages_ResetsClearedTimeStamp_WhenRestoringMessageAtClearedTimeStamp() async throws {
        // GIVEN: visibleMessagesPredicate only shows messages newer than clearedTimeStamp
        let clearedTimeStamp = Date(timeIntervalSince1970: 3_000_000)
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            conversation.clearedTimeStamp = clearedTimeStamp
            try context!.save()
        }

        let messages = [
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID,
                creationDate: clearedTimeStamp
            )
        ]

        // WHEN
        _ = try await sut.addMessages(messages)

        // THEN
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            XCTAssertNil(conversation.clearedTimeStamp)
        }
    }

    func test_AddMessages_ResetsClearedTimeStamp_WhenConversationWasClearedAfterCreatingBackup() async throws {
        // GIVEN: a stored message
        let messageDate = Date(timeIntervalSince1970: 1_000_000)
        let nonce = try await context.perform { [context, conversationID, senderID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            let message = try Self.insertSentTextMessage(
                senderID: senderID!,
                serverTimestamp: messageDate,
                in: conversation
            )
            try context!.save()
            return try XCTUnwrap(message.nonce)
        }

        // creating a backup loads the not yet cleared conversation into the backup context
        var backupMessages: [MessageBackupModel] = []
        for try await message in sut.fetchAllMessages() {
            backupMessages.append(message)
        }
        XCTAssertEqual(backupMessages.map(\.id), [nonce.uuidString])

        // the conversation content is cleared
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            conversation.clearedTimeStamp = Date(timeIntervalSince1970: 3_000_000)
            conversation.deleteOlderMessages()
            try context!.save()
        }

        // WHEN
        try await sut.deleteMessagesHiddenByClearedTimestamp()
        _ = try await sut.addMessages(backupMessages)

        // THEN
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            context!.refresh(conversation, mergeChanges: false)
            XCTAssertNil(conversation.clearedTimeStamp)

            let fetchRequest = ZMMessage.fetchRequest()
            fetchRequest.predicate = conversation.visibleMessagesPredicate
            XCTAssertEqual(try context!.count(for: fetchRequest), 1)
        }
    }

    func test_DeleteMessagesHiddenByClearedTimestamp_DeletesOnlyClearedMessages() async throws {
        // GIVEN
        let clearedTimeStamp = Date(timeIntervalSince1970: 3_000_000)
        let nonces = try await context.perform { [context, conversationID, senderID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            let clearedMessage = try Self.insertSentTextMessage(
                senderID: senderID!,
                serverTimestamp: Date(timeIntervalSince1970: 1_000_000),
                in: conversation
            )
            let visibleMessage = try Self.insertSentTextMessage(
                senderID: senderID!,
                serverTimestamp: Date(timeIntervalSince1970: 4_000_000),
                in: conversation
            )
            let tombstone = try Self.insertSentTextMessage(
                senderID: senderID!,
                serverTimestamp: Date(timeIntervalSince1970: 2_000_000),
                in: conversation
            )
            tombstone.removeClearingSender(true)

            // e.g. cleared on another device, which doesn't delete the messages
            conversation.clearedTimeStamp = clearedTimeStamp
            try context!.save()

            return try (
                cleared: XCTUnwrap(clearedMessage.nonce),
                visible: XCTUnwrap(visibleMessage.nonce),
                tombstone: XCTUnwrap(tombstone.nonce)
            )
        }

        // WHEN
        try await sut.deleteMessagesHiddenByClearedTimestamp()

        // THEN
        let storedMessageIDs = try await sut.fetchAllMessageIDs()
        XCTAssertFalse(storedMessageIDs.contains(nonces.cleared))
        XCTAssertTrue(storedMessageIDs.contains(nonces.visible))
        XCTAssertTrue(storedMessageIDs.contains(nonces.tombstone))
    }

    func test_DeleteMessagesHiddenByClearedTimestamp_DeletesMoreMessagesThanBatchSize() async throws {
        // GIVEN
        let messageCount = BackupLocalStore.deletionBatchSize + 1
        let nonces = try await context.perform { [context, conversationID, senderID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            var nonces = Set<UUID>()
            for index in 0 ..< messageCount {
                let message = try Self.insertSentTextMessage(
                    senderID: senderID!,
                    serverTimestamp: Date(timeIntervalSince1970: TimeInterval(1_000_000 + index)),
                    in: conversation
                )
                try nonces.insert(XCTUnwrap(message.nonce))
            }
            conversation.clearedTimeStamp = Date(timeIntervalSince1970: 3_000_000)
            try context!.save()
            return nonces
        }
        XCTAssertEqual(nonces.count, messageCount)

        // WHEN
        try await sut.deleteMessagesHiddenByClearedTimestamp()

        // THEN
        let storedMessageIDs = try await sut.fetchAllMessageIDs()
        XCTAssertTrue(storedMessageIDs.isDisjoint(with: nonces))
    }

    func test_AddMessages_KeepsClearedTimeStamp_WhenRestoringMessagesNewerThanClear() async throws {
        // GIVEN: the conversation content was cleared before the messages were sent
        let clearedTimeStamp = Date(timeIntervalSince1970: 500_000)
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            conversation.clearedTimeStamp = clearedTimeStamp
            try context!.save()
        }

        let messages = [
            makeValidTextMessage(
                conversationID: conversationID,
                senderID: senderID,
                creationDate: Date(timeIntervalSince1970: 1_000_000)
            )
        ]

        // WHEN
        _ = try await sut.addMessages(messages)

        // THEN
        try await context.perform { [context, conversationID] in
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID!.id,
                domain: conversationID!.domain,
                in: context!
            ))
            XCTAssertEqual(conversation.clearedTimeStamp, clearedTimeStamp)
        }
    }

    // MARK: - Helper Methods

    private static func insertSentTextMessage(
        senderID: QualifiedID,
        serverTimestamp: Date,
        in conversation: ZMConversation
    ) throws -> ZMClientMessage {
        let context = try XCTUnwrap(conversation.managedObjectContext)
        let message = try XCTUnwrap(
            conversation.appendText(content: "Test message \(UUID().uuidString)") as? ZMClientMessage
        )
        message.sender = ZMUser.fetch(with: senderID.id, domain: senderID.domain, in: context)
        message.serverTimestamp = serverTimestamp
        message.markAsSent()
        return message
    }

    private func makeValidTextMessage(
        conversationID: QualifiedID,
        senderID: QualifiedID,
        senderClientID: String? = "client-id",
        creationDate: Date = Date()
    ) -> MessageBackupModel {
        MessageBackupModel(
            id: UUID().uuidString.lowercased(),
            conversationID: conversationID,
            senderUserID: senderID,
            senderClientID: senderClientID,
            creationDate: creationDate,
            content: .text("Test message \(UUID().uuidString)")
        )
    }

    private func makeValidAssetMessage(
        conversationID: QualifiedID,
        senderID: QualifiedID
    ) -> MessageBackupModel {
        MessageBackupModel(
            id: UUID().uuidString.lowercased(),
            conversationID: conversationID,
            senderUserID: senderID,
            senderClientID: "client-id",
            creationDate: Date(),
            content: .asset(
                mimeType: "image/jpeg",
                size: 1024,
                name: "test.jpg",
                otrKey: Data(repeating: 1, count: 32),
                sha256: Data(repeating: 2, count: 32),
                assetID: UUID().uuidString,
                assetToken: "token",
                assetDomain: "wire.com",
                encryption: .aesGCM,
                metadata: .image(width: 800, height: 600, tag: nil)
            )
        )
    }

    private func makeValidLocationMessage(
        conversationID: QualifiedID,
        senderID: QualifiedID
    ) -> MessageBackupModel {
        MessageBackupModel(
            id: UUID().uuidString.lowercased(),
            conversationID: conversationID,
            senderUserID: senderID,
            senderClientID: "client-id",
            creationDate: Date(),
            content: .location(
                longitude: 8.5417,
                latitude: 47.3769,
                name: "Zurich",
                zoom: 10
            )
        )
    }

    private func makeMessageWithInvalidNonce() -> MessageBackupModel {
        MessageBackupModel(
            id: "invalid-nonce-format",
            conversationID: QualifiedID(id: UUID(), domain: "wire.com"),
            senderUserID: QualifiedID(id: UUID(), domain: "wire.com"),
            senderClientID: "client-id",
            creationDate: Date(),
            content: .text("This message has invalid nonce")
        )
    }

    func fetchMessages() throws -> [ZMMessage] {
        let fetchRequest = ZMMessage.fetchRequest()
        let fetchResult = try context.fetch(fetchRequest) as? [ZMMessage]
        return try XCTUnwrap(fetchResult)
    }
}

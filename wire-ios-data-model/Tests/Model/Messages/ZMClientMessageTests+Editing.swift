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
import XCTest

@testable import WireDataModel

class ZMClientMessageTests_Editing: BaseZMClientMessageTests {

    func testThatItEditsTheMessage() throws {
        // GIVEN
        let conversationID = UUID.create()
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = conversationID

        let user = ZMUser.insertNewObject(in: uiMOC)
        user.remoteIdentifier = UUID.create()

        let nonce = UUID.create()
        let message = ZMClientMessage(nonce: nonce, managedObjectContext: uiMOC)
        message.sender = user

        try message.setUnderlyingMessage(GenericMessage(content: Text(content: "text")))

        conversation.append(message)

        let edited = MessageEdit.with {
            $0.replacingMessageID = nonce.transportString()
            $0.text = Text(content: "editedText")
        }

        let genericMessage = GenericMessage(content: edited)

        let updateEvent = createUpdateEvent(
            nonce,
            conversationID: conversationID,
            genericMessage: genericMessage,
            senderID: message.sender!.remoteIdentifier
        )

        // WHEN
        var editedMessage: ZMClientMessage?
        performPretendingUiMocIsSyncMoc {
            editedMessage = ZMClientMessage.editMessage(
                withEdit: edited,
                forConversation: conversation,
                updateEvent: updateEvent,
                inContext: self.uiMOC,
                prefetchResult: ZMFetchRequestBatchResult()
            )
        }

        // THEN
        XCTAssertEqual(editedMessage?.messageText, "editedText")
    }

    func testThatAReceivedEditKeepsTheClientCreationTimeOfTheOriginalMessage() throws {
        // GIVEN
        var original = GenericMessage(content: Text(content: "text"), nonce: UUID.create())
        original.setClientCreatedAt(Date(timeIntervalSince1970: 1000))

        // WHEN
        let editedMessage = try applyReceivedEdit(to: original)

        // THEN
        XCTAssertEqual(editedMessage.messageText, "editedText")
        XCTAssertEqual(editedMessage.underlyingMessage?.clientCreatedAtMillis, 1_000_000)
    }

    func testThatAReceivedEditDoesNotAddAClientCreationTime() throws {
        // GIVEN
        let original = GenericMessage(content: Text(content: "text"), nonce: UUID.create())

        // WHEN
        let editedMessage = try applyReceivedEdit(to: original)

        // THEN
        XCTAssertEqual(editedMessage.messageText, "editedText")
        XCTAssertEqual(editedMessage.underlyingMessage?.hasClientCreatedAtMillis, false)
    }

    private func applyReceivedEdit(to original: GenericMessage) throws -> ZMClientMessage {
        let conversationID = UUID.create()
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = conversationID

        let user = ZMUser.insertNewObject(in: uiMOC)
        user.remoteIdentifier = UUID.create()

        let nonce = try XCTUnwrap(UUID(uuidString: original.messageID))
        let message = ZMClientMessage(nonce: nonce, managedObjectContext: uiMOC)
        message.sender = user
        try message.setUnderlyingMessage(original)
        conversation.append(message)

        let edited = MessageEdit.with {
            $0.replacingMessageID = nonce.transportString()
            $0.text = Text(content: "editedText")
        }
        let updateEvent = createUpdateEvent(
            nonce,
            conversationID: conversationID,
            genericMessage: GenericMessage(content: edited),
            senderID: user.remoteIdentifier
        )

        var editedMessage: ZMClientMessage?
        performPretendingUiMocIsSyncMoc {
            editedMessage = ZMClientMessage.editMessage(
                withEdit: edited,
                forConversation: conversation,
                updateEvent: updateEvent,
                inContext: self.uiMOC,
                prefetchResult: ZMFetchRequestBatchResult()
            )
        }
        return try XCTUnwrap(editedMessage)
    }
}

class ZMClientMessageTests_TextMessageData: BaseZMClientMessageTests {

    func testThatItUpdatesTheMesssageText_WhenEditing() {

        // given
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()

        let message = try! conversation.appendText(content: "hello") as! ZMClientMessage
        message.delivered = true

        // when
        message.textMessageData?.editText("good bye", mentions: [], fetchLinkPreview: false)

        // then
        XCTAssertEqual(message.textMessageData?.messageText, "good bye")
    }

    func testThatItClearReactions_WhenEditing() {

        // given
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()

        let message = try! conversation.appendText(content: "hello") as! ZMClientMessage
        message.delivered = true
        message.setReactions(["🤠"], forUser: selfUser)
        XCTAssertFalse(message.reactions.isEmpty)

        // when
        message.textMessageData?.editText("good bye", mentions: [], fetchLinkPreview: false)

        // then
        XCTAssertTrue(message.reactions.isEmpty)
    }

    func testThatItKeepsQuote_WhenEditing() {

        // given
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()

        let quotedMessage = try! conversation.appendText(content: "Let's grab some lunch") as! ZMClientMessage
        let message = try! conversation.appendText(content: "Yes!", replyingTo: quotedMessage) as! ZMClientMessage
        message.delivered = true
        XCTAssertTrue(message.hasQuote)

        // when
        message.textMessageData?.editText("good bye", mentions: [], fetchLinkPreview: false)

        // then
        XCTAssertTrue(message.hasQuote)
    }

}

// MARK: - Payload creation

extension ZMClientMessageTests_Editing {

    private func checkThatItCanEditAMessageFrom(sameSender: Bool, shouldEdit: Bool) {
        // given
        let oldText = "Hallo"
        let newText = "Hello"
        let sender = sameSender
            ? selfUser
            : ZMUser.insertNewObject(in: uiMOC)

        if !sameSender {
            sender?.remoteIdentifier = UUID.create()
        }

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try! conversation.appendText(content: oldText) as! ZMClientMessage
        message.sender = sender
        message.markAsSent()
        message.serverTimestamp = Date(timeIntervalSinceNow: -20)
        let originalNonce = message.nonce

        XCTAssertEqual(message.visibleInConversation, conversation)
        XCTAssertEqual(conversation.allMessages.count, 1)
        XCTAssertEqual(conversation.hiddenMessages.count, 0)

        // when
        message.textMessageData?.editText(newText, mentions: [], fetchLinkPreview: true)

        // then

        XCTAssertEqual(conversation.allMessages.count, 1)

        if shouldEdit {
            XCTAssertEqual(message.textMessageData?.messageText, newText)
            XCTAssertEqual(message.normalizedText, newText.lowercased())
            XCTAssertEqual(message.underlyingMessage?.edited.replacingMessageID, originalNonce!.transportString())
            XCTAssertNotEqual(message.nonce, originalNonce)
        } else {
            XCTAssertEqual(message.textMessageData?.messageText, oldText)
        }
    }

    func testThatItCanEditAMessage_SameSender() {
        checkThatItCanEditAMessageFrom(sameSender: true, shouldEdit: true)
    }

    func testThatItCanNotEditAMessage_DifferentSender() {
        checkThatItCanEditAMessageFrom(sameSender: false, shouldEdit: false)
    }

    func testThatExtremeCombiningCharactersAreRemovedFromTheMessage() {
        // GIVEN
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()

        // WHEN
        let message: ZMMessage = try! conversation.appendText(content: "ť̹̱͉̥̬̪̝ͭ͗͊̕e͇̺̳̦̫̣͕ͫͤ̅s͇͎̟͈̮͎̊̾̌͛ͭ́͜t̗̻̟̙͑ͮ͊ͫ̂") as! ZMMessage

        // THEN
        XCTAssertEqual(message.textMessageData?.messageText, "test̻̟̙")
    }

    func testThatItResetsTheLinkPreviewState() {
        // given
        let oldText = "Hallo"
        let newText = "Hello"

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try! conversation.appendText(content: oldText) as! ZMClientMessage
        message.serverTimestamp = Date(timeIntervalSinceNow: -20)
        message.linkPreviewState = ZMLinkPreviewState.done
        message.markAsSent()

        XCTAssertEqual(message.linkPreviewState, ZMLinkPreviewState.done)

        // when
        message.textMessageData?.editText(newText, mentions: [], fetchLinkPreview: true)

        // then
        XCTAssertEqual(message.linkPreviewState, ZMLinkPreviewState.waitingToBeProcessed)
    }

    func testThatItDoesNotFetchLinkPreviewIfExplicitlyToldNotTo() {
        // given
        let oldText = "Hallo"
        let newText = "Hello"

        let fetchLinkPreview = false
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try! conversation.appendText(
            content: oldText,
            mentions: [],
            fetchLinkPreview: fetchLinkPreview,
            nonce: UUID.create()
        ) as! ZMClientMessage
        message.serverTimestamp = Date(timeIntervalSinceNow: -20)
        message.markAsSent()

        XCTAssertEqual(message.linkPreviewState, ZMLinkPreviewState.done)

        // when
        message.textMessageData?.editText(newText, mentions: [], fetchLinkPreview: fetchLinkPreview)

        // then
        XCTAssertEqual(message.linkPreviewState, ZMLinkPreviewState.done)
    }

    func testThatItDoesNotEditAMessageThatFailedToSend() {
        // given
        let oldText = "Hallo"
        let newText = "Hello"

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message: ZMMessage = try! conversation.appendText(content: oldText) as! ZMMessage
        message.serverTimestamp = Date(timeIntervalSinceNow: -20)
        message.expire(withReason: .other)
        XCTAssertEqual(message.deliveryState, ZMDeliveryState.failedToSend)

        // when
        message.textMessageData?.editText(newText, mentions: [], fetchLinkPreview: true)

        // then
        XCTAssertEqual(message.textMessageData?.messageText, oldText)
    }

    func testThatItUpdatesTheUpdatedTimestampAfterSuccessfulUpdate() {
        // given
        let oldText = "Hallo"
        let newText = "Hello"
        let originalDate = Date(timeIntervalSinceNow: -50)
        let updateDate = Date(timeIntervalSinceNow: -20)

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try! conversation.appendText(content: oldText) as! ZMMessage
        message.serverTimestamp = originalDate
        message.markAsSent()

        conversation.lastModifiedDate = originalDate
        conversation.lastServerTimeStamp = originalDate

        XCTAssertEqual(message.visibleInConversation, conversation)
        XCTAssertEqual(conversation.allMessages.count, 1)
        XCTAssertEqual(conversation.hiddenMessages.count, 0)

        message.textMessageData?.editText(newText, mentions: [], fetchLinkPreview: false)

        // when
        message.update(withPostPayload: ["time": updateDate], updatedKeys: nil)

        // then
        XCTAssertEqual(message.serverTimestamp, originalDate)
        XCTAssertEqual(message.updatedAt, updateDate)
        XCTAssertEqual(message.textMessageData?.messageText, newText)
    }

    func testThatItDoesNotOverwritesEditedTextWhenMessageExpiresButReplacesNonce() {
        // given
        let oldText = "Hallo"
        let newText = "Hello"
        let originalDate = Date(timeIntervalSinceNow: -50)

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try! conversation.appendText(content: oldText) as! ZMMessage
        message.serverTimestamp = originalDate
        message.markAsSent()

        conversation.lastModifiedDate = originalDate
        conversation.lastServerTimeStamp = originalDate
        let originalNonce = message.nonce

        XCTAssertEqual(message.visibleInConversation, conversation)
        XCTAssertEqual(conversation.allMessages.count, 1)
        XCTAssertEqual(conversation.hiddenMessages.count, 0)

        message.textMessageData?.editText(newText, mentions: [], fetchLinkPreview: false)

        // when
        message.expire(withReason: .other)

        // then
        XCTAssertEqual(message.nonce, originalNonce)
    }

    func testThatWhenResendingAFailedEditItReappliesTheEdit() {
        // given
        let oldText = "Hallo"
        let newText = "Hello"
        let originalDate = Date(timeIntervalSinceNow: -50)

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message: ZMClientMessage = try! conversation.appendText(content: oldText) as! ZMClientMessage
        message.serverTimestamp = originalDate
        message.markAsSent()

        conversation.lastModifiedDate = originalDate
        conversation.lastServerTimeStamp = originalDate
        let originalNonce = message.nonce

        XCTAssertEqual(message.visibleInConversation, conversation)
        XCTAssertEqual(conversation.allMessages.count, 1)
        XCTAssertEqual(conversation.hiddenMessages.count, 0)

        message.textMessageData?.editText(newText, mentions: [], fetchLinkPreview: false)
        let editNonce1 = message.nonce

        message.expire(withReason: .other)

        // when
        message.resend()
        let editNonce2 = message.nonce

        // then
        XCTAssertFalse(message.isExpired)
        XCTAssertNotEqual(editNonce2, editNonce1)
        XCTAssertEqual(message.underlyingMessage?.edited.replacingMessageID, originalNonce?.transportString())
    }

    func testThatWhenResendingAFailedEditItKeepsTheClientCreationTimeOfTheEdit() throws {
        // given
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try XCTUnwrap(conversation.appendText(content: "Hallo") as? ZMClientMessage)
        message.markAsSent()

        message.editText(
            "Hello",
            mentions: [],
            fetchLinkPreview: false,
            keepingClientCreatedAtOf: makeMessage(clientCreatedAt: Date(timeIntervalSince1970: 1000))
        )
        message.expire(withReason: .other)

        // when
        message.resend()

        // then
        XCTAssertEqual(message.underlyingMessage?.clientCreatedAtMillis, 1_000_000)
    }

    func testThatWhenResendingAFailedEditWithoutClientCreationTimeItDoesNotGetOne() throws {
        // given
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try XCTUnwrap(conversation.appendText(content: "Hallo") as? ZMClientMessage)
        message.markAsSent()

        let editWithoutTime = GenericMessage(content: Text(content: "Hello"), nonce: UUID.create())
        message.editText("Hello", mentions: [], fetchLinkPreview: false, keepingClientCreatedAtOf: editWithoutTime)
        message.expire(withReason: .other)

        // when
        message.resend()

        // then
        XCTAssertEqual(message.underlyingMessage?.hasClientCreatedAtMillis, false)
    }

    func testThatRebuildingAMessageWithTheSameNonceKeepsItsClientCreationTime() throws {
        // given
        let nonce = UUID.create()
        let message = ZMClientMessage(nonce: nonce, managedObjectContext: uiMOC)
        var original = GenericMessage(content: Text(content: "Hello"), nonce: nonce)
        original.setClientCreatedAt(Date(timeIntervalSince1970: 2000))
        try message.setUnderlyingMessage(original)

        // when
        var rebuilt = GenericMessage(content: Text(content: "Hello, with link preview"), nonce: nonce)
        rebuilt.setClientCreatedAt(Date(timeIntervalSince1970: 1000))
        try message.setUnderlyingMessage(rebuilt)

        // then
        XCTAssertEqual(message.underlyingMessage?.clientCreatedAtMillis, 2_000_000)
        XCTAssertEqual(message.textMessageData?.messageText, "Hello, with link preview")
    }

    func testThatANewEditGetsItsOwnClientCreationTime() throws {
        // given
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try XCTUnwrap(conversation.appendText(content: "Hallo") as? ZMClientMessage)
        message.markAsSent()
        let originalMessageID = message.underlyingMessage?.messageID
        let before = Date.now.addingTimeInterval(-1)

        // when
        message.textMessageData?.editText("Hello", mentions: [], fetchLinkPreview: false)

        // then
        XCTAssertNotEqual(message.underlyingMessage?.messageID, originalMessageID)
        let createdAt = try XCTUnwrap(message.underlyingMessage?.clientCreatedAt)
        XCTAssertGreaterThanOrEqual(createdAt, before)
    }

    private func makeMessage(clientCreatedAt: Date) -> GenericMessage {
        var message = GenericMessage(content: Text(content: "Hello"), nonce: UUID.create())
        message.setClientCreatedAt(clientCreatedAt)
        return message
    }

    private func createMessageEditUpdateEvent(
        oldNonce: UUID,
        newNonce: UUID,
        conversationID: UUID,
        senderID: UUID,
        newText: String
    ) -> ZMUpdateEvent? {
        let genericMessage = GenericMessage(
            content: MessageEdit(replacingMessageID: oldNonce, text: Text(
                content: newText,
                mentions: [],
                linkPreviews: [],
                replyingTo: nil
            )),
            nonce: newNonce
        )

        let data = try? genericMessage.serializedData().base64String()
        let payload: NSMutableDictionary = [
            "conversation": conversationID.transportString(),
            "from": senderID.transportString(),
            "time": Date().transportString(),
            "data": [
                "text": data ?? ""
            ],
            "type": "conversation.otr-message-add"
        ]

        return ZMUpdateEvent.eventFromEventStreamPayload(payload, uuid: UUID.create())
    }

    private func createTextAddedEvent(nonce: UUID, conversationID: UUID, senderID: UUID) -> ZMUpdateEvent? {
        let genericMessage = GenericMessage(
            content: Text(content: "Yeah!", mentions: [], linkPreviews: [], replyingTo: nil),
            nonce: nonce
        )

        let data = try? genericMessage.serializedData().base64String()
        let payload: NSMutableDictionary = [
            "conversation": conversationID.transportString(),
            "from": senderID.transportString(),
            "time": Date().transportString(),
            "data": [
                "text": data ?? ""
            ],
            "type": "conversation.otr-message-add"
        ]

        return ZMUpdateEvent.eventFromEventStreamPayload(payload, uuid: UUID.create())
    }

    func testThatItEditsMessageWithQuote() {
        // given
        let oldText = "Hallo"
        let newText = "Hello"
        let senderID = selfUser.remoteIdentifier

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let quotedMessage = try! conversation.appendText(content: "Quote") as! ZMMessage
        let message = try! conversation.appendText(
            content: oldText,
            mentions: [],
            replyingTo: quotedMessage,
            fetchLinkPreview: false,
            nonce: UUID.create()
        ) as! ZMMessage
        uiMOC.saveOrRollback()

        let updateEvent = createMessageEditUpdateEvent(
            oldNonce: message.nonce!,
            newNonce: UUID.create(),
            conversationID: conversation.remoteIdentifier!,
            senderID: senderID!,
            newText: newText
        )

        let oldNonce = message.nonce

        // when
        performPretendingUiMocIsSyncMoc {
            ZMClientMessage.createOrUpdate(from: updateEvent!, in: self.uiMOC, prefetchResult: nil)
        }

        // then
        XCTAssertEqual(message.textMessageData?.messageText, newText)
        XCTAssertTrue(message.textMessageData!.hasQuote)
        XCTAssertNotEqual(message.nonce, oldNonce)
        XCTAssertEqual(message.textMessageData?.quoteMessage as! ZMMessage, quotedMessage)
    }

    func testThatReadExpectationIsKeptAfterEdit() throws {
        // given
        let oldText = "Hallo"
        let newText = "Hello"
        let senderID = selfUser.remoteIdentifier

        selfUser.readReceiptsEnabled = true

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        conversation.conversationType = ZMConversationType.oneOnOne

        let message = try! conversation.appendText(
            content: oldText,
            mentions: [],
            fetchLinkPreview: false,
            nonce: UUID.create()
        ) as! ZMClientMessage
        var genericMessage = message.underlyingMessage!
        genericMessage.setExpectsReadConfirmation(true)

        try message.setUnderlyingMessage(genericMessage)

        let updateEvent = createMessageEditUpdateEvent(
            oldNonce: message.nonce!,
            newNonce: UUID.create(),
            conversationID: conversation.remoteIdentifier!,
            senderID: senderID!,
            newText: newText
        )
        let oldNonce = message.nonce

        // when
        performPretendingUiMocIsSyncMoc {
            ZMClientMessage.createOrUpdate(from: updateEvent!, in: self.uiMOC, prefetchResult: nil)
        }

        // then
        XCTAssertEqual(message.textMessageData?.messageText, newText)
        XCTAssertNotEqual(message.nonce, oldNonce)
        XCTAssertTrue(message.needsReadConfirmation)
    }

    func checkThatItEditsMessageFor(sameSender: Bool, shouldEdit: Bool) {
        // given
        let oldText = "Hallo"
        let newText = "Hello"
        let senderID = sameSender
            ? selfUser.remoteIdentifier
            : UUID.create()

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try! conversation.appendText(content: oldText) as! ZMMessage

        message.setReactions(["👻"], forUser: selfUser)
        uiMOC.saveOrRollback()

        let updateEvent = createMessageEditUpdateEvent(
            oldNonce: message.nonce!,
            newNonce: UUID.create(),
            conversationID: conversation.remoteIdentifier!,
            senderID: senderID!,
            newText: newText
        )
        let oldNonce = message.nonce

        // when
        performPretendingUiMocIsSyncMoc {
            ZMClientMessage.createOrUpdate(from: updateEvent!, in: self.uiMOC, prefetchResult: nil)
        }

        // then
        if shouldEdit {
            XCTAssertEqual(message.textMessageData?.messageText, newText)
            XCTAssertNotEqual(message.nonce, oldNonce)
            XCTAssertTrue(message.reactions.isEmpty)
            XCTAssertEqual(message.visibleInConversation, conversation)
            XCTAssertNil(message.hiddenInConversation)
        } else {
            XCTAssertEqual(message.textMessageData?.messageText, oldText)
            XCTAssertEqual(message.nonce, oldNonce)
            XCTAssertEqual(message.visibleInConversation, conversation)
            XCTAssertNil(message.hiddenInConversation)
        }
    }

    func testThatEditsMessageWhenSameSender() {
        checkThatItEditsMessageFor(sameSender: true, shouldEdit: true)
    }

    func testThatDoesntEditMessageWhenSenderIsDifferent() {
        checkThatItEditsMessageFor(sameSender: false, shouldEdit: false)
    }

    func testThatItDoesNotInsertAMessageWithANonceBelongingToAHiddenMessage() {
        // given
        let oldText = "Hallo"
        let senderID = selfUser.remoteIdentifier

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try! conversation.appendText(content: oldText) as! ZMMessage
        message.visibleInConversation = nil
        message.hiddenInConversation = conversation

        let updateEvent = createTextAddedEvent(
            nonce: message.nonce!,
            conversationID: conversation.remoteIdentifier!,
            senderID: senderID!
        )

        // when
        var newMessage: ZMClientMessage?
        performPretendingUiMocIsSyncMoc {
            newMessage = ZMClientMessage.createOrUpdate(from: updateEvent!, in: self.uiMOC, prefetchResult: nil)
        }

        // then
        XCTAssertNil(newMessage)
    }

    func testThatItSetsTheTimestampsOfTheOriginalMessage() {
        // given
        let oldText = "Hallo"
        let newText = "Hello"
        let oldDate = Date(timeIntervalSinceNow: -20)
        let sender = ZMUser.insertNewObject(in: uiMOC)
        sender.remoteIdentifier = UUID.create()

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message = try! conversation.appendText(content: oldText) as! ZMMessage
        message.sender = sender
        message.serverTimestamp = oldDate

        conversation.lastModifiedDate = oldDate
        conversation.lastServerTimeStamp = oldDate
        conversation.lastReadServerTimeStamp = oldDate
        XCTAssertEqual(conversation.estimatedUnreadCount, 0)

        let updateEvent = createMessageEditUpdateEvent(
            oldNonce: message.nonce!,
            newNonce: UUID.create(),
            conversationID: conversation.remoteIdentifier!,
            senderID: sender.remoteIdentifier,
            newText: newText
        )

        // when
        var newMessage: ZMClientMessage?
        performPretendingUiMocIsSyncMoc {
            newMessage = ZMClientMessage.createOrUpdate(from: updateEvent!, in: self.uiMOC, prefetchResult: nil)
        }

        // then
        XCTAssertEqual(conversation.lastModifiedDate, oldDate)
        XCTAssertEqual(conversation.lastServerTimeStamp, oldDate)
        XCTAssertEqual(newMessage?.serverTimestamp, oldDate)
        XCTAssertEqual(newMessage?.updatedAt, updateEvent!.timestamp)

        XCTAssertEqual(conversation.estimatedUnreadCount, 0)
    }

    func testThatItDoesNotReinsertAMessageThatHasBeenPreviouslyHiddenLocally() {
        // given
        let oldText = "Hallo"
        let newText = "Hello"
        let oldDate = Date(timeIntervalSinceNow: -20)
        let sender = ZMUser.insertNewObject(in: uiMOC)
        sender.remoteIdentifier = UUID.create()

        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()

        // insert message locally
        let message: ZMMessage = try! conversation.appendText(content: oldText) as! ZMMessage
        message.sender = sender
        message.serverTimestamp = oldDate

        // hide message locally
        ZMMessage.hideMessage(message)
        XCTAssertTrue(message.isZombieObject)

        let updateEvent = createMessageEditUpdateEvent(
            oldNonce: message.nonce!,
            newNonce: UUID.create(),
            conversationID: conversation.remoteIdentifier!,
            senderID: sender.remoteIdentifier,
            newText: newText
        )

        // when
        var newMessage: ZMClientMessage?
        performPretendingUiMocIsSyncMoc {
            newMessage = ZMClientMessage.createOrUpdate(from: updateEvent!, in: self.uiMOC, prefetchResult: nil)
        }

        // then
        XCTAssertNil(newMessage)
        XCTAssertNil(message.visibleInConversation)
        XCTAssertTrue(message.isZombieObject)
        XCTAssertTrue(message.hasBeenDeleted)
        XCTAssertNil(message.textMessageData)
        XCTAssertNil(message.sender)
        XCTAssertNil(message.senderClientID)

        let clientMessage = message as! ZMClientMessage
        XCTAssertNil(clientMessage.underlyingMessage)
        XCTAssertEqual(clientMessage.dataSet.count, 0)
    }

    func testThatItClearsReactionsWhenAMessageIsEdited() throws {
        // given
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let message: ZMMessage = try! conversation.appendText(content: "Hallo") as! ZMMessage

        let otherUser = ZMUser.insertNewObject(in: uiMOC)
        otherUser.remoteIdentifier = UUID.create()

        message.setReactions(["😱"], forUser: selfUser)
        message.setReactions(["🤗"], forUser: otherUser)

        XCTAssertFalse(message.reactions.isEmpty)

        let editedText = "Hello"
        let updateEvent = createMessageEditUpdateEvent(
            oldNonce: message.nonce!,
            newNonce: UUID.create(),
            conversationID: conversation.remoteIdentifier!,
            senderID: message.sender!.remoteIdentifier!,
            newText: editedText
        )

        // when
        var newMessage: ZMClientMessage?
        performPretendingUiMocIsSyncMoc {
            newMessage = ZMClientMessage.createOrUpdate(from: updateEvent!, in: self.uiMOC, prefetchResult: nil)
        }

        // then
        XCTAssertTrue(message.reactions.isEmpty)
        XCTAssertEqual(conversation.allMessages.count, 1)

        let editedMessage = try XCTUnwrap(conversation.lastMessage as? ZMMessage)
        XCTAssertTrue(editedMessage.reactions.isEmpty)
        XCTAssertEqual(editedMessage.textMessageData?.messageText, editedText)
        XCTAssertEqual(editedMessage, newMessage)
    }
}

// MARK: - Pending text

class ZMClientMessageTests_PendingText: BaseZMClientMessageTests {

    override func setUp() {
        super.setUp()
        DeveloperFlag.storage = .temporary()
        DeveloperFlag.offlinePendingMessages.enable(true)
    }

    override func tearDown() {
        DeveloperFlag.storage = .standard
        super.tearDown()
    }

    private func makePendingMessage(_ text: String = "hello") -> ZMClientMessage {
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        return try! conversation.appendText(content: text) as! ZMClientMessage
    }

    func testThatPendingMessageIsEditableInPlace() {
        XCTAssertTrue(makePendingMessage().isEditableInPlace)
    }

    func testThatMessageWithUnknownSendHistoryCannotBeEditedInPlace() throws {
        let message = ZMClientMessage(nonce: UUID(), managedObjectContext: uiMOC)
        message.sender = selfUser
        try message.setUnderlyingMessage(GenericMessage(content: Text(content: "hello"), nonce: message.nonce!))

        XCTAssertTrue(message.sendAttemptStarted)
        XCTAssertFalse(message.isEditableInPlace)
        XCTAssertFalse(message.replacePendingText(
            with: message.makePendingText("changed", mentions: []),
            fetchLinkPreview: false
        ))
        XCTAssertEqual(message.textMessageData?.messageText, "hello")
    }

    func testThatPendingMessageIsNotEditableInPlace_WhenFlagIsDisabled() {
        DeveloperFlag.offlinePendingMessages.enable(false)
        XCTAssertFalse(makePendingMessage().isEditableInPlace)
    }

    func testThatPendingMessageIsNotEditableInPlace_AfterSendAttemptStarted() {
        let message = makePendingMessage()
        message.sendAttemptStarted = true
        XCTAssertFalse(message.isEditableInPlace)
    }

    func testThatSentMessageIsNotEditableInPlace() {
        let message = makePendingMessage()
        message.markAsSent()
        XCTAssertFalse(message.isEditableInPlace)
    }

    func testThatEphemeralMessageIsNotEditableInPlace() {
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        conversation.setMessageDestructionTimeoutValue(.tenSeconds, for: .selfUser)
        let message = try! conversation.appendText(content: "hello") as! ZMClientMessage
        XCTAssertTrue(message.isEphemeral)

        XCTAssertFalse(message.isEditableInPlace)
    }

    func testThatPendingMessageIsNotEditableInPlace_AfterMaxPendingDuration() {
        let message = makePendingMessage()
        message.serverTimestamp = Date(timeIntervalSinceNow: -ZMClientMessage.maxPendingDuration - 1)

        XCTAssertFalse(message.staysPendingWhileOffline)
        XCTAssertTrue(message.canStayPendingWhileOffline)
        XCTAssertFalse(message.isEditableInPlace)
    }

    func testThatResendStartsANewPendingPeriod() {
        // GIVEN
        let message = makePendingMessage()
        message.serverTimestamp = Date(timeIntervalSinceNow: -ZMClientMessage.maxPendingDuration - 1)
        message.expire(withReason: .timeout)
        let timeBeforeResend = Date()

        // WHEN
        message.resend()

        // THEN
        XCTAssertGreaterThanOrEqual(message.serverTimestamp!, timeBeforeResend)
        XCTAssertTrue(message.staysPendingWhileOffline)
    }

    func testThatResendKeepsServerTimestamp_WhenFlagIsDisabled() {
        // GIVEN
        DeveloperFlag.offlinePendingMessages.enable(false)
        let message = makePendingMessage()
        let serverTimestamp = Date(timeIntervalSinceNow: -ZMClientMessage.maxPendingDuration - 1)
        message.serverTimestamp = serverTimestamp
        message.expire(withReason: .timeout)

        // WHEN
        message.resend()

        // THEN
        XCTAssertEqual(message.serverTimestamp, serverTimestamp)
    }

    func testThatResendKeepsServerTimestamp_WhenPendingPeriodHasNotPassed() {
        // GIVEN
        let message = makePendingMessage()
        let serverTimestamp = Date(timeIntervalSinceNow: -60)
        message.serverTimestamp = serverTimestamp
        message.expire(withReason: .other)

        // WHEN
        message.resend()

        // THEN
        XCTAssertEqual(message.serverTimestamp, serverTimestamp)
        XCTAssertTrue(message.staysPendingWhileOffline)
    }

    func testThatPendingEditOfOldMessageStaysPendingWhileOffline() {
        // GIVEN
        let message = makePendingMessage()
        message.serverTimestamp = Date(timeIntervalSinceNow: -ZMClientMessage.maxPendingDuration - 1)
        message.markAsSent()

        // WHEN
        message.textMessageData?.editText("hi", mentions: [], fetchLinkPreview: false)

        // THEN
        XCTAssertTrue(message.staysPendingWhileOffline)
        XCTAssertTrue(message.isEditableInPlace)
    }

    func testThatPendingEditIsNotEditableInPlace_AfterMaxPendingDuration() {
        // GIVEN
        let message = makePendingMessage()
        message.markAsSent()
        message.textMessageData?.editText("hi", mentions: [], fetchLinkPreview: false)

        // WHEN
        message.updatedTimestamp = Date(timeIntervalSinceNow: -ZMClientMessage.maxPendingDuration - 1)

        // THEN
        XCTAssertFalse(message.staysPendingWhileOffline)
        XCTAssertFalse(message.isEditableInPlace)
    }

    func testThatResendingFailedEditKeepsServerTimestampAndStartsANewPendingPeriod() {
        // GIVEN
        let message = makePendingMessage()
        let serverTimestamp = Date(timeIntervalSinceNow: -ZMClientMessage.maxPendingDuration - 1)
        message.serverTimestamp = serverTimestamp
        message.markAsSent()
        message.textMessageData?.editText("hi", mentions: [], fetchLinkPreview: false)
        message.updatedTimestamp = Date(timeIntervalSinceNow: -ZMClientMessage.maxPendingDuration - 1)
        message.expire(withReason: .timeout)
        let timeBeforeResend = Date()

        // WHEN
        message.resend()

        // THEN
        XCTAssertEqual(message.serverTimestamp, serverTimestamp)
        XCTAssertGreaterThanOrEqual(message.updatedTimestamp!, timeBeforeResend)
        XCTAssertTrue(message.staysPendingWhileOffline)
    }

    func testThatItReplacesPendingTextKeepingNonceWithoutEditedMarker() {
        // GIVEN
        let message = makePendingMessage()
        let nonce = message.nonce

        // WHEN
        let didReplace = message.replacePendingText(
            with: message.makePendingText("good bye", mentions: []),
            fetchLinkPreview: false
        )

        // THEN
        XCTAssertTrue(didReplace)
        XCTAssertEqual(message.textMessageData?.messageText, "good bye")
        XCTAssertEqual(message.nonce, nonce)
        XCTAssertEqual(message.underlyingMessage?.messageID, nonce?.transportString())
        XCTAssertNil(message.updatedTimestamp)
        guard case .text = message.underlyingMessage?.content else {
            return XCTFail("expected text content")
        }
    }

    func testThatItKeepsQuote_WhenReplacingPendingText() {
        // GIVEN
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID.create()
        let quotedMessage = try! conversation.appendText(content: "Let's grab some lunch") as! ZMClientMessage
        let message = try! conversation.appendText(content: "Yes!", replyingTo: quotedMessage) as! ZMClientMessage

        // WHEN
        message.replacePendingText(with: message.makePendingText("Sure!", mentions: []), fetchLinkPreview: false)

        // THEN
        XCTAssertTrue(message.hasQuote)
    }

    func testThatItReplacesPendingEditKeepingEditNonceAndOriginalMessage() {
        // GIVEN
        let message = makePendingMessage()
        let originalNonce = message.nonce
        message.markAsSent()
        message.textMessageData?.editText("hi", mentions: [], fetchLinkPreview: false)
        let editNonce = message.nonce
        XCTAssertNotEqual(editNonce, originalNonce)
        XCTAssertTrue(message.isEditableInPlace)

        // WHEN
        let didReplace = message.replacePendingText(
            with: message.makePendingText("good bye", mentions: []),
            fetchLinkPreview: false
        )

        // THEN
        XCTAssertTrue(didReplace)
        XCTAssertEqual(message.textMessageData?.messageText, "good bye")
        XCTAssertEqual(message.nonce, editNonce)
        guard case let .edited(messageEdit) = message.underlyingMessage?.content else {
            return XCTFail("expected edit content")
        }
        XCTAssertEqual(messageEdit.replacingMessageID, originalNonce?.transportString())
    }

    func testThatItDoesNotReplacePendingText_AfterSendAttemptStarted() {
        // GIVEN
        let message = makePendingMessage()
        message.sendAttemptStarted = true

        // WHEN
        let didReplace = message.replacePendingText(
            with: message.makePendingText("good bye", mentions: []),
            fetchLinkPreview: false
        )

        // THEN
        XCTAssertFalse(didReplace)
        XCTAssertEqual(message.textMessageData?.messageText, "hello")
    }

    func testThatEditingResetsSendAttemptStarted() {
        // GIVEN
        let message = makePendingMessage()
        message.sendAttemptStarted = true
        message.markAsSent()

        // WHEN
        message.textMessageData?.editText("good bye", mentions: [], fetchLinkPreview: false)

        // THEN
        XCTAssertFalse(message.sendAttemptStarted)
    }

    // MARK: - Deleting

    func testThatPendingMessageCanBeDeleted() {
        let message = makePendingMessage()
        XCTAssertEqual(message.deliveryState, .pending)
        XCTAssertTrue(message.isDeletableWhilePending)
        XCTAssertTrue(message.canBeDeleted)
    }

    func testThatPendingMessageCanNotBeDeleted_WhenFlagIsDisabled() {
        DeveloperFlag.offlinePendingMessages.enable(false)
        let message = makePendingMessage()
        XCTAssertFalse(message.isDeletableWhilePending)
        XCTAssertFalse(message.canBeDeleted)
    }

    func testThatPendingMessageCanNotBeDeleted_AfterSendAttemptStarted() {
        // GIVEN
        let message = makePendingMessage()
        message.sendAttemptStarted = true

        // THEN
        XCTAssertFalse(message.canBeDeleted)
        XCTAssertFalse(message.deletePendingMessage())
        XCTAssertFalse(message.isDeleted)
    }

    func testThatPendingEditCanNotBeDeletedWithoutSendingADelete() {
        // GIVEN
        let message = makePendingMessage()
        message.markAsSent()
        message.textMessageData?.editText("hi", mentions: [], fetchLinkPreview: false)

        // THEN
        XCTAssertTrue(message.isEditableInPlace)
        XCTAssertFalse(message.isDeletableWhilePending)
        XCTAssertFalse(message.deletePendingMessage())
    }

    func testThatItDeletesPendingMessageWithoutSendingADelete() {
        // GIVEN
        let message = makePendingMessage()
        let conversation = message.conversation!
        uiMOC.saveOrRollback()
        let messageCount = conversation.allMessages.count

        // WHEN
        let didDelete = message.deletePendingMessage()
        uiMOC.saveOrRollback()

        // THEN
        XCTAssertTrue(didDelete)
        XCTAssertTrue(message.isZombieObject)
        XCTAssertEqual(conversation.allMessages.count, messageCount - 1)
        XCTAssertEqual(conversation.hiddenMessages.count, 0)
    }
}

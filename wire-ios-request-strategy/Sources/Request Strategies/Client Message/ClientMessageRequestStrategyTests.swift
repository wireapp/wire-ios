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
import WireSystem
import WireTransport
import WireUtilities
import XCTest

@testable import WireDataModelSupport
@testable import WireRequestStrategy
@testable import WireRequestStrategySupport

class ClientMessageRequestStrategyTests: MessagingTestBase {

    var localNotificationDispatcher: MockPushMessageHandler!
    var sut: ClientMessageRequestStrategy!
    var mockAttachmentsDetector: MockAttachmentDetector!
    var mockMessageSender: MockMessageSenderInterface!
    var mockReachability: MockReachabilityProvider!
    var apiVersion: APIVersion! {
        didSet {
            BackendInfo.apiVersion = apiVersion
        }
    }

    override func setUp() {
        super.setUp()

        syncMOC.performAndWait { [self] in
            localNotificationDispatcher = MockPushMessageHandler()
            mockAttachmentsDetector = MockAttachmentDetector()
            mockMessageSender = MockMessageSenderInterface()
            mockReachability = MockReachabilityProvider()
            LinkAttachmentDetectorHelper.setTest_debug_linkAttachmentDetector(mockAttachmentsDetector)
            makeSut()
        }

        apiVersion = .v0

    }

    override func tearDown() {
        localNotificationDispatcher = nil
        mockAttachmentsDetector = nil
        LinkAttachmentDetectorHelper.tearDown()
        mockReachability = nil
        sut = nil
        DeveloperFlag.storage = .standard

        super.tearDown()
    }

    func makeSut(hasMLSClient: Bool = false) {
        if hasMLSClient {
            selfClient?.mlsPublicKeys = .init(ed25519: "key")
            selfClient?.needsToUploadMLSPublicKeys = false
        }

        sut = ClientMessageRequestStrategy(
            context: syncMOC,
            localNotificationDispatcher: localNotificationDispatcher,
            messageSender: mockMessageSender,
            reachability: mockReachability
        )
    }

    func enableOfflinePendingMessages() {
        DeveloperFlag.storage = .temporary()
        DeveloperFlag.offlinePendingMessages.enable(true)
    }

    func makeTryAgainLaterError() -> any Error {
        let response = ZMTransportResponse(
            transportSessionError: NSError.tryAgainLaterError(),
            apiVersion: APIVersion.v0.rawValue
        )
        return MessageSendError.failed(NetworkError.errorDecodingResponse(response))
    }

    /// Inserts the message as the inserted object sync would and returns an expectation for its completion.
    func insert(_ message: ZMClientMessage, isFresh: Bool) -> XCTestExpectation {
        let didComplete = XCTestExpectation(description: "didComplete")
        sut.insert(object: message, isFresh: isFresh, completion: {
            didComplete.fulfill()
        })
        return didComplete
    }

    /// Makes a conversation secure
    func set(conversation: ZMConversation, securityLevel: ZMConversationSecurityLevel) {
        conversation.setValue(NSNumber(value: securityLevel.rawValue), forKey: #keyPath(ZMConversation.securityLevel))
        if conversation.securityLevel != securityLevel {
            fatalError()
        }
    }

}

// MARK: - Request generation

extension ClientMessageRequestStrategyTests {

    func testThatItDoesSendProteusMessageInVisibleConversation() {
        let didSend = XCTestExpectation(description: "message sent")

        syncMOC.performGroupedAndWait {

            // GIVEN
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in didSend.fulfill() }
            let text = "Lorem ipsum"
            let message = try! self.groupConversation.appendText(content: text) as! ZMClientMessage
            self.syncMOC.saveOrRollback()

            // WHEN
            self.sut.contextChangeTrackers.forEach { $0.objectsDidChange(Set([message])) }
        }
        wait(for: [didSend], timeout: 5)
        XCTAssertEqual(1, mockMessageSender.sendMessageMessage_Invocations.count)
    }

    func testThatItDoesSendProteusMessageInHiddenConversation() {
        let didSend = XCTestExpectation(description: "message sent")

        syncMOC.performGroupedAndWait {

            // GIVEN
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in didSend.fulfill() }
            let text = "Lorem ipsum"
            let message = try! self.groupConversation.appendText(content: text) as! ZMClientMessage
            message.visibleInConversation = nil
            message.hiddenInConversation = groupConversation
            self.syncMOC.saveOrRollback()

            // WHEN
            self.sut.contextChangeTrackers.forEach { $0.objectsDidChange(Set([message])) }
        }
        wait(for: [didSend], timeout: 5)
        XCTAssertEqual(1, mockMessageSender.sendMessageMessage_Invocations.count)
    }

    func testThatItDoesNotSendMLSMessageWhenMLSFeatureDisabled() {

        syncMOC.performGroupedAndWait {

            // GIVEN
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            let text = "Lorem ipsum"
            let message = try! self.groupConversation.appendText(content: text) as! ZMClientMessage
            message.conversation?.messageProtocol = .mls
            self.syncMOC.saveOrRollback()

            // WHEN
            self.sut.contextChangeTrackers.forEach { $0.objectsDidChange(Set([message])) }

            XCTAssertEqual(0, self.mockMessageSender.sendMessageMessage_Invocations.count)
        }
    }

    func testThatItDoesSendMLSMessageWhenMLSFeatureEnabled() {
        let didSend = XCTestExpectation(description: "message sent")

        syncMOC.performGroupedAndWait {

            // GIVEN

            makeSut(hasMLSClient: true)
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in didSend.fulfill() }
            let text = "Lorem ipsum"
            let message = try! self.groupConversation.appendText(content: text) as! ZMClientMessage
            message.conversation?.messageProtocol = .mls
            self.syncMOC.saveOrRollback()

            // WHEN
            self.sut.contextChangeTrackers.forEach { $0.objectsDidChange(Set([message])) }
        }
        wait(for: [didSend], timeout: 5)
        XCTAssertEqual(1, mockMessageSender.sendMessageMessage_Invocations.count)
    }

    func testThatItDoesNotSendMessageIfSenderIsNotSelfUser() {

        syncMOC.performGroupedAndWait {

            // GIVEN
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            let text = "Lorem ipsum"
            let message = try! self.groupConversation.appendText(content: text) as! ZMClientMessage
            message.sender = self.otherUser
            self.syncMOC.saveOrRollback()

            // WHEN
            self.sut.contextChangeTrackers.forEach { $0.objectsDidChange(Set([message])) }

            // THEN
            XCTAssertEqual(0, self.mockMessageSender.sendMessageMessage_Invocations.count)
        }
    }

    func testThatItNotifiesAttachmentPrepocessorOfChanges() {
        syncMOC.performGroupedAndWait {
            // GIVEN
            let text = String(repeating: "Hi", count: 100_000)
            let message = try! self.groupConversation.appendText(content: text) as! ZMClientMessage

            // WHEN
            self.syncMOC.saveOrRollback()
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            self.sut.contextChangeTrackers.forEach { $0.objectsDidChange(Set([message])) }

            // THEN
            XCTAssertEqual(self.mockAttachmentsDetector.downloadCount, 1)
        }
    }

    func testThatItDeletesTheConfirmationMessageWhenSentSuccessfully() {

        // GIVEN
        var confirmationMessage: ZMMessage!
        syncMOC.performGroupedAndWait {

            confirmationMessage = try! self.oneToOneConversation
                .appendClientMessage(with: GenericMessage(content: Confirmation(
                    messageId: UUID(),
                    type: .delivered
                )))
            self.syncMOC.saveOrRollback()
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }

            // WHEN
            self.sut.contextChangeTrackers.forEach { $0.objectsDidChange(Set([confirmationMessage])) }
        }
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))

        // THEN
        syncMOC.performGroupedAndWait {
            XCTAssertTrue(confirmationMessage.isZombieObject)
        }
    }

    func testThatItNotifiesWhenMessageCannotBeSent_MissingLegalholdConsent() {

        // GIVEN
        var confirmationMessage: ZMMessage!
        var token: Any?
        let response = ZMTransportResponse(
            payload: nil,
            httpStatus: 403,
            transportSessionError: nil,
            apiVersion: apiVersion.rawValue
        )
        let missingLegalholdConsentFailure = Payload.ResponseFailure(
            code: 403,
            label: .missingLegalholdConsent,
            message: "",
            data: nil
        )
        let failure = NetworkError.invalidRequestError(missingLegalholdConsentFailure, response)
        syncMOC.performGroupedAndWait {

            confirmationMessage = try! self.oneToOneConversation
                .appendClientMessage(with: GenericMessage(content: Confirmation(
                    messageId: UUID(),
                    type: .delivered
                )))
            self.syncMOC.saveOrRollback()
            self.mockMessageSender.sendMessageMessage_MockError = failure

            // WHEN
            self.sut.contextChangeTrackers.forEach { $0.objectsDidChange(Set([confirmationMessage])) }

            let expectation = self.customExpectation(description: "Notification fired")
            token = NotificationInContext.addObserver(
                name: ZMConversation.failedToSendMessageNotificationName,
                context: self.uiMOC.notificationContext,
                object: nil
            ) { _ in
                expectation.fulfill()
            }
        }
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))

        // THEN
        withExtendedLifetime(token) {
            XCTAssertTrue(self.waitForCustomExpectations(withTimeout: 0.5))
        }
    }

    func testThatItExpiresStaleMessage() {
        syncMOC.performGroupedAndWait {
            // GIVEN
            makeSut(hasMLSClient: true)
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            let text = "Lorem ipsum"
            let message = try! self.groupConversation.appendText(content: text) as! ZMClientMessage
            self.syncMOC.saveOrRollback()
            XCTAssertFalse(message.isExpired)

            // WHEN
            let didComplete = XCTestExpectation(description: "didComplete")
            self.sut.insert(object: message, isFresh: false, completion: {
                didComplete.fulfill()
            })

            wait(for: [didComplete])
            XCTAssertTrue(message.isExpired)
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 0)
        }
    }
}

// MARK: - Offline pending messages

extension ClientMessageRequestStrategyTests {

    func testThatItSendsStaleMessage_OfflinePendingMessages() {
        // GIVEN
        enableOfflinePendingMessages()
        var message: ZMClientMessage!
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            self.syncMOC.saveOrRollback()

            // WHEN
            didComplete = self.insert(message, isFresh: false)
        }
        wait(for: [didComplete], timeout: 5)

        // THEN
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 1)
            XCTAssertFalse(message.isExpired)
            XCTAssertTrue(message.delivered)
        }
    }

    func testThatItExpiresStaleEphemeralMessage_OfflinePendingMessages() {
        syncMOC.performAndWait {
            // GIVEN
            self.enableOfflinePendingMessages()
            self.groupConversation.setMessageDestructionTimeoutValue(.tenSeconds, for: .selfUser)
            let message = try! self.groupConversation.appendText(content: "Lorem ipsum") as! ZMClientMessage
            self.syncMOC.saveOrRollback()
            XCTAssertTrue(message.isEphemeral)

            // WHEN
            let didComplete = self.insert(message, isFresh: false)

            // THEN
            self.wait(for: [didComplete], timeout: 5)
            XCTAssertTrue(message.isExpired)
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 0)
        }
    }

    func testThatItWaitsForNetworkBeforeSending_OfflinePendingMessages() {
        // GIVEN
        enableOfflinePendingMessages()
        mockReachability.mayBeReachable = false
        var message: ZMClientMessage!
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            self.syncMOC.saveOrRollback()

            // WHEN
            didComplete = self.insert(message, isFresh: true)
        }
        XCTAssertTrue(mockReachability.waitForObserver())
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 0)
        }
        mockReachability.setMayBeReachable(true)
        wait(for: [didComplete], timeout: 5)

        // THEN
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 1)
            XCTAssertFalse(message.isExpired)
            XCTAssertTrue(message.delivered)
        }
    }

    func testThatItMarksSendAttemptBeforeSending_OfflinePendingMessages() {
        // GIVEN
        enableOfflinePendingMessages()
        var message: ZMClientMessage!
        var wasMarkedWhenSending: Bool?
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in
                wasMarkedWhenSending = await self.syncMOC.perform { message.sendAttemptStarted }
            }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            self.syncMOC.saveOrRollback()
            XCTAssertFalse(message.sendAttemptStarted)

            // WHEN
            didComplete = self.insert(message, isFresh: true)
        }
        wait(for: [didComplete], timeout: 5)

        // THEN
        XCTAssertEqual(wasMarkedWhenSending, true)
    }

    func testThatItDoesNotSendWhenSendAttemptCannotBePersisted_OfflinePendingMessages() {
        enableOfflinePendingMessages()
        verifyThatItDoesNotSendWhenSendAttemptCannotBePersisted()
    }

    func testThatItDoesNotSendWhenSendAttemptCannotBePersisted() {
        DeveloperFlag.storage = .temporary()
        DeveloperFlag.offlinePendingMessages.enable(false)
        verifyThatItDoesNotSendWhenSendAttemptCannotBePersisted()
    }

    func testThatItDoesNotSendWhenUnsavedSendAttemptCannotBePersisted_OfflinePendingMessages() {
        // GIVEN: a saved message whose marker is false on disk but true in memory, e.g. because the link preview
        // strategy set it and hasn't saved it yet, and a context that fails to save.
        enableOfflinePendingMessages()
        var message: ZMClientMessage!
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            self.syncMOC.saveOrRollback()
            message.sendAttemptStarted = true
            XCTAssertEqual(
                message.committedValues(forKeys: ["sendAttemptStarted"])["sendAttemptStarted"] as? Bool,
                false
            )
            self.syncMOC.enableForceRollback()

            // WHEN
            didComplete = self.insert(message, isFresh: true)
        }
        wait(for: [didComplete], timeout: 5)
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 5))

        // THEN
        syncMOC.performAndWait {
            self.syncMOC.disableForceRollback()
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 0)
            XCTAssertFalse(message.delivered)
            XCTAssertEqual(self.localNotificationDispatcher.failedToSend.map(\.objectID), [message.objectID])
        }
    }

    func verifyThatItDoesNotSendWhenSendAttemptCannotBePersisted(
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // GIVEN: a saved, undelivered message and a context that fails to save.
        var message: ZMClientMessage!
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            self.syncMOC.saveOrRollback()
            self.syncMOC.enableForceRollback()

            // WHEN
            didComplete = self.insert(message, isFresh: true)
        }
        wait(for: [didComplete], timeout: 5)
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 5), file: file, line: line)

        // THEN: the text isn't sent while it could be replaced in place, and the message fails instead.
        syncMOC.performAndWait {
            self.syncMOC.disableForceRollback()
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 0, file: file, line: line)
            XCTAssertFalse(message.delivered, file: file, line: line)
            XCTAssertEqual(
                self.localNotificationDispatcher.failedToSend.map(\.objectID),
                [message.objectID],
                file: file,
                line: line
            )
        }
    }

    func testThatRetryAfterEnablingOfflinePendingMessagesCannotReplacePreviouslySentText() {
        // GIVEN: the recipient may receive the message while the feature is disabled,
        // but the acknowledgement is lost.
        DeveloperFlag.storage = .temporary()
        DeveloperFlag.offlinePendingMessages.enable(false)
        let failure = makeTryAgainLaterError()
        var message: ZMClientMessage!
        var nonce: UUID?
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in
                await self.syncMOC.perform {
                    XCTAssertTrue(message.sendAttemptStarted)
                    XCTAssertEqual(
                        message.committedValues(forKeys: ["sendAttemptStarted"])["sendAttemptStarted"] as? Bool,
                        true
                    )
                }
                throw failure
            }
            message = try! self.groupConversation.appendText(content: "Original text") as? ZMClientMessage
            nonce = message.nonce
            self.syncMOC.saveOrRollback()
            didComplete = self.insert(message, isFresh: true)
        }
        wait(for: [didComplete], timeout: 5)

        // WHEN: enable the feature and retry while offline.
        DeveloperFlag.offlinePendingMessages.enable(true)
        mockReachability.mayBeReachable = false
        syncMOC.performAndWait {
            XCTAssertTrue(message.isExpired)
            message.resend()
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            didComplete = self.insert(message, isFresh: true)
        }
        XCTAssertTrue(mockReachability.waitForObserver())

        // THEN: the existing nonce must keep its original content.
        syncMOC.performAndWait {
            XCTAssertFalse(message.isEditableInPlace)
            XCTAssertFalse(message.replacePendingText(
                with: message.makePendingText("Changed text", mentions: []),
                fetchLinkPreview: false
            ))
            XCTAssertEqual(message.textMessageData?.messageText, "Original text")
            XCTAssertEqual(message.nonce, nonce)
        }
        mockReachability.setMayBeReachable(true)
        wait(for: [didComplete], timeout: 5)
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 2)
            XCTAssertTrue(message.delivered)
            XCTAssertEqual(message.nonce, nonce)
            XCTAssertEqual(message.textMessageData?.messageText, "Original text")
        }
    }

    func testThatItResendsWithSameNonceAfterGoingOffline_OfflinePendingMessages() {
        // GIVEN
        enableOfflinePendingMessages()
        let tryAgainLater = makeTryAgainLaterError()
        var message: ZMClientMessage!
        var nonce: UUID?
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            // The first attempt fails because the network goes away, the second one succeeds.
            self.mockMessageSender.sendMessageMessage_MockMethod = { [mockReachability] _ in
                if self.mockMessageSender.sendMessageMessage_Invocations.count == 1 {
                    mockReachability?.mayBeReachable = false
                    throw tryAgainLater
                }
            }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            nonce = message.nonce
            self.syncMOC.saveOrRollback()

            // WHEN
            didComplete = self.insert(message, isFresh: true)
        }
        XCTAssertTrue(mockReachability.waitForObserver())
        mockReachability.setMayBeReachable(true)
        wait(for: [didComplete], timeout: 5)

        // THEN
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 2)
            XCTAssertEqual(message.nonce, nonce)
            XCTAssertFalse(message.isExpired)
            XCTAssertNil(message.expirationDate)
            XCTAssertTrue(message.delivered)
            XCTAssertTrue(self.localNotificationDispatcher.failedToSend.isEmpty)
        }
    }

    func testThatItRetriesExpiredRequestAfterReconnecting_OfflinePendingMessages() {
        assertRetriesExpiredRequestAfterReconnecting(wrapped: false)
    }

    func testThatItRetriesWrappedExpiredRequestAfterReconnecting_OfflinePendingMessages() {
        assertRetriesExpiredRequestAfterReconnecting(wrapped: true)
    }

    private func assertRetriesExpiredRequestAfterReconnecting(wrapped: Bool) {
        // GIVEN
        enableOfflinePendingMessages()
        let didQueueOffline = XCTestExpectation(description: "request queued offline")
        var reconnect: CheckedContinuation<Void, Never>!
        var message: ZMClientMessage!
        var nonce: UUID?
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { [mockReachability] _ in
                if self.mockMessageSender.sendMessageMessage_Invocations.count == 1 {
                    // Connectivity disappears after the strategy's initial reachability check.
                    mockReachability?.mayBeReachable = false
                    await withCheckedContinuation {
                        reconnect = $0
                        didQueueOffline.fulfill()
                    }
                    // Simulate the queued request having passed its deadline while offline.
                    // The transport reports expiration only after connectivity has returned.
                    let response = ZMTransportResponse(
                        transportSessionError: NSError.requestExpiredError(),
                        apiVersion: APIVersion.v0.rawValue
                    )
                    XCTAssertEqual(response.result, .expired)
                    XCTAssertTrue(mockReachability?.mayBeReachable == true)
                    let error = NetworkError.errorDecodingResponse(response)
                    if wrapped {
                        throw MessageSendError.failed(error)
                    }
                    throw error
                }
            }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            nonce = message.nonce
            self.syncMOC.saveOrRollback()

            // WHEN
            didComplete = self.insert(message, isFresh: true)
        }
        wait(for: [didQueueOffline], timeout: 5)
        syncMOC.performAndWait {
            XCTAssertFalse(message.isExpired)
            XCTAssertFalse(message.delivered)
        }
        mockReachability.setMayBeReachable(true)
        reconnect.resume()
        wait(for: [didComplete], timeout: 5)

        // THEN
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 2)
            XCTAssertEqual(message.nonce, nonce)
            XCTAssertEqual(message.textMessageData?.messageText, "Lorem ipsum")
            XCTAssertFalse(message.isExpired)
            XCTAssertNil(message.expirationDate)
            XCTAssertTrue(message.delivered)
            XCTAssertTrue(self.localNotificationDispatcher.failedToSend.isEmpty)
        }
    }

    func testThatItExpiresMessageAfterPermanentFailureWhileOnline_OfflinePendingMessages() {
        // GIVEN
        enableOfflinePendingMessages()
        var message: ZMClientMessage!
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockError = MessageSendError.missingQualifiedID
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            self.syncMOC.saveOrRollback()

            // WHEN
            didComplete = self.insert(message, isFresh: true)
        }
        wait(for: [didComplete], timeout: 5)

        // THEN
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 1)
            XCTAssertTrue(message.isExpired)
        }
    }

    func testThatItDoesNotSendMessageDeletedWhileWaiting_OfflinePendingMessages() {
        // GIVEN
        enableOfflinePendingMessages()
        mockReachability.mayBeReachable = false
        var message: ZMClientMessage!
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            self.syncMOC.saveOrRollback()
            didComplete = self.insert(message, isFresh: true)
        }
        XCTAssertTrue(mockReachability.waitForObserver())

        // WHEN
        syncMOC.performAndWait {
            ZMMessage.deleteForEveryone(message)
            self.syncMOC.saveOrRollback()
        }
        mockReachability.setMayBeReachable(true)
        wait(for: [didComplete], timeout: 5)

        // THEN
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 0)
            XCTAssertFalse(message.isExpired)
        }
    }

    func testThatItStopsWaitingForNetworkWhenTornDown_OfflinePendingMessages() {
        // GIVEN
        enableOfflinePendingMessages()
        mockReachability.mayBeReachable = false
        var message: ZMClientMessage!
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            self.syncMOC.saveOrRollback()
            didComplete = self.insert(message, isFresh: true)
        }
        XCTAssertTrue(mockReachability.waitForObserver())

        // WHEN
        sut.tearDown()
        XCTAssertTrue(mockReachability.waitForObserver(toBeRemoved: true))
        mockReachability.setMayBeReachable(true)

        // THEN
        didComplete.isInverted = true
        wait(for: [didComplete], timeout: 0.5)
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 0)
            XCTAssertFalse(message.isExpired)
        }
    }

    func testThatItExpiresStaleMessageAfterMaxPendingDuration_OfflinePendingMessages() {
        // GIVEN
        enableOfflinePendingMessages()
        var message: ZMClientMessage!
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            message.serverTimestamp = Date(timeIntervalSinceNow: -ZMClientMessage.maxPendingDuration - 1)
            self.syncMOC.saveOrRollback()
        }
        let requestAvailable = expectation(forNotification: .requestAvailableNotification, object: nil)

        // WHEN
        syncMOC.performAndWait {
            didComplete = self.insert(message, isFresh: false)
        }
        wait(for: [didComplete, requestAvailable], timeout: 5)

        // THEN
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 0)
            XCTAssertTrue(message.isExpired)
        }
    }

    func testThatItExpiresMessageWhenMaxPendingDurationPassesWhileWaitingForNetwork_OfflinePendingMessages() {
        // GIVEN
        enableOfflinePendingMessages()
        mockReachability.mayBeReachable = false
        var message: ZMClientMessage!
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            message.serverTimestamp = Date(timeIntervalSinceNow: -ZMClientMessage.maxPendingDuration + 1)
            self.syncMOC.saveOrRollback()
        }
        let requestAvailable = expectation(forNotification: .requestAvailableNotification, object: nil)

        // WHEN
        syncMOC.performAndWait {
            didComplete = self.insert(message, isFresh: true)
        }
        XCTAssertTrue(mockReachability.waitForObserver())
        wait(for: [didComplete, requestAvailable], timeout: 5)

        // THEN
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 0)
            XCTAssertTrue(message.isExpired)
            XCTAssertEqual(message.expirationReason, .timeout)
            XCTAssertEqual(self.localNotificationDispatcher.failedToSend.count, 1)
        }
        XCTAssertTrue(mockReachability.waitForObserver(toBeRemoved: true))
    }

    func testThatItWaitsForNetworkAgainAfterRetryingMessageOlderThanMaxPendingDuration_OfflinePendingMessages() {
        // GIVEN
        enableOfflinePendingMessages()
        mockReachability.mayBeReachable = false
        var message: ZMClientMessage!
        var didComplete: XCTestExpectation!
        syncMOC.performAndWait {
            self.mockMessageSender.sendMessageMessage_MockMethod = { _ in }
            message = try! self.groupConversation.appendText(content: "Lorem ipsum") as? ZMClientMessage
            message.serverTimestamp = Date(timeIntervalSinceNow: -ZMClientMessage.maxPendingDuration - 1)
            message.expire(withReason: .timeout)
            self.syncMOC.saveOrRollback()

            // WHEN
            message.resend()
            self.syncMOC.saveOrRollback()
            didComplete = self.insert(message, isFresh: true)
        }
        XCTAssertTrue(mockReachability.waitForObserver())
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 0)
            XCTAssertFalse(message.isExpired)
        }
        mockReachability.setMayBeReachable(true)
        wait(for: [didComplete], timeout: 5)

        // THEN
        syncMOC.performAndWait {
            XCTAssertEqual(self.mockMessageSender.sendMessageMessage_Invocations.count, 1)
            XCTAssertFalse(message.isExpired)
            XCTAssertTrue(message.delivered)
        }
    }
}

// MARK: - Helpers

final class MockReachabilityProvider: NSObject, ReachabilityProvider {

    private let lock = NSLock()
    private var observers: [UUID: ReachabilityObserverBlock] = [:]
    private var _mayBeReachable = true

    var mayBeReachable: Bool {
        get { lock.withLock { _mayBeReachable } }
        set { lock.withLock { _mayBeReachable = newValue } }
    }

    var oldMayBeReachable = true

    func add(_ observer: ZMReachabilityObserver, queue: OperationQueue?) -> Any {
        NSObject()
    }

    func addReachabilityObserver(on queue: OperationQueue?, block: @escaping ReachabilityObserverBlock) -> Any {
        let id = UUID()
        lock.withLock { observers[id] = block }
        return Token { [weak self] in
            self?.lock.withLock { _ = self?.observers.removeValue(forKey: id) }
        }
    }

    /// Waits until the sut observes reachability, i.e. waits for the network, or until it stopped observing.
    func waitForObserver(toBeRemoved: Bool = false, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if lock.withLock({ observers.isEmpty == toBeRemoved }) {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        return false
    }

    func setMayBeReachable(_ value: Bool) {
        mayBeReachable = value
        let observers = lock.withLock {
            let observers = self.observers.values
            self.observers.removeAll()
            return observers
        }
        observers.forEach { $0(self) }
    }

    /// Removes the observer when released, like the real token.
    private final class Token {
        let onRelease: () -> Void
        init(onRelease: @escaping () -> Void) { self.onRelease = onRelease }
        deinit { onRelease() }
    }
}

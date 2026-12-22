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

import WireDataModelSupport
import WireMockTransport
import enum WireNetwork.MeetingsAPIError
import WireRequestStrategy
import XCTest
@testable import WireSyncEngine

final class DeepLinkURLActionProcessorTests: DatabaseTest {

    var presentationDelegate: MockPresentationDelegate!
    var sut: WireSyncEngine.DeepLinkURLActionProcessor!
    var mockTransportSession: MockTransportSession!
    var mockEventProcessor: MockLegacyConversationEventProcessorProtocol!

    override func setUp() {
        super.setUp()

        mockTransportSession = MockTransportSession(dispatchGroup: dispatchGroup)
        mockEventProcessor = MockLegacyConversationEventProcessorProtocol()
        mockEventProcessor.processConversationEvents_MockMethod = { _ in }
        presentationDelegate = MockPresentationDelegate()

        sut = WireSyncEngine.DeepLinkURLActionProcessor(
            contextProvider: coreDataStack!,
            transportSession: mockTransportSession,
            eventProcessor: mockEventProcessor,
            metadata: .mock()
        )
    }

    override func tearDown() {
        sut = nil

        presentationDelegate = nil
        mockTransportSession = nil
        mockEventProcessor = nil

        super.tearDown()
    }

    // MARK: Tests

    func testThatItAsksForConversationToBeShown() {
        // GIVEN
        let conversationId = UUID()
        let action: URLAction = .openConversation(id: conversationId)
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = conversationId

        // WHEN
        sut.process(urlAction: action, delegate: presentationDelegate)

        // THEN
        XCTAssertEqual(presentationDelegate.showConversationCalls.count, 1)
        XCTAssertEqual(presentationDelegate.showConversationCalls.first, conversation)
    }

    func testThatItReportsTheActionAsFailed_WhenTheConversationDoesntExist() {
        // GIVEN
        let conversationId = UUID()
        let action: URLAction = .openConversation(id: conversationId)

        // WHEN
        sut.process(urlAction: action, delegate: presentationDelegate)

        // THEN
        XCTAssertEqual(presentationDelegate.failedToPerformActionCalls.count, 1)
        XCTAssertEqual(presentationDelegate.failedToPerformActionCalls.first?.0, action)
        XCTAssertEqual(
            presentationDelegate.failedToPerformActionCalls.first?.1 as? DeepLinkRequestError,
            .invalidConversationLink
        )
    }

    func testThatItAsksToShowUserProfile_WhenUserIsKnown() {
        // GIVEN
        let userId = UUID()
        let action: URLAction = .openUserProfile(id: userId, domain: nil)
        let user = ZMUser.insertNewObject(in: uiMOC)
        user.remoteIdentifier = userId

        // WHEN
        sut.process(urlAction: action, delegate: presentationDelegate)

        // THEN
        XCTAssertEqual(presentationDelegate.showUserProfileCalls.count, 1)
        XCTAssertEqual(presentationDelegate.showUserProfileCalls.first as? ZMUser, user)
    }

    func testThatItAsksToShowConnectionRequest_WhenUserIsUnknown() {
        // GIVEN
        let userId = UUID()
        let action: URLAction = .openUserProfile(id: userId, domain: nil)

        // WHEN
        sut.process(urlAction: action, delegate: presentationDelegate)

        // THEN
        XCTAssertEqual(presentationDelegate.showConnectionRequestCalls.count, 1)
        XCTAssertEqual(presentationDelegate.showConnectionRequestCalls.first, userId)
    }

    func testThatItCompletesTheJoinConversationAction_WhenCodeIsValid() {
        // GIVEN
        let action: URLAction = .joinConversation(key: "test-key", code: "test-code")

        let expectation = XCTestExpectation(description: "wait for completedURLAction")
        presentationDelegate.completedURLActionCallsCompletion = {
            expectation.fulfill()
        }

        // WHEN
        sut.process(urlAction: action, delegate: presentationDelegate)

        self.wait(for: [expectation], timeout: 5)

        // THEN
        XCTAssertEqual(mockEventProcessor.processConversationEvents_Invocations.count, 1)
        XCTAssertEqual(
            mockEventProcessor.processConversationEvents_Invocations.first?.first?.type,
            .conversationMemberJoin
        )
        XCTAssertEqual(presentationDelegate.completedURLActionCalls.count, 1)
        XCTAssertEqual(presentationDelegate.completedURLActionCalls.first, action)
    }

    func testThatItJoinsTheConversation_WhenTheRemovedConversationIsStillKnownLocally() throws {
        // GIVEN
        let selfUser = ZMUser.selfUser(in: uiMOC)
        selfUser.remoteIdentifier = UUID()
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.conversationType = .group
        conversation.remoteIdentifier = UUID()
        conversation.isDeletedRemotely = true
        try uiMOC.save()
        XCTAssertFalse(conversation.isSelfAnActiveMember)

        let conversationID = try XCTUnwrap(conversation.remoteIdentifier).transportString()
        mockTransportSession.responseGeneratorBlock = { request in
            guard request.method == .get, request.path.contains("/conversations/join") else { return nil }
            return ZMTransportResponse(
                payload: ["id": conversationID, "name": "Test"] as ZMTransportData,
                httpStatus: 200,
                transportSessionError: nil,
                apiVersion: APIVersion.v0.rawValue
            )
        }

        let action: URLAction = .joinConversation(key: "test-key", code: "test-code")
        let expectation = XCTestExpectation(description: "wait for completedURLAction")
        presentationDelegate.completedURLActionCallsCompletion = {
            expectation.fulfill()
        }

        // WHEN
        sut.process(urlAction: action, delegate: presentationDelegate)

        wait(for: [expectation], timeout: 5)

        // THEN
        XCTAssertEqual(presentationDelegate.shouldPerformActionCalls, [action])
        XCTAssertEqual(
            mockEventProcessor.processConversationEvents_Invocations.first?.first?.type,
            .conversationMemberJoin
        )
        XCTAssertFalse(presentationDelegate.showConversationCalls.contains(conversation))
    }

    func testThatItShowsARemovedGroupAgain_WhenRejoiningThroughAGuestLink() throws {
        // GIVEN
        let conversation = try createRemovedGroupConversation(groupType: .group)

        // WHEN
        try joinThroughGuestLink(conversation, addsSelfUser: true)

        // THEN
        syncMOC.performAndWait {
            let syncConversation: ZMConversation? = ZMConversation.existingObject(
                for: conversation.objectID,
                in: syncMOC
            )
            XCTAssertEqual(syncConversation?.isDeletedRemotely, false)
        }
        XCTAssertEqual(presentationDelegate.showConversationCalls, [conversation])
    }

    func testThatItKeepsARemovedGroupHidden_WhenTheSelfUserIsNotAMemberAfterJoining() throws {
        // GIVEN
        let conversation = try createRemovedGroupConversation(groupType: .group)

        // WHEN
        try joinThroughGuestLink(conversation, addsSelfUser: false)

        // THEN
        syncMOC.performAndWait {
            let syncConversation: ZMConversation? = ZMConversation.existingObject(
                for: conversation.objectID,
                in: syncMOC
            )
            XCTAssertEqual(syncConversation?.isDeletedRemotely, true)
        }
    }

    func testThatItKeepsARemovedMeetingHidden_WhenRejoiningThroughAGuestLink() throws {
        // GIVEN
        let conversation = try createRemovedGroupConversation(groupType: .meeting)

        // WHEN
        try joinThroughGuestLink(conversation, addsSelfUser: true)

        // THEN
        syncMOC.performAndWait {
            let syncConversation: ZMConversation? = ZMConversation.existingObject(
                for: conversation.objectID,
                in: syncMOC
            )
            XCTAssertEqual(syncConversation?.isSelfAnActiveMember, true)
            XCTAssertEqual(syncConversation?.isDeletedRemotely, true)
        }
    }

    func testThatItReportsTheJoinConversationActionAsFailed_WhenCodeIsInvalid() {
        // GIVEN
        let action: URLAction = .joinConversation(key: "test-key", code: "wrong-code")

        // WHEN
        sut.process(urlAction: action, delegate: presentationDelegate)
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))

        // THEN
        XCTAssertEqual(presentationDelegate.failedToPerformActionCalls.count, 1)
        XCTAssertEqual(presentationDelegate.failedToPerformActionCalls.first?.0, action)
        XCTAssertEqual(
            presentationDelegate.failedToPerformActionCalls.first?.1 as? ConversationFetchError,
            ConversationFetchError.invalidCode
        )
    }

    func testThatMeetingJoinOpensMeetingsIncludingRepeatedJoin() throws {
        let id = QualifiedID(uuid: UUID(), domain: "wire.com")
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = id.uuid
        conversation.domain = id.domain
        conversation.conversationType = .group
        conversation.groupType = .meeting
        conversation.messageProtocol = .mls
        conversation.mlsGroupID = .random()
        let mlsService = MockMLSServiceInterface()
        mlsService.joinNewGroupWith_MockMethod = { _ in }
        syncMOC.performAndWait { syncMOC.mlsService = mlsService }
        let syncHandler = MockActionHandler<SyncConversationAction>(
            context: syncMOC.notificationContext,
            results: { _ in .success(()) }
        )
        var passwords: [String?] = []
        sut = DeepLinkURLActionProcessor(
            contextProvider: coreDataStack!,
            transportSession: mockTransportSession,
            eventProcessor: mockEventProcessor,
            metadata: .mock(),
            joinMeeting: { domain, key, code, password in
                XCTAssertEqual(domain, id.domain)
                XCTAssertEqual(key, "key")
                XCTAssertEqual(code, "code")
                passwords.append(password)
                if passwords.count == 1 { throw MeetingsAPIError.invalidMeetingPassword }
                return id
            }
        )
        let action = URLAction.joinMeeting(domain: id.domain, key: "key", code: "code")

        for status in [MLSGroupStatus.pendingJoin, .ready] {
            conversation.mlsStatus = status
            let completed = expectation(description: "meeting link completed")
            presentationDelegate.completedURLActionCallsCompletion = { completed.fulfill() }
            sut.process(urlAction: action, delegate: presentationDelegate)
            wait(for: [completed], timeout: 5)
        }

        XCTAssertEqual(passwords, [nil, "mockPassword12345678!3", nil])
        XCTAssertTrue(syncHandler.performedActions.isEmpty)
        XCTAssertEqual(mlsService.joinNewGroupWith_Invocations.count, 1)
        XCTAssertEqual(presentationDelegate.showMeetingsCalls, 2)
        XCTAssertTrue(presentationDelegate.showConversationCalls.isEmpty)
        XCTAssertTrue(presentationDelegate.failedToPerformActionCalls.isEmpty)
    }

    func testThatMeetingJoinOpensMeetingsForAllStoredGroupTypesIncludingRepeatedJoin() {
        let id = QualifiedID(uuid: UUID(), domain: "wire.com")
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = id.uuid
        conversation.domain = id.domain
        conversation.conversationType = .group
        sut = DeepLinkURLActionProcessor(
            contextProvider: coreDataStack!,
            transportSession: mockTransportSession,
            eventProcessor: mockEventProcessor,
            metadata: .mock(),
            joinMeeting: { _, _, _, _ in id }
        )
        let action = URLAction.joinMeeting(domain: id.domain, key: "key", code: "code")

        for type in [ConversationGroupType.none, .group, .meeting] {
            conversation.groupType = type
            for _ in 0 ..< 2 {
                let completed = expectation(description: "meeting link completed")
                presentationDelegate.completedURLActionCallsCompletion = { completed.fulfill() }
                sut.process(urlAction: action, delegate: presentationDelegate)
                wait(for: [completed], timeout: 5)
            }
        }

        XCTAssertEqual(presentationDelegate.showMeetingsCalls, 6)
        XCTAssertTrue(presentationDelegate.showConversationCalls.isEmpty)
        XCTAssertEqual(presentationDelegate.completedURLActionCalls, Array(repeating: action, count: 6))
        XCTAssertTrue(presentationDelegate.failedToPerformActionCalls.isEmpty)
    }

    func testThatMeetingJoinRetriesAnIncorrectPasswordWithoutReopeningTheLink() {
        let id = QualifiedID(uuid: UUID(), domain: "wire.com")
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = id.uuid
        conversation.domain = id.domain
        conversation.conversationType = .group
        let delegate = MockPresentationDelegate()
        delegate.passwordPromptResponse = "wrong"
        var passwords: [String?] = []
        sut = DeepLinkURLActionProcessor(
            contextProvider: coreDataStack!,
            transportSession: mockTransportSession,
            eventProcessor: mockEventProcessor,
            metadata: .mock(),
            joinMeeting: { domain, key, code, password in
                XCTAssertEqual(domain, id.domain)
                XCTAssertEqual(key, "key")
                XCTAssertEqual(code, "code")
                passwords.append(password)
                if password == "wrong" { delegate.passwordPromptResponse = "correct" }
                guard password == "correct" else { throw MeetingsAPIError.invalidMeetingPassword }
                return id
            }
        )
        let action = URLAction.joinMeeting(domain: id.domain, key: "key", code: "code")
        let completed = expectation(description: "meeting join completed")
        delegate.completedURLActionCallsCompletion = { completed.fulfill() }

        sut.process(urlAction: action, delegate: delegate)
        wait(for: [completed], timeout: 5)

        XCTAssertEqual(passwords, [nil, "wrong", "correct"])
        XCTAssertEqual(delegate.showPasswordPromptIsMeetingCalls, [true, true])
        XCTAssertEqual(delegate.showPasswordPromptIncorrectPasswordCalls, [false, true])
        XCTAssertTrue(delegate.failedToPerformActionCalls.isEmpty)
        XCTAssertEqual(delegate.completedURLActionCalls, [action])
        XCTAssertEqual(delegate.showMeetingsCalls, 1)
        XCTAssertTrue(delegate.showConversationCalls.isEmpty)
    }

    func testThatMeetingJoinCompletesWhenThePasswordPromptIsCancelledOrEmpty() {
        for response in [String?.none, ""] {
            presentationDelegate = MockPresentationDelegate()
            presentationDelegate.passwordPromptResponse = response
            var passwords: [String?] = []
            sut = DeepLinkURLActionProcessor(
                contextProvider: coreDataStack!,
                transportSession: mockTransportSession,
                eventProcessor: mockEventProcessor,
                metadata: .mock(),
                joinMeeting: { _, _, _, password in
                    passwords.append(password)
                    throw MeetingsAPIError.invalidMeetingPassword
                }
            )
            let action = URLAction.joinMeeting(domain: "wire.com", key: "key", code: "code")
            let completed = expectation(description: "cancelled password completed")
            presentationDelegate.completedURLActionCallsCompletion = { completed.fulfill() }

            sut.process(urlAction: action, delegate: presentationDelegate)
            wait(for: [completed], timeout: 5)

            XCTAssertEqual(passwords, [nil])
            XCTAssertEqual(presentationDelegate.showPasswordPromptIsMeetingCalls, [true])
            XCTAssertEqual(presentationDelegate.completedURLActionCalls, [action])
            XCTAssertTrue(presentationDelegate.failedToPerformActionCalls.isEmpty)
            XCTAssertEqual(presentationDelegate.showMeetingsCalls, 0)
            XCTAssertTrue(presentationDelegate.showConversationCalls.isEmpty)
        }
    }

    func testThatAlreadyJoinedConversationUsesItsGroupType() {
        let conversationID = UUID()
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = conversationID
        conversation.conversationType = .group
        conversation.addParticipantAndUpdateConversationState(user: ZMUser.selfUser(in: uiMOC), role: nil)
        mockTransportSession.responseGeneratorBlock = { _ in
            ZMTransportResponse(
                payload: ["id": conversationID.transportString(), "name": "Test"] as ZMTransportData,
                httpStatus: 200,
                transportSessionError: nil,
                apiVersion: 0
            )
        }

        for type in [ConversationGroupType.none, .group, .meeting] {
            conversation.groupType = type
            let completed = expectation(description: "existing member link completed")
            presentationDelegate.completedURLActionCallsCompletion = { completed.fulfill() }
            sut.process(urlAction: .joinConversation(key: "key", code: "code"), delegate: presentationDelegate)
            wait(for: [completed], timeout: 5)
        }

        XCTAssertEqual(presentationDelegate.showConversationCalls, [conversation, conversation])
        XCTAssertEqual(presentationDelegate.showMeetingsCalls, 1)
        XCTAssertTrue(mockEventProcessor.processConversationEvents_Invocations.isEmpty)
    }

    // MARK: - Helpers

    private func createRemovedGroupConversation(groupType: ConversationGroupType) throws -> ZMConversation {
        let selfUser = ZMUser.selfUser(in: uiMOC)
        selfUser.remoteIdentifier = UUID()
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.conversationType = .group
        conversation.groupType = groupType
        conversation.remoteIdentifier = UUID()
        conversation.domain = "wire.com"
        conversation.isDeletedRemotely = true
        try uiMOC.save()
        return conversation
    }

    /// Joins through a guest link. Like the member join processing, it adds the self user but keeps the group hidden.
    private func joinThroughGuestLink(_ conversation: ZMConversation, addsSelfUser: Bool) throws {
        let conversationID = try XCTUnwrap(conversation.remoteIdentifier).transportString()
        let selfUserID = try XCTUnwrap(ZMUser.selfUser(in: uiMOC).remoteIdentifier).transportString()
        mockTransportSession.responseGeneratorBlock = { request in
            guard request.path.contains("/conversations/join") else { return nil }
            let payload: [String: Any] = request.method == .get
                ? ["id": conversationID, "name": "Test"]
                : [
                    "conversation": conversationID,
                    "type": "conversation.member-join",
                    "time": Date().transportString(),
                    "data": ["user_ids": [selfUserID]],
                    "from": selfUserID
                ]
            return ZMTransportResponse(
                payload: payload as ZMTransportData,
                httpStatus: 200,
                transportSessionError: nil,
                apiVersion: APIVersion.v0.rawValue
            )
        }

        let objectID = conversation.objectID
        let syncMOC = syncMOC
        mockEventProcessor.processConversationEvents_MockMethod = { _ in
            guard addsSelfUser else { return }
            await syncMOC.perform {
                let syncConversation: ZMConversation? = ZMConversation.existingObject(for: objectID, in: syncMOC)
                syncConversation?.addParticipantAndUpdateConversationState(user: ZMUser.selfUser(in: syncMOC))
                syncMOC.saveOrRollback()
            }
        }

        let syncHandler = MockActionHandler<SyncConversationAction>(
            context: syncMOC.notificationContext,
            results: { _ in .success(()) }
        )

        let action: URLAction = .joinConversation(key: "test-key", code: "test-code")
        let expectation = XCTestExpectation(description: "wait for completedURLAction")
        presentationDelegate.completedURLActionCallsCompletion = {
            expectation.fulfill()
        }

        sut.process(urlAction: action, delegate: presentationDelegate)
        wait(for: [expectation], timeout: 5)
        XCTAssertEqual(syncHandler.performedActions.count, 1)
    }

}

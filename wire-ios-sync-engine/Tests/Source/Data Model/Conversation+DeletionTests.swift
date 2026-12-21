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

import WireMockTransport
import XCTest
@testable import WireSyncEngine

class Conversation_DeletionTests: DatabaseTest {

    var mockTransportSession: MockTransportSession!

    override func setUp() {
        super.setUp()
        mockTransportSession = MockTransportSession(dispatchGroup: dispatchGroup)
    }

    override func tearDown() {
        mockTransportSession.cleanUp()
        mockTransportSession = nil
        super.tearDown()
    }

    func testThatItParsesAllKnownConversationDeletionErrorResponses() {

        let errorResponses: [(ConversationDeletionError, ZMTransportResponse)] = [
            (
                ConversationDeletionError.invalidOperation,
                ZMTransportResponse(
                    payload: ["label": "invalid-op"] as ZMTransportData,
                    httpStatus: 403,
                    transportSessionError: nil,
                    apiVersion: APIVersion.v0.rawValue
                )
            ),
            (
                ConversationDeletionError.conversationNotFound,
                ZMTransportResponse(
                    payload: ["label": "no-conversation"] as ZMTransportData,
                    httpStatus: 404,
                    transportSessionError: nil,
                    apiVersion: APIVersion.v0.rawValue
                )
            )
        ]

        for (expectedError, response) in errorResponses {
            guard let error = ConversationDeletionError(response: response) else { return XCTFail() }

            if case error = expectedError {
                // success
            } else {
                XCTFail()
            }
        }
    }

    func testItThatReturnsFailure_WhenAttempingToDeleteNonTeamConveration() {
        // GIVEN
        let conversation = ZMConversation.insertGroupConversation(moc: uiMOC, participants: [])!
        conversation.remoteIdentifier = UUID()
        conversation.conversationType = .group
        let invalidOperationfailure = customExpectation(description: "Invalid Operation")

        // WHEN
        conversation.delete(
            in: coreDataStack!,
            transportSession: mockTransportSession,
            metadata: .mock()
        ) { result in
            if case let .failure(error) = result {
                if case ConversationDeletionError.invalidOperation = error {
                    invalidOperationfailure.fulfill()
                }
            }
        }

        // THEN
        XCTAssertTrue(waitForCustomExpectations(withTimeout: 0.5))
    }

    func testItThatReturnsFailure_WhenAttempingToDeleteLocalConveration() {
        // GIVEN
        let conversation = ZMConversation.insertGroupConversation(moc: uiMOC, participants: [])!
        conversation.conversationType = .group
        conversation.teamRemoteIdentifier = UUID()
        let invalidOperationfailure = customExpectation(description: "Invalid Operation")

        // WHEN
        conversation.delete(
            in: coreDataStack!,
            transportSession: mockTransportSession,
            metadata: .mock()
        ) { result in
            if case let .failure(error) = result {
                if case ConversationDeletionError.invalidOperation = error {
                    invalidOperationfailure.fulfill()
                }
            }
        }

        // THEN
        XCTAssertTrue(waitForCustomExpectations(withTimeout: 0.5))
    }

    func testThatItDeletesConversationLocally_WhenConversationIsNotFoundOnBackend() throws {
        // GIVEN
        let conversation = try createDeletableTeamConversation()
        mockTransportSession.responseGeneratorBlock = { _ in
            ZMTransportResponse(
                payload: ["label": "no-conversation"] as ZMTransportData,
                httpStatus: 404,
                transportSessionError: nil,
                apiVersion: APIVersion.v0.rawValue
            )
        }
        let didSucceed = customExpectation(description: "Deletion succeeded")

        // WHEN
        conversation.delete(
            in: coreDataStack!,
            transportSession: mockTransportSession,
            metadata: .mock()
        ) { result in
            if case .success = result {
                didSucceed.fulfill()
            }
        }

        // THEN
        XCTAssertTrue(waitForCustomExpectations(withTimeout: 5))
        try assertIsDeletedRemotely(true, for: conversation)
        try assertIsSelfAnActiveMember(false, in: conversation)
    }

    func testThatItKeepsConversation_WhenDeletionFailsForAnotherReason() throws {
        // GIVEN
        let conversation = try createDeletableTeamConversation()
        mockTransportSession.responseGeneratorBlock = { _ in
            ZMTransportResponse(
                payload: ["label": "invalid-op"] as ZMTransportData,
                httpStatus: 403,
                transportSessionError: nil,
                apiVersion: APIVersion.v0.rawValue
            )
        }
        let didFail = customExpectation(description: "Deletion failed")

        // WHEN
        conversation.delete(
            in: coreDataStack!,
            transportSession: mockTransportSession,
            metadata: .mock()
        ) { result in
            if case .failure(ConversationDeletionError.invalidOperation) = result {
                didFail.fulfill()
            }
        }

        // THEN
        XCTAssertTrue(waitForCustomExpectations(withTimeout: 5))
        try assertIsDeletedRemotely(false, for: conversation)
    }

    // MARK: Request Factory

    func testThatItGeneratesRequest_ForDeletingTeamConveration() {
        // GIVEN
        let conversation = ZMConversation.insertGroupConversation(moc: uiMOC, participants: [])!
        conversation.remoteIdentifier = UUID()
        conversation.conversationType = .group
        conversation.teamRemoteIdentifier = UUID()

        // WHEN
        guard let request = WireSyncEngine.ConversationDeletionRequestFactory.requestForDeletingTeamConversation(
            conversation,
            metadata: .mock()
        ) else {
            return XCTFail()
        }

        // THEN
        XCTAssertEqual(
            request.path,
            "/teams/\(conversation.teamRemoteIdentifier!.transportString())/conversations/\(conversation.remoteIdentifier!.transportString())"
        )
    }

    // MARK: Helpers

    private func createDeletableTeamConversation() throws -> ZMConversation {
        let teamID = UUID()
        let selfUser = ZMUser.selfUser(in: uiMOC)
        selfUser.remoteIdentifier = accountId
        selfUser.teamIdentifier = teamID

        let conversation = try XCTUnwrap(ZMConversation.insertGroupConversation(moc: uiMOC, participants: []))
        conversation.remoteIdentifier = UUID()
        conversation.teamRemoteIdentifier = teamID

        let role = Role.create(managedObjectContext: uiMOC, name: "wire_admin", conversation: conversation)
        role.actions = [Action.create(name: "delete_conversation", in: uiMOC)]
        conversation.addParticipantAndUpdateConversationState(user: selfUser, role: role)

        try uiMOC.save()
        XCTAssertTrue(selfUser.canDeleteConversation(conversation))

        return conversation
    }

    private func assertIsDeletedRemotely(
        _ expected: Bool,
        for conversation: ZMConversation,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let objectID = conversation.objectID
        try syncMOC.performAndWait {
            let syncConversation: ZMConversation = try ZMConversation.existingObject(for: objectID, in: syncMOC)
            XCTAssertEqual(syncConversation.isDeletedRemotely, expected, file: file, line: line)
        }
    }

    private func assertIsSelfAnActiveMember(
        _ expected: Bool,
        in conversation: ZMConversation,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let objectID = conversation.objectID
        try syncMOC.performAndWait {
            let syncConversation: ZMConversation = try ZMConversation.existingObject(for: objectID, in: syncMOC)
            XCTAssertEqual(syncConversation.isSelfAnActiveMember, expected, file: file, line: line)
        }
    }

}

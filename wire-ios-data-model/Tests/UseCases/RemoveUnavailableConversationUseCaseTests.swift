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
import XCTest
@testable import WireDataModel

final class RemoveUnavailableConversationUseCaseTests: ZMBaseManagedObjectTest {

    func test_itHidesConversation_AndRemovesOnlySelfUserFromParticipants() async throws {
        // Given
        let sut = RemoveUnavailableConversationUseCase(removeLocalConversation: RemoveLocalConversationUseCase())
        let (conversation, otherUser) = await syncMOC.perform { [syncMOC] in
            let selfUser = ZMUser.selfUser(in: syncMOC)
            selfUser.remoteIdentifier = UUID()
            let otherUser = ZMUser.insertNewObject(in: syncMOC)
            otherUser.remoteIdentifier = UUID()

            let conversation = ZMConversation.insertNewObject(in: syncMOC)
            conversation.remoteIdentifier = UUID()
            conversation.conversationType = .group
            conversation.addParticipantsAndUpdateConversationState(users: [selfUser, otherUser], role: nil)
            XCTAssertTrue(conversation.isSelfAnActiveMember)
            return (conversation, otherUser)
        }

        // When
        try await sut.invoke(with: conversation, syncContext: syncMOC)

        // Then
        await syncMOC.perform {
            XCTAssertTrue(conversation.isDeletedRemotely)
            XCTAssertFalse(conversation.isSelfAnActiveMember)
            XCTAssertEqual(conversation.localParticipants, [otherUser])
        }
    }

}

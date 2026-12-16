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

/// Removes a conversation locally after the backend reported it as not found for the self user.
///
/// The conversation either doesn't exist anymore or the self user is no longer a member. In both cases
/// the self user must not be kept as a local participant, otherwise it's not possible to join again.
public struct RemoveUnavailableConversationUseCase {

    private let removeLocalConversation: any RemoveLocalConversationUseCaseProtocol

    public init(removeLocalConversation: any RemoveLocalConversationUseCaseProtocol) {
        self.removeLocalConversation = removeLocalConversation
    }

    public func invoke(
        with conversation: ZMConversation,
        syncContext: NSManagedObjectContext
    ) async throws {
        await syncContext.perform {
            conversation.removeParticipantAndUpdateConversationState(user: ZMUser.selfUser(in: syncContext))
        }
        try await removeLocalConversation.invoke(with: conversation, syncContext: syncContext)
    }

}

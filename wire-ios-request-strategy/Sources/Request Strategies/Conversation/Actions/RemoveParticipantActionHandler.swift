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
import WireLogging

public extension ConversationRemoveParticipantError {

    init?(response: ZMTransportResponse) {
        switch (response.httpStatus, response.payloadLabel()) {
        case (403, "invalid-op"?): self = .invalidOperation
        case (404, "no-conversation"?): self = .conversationNotFound
        case (400 ..< 499, _): self = .unknown
        default: return nil
        }
    }

}

class RemoveParticipantActionHandler: ActionHandler<RemoveParticipantAction> {

    private let eventProcessor: ConversationEventProcessor

    init(
        context: NSManagedObjectContext,
        localDomain: String?,
        isFederationEnabled: Bool
    ) {
        self.eventProcessor = ConversationEventProcessor(
            context: context,
            localDomain: localDomain,
            isFederationEnabled: isFederationEnabled
        )
        super.init(context: context)
    }

    override func request(for action: RemoveParticipantAction, apiVersion: APIVersion) -> ZMTransportRequest? {
        switch apiVersion {
        case .v0:
            nonFederatedRequest(for: action, apiVersion: apiVersion)
        case .v1, .v2, .v3, .v4, .v5, .v6, .v7, .v8, .v9, .v10, .v11, .v12, .v13, .v14, .v15, .v16, .v17, .v18, .v19:
            federatedRequest(for: action, apiVersion: apiVersion)
        }
    }

    func nonFederatedRequest(for action: RemoveParticipantAction, apiVersion: APIVersion) -> ZMTransportRequest? {
        var action = action

        guard
            apiVersion == .v0,
            let conversation = ZMConversation.existingObject(for: action.conversationID, in: context),
            let conversationID = conversation.remoteIdentifier?.transportString(),
            let user = ZMUser.existingObject(for: action.userID, in: context),
            let userID = user.remoteIdentifier?.transportString()
        else {
            action.notifyResult(.failure(.unknown))
            // Log error
            return nil
        }

        let path = "/conversations/\(conversationID)/members/\(userID)"
        return ZMTransportRequest(path: path, method: .delete, payload: nil, apiVersion: apiVersion.rawValue)
    }

    func federatedRequest(for action: RemoveParticipantAction, apiVersion: APIVersion) -> ZMTransportRequest? {
        var action = action

        guard
            apiVersion > .v0,
            let conversation = ZMConversation.existingObject(for: action.conversationID, in: context),
            let conversationID = conversation.qualifiedID,
            let user = ZMUser.existingObject(for: action.userID, in: context),
            let qualifiedUserID = user.qualifiedID
        else {
            action.notifyResult(.failure(.unknown))
            // Log error
            return nil
        }
        let path =
            "/conversations/\(conversationID.domain)/\(conversationID.uuid)/members/\(qualifiedUserID.domain)/\(qualifiedUserID.uuid)"

        return ZMTransportRequest(path: path, method: .delete, payload: nil, apiVersion: apiVersion.rawValue)
    }

    override func handleResponse(_ response: ZMTransportResponse, action: RemoveParticipantAction) {
        var action = action

        switch response.httpStatus {
        case 200:
            guard
                let user = ZMUser.existingObject(for: action.userID, in: context),
                let conversation = ZMConversation.existingObject(for: action.conversationID, in: context),
                let payload = response.payload,
                let updateEvent = ZMUpdateEvent(fromEventStreamPayload: payload, uuid: nil)
            else {
                WireLogger.network.warn("Can't process response, aborting.", attributes: .safePublic)
                action.notifyResult(.failure(.unknown))
                return
            }

            // swiftlint:disable:next todo_requires_jira_link
            // TODO: jacob this logic should be moved to data model
            // Update cleared timestamp if self user left and deleted history
            if let clearedTimestamp = conversation.clearedTimeStamp,
               clearedTimestamp == conversation.lastServerTimeStamp, user.isSelfUser {
                conversation.updateCleared(fromPostPayloadEvent: updateEvent)
            }
            let success = {
                action.notifyResult(.success(()))
            }
            WaitingGroupTask(context: context) { [self] in
                await eventProcessor.processAndSaveConversationEvents([updateEvent])
                success()
            }

        case 204:
            action.notifyResult(.success(()))

        case 403:
            let payload = response.payload
            let dictionary = payload?.asDictionary()
            let eligibleMembers = (dictionary?["eligible_members"] as? [[AnyHashable: Any]])?
                .compactMap(ConversationRemoveParticipantError.EligibleMember.init(payload:))

            guard let eligibleMembers, !eligibleMembers.isEmpty else {
                fallthrough
            }

            action.notifyResult(.failure(ConversationRemoveParticipantError.requiresAdmin(eligibleMembers)))

        default:
            action.notifyResult(.failure(ConversationRemoveParticipantError(response: response) ?? .unknown))
        }
    }

}

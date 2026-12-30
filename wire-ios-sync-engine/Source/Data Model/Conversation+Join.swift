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

public enum ConversationJoinError: Error {
    case unknown
    case tooManyMembers
    case invalidCode
    case noConversation
    case guestLinksDisabled
    case invalidConversationPassword

    init(response: ZMTransportResponse) {
        switch (response.httpStatus, response.payloadLabel()) {
        case (403, "too-many-members"?): self = .tooManyMembers
        case (403, "invalid-conversation-password"?): self = .invalidConversationPassword
        case (404, "no-conversation-code"?): self = .invalidCode
        case (404, "no-conversation"?): self = .noConversation
        case (409, "guest-links-disabled"?): self = .guestLinksDisabled
        default: self = .unknown
        }
    }
}

public enum ConversationFetchError: Error {
    case unknown
    case noTeamMember
    case accessDenied
    case invalidCode
    case noConversation
    case guestLinksDisabled

    init(response: ZMTransportResponse) {
        switch (response.httpStatus, response.payloadLabel()) {
        case (403, "no-team-member"?): self = .noTeamMember
        case (403, "access-denied"?): self = .accessDenied
        case (404, "no-conversation-code"?): self = .invalidCode
        case (404, "no-conversation"?): self = .noConversation
        case (409, "guest-links-disabled"?): self = .guestLinksDisabled
        default: self = .unknown
        }
    }
}

extension ZMConversation {

    /// Join a conversation using a reusable code
    /// - Parameters:
    ///   - key: stable conversation identifier
    ///   - code: conversation code
    ///   - transportSession: session to handle requests
    ///   - eventProcessor: Conversation event processor
    ///   - contextProvider: context provider
    ///   - completion: called on the main thread when the user joins the conversation or when it fails. If the
    /// completion is a success, it is run in the main thread
    public static func join(
        key: String,
        code: String,
        password: String?,
        transportSession: TransportSessionType,
        eventProcessor: LegacyConversationEventProcessorProtocol,
        contextProvider: ContextProvider,
        metadata: BackendMetadataProvider,
        completion: @escaping (Result<ZMConversation, Error>) -> Void
    ) {

        guard let request = ConversationJoinRequestFactory.requestForJoinConversation(
            key: key,
            code: code,
            password: password,
            metadata: metadata
        ) else {
            return completion(.failure(ConversationJoinError.unknown))
        }

        let viewContext = contextProvider.viewContext

        request.add(ZMCompletionHandler(on: viewContext, block: { response in
            switch response.httpStatus {
            case 200:
                guard let payload = response.payload,
                      // uuid set in order to pass the stored events and be processed
                      let event = ZMUpdateEvent(fromEventStreamPayload: payload, uuid: UUID()),
                      let conversationString = event.payload["conversation"] as? String else {
                    return completion(.failure(ConversationJoinError.unknown))
                }

                Task {
                    await eventProcessor.processConversationEvents([event])
                    viewContext.performGroupedBlock {
                        guard let conversationId = UUID(uuidString: conversationString),
                              let conversation = ZMConversation.fetch(with: conversationId, in: viewContext)
                        else {
                            completion(.failure(ConversationJoinError.unknown))
                            return
                        }

                        completion(.success(conversation))
                    }
                }

            /// The user is already a participant in the conversation
            case 204:
                // If we get to this case, then we need to re-sync local conversations
                // swiftlint:disable:next todo_requires_jira_link
                // TODO: implement re-syncing conversations
                WireLogger.network.debug(
                    "Local conversations should be re-synced with remote ones",
                    attributes: .safePublic
                )
                return completion(.failure(ConversationJoinError.unknown))

            case 403:
                if response.payloadLabel() == "invalid-conversation-password" {
                    completion(.failure(ConversationJoinError.invalidConversationPassword))
                }

            default:
                let error = ConversationJoinError(response: response)
                WireLogger.network.debug("Failed to join conversation using a reusable code.", attributes: .safePublic)
                completion(.failure(error))
            }
        }))
        transportSession.enqueueOneTime(request)
    }

    /// Fetch conversation ID and name using a reusable code
    /// - Parameters:
    ///   - key: stable conversation identifier
    ///   - code: conversation code
    ///   - transportSession: session to handle requests
    ///   - contextProvider: context provider
    ///   - completion: a handler when the network request completes with the response payload that contains the
    /// conversation ID and name
    static func fetchIdAndName(
        key: String,
        code: String,
        transportSession: TransportSessionType,
        contextProvider: ContextProvider,
        metadata: BackendMetadataProvider,
        completion: @escaping (Result<
            (conversationId: UUID, conversationName: String, hasPassword: Bool),
            Error
        >) -> Void
    ) {

        guard let request = ConversationJoinRequestFactory.requestForGetConversation(
            key: key,
            code: code,
            metadata: metadata
        ) else {
            completion(.failure(ConversationFetchError.unknown))
            return
        }

        request.add(ZMCompletionHandler(on: contextProvider.viewContext, block: { response in
            switch response.httpStatus {
            case 200:
                guard let payload = response.payload as? [AnyHashable: Any],
                      let conversationString = payload["id"] as? String,
                      let conversationId = UUID(uuidString: conversationString),
                      let conversationName = payload["name"] as? String else {
                    completion(.failure(ConversationFetchError.unknown))
                    return
                }

                let hasPassword = payload["has_password"] as? Bool ?? false

                let fetchResult = (conversationId, conversationName, hasPassword)
                completion(.success(fetchResult))
            default:
                let error = ConversationFetchError(response: response)
                WireLogger.network.debug("Failed to fetch conversation details.", attributes: .safePublic)
                completion(.failure(error))
            }
        }))

        transportSession.enqueueOneTime(request)
    }

}

enum ConversationJoinRequestFactory {

    static let joinConversationsPath = "/conversations/join"

    static func requestForJoinConversation(
        key: String,
        code: String,
        password: String? = nil,
        metadata: BackendMetadataProvider
    ) -> ZMTransportRequest? {
        guard let apiVersion = metadata.apiVersion else { return nil }

        let path = joinConversationsPath

        var payload: [String: Any] = [
            URLQueryItem.Key.conversationKey: key,
            URLQueryItem.Key.conversationCode: code
        ]

        if apiVersion >= .v4, let password {
            payload[URLQueryItem.Key.password] = password
        }

        return ZMTransportRequest(
            path: path,
            method: .post,
            payload: payload as ZMTransportData,
            apiVersion: apiVersion.rawValue
        )
    }

    static func requestForGetConversation(
        key: String,
        code: String,
        metadata: BackendMetadataProvider
    ) -> ZMTransportRequest? {
        guard let apiVersion = metadata.apiVersion else { return nil }

        var url = URLComponents()
        url.path = joinConversationsPath

        url.queryItems = [
            URLQueryItem(name: URLQueryItem.Key.conversationKey, value: key),
            URLQueryItem(name: URLQueryItem.Key.conversationCode, value: code)
        ]

        guard let urlString = url.string else {
            return nil
        }

        return ZMTransportRequest(path: urlString, method: .get, payload: nil, apiVersion: apiVersion.rawValue)
    }

}

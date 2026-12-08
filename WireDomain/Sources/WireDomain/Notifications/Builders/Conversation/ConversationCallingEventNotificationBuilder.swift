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
import WireFoundation
import WireLogging
import WireNetwork

/// Handles a calling notification (using CallKit in priority if available) related to an incoming / missed call
struct ConversationCallingEventNotificationBuilder: ConversationCallingEventNotificationBuilderProtocol {

    let context: ConversationCallingEventNotificationBuilder.Context
    let validator: ConversationCallingEventNotificationBuilder.Validator
    let accountID: UUID

    func buildContent(
        calling: Calling,
        at time: Date?,
        conversationID: ConversationID,
        senderID: UserID
    ) async -> UserNotification? {
        guard let callContent: CallContent = .decode(from: calling) else {
            return nil
        }

        let resolvedConversationID: ConversationID = {
            let callingConversationID = calling.qualifiedConversationID
            guard !callingConversationID.id.isEmpty,
                  let conversationUUID = UUID(uuidString: callingConversationID.id)
            else {
                WireLogger.calling.warn(
                    "Falling back to original conversationID. Calling conversationID is empty or invalid",
                    attributes: .newNSE
                )
                return conversationID
            }
            return QualifiedID(id: conversationUUID, domain: callingConversationID.domain)
        }()
        let selfUser = await context.userLocalStore.fetchSelfUser()
        let sender = await context.userLocalStore.fetchOrCreateUser(
            id: senderID.id,
            domain: senderID.domain
        )
        let wasAnsweredElsewhere = AnsweredElsewhereCallTracker(userDefaults: validator.userDefaults).track(
            callContent: callContent,
            conversationID: resolvedConversationID.id,
            accountID: accountID,
            isCallerSelf: selfUser == sender
        )
        let originalCallerID = CallNotificationCallerTracker(userDefaults: validator.userDefaults).track(
            callContent: callContent,
            conversationID: resolvedConversationID.id,
            accountID: accountID,
            senderID: senderID,
            isCallerSelf: selfUser == sender,
            eventTimestamp: time,
            now: .now
        )
        let callKitEligibility = await validator.callKitEligibility(
            conversationID: resolvedConversationID,
            accountID: accountID,
            eventTimestamp: time,
            callContent: callContent
        )
        var displayCallKitNotification = callKitEligibility == .eligible

        if !displayCallKitNotification {
            let fallback = await validator.validateCallNotification(
                conversationID: resolvedConversationID,
                eventTimestamp: time,
                callContent: callContent,
                isCallerSelf: selfUser == sender,
                wasAnsweredElsewhere: wasAnsweredElsewhere
            )
            guard fallback.shouldDisplay else { return nil }

            if callKitEligibility == .needsRefresh,
               callContent.type == CallContent.CallType.confStart,
               callContent.isIncomingCall,
               resolvedConversationID == conversationID,
               let remoteConversation = fallback.conversation,
               await validator.storePendingGroup(remoteConversation, accountID: accountID) {
                guard !Task.isCancelled else { return nil }
                displayCallKitNotification = await validator.callKitEligibility(
                    conversationID: resolvedConversationID,
                    accountID: accountID,
                    eventTimestamp: time,
                    callContent: callContent
                ) == .eligible

                if !displayCallKitNotification {
                    // The stored metadata can mute the fallback or the call can expire during the refresh.
                    let refreshedFallback = await validator.validateCallNotification(
                        conversationID: resolvedConversationID,
                        eventTimestamp: time,
                        callContent: callContent,
                        isCallerSelf: selfUser == sender,
                        wasAnsweredElsewhere: wasAnsweredElsewhere
                    )
                    guard refreshedFallback.shouldDisplay else { return nil }
                }
            }
        }

        if displayCallKitNotification, let time {
            return await buildCallKitNotification(
                callContent: callContent,
                accountID: accountID,
                conversationID: resolvedConversationID,
                senderID: senderID,
                eventTimestamp: time
            )
        }

        return await buildCallNotification(
            callContent: callContent,
            senderID: senderID,
            conversationID: resolvedConversationID,
            originalCallerID: originalCallerID
        )
    }

    // MARK: - Build CallKit notification

    private func buildCallKitNotification(
        callContent: CallContent,
        accountID: UUID,
        conversationID: ConversationID,
        senderID: UserID,
        eventTimestamp: Date
    ) async -> UserNotification {
        let callKitContent: [String: Any] = [
            "accountID": accountID.uuidString,
            "conversationID": conversationID.id.uuidString,
            "shouldRing": callContent.isIncomingCall,
            "eventTimestamp": eventTimestamp.timeIntervalSince1970,
            "callerName": await makeCallKitTitle(
                conversationID: conversationID,
                senderID: senderID
            ) ?? "",
            "hasVideo": callContent.isVideo
        ]

        return .callKit(callKitContent)
    }

    // MARK: - Build call notifications

    private func buildCallNotification(
        callContent: CallContent,
        senderID: UserID,
        conversationID: ConversationID,
        originalCallerID: UserID?
    ) async -> UserNotification {
        let conversation = await context.getConversation(conversationID: conversationID)
        let caller = await context.getCaller(senderID: originalCallerID ?? senderID)
        let selfUser = await context.getSelfUser()
        let selfUserID = await context.selfUserID(selfUser: selfUser)
        let callerID = originalCallerID?.id ?? context.callerID(callContent: callContent)
        let senderName = await context.callerName(caller: caller)
        let conversationName = await context.conversationName(conversation: conversation)
        let teamName = await context.teamName(selfUser: selfUser)
        let isGroupConversation = await context.isGroupConversation(conversation: conversation)

        if callContent.isIncomingCall {
            return buildIncomingCallNotification(
                selfUserID: selfUserID,
                senderID: senderID.id,
                callerID: callerID,
                conversation: conversation,
                conversationID: conversationID,
                senderName: senderName,
                conversationName: conversationName,
                teamName: teamName,
                isGroupConversation: isGroupConversation,
                isVideo: callContent.isVideo
            )
        } else { // Missed call
            return await buildMissedCallNotification(
                selfUserID: selfUserID,
                senderID: senderID.id,
                callerID: callerID,
                conversation: conversation,
                conversationID: conversationID,
                senderName: senderName,
                conversationName: conversationName,
                teamName: teamName,
                isGroupConversation: isGroupConversation
            )
        }
    }

    private func buildIncomingCallNotification(
        selfUserID: UUID,
        senderID: UUID,
        callerID: UUID?,
        conversation: ZMConversation,
        conversationID: ConversationID,
        senderName: String?,
        conversationName: String?,
        teamName: String?,
        isGroupConversation: Bool,
        isVideo: Bool
    ) -> UserNotification {
        let content = UNMutableNotificationContent()

        if let title = makeCallTitle(
            isGroupConversation: isGroupConversation,
            callerName: senderName,
            conversationName: conversationName,
            teamName: teamName
        ) {
            content.title = title
        }

        let body = if isGroupConversation, let senderName {
            String.formated(
                key: isVideo ? "push.notification.body.videoCallFromSender" :
                    "push.notification.body.audioCallFromSender", bundle: .module, senderName
            )
        } else {
            String.localized(
                key: isVideo ? "push.notification.body.videoCall" : "push.notification.body.audioCall", bundle: .module
            )
        }

        content.body = body
        content.categoryIdentifier = makeCategory(isIncomingCall: true)
        content.sound = makeSound(isIncomingCall: true)
        content.userInfo = makeUserInfo(
            selfUserID: selfUserID,
            senderID: senderID,
            callerID: callerID,
            conversationID: conversationID
        )
        content.threadIdentifier = conversationID.id.transportString()

        return .text(content)
    }

    private func buildMissedCallNotification(
        selfUserID: UUID,
        senderID: UUID,
        callerID: UUID?,
        conversation: ZMConversation,
        conversationID: ConversationID,
        senderName: String?,
        conversationName: String?,
        teamName: String?,
        isGroupConversation: Bool
    ) async -> UserNotification {
        let content = UNMutableNotificationContent()

        if let title = makeCallTitle(
            isGroupConversation: isGroupConversation,
            callerName: senderName,
            conversationName: conversationName,
            teamName: teamName
        ) {
            content.title = title
        }

        let body = if isGroupConversation, let senderName {
            String.formated(key: "push.notification.body.senderCalled", bundle: .module, senderName)
        } else {
            String.localized(key: "push.notification.body.missedCall", bundle: .module)
        }

        content.body = body
        content.categoryIdentifier = makeCategory(isIncomingCall: false)
        content.sound = makeSound(isIncomingCall: false)
        content.userInfo = makeUserInfo(
            selfUserID: selfUserID,
            senderID: senderID,
            callerID: callerID,
            conversationID: conversationID
        )
        content.threadIdentifier = conversationID.id.transportString()

        await context.increaseReadCount(
            conversation: conversation
        )

        return .text(content)
    }

    // MARK: - Helpers

    private func makeCallKitTitle(
        conversationID: ConversationID,
        senderID: UserID
    ) async -> String? {
        let conversation = await context.getConversation(
            conversationID: conversationID
        )

        let selfUser = await context.getSelfUser()
        let caller = await context.getCaller(
            senderID: senderID
        )

        let isGroupConversation = await context.isGroupConversation(
            conversation: conversation
        )

        let teamName = await context.teamName(
            selfUser: selfUser
        )

        let conversationName = await context.conversationName(
            conversation: conversation
        )

        let callerName = await context.callerName(
            caller: caller
        )

        let format: NotificationTitle.MessageTitleDescriptor? = if isGroupConversation, let conversationName {
            if let teamName {
                .conversationInTeam(conversation: conversationName, team: teamName)
            } else {
                .conversation(conversation: conversationName)
            }
        } else if let callerName {
            if let teamName {
                .senderInTeam(sender: callerName, team: teamName)
            } else {
                .sender(sender: callerName)
            }
        } else {
            nil
        }

        guard let format else { return nil }

        return NotificationTitle
            .conversationMessage(format)
            .make()
    }

    private func makeCallTitle(
        isGroupConversation: Bool,
        callerName: String?,
        conversationName: String?,
        teamName: String?
    ) -> String? {

        let format: NotificationTitle.MessageTitleDescriptor? = if isGroupConversation, let conversationName {
            if let teamName {
                .conversationInTeam(conversation: conversationName, team: teamName)
            } else {
                .conversation(conversation: conversationName)
            }
        } else if let callerName {
            if let teamName {
                .senderInTeam(sender: callerName, team: teamName)
            } else {
                .sender(sender: callerName)
            }
        } else {
            nil
        }

        guard let format else { return nil }

        return NotificationTitle
            .conversationMessage(format)
            .make()
    }

    private func makeSound(isIncomingCall: Bool) -> UNNotificationSound {
        let notificationSound = if isIncomingCall {
            NotificationSound.call
        } else {
            NotificationSound.default
        }

        let notificationSoundName = UNNotificationSoundName(notificationSound.rawValue)
        return UNNotificationSound(named: notificationSoundName)
    }

    private func makeCategory(isIncomingCall: Bool) -> String {
        if isIncomingCall {
            NotificationCategory.incomingCall.rawValue
        } else {
            NotificationCategory.missedCall.rawValue
        }
    }

    private func makeUserInfo(
        selfUserID: UUID,
        senderID: UUID,
        callerID: UUID?,
        conversationID: ConversationID
    ) -> [AnyHashable: Any] {
        var userInfo: [AnyHashable: Any] = [:]

        userInfo[NotificationUserInfoKey.selfUserID] = selfUserID.uuidString
        userInfo[NotificationUserInfoKey.senderID] = callerID?.uuidString
        userInfo[NotificationUserInfoKey.conversationID] = conversationID.id.uuidString

        return userInfo
    }
}

extension ConversationCallingEventNotificationBuilder {
    struct Validator {

        private enum Constants {
            static let isAvsReady = "isAVSReady"
            static let isCallKitAvailable = "isCallKitAvailable"
            static let knownCalls = "knownCalls"
        }

        let userLocalStore: any UserLocalStoreProtocol
        let conversationLocalStore: any ConversationLocalStoreProtocol
        let conversationsAPI: any ConversationsAPI
        let userDefaults: UserDefaults
        var pendingGroupStore: ConversationLocalStore?

        enum CallKitEligibility {
            case eligible
            case needsRefresh
            case ineligible
        }

        /// In priority, we'll try to validate a CallKit notification to show to the user
        ///
        /// Note: Account authentication is validated earlier in the notification flow by `VerifyUserSessionUseCase`.
        /// We don't check if the user session is loaded because sessions are loaded on-demand when needed.
        func callKitEligibility(
            conversationID: ConversationID,
            accountID: UUID,
            eventTimestamp: Date?,
            callContent: CallContent
        ) async -> CallKitEligibility {
            let conversation = await conversationLocalStore.fetchOrCreateConversation(
                id: conversationID.id,
                domain: conversationID.domain
            )

            let needsToBeUpdatedFromBackend = await conversationLocalStore.conversationNeedsBackendUpdate(conversation)
            let mutedMessagesTypes = await conversationLocalStore
                .conversationMutedMessageTypesIncludingAvailability(conversation)
            let isConversationMuted = mutedMessagesTypes == .all

            // A meeting is joined deliberately from the meetings list, so its call must not
            // ring the device.
            let isMeetingConversation = await conversationLocalStore.isMeetingConversation(conversation)
            let isConversationForcedReadOnly = await conversationLocalStore.isConversationForcedReadOnly(conversation)
            let isAVSReady = userDefaults.bool(forKey: Constants.isAvsReady)
            let isCallKitReady = userDefaults.bool(forKey: Constants.isCallKitAvailable)

            let handle = "\(accountID.transportString())+\(conversationID.id.transportString())"
            let knownCallHandles = userDefaults.object(forKey: Constants.knownCalls) as? [String] ?? []
            let wasCallHandleReported = knownCallHandles.contains(handle)

            let initiatesRinging = callContent.isIncomingCall && !wasCallHandleReported
            let terminatesRinging = (
                callContent.isEndCall || callContent.isAnsweredElsewhere || callContent
                    .isRejected
            ) && wasCallHandleReported

            let isValidState = initiatesRinging || terminatesRinging

            let serverTimeDelta = await conversationLocalStore.fetchServerTimeDelta()
            let currentTimestamp = Date.now.addingTimeInterval(serverTimeDelta)
            let isCallTimeOut = eventTimestamp != nil ? Int(currentTimestamp.timeIntervalSince(eventTimestamp!)) > 30 :
                true

            guard !isConversationMuted, !isConversationForcedReadOnly, !isMeetingConversation,
                  isAVSReady, isCallKitReady, !isCallTimeOut, isValidState else {
                return .ineligible
            }
            return needsToBeUpdatedFromBackend ? .needsRefresh : .eligible
        }

        func storePendingGroup(_ conversation: WireNetwork.Conversation, accountID: UUID) async -> Bool {
            guard let pendingGroupStore, !Task.isCancelled else { return false }
            do {
                return try await pendingGroupStore.storePendingMLSGroupForIncomingCall(
                    conversation.toDomainModel(),
                    selfUserID: accountID
                )
            } catch {
                WireLogger.calling.warn("Unable to save conversation for incoming call: \(error)", attributes: .newNSE)
                return false
            }
        }

        /// When a CallKit notification cannot be displayed, we'll try to validate a regular call notification.
        func validateCallNotification(
            conversationID: ConversationID,
            eventTimestamp: Date?,
            callContent: CallContent,
            isCallerSelf: Bool,
            wasAnsweredElsewhere: Bool
        ) async -> (shouldDisplay: Bool, conversation: WireNetwork.Conversation?) {
            let conversation = await conversationLocalStore.fetchOrCreateConversation(
                id: conversationID.id,
                domain: conversationID.domain
            )

            let serverTimeDelta = await conversationLocalStore.fetchServerTimeDelta()
            let currentTimestamp = Date.now.addingTimeInterval(serverTimeDelta)

            let mutedMessagesTypes = await conversationLocalStore
                .conversationMutedMessageTypesIncludingAvailability(conversation)
            let isConversationMuted = mutedMessagesTypes == .all
            let isCallTimeOut = eventTimestamp != nil ? Int(currentTimestamp.timeIntervalSince(eventTimestamp!)) > 30 :
                true
            let needsBackendUpdate = await conversationLocalStore.conversationNeedsBackendUpdate(conversation)

            // A meeting is joined deliberately from the meetings list, so neither its
            // incoming call nor the "called" notification after it ends are shown.
            let isMeetingConversation = await conversationLocalStore.isMeetingConversation(conversation)

            let isIncomingCall = callContent.isIncomingCall
            let isEndCall = callContent.isEndCall
            let isValidState = isIncomingCall || isEndCall

            guard isValidState, !isCallerSelf, !wasAnsweredElsewhere, !isConversationMuted, !isMeetingConversation,
                  !isCallTimeOut
            else {
                return (false, nil)
            }

            guard needsBackendUpdate else { return (true, nil) }

            // Calls can decrypt before the NSE has the conversation's meeting metadata.
            guard let qualifiedID = await conversationLocalStore.qualifiedID(for: conversation) else { return (
                false,
                nil
            ) }

            do {
                let response = try await conversationsAPI.getConversations(for: [WireNetwork.QualifiedID(qualifiedID)])
                guard let conversation = response.found.first, let eventTimestamp else { return (false, nil) }
                let currentTimestamp = Date.now.addingTimeInterval(serverTimeDelta)
                let isCallTimeOut = Int(currentTimestamp.timeIntervalSince(eventTimestamp)) > 30
                let shouldDisplay = conversation.groupType != .meeting && !isCallTimeOut
                return (shouldDisplay, conversation.qualifiedID == conversationID ? conversation : nil)
            } catch {
                WireLogger.notifications.warn(
                    "Unable to resolve conversation type for call notification: \(error)",
                    attributes: .newNSE
                )
                return (false, nil)
            }
        }

    }

    struct Context {
        let conversationLocalStore: any ConversationLocalStoreProtocol
        let userLocalStore: any UserLocalStoreProtocol

        func getConversation(
            conversationID: ConversationID
        ) async -> ZMConversation {
            await conversationLocalStore.fetchOrCreateConversation(
                id: conversationID.id,
                domain: conversationID.domain
            )
        }

        func getSelfUser() async -> ZMUser {
            await userLocalStore.fetchSelfUser()
        }

        func getCaller(
            senderID: UserID
        ) async -> ZMUser {
            await userLocalStore.fetchOrCreateUser(
                id: senderID.id,
                domain: senderID.domain
            )
        }

        func isGroupConversation(conversation: ZMConversation) async -> Bool {
            await conversationLocalStore.isGroupConversation(conversation)
        }

        func selfUserID(selfUser: ZMUser) async -> UUID {
            await userLocalStore.id(for: selfUser)
        }

        func callerName(
            caller: ZMUser
        ) async -> String? {
            await userLocalStore.name(for: caller)
        }

        func conversationName(
            conversation: ZMConversation
        ) async -> String? {
            await conversationLocalStore.name(for: conversation)
        }

        func teamName(
            selfUser: ZMUser
        ) async -> String? {
            await userLocalStore.teamName(for: selfUser)
        }

        func callerID(
            callContent: CallContent
        ) -> UUID? {
            callContent.callerUserID.flatMap(UUID.init(transportString:))
        }

        func increaseReadCount(
            conversation: ZMConversation
        ) async {
            await conversationLocalStore.increaseUnreadCount(
                for: conversation
            )
        }

    }
}

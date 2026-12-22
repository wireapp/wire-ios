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

import WireLocators
import WireLogging
import WireSyncEngine

extension GroupDetailsConversation where Self: ZMConversation {
    var freeParticipantSlots: Int {
        Self.getMaxParticipants(isChannel: isChannel) - localParticipants.count
    }
}

extension ZMConversation {
    private enum ConversationError: Error {
        case offline
        case invalidOperation
    }

    static let legacyGroupVideoParticipantLimit: Int = 4

    static let maxParticipantsForChannels: Int = 2000
    static let maxParticipantsForGroups: Int = 500

    static func maxParticipantsExcludingSelf(isChannel: Bool) -> Int {
        getMaxParticipants(isChannel: isChannel) - 1
    }

    static func getMaxParticipants(isChannel: Bool) -> Int {
        if isChannel {
            ZMConversation.maxParticipantsForChannels
        } else {
            ZMConversation.maxParticipantsForGroups
        }
    }

    func addOrShowError(participants: [UserType]) {
        Flow.addParticipants.start()
        guard
            let session = ZMUserSession.shared(),
            session.networkState != .offline
        else {
            Flow.addParticipants.fail(ConversationError.offline)
            return showAlertForAdding(for: ConversationError.offline)
        }

        let users = participants.materialize(in: session.viewContext)
        let syncContext = session.syncContext
        let service = ConversationParticipantsService(
            context: syncContext,
            localDomain: session.resolvedBackendMetadata.domain
        )

        Task {
            do {
                let users = await syncContext.perform {
                    users.compactMap {
                        ZMUser.existingObject(for: $0.objectID, in: syncContext)
                    }
                }

                let conversation = try await syncContext.perform { [self] in
                    return try ZMConversation.existingObject(for: objectID, in: syncContext)
                }

                try await service.addParticipants(users, to: conversation)
                try await syncContext.perform {
                    try syncContext.save()
                }
            } catch {
                Flow.addParticipants.fail(error)
                await MainActor.run {
                    self.showAlertForAdding(for: error)
                }
            }
            Flow.addParticipants.succeed()
        }
    }

    func removeOrShowError(participant user: UserType, completion: ((Result<Void, Error>) -> Void)? = nil) {

        @Sendable
        func fail(with error: Error) {
            showAlertForRemoval(for: error)
            completion?(.failure(error))
        }

        guard
            let session = ZMUserSession.shared(),
            session.networkState != .offline
        else {
            return fail(with: ConversationError.offline)
        }

        guard let user = user.materialize(in: session.viewContext) else {
            return fail(with: ConversationError.invalidOperation)
        }

        let isSelfUser = user.isSelfUser
        let syncContext = session.syncContext
        let service = ConversationParticipantsService(
            context: syncContext,
            localDomain: session.resolvedBackendMetadata.domain
        )

        Task {
            do {
                let user = try await syncContext.perform {
                    try ZMUser.existingObject(for: user.objectID, in: syncContext)
                }

                let conversation = try await syncContext.perform { [self] in
                    return try ZMConversation.existingObject(for: objectID, in: syncContext)
                }

                try await service.removeParticipant(user, from: conversation)

                await MainActor.run {
                    completion?(.success(()))
                }

            } catch ConversationRemoveParticipantError.conversationNotFound where isSelfUser {
                // There is nothing left to leave on the backend, so offer to remove the local conversation instead.
                await MainActor.run {
                    showAlertForUnavailableConversation(in: session)
                    completion?(.failure(ConversationRemoveParticipantError.conversationNotFound))
                }
            } catch {
                await MainActor.run {
                    fail(with: error)
                }
            }
        }
    }

    private func showAlertForAdding(for error: Error) {
        typealias ErrorString = L10n.Localizable.Error.Conversation

        switch error {
        case ConversationAddParticipantsError.tooManyMembers:
            showErrorAlert(title: ErrorString.title, message: ErrorString.tooManyMembers)
        case ConversationError.offline:
            showErrorAlert(title: ErrorString.title, message: ErrorString.offline)
        case ConversationAddParticipantsError.missingLegalHoldConsent:
            showErrorAlert(title: ErrorString.title, message: ErrorString.missingLegalholdConsent)
        default:
            showErrorAlert(title: ErrorString.title, message: ErrorString.cannotAdd)
        }
    }

    private func showAlertForRemoval(for error: Error) {
        typealias ErrorString = L10n.Localizable.Error.Conversation

        switch error {
        case ConversationError.offline:
            showErrorAlert(title: ErrorString.title, message: ErrorString.offline)
        case let ConversationRemoveParticipantError.requiresAdmin(eligibleMembers):
            break
        default:
            showErrorAlert(title: ErrorString.title, message: ErrorString.cannotRemove)
        }
    }

    @MainActor
    private func showAlertForUnavailableConversation(in session: ZMUserSession) {
        typealias NotFoundString = L10n.Localizable.Error.Conversation.NotFound

        let alertController = UIAlertController(
            title: NotFoundString.title,
            message: NotFoundString.message,
            preferredStyle: .alert
        )
        let removeAction = UIAlertAction(
            title: NotFoundString.removeFromList,
            style: .destructive
        ) { _ in
            self.removeFromListOrShowError(in: session)
        }
        removeAction.setValue(
            Locators.ConversationUnavailableAlert.removeFromList.rawValue,
            forKey: "accessibilityIdentifier"
        )
        alertController.addAction(.cancel())
        alertController.addAction(removeAction)

        let viewController = UIApplication.shared.topmostViewController(onlyFullScreen: false)
        viewController?.present(alertController, animated: true)
    }

    private func removeFromListOrShowError(in session: ZMUserSession) {
        let syncContext = session.syncContext

        Task { @MainActor in
            await ZClientViewController.shared?.transitionToList()

            do {
                let conversation = try await syncContext.perform { [self] in
                    try ZMConversation.existingObject(for: objectID, in: syncContext)
                }

                let useCase = RemoveUnavailableConversationUseCase(
                    removeLocalConversation: RemoveLocalConversationUseCase()
                )
                try await useCase.invoke(with: conversation, syncContext: syncContext)
            } catch {
                WireLogger.conversation.error(
                    "failed to remove unavailable conversation locally: \(String(reflecting: error))"
                )
                showAlertForRemoval(for: error)
            }
        }
    }

    private func showErrorAlert(
        title: String,
        message: String
    ) {
        let alertController = UIAlertController(
            title: title,
            message: message,
            preferredStyle: .alert
        )
        alertController.addAction(UIAlertAction(
            title: L10n.Localizable.General.ok,
            style: .cancel
        ))

        let viewController = UIApplication.shared.topmostViewController(onlyFullScreen: false)
        viewController?.present(alertController, animated: true)
    }
}

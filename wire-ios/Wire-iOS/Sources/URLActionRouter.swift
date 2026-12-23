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

import SwiftUI
import WireCommonComponents
import enum WireNetwork.MeetingsAPIError
import WireSyncEngine

extension Notification.Name {
    static let companyLoginDidFinish = Notification.Name("Wire.CompanyLoginDidFinish")
}

// MARK: - URLActionRouterDelegete

protocol URLActionRouterDelegate: AnyObject {

    func urlActionRouterWillShowCompanyLoginError()
    func urlActionRouterCanDisplayAlerts() -> Bool

}

// MARK: - URLActionRouterProtocol

protocol URLActionRouterProtocol {
    func open(url: URL) -> Bool
}

// MARK: - URLActionRouter

class URLActionRouter: URLActionRouterProtocol {

    // MARK: - Public Properties

    private(set) var sessionManager: SessionManager?
    weak var delegate: URLActionRouterDelegate?
    weak var authenticatedRouter: AuthenticatedRouterProtocol?

    // MARK: - Private Properties

    private let rootViewController: () -> UIViewController
    private let featureProvider: AuthenticationFeatureProvider
    private var pendingDestination: NavigationDestination?
    private var pendingAlert: UIViewController?

    // MARK: - Initialization

    init(
        viewController: @autoclosure @escaping () -> UIViewController,
        sessionManager: SessionManager?,
        featureProvider: AuthenticationFeatureProvider = BuildSettingAuthenticationFeatureProvider()
    ) {
        self.rootViewController = viewController
        self.sessionManager = sessionManager
        self.featureProvider = featureProvider
    }

    // MARK: - Public Implementation

    @discardableResult
    func open(url: URL) -> Bool {
        do {
            return try sessionManager?.openURL(url) ?? false
        } catch let error as LocalizedError {
            if error is CompanyLoginError {
                delegate?.urlActionRouterWillShowCompanyLoginError()

                UIApplication.shared.topmostViewController()?.dismissIfNeeded(animated: true) {
                    UIApplication.shared.topmostViewController()?.showAlert(for: error)
                }
            } else {
                UIApplication.shared.topmostViewController()?.showAlert(for: error)
            }
            return false
        } catch {
            return false
        }
    }

    func performPendingActions() {
        performPendingNavigation()
        presentPendingAlert()
    }

    // MARK: - Private Implementation

    func performPendingNavigation() {
        guard let destination = pendingDestination else {
            return
        }

        pendingDestination = nil
        navigate(to: destination)
    }

    func navigate(to destination: NavigationDestination) {
        guard authenticatedRouter != nil else {
            pendingDestination = destination
            return
        }

        authenticatedRouter?.navigate(to: destination)
    }

    func presentPendingAlert() {
        guard let alert = pendingAlert else {
            return
        }

        pendingAlert = nil
        presentAlert(alert)
    }

    func presentAlert(_ alert: UIViewController) {
        guard delegate?.urlActionRouterCanDisplayAlerts() == true else {
            pendingAlert = alert
            return
        }

        internalPresentAlert(alert)
    }

    func internalPresentAlert(_ alert: UIViewController) {
        rootViewController().present(alert, animated: true, completion: nil)
    }
}

// MARK: - PresentationDelegate

extension URLActionRouter: PresentationDelegate {

    func showPasswordPrompt(
        for conversationName: String?,
        isMeeting: Bool,
        incorrectPassword: Bool,
        completion: @escaping (String?) -> Void
    ) {
        if isMeeting {
            showMeetingPasswordPrompt(incorrectPassword: incorrectPassword, completion: completion)
            return
        }

        typealias ConversationAlert = L10n.Localizable.Join.Group.Conversation.Alert

        let alertController = UIAlertController(
            title: conversationName.map(ConversationAlert.title)
                ?? L10n.Localizable.Registration.Signin.Alert.PasswordNeeded.title,
            message: ConversationAlert.message,
            preferredStyle: .alert
        )

        alertController.addTextField { textField in
            textField.placeholder = ConversationAlert.Textfield.placeholder
            textField.isSecureTextEntry = true
        }

        let joinAction = UIAlertAction(
            title: ConversationAlert.JoinAction.title,
            style: .default
        ) { [weak alertController] _ in
            let password = alertController?.textFields?.first?.text
            completion(password)
        }

        let learnMoreAction = UIAlertAction(title: ConversationAlert.LearnMoreAction.title, style: .default) { _ in
            UIApplication.shared.open(WireURLs.shared.guestLinksInfo, options: [:], completionHandler: nil)
        }

        let cancelAction = UIAlertAction(title: L10n.Localizable.General.cancel, style: .cancel) { _ in
            completion(nil)
        }

        alertController.addAction(joinAction)
        alertController.addAction(learnMoreAction)
        alertController.addAction(cancelAction)

        // Use the rootViewController to present the alert
        if delegate?.urlActionRouterCanDisplayAlerts() ?? true {
            rootViewController().present(alertController, animated: true)
        } else {
            pendingAlert = alertController
        }
    }

    private func showMeetingPasswordPrompt(incorrectPassword: Bool, completion: @escaping (String?) -> Void) {
        let controller = UIHostingController<MeetingJoinPasswordView?>(rootView: nil)
        controller.rootView = MeetingJoinPasswordView(
            incorrectPassword: incorrectPassword
        ) { [weak controller] password in
            guard let controller, !controller.isBeingDismissed else { return }
            controller.dismiss(animated: true) { completion(password) }
        }
        controller.modalPresentationStyle = .formSheet
        controller.isModalInPresentation = true
        controller.sheetPresentationController?.detents = [.medium(), .large()]
        presentAlert(controller)
    }

    // MARK: - Public Implementation

    func failedToPerformAction(_ action: URLAction, error: Error) {
        if case .joinMeeting = action {
            presentLocalizedErrorAlert(URLActionError(from: error), isMeeting: true)
        } else {
            presentLocalizedErrorAlert(mapToLocalizedError(error))
        }
    }

    func completedURLAction(_ action: URLAction) {
        guard case URLAction.companyLoginSuccess = action else { return }
        notifyCompanyLoginCompletion()
    }

    func shouldPerformAction(_ action: URLAction, decisionHandler: @escaping (Bool) -> Void) {
        typealias UrlAction = L10n.Localizable.UrlAction
        switch action {
        case .connectBot:
            presentAlert(
                title: UrlAction.title,
                message: UrlAction.ConnectToBot.message,
                decisionHandler: decisionHandler
            )
        case let .accessBackend(url):
            if let error = sessionManager?.canSwitchBackend() {
                let localizedError = mapToLocalizedError(error)
                presentLocalizedErrorAlert(localizedError)
                decisionHandler(false)
                return
            }

            if DeveloperFlag.useWireAuthentication.isOn {
                if let sessionManager, sessionManager.activeUserSession?.isLoggedIn == true {
                    // allows switching backend from current session
                    sessionManager.addAccount {
                        decisionHandler(SecurityFlags.customBackend.isEnabled)
                    }
                } else {
                    decisionHandler(SecurityFlags.customBackend.isEnabled)
                }

            } else {
                // Switching backend is handled below, so pass false here.
                decisionHandler(false)
                switchBackend(configURL: url)
            }
        case .startCompanyLogin where DeveloperFlag.useWireAuthentication.isOn:
            prepareForCompanyLogin(action, decisionHandler: decisionHandler)
        case .openUserProfile:
            openUserProfileIfNeeded(decisionHandler)
        default:
            decisionHandler(true)
        }
    }

    /// Makes sure the login flow is on screen before the SSO code is handed to it.
    private func prepareForCompanyLogin(_ action: URLAction, decisionHandler: @escaping (Bool) -> Void) {
        guard !featureProvider.allowOnlyEmailLogin else {
            decisionHandler(false)
            return
        }

        guard let sessionManager, sessionManager.activeUserSession?.isLoggedIn == true else {
            decisionHandler(true)
            return
        }

        let maxNumberAccounts = sessionManager.maxNumberAccounts
        guard sessionManager.accountManager.numberOfAccounts < maxNumberAccounts else {
            failedToPerformAction(
                action,
                error: SessionManager.AccountError.accountLimitReached(maxNumberAccounts: maxNumberAccounts)
            )
            decisionHandler(false)
            return
        }

        sessionManager.addAccount {
            decisionHandler(true)
        }
    }

    private func openUserProfileIfNeeded(_ decisionHandler: @escaping (Bool) -> Void) {
        guard let userSession = sessionManager?.activeUserSession, !userSession.isLocked else {
            decisionHandler(false)
            return
        }
        typealias UrlAction = L10n.Localizable.UrlAction
        Task {
            let shouldShowUserProfile = await userSession.isSimplifiedUserConnectionRequestQRCodeEnabled()
            await MainActor.run { [shouldShowUserProfile] in
                if shouldShowUserProfile {
                    decisionHandler(shouldShowUserProfile)
                } else {
                    presentAlertWarning(
                        message: UrlAction.UserProfileQrFeatureFlag.message,
                        decisionHandler: decisionHandler
                    )
                }
            }
        }
    }

    func shouldPerformActionWithMessage(
        _ message: String,
        action: URLAction,
        decisionHandler: @escaping (_ shouldPerformAction: Bool) -> Void
    ) {
        switch action {
        case .joinConversation:
            presentAlert(
                title: nil,
                message: L10n.Localizable.UrlAction.JoinConversation.Confirmation.message(message),
                decisionHandler: decisionHandler
            )
        default:
            decisionHandler(true)
        }
    }

    func showConnectionRequest(qualifiedID: QualifiedID) {
        navigate(to: .connectionRequest(qualifiedID))
    }

    func showUserProfile(user: UserType) {
        navigate(to: .userProfile(user))
    }

    func showConversation(_ conversation: ZMConversation, at message: ZMConversationMessage?) {
        navigate(to: .conversation(conversation, message))
    }

    func showConversationList() {
        navigate(to: .conversationList)
    }

    func showMeetings() {
        navigate(to: .meetings)
    }

    // MARK: - Private Implementation

    private func notifyCompanyLoginCompletion() {
        NotificationCenter.default.post(name: .companyLoginDidFinish, object: self)
    }

    private func presentAlert(
        title: String?,
        message: String,
        decisionHandler: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)

        let agreeAction = UIAlertAction.confirm(style: .default) { _ in decisionHandler(true) }
        let cancelAction = UIAlertAction.cancel { decisionHandler(false) }
        [agreeAction, cancelAction].forEach { alert.addAction($0) }

        presentAlert(alert)
    }

    private func presentAlertWarning(
        message: String,
        decisionHandler: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)

        let agreeAction = UIAlertAction.confirm(style: .default) { _ in decisionHandler(false) }
        alert.addAction(agreeAction)

        presentAlert(alert)
    }

    private func switchBackend(configURL: URL) {
        guard
            SecurityFlags.customBackend.isEnabled,
            let sessionManager
        else {
            return
        }

        sessionManager.fetchBackendEnvironment(at: configURL) { [weak self] result in
            guard let self else { return }

            switch result {
            case let .success(backendEnvironment):
                requestUserConfirmationToSwitchBackend(backendEnvironment) { didConfirm in
                    guard didConfirm else { return }
                    sessionManager.switchBackend(to: backendEnvironment)
                    BackendEnvironment.shared = backendEnvironment
                }

            case let .failure(error):
                let localizedError = mapToLocalizedError(error)
                presentLocalizedErrorAlert(localizedError)
            }
        }
    }

    private func requestUserConfirmationToSwitchBackend(
        _ environment: BackendEnvironment,
        didConfirm: @escaping (Bool) -> Void
    ) {
        let viewModel = SwitchBackendConfirmationViewModel(
            environment: environment,
            didConfirm: didConfirm
        )

        let view = SwitchBackendConfirmationView(viewModel: viewModel)
        let hostingController = UIHostingController(rootView: view)
        rootViewController().present(hostingController, animated: true)
    }

}

// MARK: - Errors

private extension URLActionRouter {

    enum URLActionError: LocalizedError {

        private typealias AlertStrings = L10n.Localizable.UrlAction.JoinConversation.Error.Alert

        /// Could not join a conversation because it is full.

        case conversationIsFull

        /// Converation link may have been revoked or it is corrupted.

        case conversationLinkIsInvalid

        /// The guest link feature is disabled and all guest links have been revoked

        case conversationLinkIsDisabled

        // The password for the secure guest link is wrong

        case invalidConversationPassword

        /// A generic error case.

        case unknown

        init(from error: Error) {
            switch error {
            case ConversationJoinError.invalidCode, MeetingsAPIError.meetingNotFound:
                self = .conversationLinkIsInvalid

            case ConversationJoinError.tooManyMembers, MeetingsAPIError.tooManyMembers:
                self = .conversationIsFull

            case ConversationJoinError.guestLinksDisabled, ConversationFetchError.guestLinksDisabled:
                self = .conversationLinkIsDisabled

            case ConversationJoinError.invalidConversationPassword, MeetingsAPIError.invalidMeetingPassword:
                self = .invalidConversationPassword

            default:
                self = .unknown
            }
        }

        var errorDescription: String? {
            AlertStrings.title
        }

        var failureReason: String? {
            failureReason(isMeeting: false)
        }

        func failureReason(isMeeting: Bool) -> String? {
            typealias MeetingStrings = L10n.Localizable.UrlAction.JoinMeeting.Error.Alert
            return switch self {
            case .conversationIsFull:
                isMeeting ? MeetingStrings.MeetingIsFull.message : AlertStrings.ConverationIsFull.message

            case .conversationLinkIsInvalid, .conversationLinkIsDisabled:
                isMeeting ? MeetingStrings.LinkIsInvalid.message : AlertStrings.LinkIsInvalid.message

            case .invalidConversationPassword:
                AlertStrings.InvalidPassword.message

            case .unknown:
                L10n.Localizable.Error.User.unkownError
            }
        }

    }

    private func mapToLocalizedError(_ error: Error) -> LocalizedError {
        (error as? LocalizedError) ?? URLActionError(from: error)
    }

    private func presentLocalizedErrorAlert(_ error: LocalizedError, isMeeting: Bool = false) {
        let title = isMeeting ? L10n.Localizable.UrlAction.JoinMeeting.Error.Alert.title : error.errorDescription
        let message = (error as? URLActionError)?.failureReason(isMeeting: isMeeting)
            ?? error.failureReason ?? L10n.Localizable.Error.User.unkownError
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(
            title: L10n.Localizable.General.ok,
            style: .cancel
        ))

        switch error {
        case URLActionError.conversationLinkIsDisabled:
            let topmostViewController = UIApplication.shared.topmostViewController(onlyFullScreen: false)
            let guestLinksLearnMoreHandler: ((UIAlertAction) -> Swift.Void) = { _ in
                WireURLs.shared.guestLinksInfo.open(from: topmostViewController)
            }
            alert.addAction(UIAlertAction(
                title: L10n.Localizable.UrlAction.JoinConversation.Error.Alert.LearnMore.action,
                style: .default,
                handler: guestLinksLearnMoreHandler
            ))
        default:
            break
        }
        presentAlert(alert)
    }

}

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

import LocalAuthentication
import MobileCoreServices
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WireCommonComponents
import WireDataModel
import WireDesign
import WireDomain
import WireFoundation
import WireLinkPreview
import WireLocators
import WireLogging
import WireNetwork
import WireShareEngine
import WireUtilities

typealias Completion = () -> Void

/// The delay after which a progess view controller will be displayed if all messages are not yet sent.
private let progressDisplayDelay: TimeInterval = 0.5

private enum LocalAuthenticationStatus {
    case disabled
    case denied
    case granted
}

/// The main screen of the share extension, where the user writes a message and picks the conversation.
final class ComposeViewController: UIViewController {

    // MARK: - Elements

    private let model = ComposeViewModel()

    private lazy var sendButton: UIBarButtonItem = {
        let button = UIBarButtonItem(
            title: L10n.ShareExtension.SendButton.title,
            style: .done,
            target: self,
            action: #selector(appendPostTapped)
        )
        button.accessibilityIdentifier = Locators.ShareExtensionPage.sendButtonOnShareExtension.rawValue
        button.isEnabled = false
        return button
    }()

    lazy var preview: PreviewImageView = {
        let imageView = PreviewImageView(frame: .zero)
        imageView.clipsToBounds = true
        imageView.shouldGroupAccessibilityChildren = true
        imageView.isAccessibilityElement = false
        return imageView
    }()

    private let context: NSExtensionContext?
    private var postContent: PostContent?
    private var sharingSession: SharingSession?

    /// Prevents a second send while the first one is in progress.
    private var isSending = false
    private var isCompletingShare = false

    /// stores extensionContext?.attachments
    private var attachments: [AttachmentType: [NSItemProvider]] = [:]

    private var currentAccount: Account? {
        didSet {
            localAuthenticationStatus = .denied
        }
    }

    private var localAuthenticationStatus: LocalAuthenticationStatus = .denied
    private var observer: SendableBatchObserver?
    private let networkStatusObservable: any NetworkStatusObservable = NetworkStatus.shared
    private weak var progressViewController: SendingProgressViewController?
    private var didAppear = false

    lazy var unlockViewController = UnlockViewController()

    // MARK: - Host App State

    private var accountManager: AccountManager? {
        guard
            let currentAppVersion = Bundle.main.shortVersionString,
            let applicationGroupIdentifier = Bundle.main.applicationGroupIdentifier
        else {
            return nil
        }
        let sharedContainerURL = FileManager.sharedContainerDirectory(for: applicationGroupIdentifier)
        let accountURLs = AccountURLs(root: sharedContainerURL)
        return try? AccountManager(
            currentAppVersion: currentAppVersion,
            directory: accountURLs.accounts
        )
    }

    // MARK: - Configuration

    /// - parameter extensionContext: The context of the extension's principal view controller.
    ///   Only the principal view controller gets it from the system.
    init(extensionContext: NSExtensionContext?) {
        self.context = extensionContext
        super.init(nibName: nil, bundle: nil)
        setUpObserver()
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var extensionContext: NSExtensionContext? {
        context
    }

    private func setUpObserver() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(extensionHostDidEnterBackground),
            name: .NSExtensionHostDidEnterBackground,
            object: nil
        )
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        WireLogger.shareExtension.info("share extension loaded")
        currentAccount = accountManager?.selectedAccount
        ExtensionBackupExcluder.exclude()

        if let sortedAttachments = extensionContext?.attachments.sorted {
            attachments = sortedAttachments
        }

        postContent = PostContent(attachments: extensionContext?.attachments ?? [])
        setupNavigationBar()
        setUpComposeView()
        observeText()
        appendSharedTextToEditor()
        appendTextToEditor()
        appendFileTextToEditor()
        updatePreview()

        Task { @MainActor in
            await updateAccount(currentAccount)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        guard !didAppear else { return }
        didAppear = true

        if authenticatedAccounts.isEmpty {
            presentNotSignedInMessage()
        }
    }

    private func setupNavigationBar() {
        let iconSize = CGSize(width: 32, height: 26.3)
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel,
            primaryAction: UIAction { [weak self] _ in
                self?.cancel()
            }
        )
        navigationItem.rightBarButtonItem = sendButton
        navigationItem.titleView = UIImageView(
            image: WireStyleKit.imageOfLogo(color: UIColor.Wire.primaryLabel)
                .downscaling(to: iconSize)
        )
    }

    private func setUpComposeView() {
        let composeView = ComposeView(
            model: model,
            preview: preview,
            onChooseAccount: { [weak self] in
                self?.presentChooseAccount()
            },
            onChooseConversation: { [weak self] in
                self?.presentChooseConversation()
            }
        )

        let hostingController = UIHostingController(rootView: composeView)
        addChild(hostingController)
        view.addSubview(hostingController.view)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        hostingController.didMove(toParent: self)

        updateAccountRow()
    }

    private var authenticatedAccounts: [Account] {
        guard let accountManager else { return [] }
        return accountManager.accounts.filter { BackendEnvironment.shared.isAuthenticated($0) }
    }

    private func recreateSharingSession(account: Account?) async throws {
        guard
            let account,
            let appGroupID = Bundle.main.applicationGroupIdentifier,
            Bundle.main.hostBundleIdentifier != nil,
            let bundleInfo = Bundle.main.infoDictionary,
            let buildNumber = bundleInfo[kCFBundleVersionKey as String] as? String
        else {
            return
        }

        let appContainerURL = FileManager.sharedContainerDirectory(for: appGroupID)

        let loader = try SharingSessionLoader(
            account: account,
            appContainerURL: appContainerURL,
            appGroupID: appGroupID,
            buildNumber: buildNumber,
            sharedUserDefaults: .applicationGroup,
            minTLSVersion: SecurityFlags.minTLSVersion.stringValue
        )

        if DeveloperFlag.simulateMainAppRequiredError.isOn {
            throw SharingSessionLoader.Failure.mainAppRequired(message: "simulated developer flag")
        }

        sharingSession = try await loader.load()
    }

    /// Only shows the account row if there is more than one account.
    private func updateAccountRow() {
        if let count = accountManager?.numberOfAccounts, count > 1 {
            model.accountName = currentAccount?.shareExtensionDisplayName ?? ""
        } else {
            model.accountName = nil
        }
    }

    // MARK: - Events

    @objc
    private func extensionHostDidEnterBackground() {
        postContent?.cancel { [weak self] in
            self?.cancel()
        }
    }

    private func cancel() {
        extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }

    // MARK: - Editing

    /// Enables the send button if the content can be sent.
    private func updateSendButton() {
        let canSend = sharingSession != nil && postContent?.target != nil && !model.isTextTooLong
        sendButton.isEnabled = canSend && !isSending
    }

    /// Updates the send button whenever the text changes.
    private func observeText() {
        withObservationTracking {
            _ = model.isTextTooLong
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.updateSendButton()
                self?.observeText()
            }
        }
    }

    private func appendToEditor(_ text: String) {
        let separator = model.text.isEmpty ? "" : "\n"
        model.text += separator + text
    }

    /// Copies text shared by the host app into the text field.
    ///
    /// `SLComposeServiceViewController`, which was used before, did this automatically.
    private func appendSharedTextToEditor() {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []

        let contentTexts = items
            .compactMap { $0.attributedContentText?.string }
            .filter { !$0.isEmpty }

        guard contentTexts.isEmpty else {
            appendToEditor(contentTexts.joined(separator: "\n"))
            return
        }

        // Plain text that isn't also another kind of attachment, e.g. a URL.
        let textItem = items
            .flatMap { $0.attachments ?? [] }
            .first { [$0].sorted.isEmpty && $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }

        textItem?.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, error in
            error?.log(message: "Unable to fetch shared text")

            let text: String? = switch item {
            case let string as String: string
            case let data as Data: String(data: data, encoding: .utf8)
            default: nil
            }

            guard let text, !text.isEmpty else { return }
            DispatchQueue.main.async {
                self.appendToEditor(text)
                // A link in the text can be previewed.
                self.updatePreview()
            }
        }
    }

    /// If there is a URL attachment, copy the text of the URL attachment into the text field
    private func appendTextToEditor() {
        guard let urlItems = attachments[.url] else {
            return
        }

        urlItems.first?.fetchURL { url in
            DispatchQueue.main.async {
                guard let url, !url.isFileURL else { return }
                self.appendToEditor(url.absoluteString)
            }
        }
    }

    /// If there is a File URL attachment, copy the filename of the URL attachment into the text field
    private func appendFileTextToEditor() {
        guard let urlItems = attachments[.fileUrl] else {
            return
        }

        urlItems.first?.loadItem(
            forTypeIdentifier: UTType.fileURL.identifier,
            options: nil,
            completionHandler: { url, error in
                error?.log(message: "Unable to fetch URL for type URL")
                guard let url = url as? URL, url.isFileURL else { return }

                let filename = url.lastPathComponent

                DispatchQueue.main.async {
                    self.appendToEditor(filename)
                }

            }
        )
    }

    /// Invoked when the user wants to post.
    @objc
    private func appendPostTapped() {
        WireLogger.shareExtension
            .info("user wants to send content with \(postContent?.attachments.count ?? 0) attachments")

        guard !isSending else {
            WireLogger.shareExtension.warn("ignoring send: already sending")
            return
        }

        guard let sharingSession else {
            WireLogger.shareExtension.error("failed to send attachments: no sharing session")
            return
        }

        isSending = true
        updateSendButton()

        postContent?.send(text: model.text, sharingSession: sharingSession) { [weak self] progress in
            guard let self, let postContent else { return }

            switch progress {
            case .preparing:
                WireLogger.shareExtension.info("progress event: preparing")
                DispatchQueue.main.asyncAfter(deadline: .now() + progressDisplayDelay) {
                    guard !postContent.sentAllSendables, self.progressViewController == nil else { return }
                    self.presentSendingProgress(mode: .preparing)
                }

            case .startingSending:
                WireLogger.shareExtension.info("progress event: start sending")
                DispatchQueue.main.asyncAfter(deadline: .now() + progressDisplayDelay) {
                    guard !postContent.sentAllSendables, self.progressViewController == nil else { return }
                    self.presentSendingProgress(mode: .sending)
                }

            case let .sending(progress):
                WireLogger.shareExtension.info("progress event: sending with progress: (\(progress))")
                progressViewController?.progress = progress

            case .done:
                WireLogger.shareExtension.info("progress event: done")
                // Cancellation also emits .done; only confirm messages that were actually sent.
                if postContent.sentAllSendables {
                    presentSendingSuccess()
                    return
                }
                UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseIn, animations: {
                    self.view.alpha = 0
                    self.navigationController?.view.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
                }, completion: { _ in
                    self.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
                })

            case let .conversationDidDegrade((users, strategyChoice)):
                WireLogger.shareExtension.warn("progress event: converation did degrade")
                if let conversation = postContent.target {
                    conversationDidDegrade(
                        change: ConversationDegradationInfo(conversation: conversation, users: users),
                        callback: strategyChoice
                    )
                }

            case .timedOut:
                WireLogger.shareExtension.error("progress event: timed out")
                popConfigurationViewController()

                // The messages stay in the conversation and can be resent from the app. Sending again from here
                // would duplicate them, so the extension closes.
                let alert = UIAlertController(
                    title: L10n.ShareExtension.Timeout.title,
                    message: L10n.ShareExtension.Timeout.message,
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(
                    title: L10n.General.ok,
                    style: .cancel,
                    handler: { _ in
                        self.extensionContext?.completeRequest(returningItems: [])
                    }
                ))

                present(alert, animated: true)

            case let .error(error):
                WireLogger.shareExtension.error("progress event: error: \(error.localizedDescription)")

                if let errorDescription = (error as? UnsentSendableError)?.errorDescription {
                    let alert = UIAlertController(
                        title: nil,
                        message: errorDescription,
                        preferredStyle: .alert
                    )
                    alert.addAction(UIAlertAction(
                        title: L10n.General.ok,
                        style: .cancel,
                        handler: { _ in
                            self.extensionContext?.completeRequest(returningItems: [])
                        }
                    ))

                    present(alert, animated: true) {
                        self.popConfigurationViewController()
                    }
                }

            case .fileSharingRestriction:
                WireLogger.shareExtension.warn("progress event: file sharing restricted")
                // Nothing was sent, so sending is possible again.
                isSending = false
                updateSendButton()

                let alert = UIAlertController(
                    title: L10n.ShareExtension.Feature.Flag.FileSharing.Alert.title,
                    message: L10n.ShareExtension.Feature.Flag.FileSharing.Alert.message,
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(
                    title: L10n.General.ok,
                    style: .cancel
                ))

                present(alert, animated: true)
            }
        }
    }

    // MARK: - Preview

    func updatePreview() {
        AttachmentPreviewLoader.fetchMainAttachmentPreview(
            text: model.text,
            extensionContext: extensionContext
        ) { previewItem, displayMode in
            DispatchQueue.main.async {
                guard let previewItem else {
                    self.preview.image = nil
                    self.model.isPreviewVisible = false
                    return
                }

                switch previewItem {
                case let .image(image):
                    self.preview.image = image
                    self.preview.displayMode = displayMode

                case let .placeholder(iconType):
                    self.preview.setIcon(iconType, size: .medium, color: UIColor.Wire.secondaryLabel)

                case let .remoteURL(url):
                    self.preview.setIcon(.browser, size: .medium, color: UIColor.Wire.secondaryLabel)
                    self.fetchWebsitePreview(for: url)
                }

                self.preview.displayMode = displayMode
                self.model.isPreviewVisible = true
            }
        }
    }

    /// Fetches the preview image for the given website.
    private func fetchWebsitePreview(for url: URL) {
        sharingSession?.downloadLinkPreviews(inText: url.absoluteString, excluding: []) { previews in
            let previewImage: UIImage?

                // Size the image to fill the image view
                = if let imageData = previews.first?.imageData.first,
                let image = UIImage(data: imageData) {
                image.downsized(shorterSizeLength: PreviewDisplayMode.size.shortestLength)
            } else {
                nil
            }

            DispatchQueue.main.async {
                self.preview.displayMode = .link
                self.preview.image = previewImage
            }
        }
    }

    // MARK: - Transitions

    private func pushConfigurationViewController(_ viewController: UIViewController) {
        navigationController?.pushViewController(viewController, animated: true)
    }

    private func popConfigurationViewController() {
        navigationController?.popViewController(animated: true)
    }

    private func presentSendingSuccess() {
        guard !isCompletingShare else { return }
        isCompletingShare = true
        view.endEditing(true)

        let context = extensionContext
        guard let navigationController else {
            context?.completeRequest(returningItems: [], completionHandler: nil)
            return
        }

        let confirmation = UIHostingController(rootView: ShareSuccessView {
            context?.completeRequest(returningItems: [], completionHandler: nil)
        })
        confirmation.navigationItem.hidesBackButton = true
        navigationController.setViewControllers([confirmation], animated: false)
    }

    private func presentSendingProgress(mode: SendingProgressViewController.ProgressMode) {
        let progressSendingViewController =
            SendingProgressViewController(networkStatusObservable: networkStatusObservable)
        progressViewController?.mode = mode

        progressSendingViewController.cancelHandler = { [weak self] in
            self?.postContent?.cancel {
                self?.cancel()
            }
        }

        progressViewController = progressSendingViewController
        pushConfigurationViewController(progressSendingViewController)
    }

    private func presentNotSignedInMessage() {
        let notSignedInViewController = NotSignedInViewController()

        notSignedInViewController.closeHandler = { [weak self] in
            self?.cancel()
        }

        pushConfigurationViewController(notSignedInViewController)
    }

    func updateState(conversation: WireShareEngine.Conversation?) {
        model.conversationName = conversation?.name
        postContent?.target = conversation
    }

    @MainActor
    func updateAccount(_ account: Account?) async {

        var account = account
        let authenticated = authenticatedAccounts

        // If the current account is not authenticated (e.g. device removed from another client)
        // and there are other accounts authenticated, it switches to the first available.

        let accountAuthenticated = account.flatMap(BackendEnvironment.shared.isAuthenticated) ?? false

        if let firstLogged = authenticated.first, account == currentAccount, accountAuthenticated == false {
            account = firstLogged
        }

        do {
            try await recreateSharingSession(account: account)

            // Only switch once the session of the new account is loaded, so that the account row,
            // the conversation picker and Send all use the same account.
            currentAccount = account
            updateAccountRow()
            // The conversation belongs to the previous sharing session, so it has to be chosen again.
            model.conversationName = nil
            postContent?.target = nil
            updateSendButton()
        } catch URLError.notConnectedToInternet, URLError.networkConnectionLost {
            presentError(message: L10n.ShareExtension.NoInternetConnection.title)
        } catch NetworkStackError.backendAPIVersionObsolete {
            presentError(
                title: L10n.ShareExtension.Error.UpdateRequired.title,
                message: L10n.ShareExtension.Error.UpdateRequired.obsoleteBackend
            )
        } catch NetworkStackError.clientAPIVersionObsolete, SharingSessionLoader.Failure.buildIsBlacklisted {
            presentError(
                title: L10n.ShareExtension.Error.UpdateRequired.title,
                message: L10n.ShareExtension.Error.UpdateRequired.obsoleteClient
            )
        } catch let SharingSessionLoader.Failure.mainAppRequired(message) {
            WireLogger.shareExtension.error(
                "main app required: \(message)",
                attributes: .safePublic
            )
            presentError(
                title: L10n.ShareExtension.Error.OpenApp.title,
                message: L10n.ShareExtension.Error.OpenApp.message
            )
        } catch let error as SharingSession.InitializationError {
            guard error == .loggedOut else { return }

            let alert = UIAlertController(
                title: L10n.ShareExtension.LoggedOut.title,
                message: L10n.ShareExtension.LoggedOut.message,
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(
                title: L10n.General.ok,
                style: .cancel
            ))

            self.present(alert, animated: true)
            return
        } catch { // any other error
            return
        }
    }

    private func presentChooseAccount() {
        showChooseAccount()
    }

    private func presentChooseConversation() {
        requireLocalAuthenticationIfNeeded { [weak self] in
            guard let self,
                  localAuthenticationStatus == .granted else { return }

            showChooseConversation()
        }
    }

    func showChooseConversation() {

        guard let sharingSession else { return }

        let allConversations = sharingSession.writeableNonArchivedConversations + sharingSession
            .writebleArchivedConversations
        let conversationSelectionViewController = ConversationSelectionViewController(conversations: allConversations)

        conversationSelectionViewController.selectionHandler = { [weak self] conversation in
            self?.updateState(conversation: conversation)
            self?.popConfigurationViewController()
            self?.updateSendButton()
        }

        pushConfigurationViewController(conversationSelectionViewController)
    }

    func showChooseAccount() {

        guard let accountManager else { return }
        let accountSelectionViewController = AccountSelectionViewController(
            accounts: accountManager.sortedAccounts(),
            current: currentAccount
        )

        accountSelectionViewController.selectionHandler = { [weak self] account in
            Task { @MainActor in
                await self?.updateAccount(account)
                self?.popConfigurationViewController()
                self?.updateSendButton()
            }
        }

        pushConfigurationViewController(accountSelectionViewController)
    }

    private func conversationDidDegrade(
        change: ConversationDegradationInfo,
        callback: @escaping DegradationStrategyChoice
    ) {

        typealias MetaDegradedLocale = L10n.ShareExtension.Meta.Degraded

        let title = titleForMissingClients(causedBy: change)
        let alert = createDegradationAlert(title: title, message: MetaDegradedLocale.dialogMessage, callback: callback)

        present(alert, animated: true)
    }

    private func createDegradationAlert(
        title: String,
        message: String,
        callback: @escaping DegradationStrategyChoice
    ) -> UIAlertController {

        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)

        alert.addAction(UIAlertAction(
            title: L10n.ShareExtension.Meta.Degraded.sendAnywayButton,
            style: .destructive,
            handler: { _ in
                self.handleSendAnyway(callback)
            }
        ))
        alert.addAction(UIAlertAction(
            title: L10n.ShareExtension.Meta.Degraded.cancelSendingButton,
            style: .cancel,
            handler: { _ in
                self.handleCancelSending(callback)
            }
        ))

        return alert
    }

    private func handleSendAnyway(_ callback: DegradationStrategyChoice) {
        callback(.sendAnyway)
    }

    private func handleCancelSending(_ callback: DegradationStrategyChoice) {
        callback(.cancelSending)
    }

    private func titleForMissingClients(causedBy change: ConversationDegradationInfo) -> String {
        if change.conversation.legalHoldStatus == .pendingApproval {
            return L10n.ShareExtension.Meta.Legalhold.sendAlertTitle
        }

        let usersString = formattedUserNames(from: change.users)
        return degradationMessageForUsers(usersString, count: change.users.count)
    }

    private func formattedUserNames(from users: Set<ZMUser>) -> String {
        users.compactMap(\.name).joined(separator: ", ")
    }

    private func degradationMessageForUsers(_ users: String, count: Int) -> String {
        typealias DegradationReasonMessageLocale = L10n.ShareExtension.Meta.Degraded.DegradationReasonMessage
        return count > 1 ? DegradationReasonMessageLocale.plural(users) : DegradationReasonMessageLocale.singular(users)
    }

    private func presentError(
        title: String? = nil,
        message: String
    ) {
        let alert = UIAlertController(
            title: title,
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(
            title: L10n.General.ok,
            style: .cancel
        ))

        present(alert, animated: true)
    }

}

// MARK: - Authentication

extension ComposeViewController {

    /// @param completion; called when authentication evaluation is completed.
    private func requireLocalAuthenticationIfNeeded(with completion: @escaping Completion) {
        guard
            let sharingSession,
            sharingSession.appLockController.isActive || sharingSession.encryptMessagesAtRest
        else {
            localAuthenticationStatus = .granted
            completion()
            return
        }

        guard localAuthenticationStatus == .denied || sharingSession.isDatabaseLocked else {
            completion()
            return
        }

        let appLock = sharingSession.appLockController

        let description = L10n.ShareExtension.PrivacySecurity.LockApp.description
        let passcodePreference: AppLockPasscodePreference = if sharingSession.encryptMessagesAtRest {
            .deviceOnly
        } else if appLock.requireCustomPasscode {
            .customOnly
        } else {
            .deviceThenCustom
        }

        appLock.evaluateAuthentication(
            passcodePreference: passcodePreference,
            description: description
        ) { [weak self] result in
            guard let self else { return }

            DispatchQueue.main.async {
                if case .granted = result {
                    try? self.sharingSession?.unlockDatabase()
                }

                self.authenticationEvaluated(with: result, completion: completion)
            }
        }
    }

    private func authenticationEvaluated(with result: AppLockAuthenticationResult, completion: @escaping Completion) {
        switch result {
        case .granted:
            localAuthenticationStatus = .granted
            completion()
        case .needCustomPasscode:
            let isCustomPasscodeSet = sharingSession?.appLockController.isCustomPasscodeSet ?? false
            if !isCustomPasscodeSet {
                let alert = UIAlertController(
                    title: "",
                    message: L10n.ShareExtension.Unlock.Alert.message,
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(
                    title: L10n.General.ok,
                    style: .cancel
                ))

                present(alert, animated: true, completion: nil)

                localAuthenticationStatus = .denied
                completion()
            } else {
                requestCustomPasscode { [weak self] status in
                    guard let self else { return }

                    localAuthenticationStatus = status
                    completion()
                }
            }
        default:
            localAuthenticationStatus = .denied
            completion()
        }
    }

    private func requestCustomPasscode(with callback: @escaping (_ status: LocalAuthenticationStatus) -> Void) {
        presentUnlockScreen { [weak self] customPasscode in
            guard let self else { return }

            guard
                let passcode = customPasscode,
                !passcode.isEmpty,
                let appLock = sharingSession?.appLockController,
                appLock.evaluateAuthentication(customPasscode: passcode) == .granted
            else {
                unlockViewController.showWrongPasscodeMessage()
                callback(.denied)
                return
            }

            popConfigurationViewController()
            callback(.granted)
        }
    }

    private func presentUnlockScreen(with callback: @escaping (_ password: String?) -> Void) {
        pushConfigurationViewController(unlockViewController)

        unlockViewController.callback = callback
    }
}

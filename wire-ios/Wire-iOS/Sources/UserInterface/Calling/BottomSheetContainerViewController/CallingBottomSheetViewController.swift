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

import avs
import UIKit
import WireDataModel
import WireDesign
import WireLogging
import WireSyncEngine

protocol ActiveCallViewControllerDelegate: AnyObject {
    func activeCallViewControllerDidDisappear(
        _ activeCallViewController: UIViewController,
        for conversation: ZMConversation?
    )
}

protocol CallInfoConfigurationObserver: AnyObject {
    func didUpdateConfiguration(configuration: CallInfoConfiguration)
}

final class CallingBottomSheetViewController: BottomSheetContainerViewController {
    private let bottomSheetMaxHeight = UIScreen.main.bounds.height * 0.7

    weak var delegate: ActiveCallViewControllerDelegate?
    private var participantsObserverToken: Any?
    private var voiceChannel: VoiceChannel
    private let headerBar = CallHeaderBar()
    private let overlay = PassThroughOpaqueView()
    private var callStateObserverToken: Any?
    private weak var callDurationTimer: Timer?
    private var callInfoConfiguration: CallInfoConfiguration?
    private var securityEstablishedAt: TimeInterval?
    private var keyUpdates = CallSecurityKeyUpdates()
    private var lastVisibleKeyUpdate: CallSecurityKeyUpdates.Message?
    private var lastKeyUpdateAnnouncement: TimeInterval?

    private var securityExplainer: CallSecurityExplainerViewController? {
        children.compactMap { $0 as? CallSecurityExplainerViewController }.first
    }

    private let callDegradationController = CallDegradationController()

    var bottomSheetMinimalOffset: CGFloat {
        callingActionsInfoViewController.actionsViewHeightConstraint.constant
    }

    let userSession: UserSession

    let callingActionsInfoViewController: CallingActionsInfoViewController
    var visibleVoiceChannelViewController: CallViewController {
        didSet {
            transition(to: visibleVoiceChannelViewController, from: oldValue)
        }
    }

    init(
        voiceChannel: VoiceChannel,
        userSession: UserSession
    ) {
        self.voiceChannel = voiceChannel
        self.userSession = userSession

        self.visibleVoiceChannelViewController = CallViewController(
            voiceChannel: voiceChannel,
            selfUser: userSession.selfUser,
            isOverlayEnabled: false,
            userSession: userSession
        )
        self.callingActionsInfoViewController = CallingActionsInfoViewController(
            participants: voiceChannel.getParticipantsList(),
            selfUser: userSession.selfUser
        )
        super.init(
            contentViewController: visibleVoiceChannelViewController,
            bottomSheetViewController: callingActionsInfoViewController,
            bottomSheetConfiguration: .init(height: bottomSheetMaxHeight, initialOffset: 112.0)
        )

        callingActionsInfoViewController
            .setCallingActionsViewDelegate(actionsDelegate: visibleVoiceChannelViewController)
        callingActionsInfoViewController.actionsView.bottomSheetScrollingDelegate = self
        callingActionsInfoViewController.delegate = self

        visibleVoiceChannelViewController.configurationObserver = self
        self.participantsObserverToken = voiceChannel.addParticipantObserver(self)
        visibleVoiceChannelViewController.delegate = self

        callDegradationController.targetViewController = self
        view.insertSubview(overlay, belowSubview: bottomSheetViewController.view)
        view.insertSubview(headerBar, belowSubview: overlay)
        setupViews()
        addConstraints()
        didUpdateConfiguration(configuration: visibleVoiceChannelViewController.callInfoConfiguration)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopCallDurationTimer()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        // This is a hack for testing as a real ZMUserSession is not available
        guard userSession is ZMUserSession else {
            WireLogger.calling.error("UserSession not available when initializing \(type(of: self))")
            return
        }
        callStateObserverToken = WireCallCenterV3.addCallStateObserver(
            observer: self,
            contextProvider: userSession.contextProvider
        )
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visibleVoiceChannelViewController.reloadGrid()
    }

    private func setupViews() {
        view.backgroundColor = SemanticColors.View.backgroundDefault
        headerBar.minimalizeButton.addTarget(self, action: #selector(hideCallView), for: .touchUpInside)
        headerBar.securityButton.addTarget(self, action: #selector(showCallSecurityExplainer), for: .touchUpInside)
        overlay.alpha = 0.0
        overlay.backgroundColor = SemanticColors.View.backgroundCallOverlay
        addToSelf(callDegradationController)
        callDegradationController.delegate = self
    }

    private func addConstraints() {
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        overlay.translatesAutoresizingMaskIntoConstraints = false
        callDegradationController.view.fitIn(view: view)

        NSLayoutConstraint.activate([
            headerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerBar.bottomAnchor.constraint(equalTo: visibleVoiceChannelViewController.view.topAnchor)
                .withPriority(.required),
            overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: view.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    // after rotating device recalculate bottom sheet max height
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        updateConstraints(forHeight: size.height)
    }

    private func updateConstraints(forHeight height: CGFloat) {
        let isLandscape = UIDevice.current.twoDimensionOrientation.isLandscape
        // if landscape then bottom sheet should take whole screen (without headerBar)
        let bottomSheetMaxHeight = isLandscape ? (height - headerBar.bounds.height) : bottomSheetMaxHeight
        let newConfiguration = BottomSheetConfiguration(
            height: bottomSheetMaxHeight,
            initialOffset: bottomSheetMinimalOffset
        )
        guard configuration != newConfiguration else { return }
        configuration = newConfiguration
        callingActionsInfoViewController.updateActionViewHeight()
        callingActionsInfoViewController.actionsView.viewWillRotate(toPortrait: !isLandscape)
        hideBottomSheet()
    }

    override func didChangeState() {
        switch state {
        case .initial:
            visibleVoiceChannelViewController.view.accessibilityElementsHidden = false
            visibleVoiceChannelViewController.view.isUserInteractionEnabled = true
        case .full:
            visibleVoiceChannelViewController.view.accessibilityElementsHidden = true
            visibleVoiceChannelViewController.view.isUserInteractionEnabled = false
        }
    }

    func transition(to toViewController: CallViewController, from fromViewController: CallViewController) {
        guard toViewController != fromViewController else { return }
        addChild(toViewController)

        transition(
            from: fromViewController,
            to: toViewController,
            duration: 0.35,
            options: .transitionCrossDissolve,
            animations: nil,
            completion: { _ in
                self.addContentViewController(contentViewController: toViewController)
                NSLayoutConstraint.activate(
                    [
                        self.headerBar.bottomAnchor.constraint(equalTo: toViewController.view.topAnchor)
                            .withPriority(.required)
                    ]
                )
                fromViewController.removeFromParent()
                self.view.bringSubviewToFront(self.bottomSheetViewController.view)
                if let securityExplainer = self.securityExplainer {
                    self.view.bringSubviewToFront(securityExplainer.view)
                }
            }
        )
    }

    func updateVisibleVoiceChannelViewController() {
        guard
            let conversation = (userSession as? ZMUserSession)?.priorityCallConversation,
            visibleVoiceChannelViewController.conversation != conversation,
            let voiceChannel = conversation.voiceChannel
        else {
            return
        }

        securityExplainer?.close()
        resetSecurityState()
        visibleVoiceChannelViewController.configurationObserver = nil
        self.voiceChannel = voiceChannel
        visibleVoiceChannelViewController = CallViewController(
            voiceChannel: voiceChannel,
            selfUser: userSession.selfUser,
            isOverlayEnabled: false,
            userSession: userSession
        )
        visibleVoiceChannelViewController.configurationObserver = self
        visibleVoiceChannelViewController.delegate = self
        callingActionsInfoViewController
            .setCallingActionsViewDelegate(actionsDelegate: visibleVoiceChannelViewController)
        callingActionsInfoViewController.participants = voiceChannel.getParticipantsList()
        participantsObserverToken = voiceChannel.addParticipantObserver(self)
        didUpdateConfiguration(configuration: visibleVoiceChannelViewController.callInfoConfiguration)
    }

    override func bottomSheetChangedOffset(fullHeightPercentage: CGFloat) {
        overlay.alpha = fullHeightPercentage * 0.7
    }

    private func updateSecurityState() {
        guard case .established = callInfoConfiguration?.state else {
            resetSecurityState()
            if callInfoConfiguration?.state == .terminating {
                securityExplainer?.close()
            }
            return
        }
        guard securityEstablishedAt == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let callAge = max(0, Date.now.timeIntervalSince(voiceChannel.callStartDate ?? .now))
        securityEstablishedAt = now - callAge
        updateSecurityParticipants(voiceChannel.participants)
        startCallDurationTimer()
    }

    private func resetSecurityState() {
        stopCallDurationTimer()
        securityEstablishedAt = nil
        keyUpdates.reset()
        lastVisibleKeyUpdate = nil
    }

    private func updateSecurityParticipants(_ participants: [CallParticipant]) {
        guard let securityEstablishedAt else { return }
        let people = participants.reduce(into: [String: String]()) { people, participant in
            guard !participant.user.isSelfUser else { return }
            people[participant.userId.serialized] = participant.user.name ?? L10n.Localizable.Conversation.Status
                .someone
        }
        let now = ProcessInfo.processInfo.systemUptime
        keyUpdates.update(
            people: people,
            at: now,
            suppressChanges: now - securityEstablishedAt < 5
        )
        updateHeader()
    }

    private func updateHeader() {
        guard let configuration = callInfoConfiguration else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let state: CallHeaderBar.SecurityState?
        switch configuration.state {
        case .ringingOutgoing, .connecting, .reconnecting:
            state = .connecting
        case .established:
            keyUpdates.tick(at: now)
            if let securityEstablishedAt, now - securityEstablishedAt < 3 {
                state = .intro
            } else if let message = keyUpdates.message {
                state = .updating(message)
            } else {
                state = .resting(duration: configuration.displayString)
            }
        case .none, .ringingIncoming, .terminating:
            state = nil
        }
        headerBar.updateConfiguration(configuration: configuration, securityState: state)
        announceKeyUpdate(at: now)
    }

    private func announceKeyUpdate(at now: TimeInterval) {
        let message = keyUpdates.message
        guard message != lastVisibleKeyUpdate else { return }
        lastVisibleKeyUpdate = message
        guard
            let message,
            UIAccessibility.isVoiceOverRunning,
            view.window != nil,
            presentedViewController == nil,
            securityExplainer == nil,
            lastKeyUpdateAnnouncement.map({ now - $0 >= 30 }) ?? true
        else { return }
        lastKeyUpdateAnnouncement = now
        UIAccessibility.post(notification: .announcement, argument: message.text)
    }

    private func startCallDurationTimer() {
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.updateHeader()
        }
        RunLoop.main.add(timer, forMode: .common)
        callDurationTimer = timer
    }

    @objc
    private func showCallSecurityExplainer() {
        guard presentedViewController == nil else { return }
        CallSecurityExplainerViewController.show(in: self, sourceView: headerBar.securityButton)
    }

    private func stopCallDurationTimer() {
        callDurationTimer?.invalidate()
        callDurationTimer = nil
    }
}

extension CallingBottomSheetViewController: CallInfoConfigurationObserver {
    func didUpdateConfiguration(configuration: CallInfoConfiguration) {
        let stateChanged = configuration.state != callInfoConfiguration?.state
        callInfoConfiguration = configuration
        updateSecurityState()
        updateHeader()
        if stateChanged {
            visibleVoiceChannelViewController.reloadGrid()
        }

        callDegradationController.state = configuration.degradationState
        callingActionsInfoViewController.didUpdateConfiguration(configuration: configuration)
        panGesture.isEnabled = !configuration.state.isIncoming
        updateConstraints(forHeight: view.bounds.height)
    }
}

extension CallingBottomSheetViewController: WireCallCenterCallParticipantObserver {
    func callParticipantsDidChange(conversation: ZMConversation, participants: [CallParticipant]) {
        guard conversation == voiceChannel.conversation else { return }
        callingActionsInfoViewController.participants = voiceChannel.getParticipantsList()
        updateSecurityParticipants(participants)
    }
}

extension CallingBottomSheetViewController: WireCallCenterCallStateObserver {
    func callCenterDidChange(
        callState: CallState,
        conversation: ZMConversation,
        caller: UserType,
        timestamp: Date?,
        previousCallState: CallState?,
        callEndReason: CallClosedReason?
    ) {
        updateVisibleVoiceChannelViewController()
    }
}

extension CallingBottomSheetViewController: CallDegradationControllerDelegate {
    func continueDegradedCall() {
        visibleVoiceChannelViewController.callingActionsViewPerformAction(.continueDegradedCall)
    }

    func cancelDegradedCall() {
        visibleVoiceChannelViewController.callingActionsViewPerformAction(.terminateDegradedCall)
    }
}

extension CallingBottomSheetViewController: CallViewControllerDelegate {
    func callViewControllerDidDisappear(
        _ callController: CallViewController,
        for conversation: ZMConversation?
    ) {
        delegate?.activeCallViewControllerDidDisappear(self, for: conversation)
    }

    @objc
    func hideCallView() {
        delegate?.activeCallViewControllerDidDisappear(self, for: voiceChannel.conversation)
    }
}

extension CallingBottomSheetViewController: CallingActionsInfoViewControllerDelegate {

    func actionsViewHeightChanged(to height: CGFloat) {
        updateMinimalOffset(height)
    }

    private func updateMinimalOffset(_ offset: CGFloat) {
        guard configuration.initialOffset != offset else { return }
        configuration = BottomSheetConfiguration(height: configuration.height, initialOffset: offset)
        hideBottomSheet()
    }
}

private extension VoiceChannel {
    func getParticipantsList() -> CallParticipantsList {
        let sortedParticipants = participants(
            ofKind: .all,
            activeSpeakersLimit: CallInfoConfiguration.maxActiveSpeakers
        )

        return orderedMeetingParticipants(sortedParticipants).map {
            CallParticipantsListCellConfiguration.callParticipant(
                user: HashBox(value: $0.user),
                callParticipantState: $0.state,
                activeSpeakerState: $0.activeSpeakerState
            )
        }
    }
}

private final class PassThroughOpaqueView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        false
    }
}

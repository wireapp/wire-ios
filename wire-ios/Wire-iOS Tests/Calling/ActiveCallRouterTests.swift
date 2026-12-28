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

import WireCommonComponents
import WireLocators
import XCTest

@testable import Wire

final class ActiveCallRouterTests: ZMSnapshotTestCase {

    var mockTopOverlayPresenter: MockTopOverlayPresenting!
    var sut: ActiveCallRouter<MockTopOverlayPresenting>!
    var userSession: UserSessionMock!
    var mainWindow: UIWindow!
    var rootViewController: RootPresentSpyViewController!

    override func setUp() {
        super.setUp()

        mockTopOverlayPresenter = .init()
        mockTopOverlayPresenter.dismissTopOverlayAnimated_MockMethod = { _ in }
        userSession = UserSessionMock()
        mainWindow = UIWindow()
        rootViewController = RootPresentSpyViewController()
        mainWindow.rootViewController = rootViewController
        sut = ActiveCallRouter(
            mainWindow: mainWindow,
            userSession: userSession,
            topOverlayPresenter: mockTopOverlayPresenter
        )
    }

    override func tearDown() {
        rootViewController = nil
        mainWindow = nil
        userSession = nil
        sut = nil
        mockTopOverlayPresenter = nil

        super.tearDown()
    }

    func testThat_ItExecutesPostCallAction_IfActiveCall_IsNotShown() {
        // given
        sut.isActiveCallShown = false
        var executed = false

        // when
        sut.executeOrSchedulePostCallAction { _ in
            executed = true
        }

        // then
        XCTAssertTrue(executed)
        XCTAssertNil(sut.scheduledPostCallAction)
    }

    func testThat_ItSavesPostCallAction_IfActiveCall_IsShown() {
        // given
        sut.isActiveCallShown = true
        var executed = false

        // when
        sut.executeOrSchedulePostCallAction { _ in
            executed = true
        }

        // then
        XCTAssertNotNil(sut.scheduledPostCallAction)
        XCTAssertFalse(executed)
        sut.scheduledPostCallAction? {}
        XCTAssertTrue(executed)
    }

    func testThat_ItRepresentsCall_WhenStateSaysShown_ButNoPresentedCallVCExists() {
        // given (stale state)
        let conversation = createOneOnOneConversation()
        let voiceChannel = MockVoiceChannel(conversation: conversation)
        let selfClient = MockUserClient()
        selfClient.remoteIdentifier = "selfClient123"
        MockUser.mockSelf().clients = Set([selfClient])

        sut.isActiveCallShown = true
        sut.isPresentingActiveCall = true
        XCTAssertNil(mainWindow.rootViewController?.presentedViewController)

        // when
        sut.presentActiveCall(for: voiceChannel, animated: false)

        // then
        XCTAssertEqual(rootViewController.presentCallCount, 1)
    }

    func testThat_ItDoesNotPresentAgain_WhenAlreadyPresentingAndNotStale() {
        // given
        let conversation = createOneOnOneConversation()
        let voiceChannel = MockVoiceChannel(conversation: conversation)
        let selfClient = MockUserClient()
        selfClient.remoteIdentifier = "selfClient123"
        MockUser.mockSelf().clients = Set([selfClient])

        sut.isPresentingActiveCall = true
        sut.isActiveCallShown = false

        // when
        sut.presentActiveCall(for: voiceChannel, animated: false)

        // then
        XCTAssertEqual(rootViewController.presentCallCount, 0)
    }

    func testThat_ItShowsCallTopOverlayAgain_AfterRootReplacement() {
        // given
        let conversation = createOneOnOneConversation()
        var events: [String] = []
        mockTopOverlayPresenter.presentTopOverlayAnimated_MockMethod = { _, _ in events.append("present") }
        mockTopOverlayPresenter.dismissTopOverlayAnimated_MockMethod = { animated in
            XCTAssertFalse(animated)
            events.append("dismiss")
        }
        sut.showCallTopOverlay(for: conversation)
        sut.showCallTopOverlay(for: conversation)

        // when
        sut.prepareForRootReplacement()
        sut.showCallTopOverlay(for: conversation)

        // then
        XCTAssertEqual(events, ["present", "dismiss", "present"])
    }

    func testThatCallTopOverlayIsReplacedOnlyWhenTheConversationChanges() {
        let first = createOneOnOneConversation()
        let second = createOneOnOneConversation()
        var events: [String] = []
        var presentedConversations: [ZMConversation] = []
        mockTopOverlayPresenter.presentTopOverlayAnimated_MockMethod = { controller, _ in
            guard let overlay = controller as? CallTopOverlayController else {
                return XCTFail("Expected a call top overlay")
            }
            presentedConversations.append(overlay.conversation)
            events.append("present")
        }
        mockTopOverlayPresenter.dismissTopOverlayAnimated_MockMethod = { animated in
            XCTAssertFalse(animated)
            events.append("dismiss")
        }

        sut.showCallTopOverlay(for: first)
        sut.showCallTopOverlay(for: first)
        sut.showCallTopOverlay(for: second)
        sut.showCallTopOverlay(for: second)

        XCTAssertEqual(presentedConversations, [first, second])
        XCTAssertEqual(events, ["present", "dismiss", "present"])
    }

    func testThat_ItKeepsRestoredCall_WhenEarlierDismissalCompletes() throws {
        // given
        let voiceChannel = MockVoiceChannel(conversation: createOneOnOneConversation())
        let selfClient = MockUserClient()
        selfClient.remoteIdentifier = "selfClient123"
        MockUser.mockSelf().clients = Set([selfClient])
        sut.presentActiveCall(for: voiceChannel, animated: false)
        let dismissed = try XCTUnwrap(rootViewController.presentedCallViewController)
        sut.prepareForRootReplacement()
        sut.presentActiveCall(for: voiceChannel, animated: false)
        let restored = try XCTUnwrap(rootViewController.presentedCallViewController)
        var actionCount = 0
        var completionCount = 0
        sut.executeOrSchedulePostCallAction { completion in
            actionCount += 1
            completion()
        }

        // when
        sut.activeCallDidDismiss(dismissed) { completionCount += 1 }

        // then
        XCTAssertTrue(sut.isActiveCallShown)
        XCTAssertNotNil(sut.scheduledPostCallAction)
        XCTAssertEqual(actionCount, 0)
        XCTAssertEqual(completionCount, 1)

        sut.activeCallDidDismiss(restored, completion: nil)
        XCTAssertFalse(sut.isActiveCallShown)
        XCTAssertNil(sut.scheduledPostCallAction)
        XCTAssertEqual(actionCount, 1)
    }

    func testThat_ItDeliversPostCallAction_AfterRootResetWithNoController() {
        // given
        sut.isActiveCallShown = true
        var actionCount = 0
        var completionCount = 0
        sut.executeOrSchedulePostCallAction { completion in
            actionCount += 1
            completion()
        }
        sut.prepareForRootReplacement()

        // when
        sut.dismissActiveCall(animated: false) { completionCount += 1 }
        sut.dismissActiveCall(animated: false, completion: nil)

        // then
        XCTAssertEqual(actionCount, 1)
        XCTAssertEqual(completionCount, 1)
        XCTAssertNil(sut.scheduledPostCallAction)
    }

    func testDismissesCallWhenSupportBrowserIsOpen() throws {
        let call = try presentCall()
        let browser = UIViewController()
        let browserPresented = expectation(description: "Browser presented")
        call.present(browser, animated: false) { browserPresented.fulfill() }
        wait(for: [browserPresented], timeout: 2)
        XCTAssertTrue(call.presentedViewController === browser)

        let dismissed = expectation(description: "Call dismissed")
        sut.dismissActiveCall(animated: false) { dismissed.fulfill() }
        wait(for: [dismissed], timeout: 1)

        XCTAssertNil(mainWindow.rootViewController?.presentedViewController)
        XCTAssertNil(browser.presentingViewController)
        XCTAssertFalse(sut.isActiveCallShown)
    }

    func testReturningFromEncryptionArticleKeepsCallOpen() throws {
        try XCTSkipIf(SecurityFlags.openLinksExternally.isEnabled)
        let call = try presentCall()
        CallSecurityExplainerViewController.show(in: call, sourceView: call.view)
        let explainer = try XCTUnwrap(call.firstChild(ofType: CallSecurityExplainerViewController.self))
        let link = try XCTUnwrap(encryptionLink(in: explainer.view))
        link.sendActions(for: .touchUpInside)

        let presented = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            call.presentedViewController is BrowserViewController && call.presentedViewController?
                .isBeingPresented == false
        }, object: nil)
        wait(for: [presented], timeout: 3)
        let browser = try XCTUnwrap(call.presentedViewController as? BrowserViewController)
        let dismissed = expectation(description: "Browser dismissed")
        browser.dismiss(animated: false) { dismissed.fulfill() }
        wait(for: [dismissed], timeout: 2)

        XCTAssertNil(call.presentedViewController)
        XCTAssertTrue(mainWindow.rootViewController?.presentedViewController === call)
        XCTAssertTrue(sut.isActiveCallShown)
        XCTAssertTrue(explainer.view.window === mainWindow)
    }

    private func encryptionLink(in view: UIView) -> UIControl? {
        if view.accessibilityIdentifier == Locators.OngoingCallPage.securityExplainerLink.rawValue {
            return view as? UIControl
        }
        return view.subviews.lazy.compactMap { self.encryptionLink(in: $0) }.first
    }

    private func presentCall() throws -> UIViewController {
        let root = UIViewController()
        mainWindow.rootViewController = root
        mainWindow.isHidden = false
        addTeardownBlock { [weak mainWindow] in mainWindow?.isHidden = true }

        let voiceChannel = MockVoiceChannel(conversation: createOneOnOneConversation())
        let selfClient = MockUserClient()
        selfClient.remoteIdentifier = "selfClient123"
        MockUser.mockSelf().clients = Set([selfClient])
        sut.presentActiveCall(for: voiceChannel, animated: false)
        let callPresented = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            sut.isActiveCallShown
        }, object: nil)
        wait(for: [callPresented], timeout: 2)

        return try XCTUnwrap(root.presentedViewController)
    }

    private func createOneOnOneConversation() -> ZMConversation {

        let selfUser = ZMUser.selfUser(in: uiMOC)
        let otherUser = ZMUser.insertNewObject(in: uiMOC)
        otherUser.remoteIdentifier = UUID()
        otherUser.name = "Bruno"

        let mockConversation = ZMConversation.insertNewObject(in: uiMOC)
        mockConversation.messageProtocol = .proteus
        mockConversation.addParticipantAndUpdateConversationState(user: selfUser)
        mockConversation.conversationType = .oneOnOne
        mockConversation.remoteIdentifier = UUID.create()
        mockConversation.oneOnOneUser = otherUser

        let connection = ZMConnection.insertNewObject(in: uiMOC)
        connection.to = otherUser
        connection.status = .accepted

        return mockConversation
    }
}

final class RootPresentSpyViewController: UIViewController {

    var presentCallCount = 0
    var presentedCallViewController: UIViewController?

    override func present(
        _ viewControllerToPresent: UIViewController,
        animated flag: Bool,
        completion: (() -> Void)? = nil
    ) {
        presentCallCount += 1
        presentedCallViewController = viewControllerToPresent
        completion?()
    }
}

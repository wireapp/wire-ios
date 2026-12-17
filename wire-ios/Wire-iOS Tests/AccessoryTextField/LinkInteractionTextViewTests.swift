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

import Down
import XCTest
@testable import Wire

final class LinkInteractionTextViewTests: XCTestCase {

    var sut: LinkInteractionTextView!

    override func setUp() {
        super.setUp()
        sut = LinkInteractionTextView(frame: .zero, textContainer: nil)
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    func testAccessibilityActionsUseAttributedLinksAndDistinctNames() throws {
        let recorder = InteractionRecorder()
        sut.interactionDelegate = recorder
        let text = NSMutableAttributedString(string: "🔗 details details details abcde")
        let firstURL = URL(string: "https://example.com/first")!
        let secondURL = URL(string: "https://example.com/second")!
        text.addAttribute(.link, value: firstURL, range: NSRange(location: 3, length: 7))
        text.addAttribute(.link, value: secondURL, range: NSRange(location: 11, length: 7))
        text.addAttribute(.link, value: firstURL, range: NSRange(location: 19, length: 7))
        // System data detector attributes are ignored; detection is done on the text instead.
        text.addAttribute(.link, value: URL(string: "tel:12345")!, range: NSRange(location: 27, length: 5))
        sut.attributedText = text

        let actions = sut.makeAccessibilityLinkActions { _ in true }

        XCTAssertEqual(actions.count, 2)
        XCTAssertEqual(Set(actions.map(\.name)).count, 2)
        for action in actions {
            XCTAssertTrue(try XCTUnwrap(action.actionHandler)(action))
        }
        XCTAssertEqual(recorder.openedURLs, [firstURL, secondURL])
    }

    func testAccessibilityActionsIncludePlainURLsWithoutLinkAttribute() throws {
        let recorder = InteractionRecorder()
        sut.interactionDelegate = recorder
        var systemURLs: [URL] = []
        sut.openSystemURL = { systemURLs.append($0) }
        let mentionURL = URL(string: "https://example.com/attributed")!
        let text = NSMutableAttributedString(
            string: "@Bob see https://wire.com for details or mail test@example.com"
        )
        text.addAttribute(.link, value: mentionURL, range: NSRange(location: 0, length: 4))
        sut.attributedText = text

        let actions = sut.makeAccessibilityLinkActions { _ in true }

        XCTAssertEqual(actions.map(\.name), [
            "\(L10n.Accessibility.Conversation.ContentAction.visitLink): @Bob",
            "\(L10n.Accessibility.Conversation.ContentAction.visitLink): https://wire.com",
            "\(L10n.Accessibility.Conversation.ContentAction.sendEmail): test@example.com"
        ])
        for action in actions {
            XCTAssertTrue(try XCTUnwrap(action.actionHandler)(action))
        }
        XCTAssertEqual(recorder.openedURLs, [mentionURL, URL(string: "https://wire.com")!])
        XCTAssertEqual(systemURLs, [URL(string: "mailto:test@example.com")!])
    }

    func testAccessibilityActionsOpenPhoneNumbersAndAddressesWithTheSystem() throws {
        let recorder = InteractionRecorder()
        sut.interactionDelegate = recorder
        var systemURLs: [URL] = []
        sut.openSystemURL = { systemURLs.append($0) }
        sut.attributedText = NSAttributedString(
            string: "Call +1 (408) 555-0123 or visit 1 Infinite Loop, Cupertino, CA 95014"
        )

        let actions = sut.makeAccessibilityLinkActions { _ in true }

        XCTAssertEqual(actions.count, 2)
        XCTAssertTrue(actions[0].name.hasPrefix(L10n.Accessibility.Conversation.ContentAction.call))
        XCTAssertTrue(actions[1].name.hasPrefix(L10n.Accessibility.Conversation.ContentAction.showInMaps))
        for action in actions {
            XCTAssertTrue(try XCTUnwrap(action.actionHandler)(action))
        }
        XCTAssertEqual(systemURLs.first, URL(string: "tel:+14085550123"))
        XCTAssertEqual(systemURLs.last?.scheme, "maps")
        XCTAssertTrue(recorder.openedURLs.isEmpty)
    }

    func testActionNameShortensLongLinkTextInTheMiddle() {
        let shortText = String(repeating: "a", count: 80)
        XCTAssertEqual(LinkInteractionTextView.actionNameText(for: shortText), shortText)

        let longText = "https://example.com/" + String(repeating: "a", count: 100) + "/end-of-the-url.html"
        let name = LinkInteractionTextView.actionNameText(for: longText)
        XCTAssertEqual(name.count, 80)
        XCTAssertTrue(name.hasPrefix("https://example.com/"))
        XCTAssertTrue(name.hasSuffix("…/end-of-the-url.html"))
    }

    func testTelURLKeepsOnlyTheMainNumber() {
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "+1 (408) 555-0123 ext. 12"),
            URL(string: "tel:+14085550123")
        )
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "030 1234567 x89"),
            URL(string: "tel:0301234567")
        )
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "030 1234567,89"),
            URL(string: "tel:0301234567")
        )
    }

    func testTelURLDropsTheTrunkPrefixAfterTheCountryCode() {
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "+49 (0)30 1234567"),
            URL(string: "tel:+49301234567")
        )
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "+41(0) 44 123 45 67"),
            URL(string: "tel:+41441234567")
        )
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "\u{FF0B}44 \u{FF08}0\u{FF09}20 7946 0000"),
            URL(string: "tel:+442079460000")
        )
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "\u{FF0B}44\u{FF08}\u{FF10}\u{FF09}20 7946 0000"),
            URL(string: "tel:+442079460000")
        )
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "(0)30 1234567"),
            URL(string: "tel:0301234567")
        )
    }

    func testTelURLConvertsDigitsOfOtherScriptsAndRejectsNonDigits() {
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "\u{FF0B}\u{FF14}\u{FF19} \u{FF13}\u{FF10}"),
            URL(string: "tel:+4930")
        )
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "\u{0660}\u{0661}\u{0662}"),
            URL(string: "tel:012")
        )
        XCTAssertNil(LinkInteractionTextView.telURL(forPhoneNumber: "123\u{00B2}4"))
        XCTAssertNil(LinkInteractionTextView.telURL(forPhoneNumber: "+"))
    }

    func testTelURLSkipsAllDashesAndRejectsPartialNumbers() {
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "1 (800) 555\u{2212}1212"),
            URL(string: "tel:18005551212")
        )
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "030\u{2014}123\u{2012}4567"),
            URL(string: "tel:0301234567")
        )
        XCTAssertEqual(
            LinkInteractionTextView.telURL(forPhoneNumber: "+1 408 555 0123 extension 12"),
            URL(string: "tel:+14085550123")
        )
        XCTAssertNil(LinkInteractionTextView.telURL(forPhoneNumber: "1-800-FLOWERS"))
        XCTAssertNil(LinkInteractionTextView.telURL(forPhoneNumber: "1-800-555-1212 x"))
        XCTAssertNil(LinkInteractionTextView.telURL(forPhoneNumber: "*21*0301234567#"))
    }

    func testAccessibilityActionForTypedTelURLCallsTheNumber() throws {
        let recorder = InteractionRecorder()
        sut.interactionDelegate = recorder
        var systemURLs: [URL] = []
        sut.openSystemURL = { systemURLs.append($0) }
        sut.attributedText = NSAttributedString(string: "call tel:+14085550123 now")

        let actions = sut.makeAccessibilityLinkActions { _ in true }

        XCTAssertEqual(actions.count, 1)
        let action = try XCTUnwrap(actions.first)
        XCTAssertTrue(action.name.hasPrefix(L10n.Accessibility.Conversation.ContentAction.call))
        XCTAssertTrue(try XCTUnwrap(action.actionHandler)(action))
        XCTAssertEqual(systemURLs, [URL(string: "tel:+14085550123")!])
        XCTAssertTrue(recorder.openedURLs.isEmpty)
    }

    func testAccessibilityActionForDetectedLinkIgnoresSystemLinkAttributeAddedLater() throws {
        let recorder = InteractionRecorder()
        sut.interactionDelegate = recorder
        sut.attributedText = NSAttributedString(string: "see https://wire.com")
        let action = try XCTUnwrap(sut.makeAccessibilityLinkActions { _ in true }.first)

        // Simulates UITextView's asynchronous data detection marking the URL with a different link.
        let detected = NSMutableAttributedString(string: "see https://wire.com")
        detected.addAttribute(
            .link,
            value: URL(string: "x-apple-data-detectors://0")!,
            range: NSRange(location: 4, length: 16)
        )
        sut.attributedText = detected

        XCTAssertTrue(try XCTUnwrap(action.actionHandler)(action))
        XCTAssertEqual(recorder.openedURLs, [URL(string: "https://wire.com")!])
    }

    func testAccessibilityActionForMarkdownTelLinkUsesConfirmation() throws {
        try assertMarkdownSystemLinkUsesConfirmation(text: "call", url: URL(string: "tel:123")!)
    }

    func testAccessibilityActionForMarkdownLinkWithPhoneNumberTextUsesConfirmation() throws {
        try assertMarkdownSystemLinkUsesConfirmation(text: "+1 (408) 555-0123", url: URL(string: "tel:999")!)
    }

    private func assertMarkdownSystemLinkUsesConfirmation(text: String, url: URL) throws {
        let recorder = InteractionRecorder()
        sut.interactionDelegate = recorder
        var systemURLs: [URL] = []
        sut.openSystemURL = { systemURLs.append($0) }
        sut.attributedText = NSAttributedString(
            string: text,
            attributes: [.markdownID: Markdown.link, .link: url]
        )
        var alerts: [UIAlertController] = []
        sut.presentConfirmationAlert = { alerts.append($0) }

        let actions = sut.makeAccessibilityLinkActions { _ in true }

        XCTAssertEqual(actions.map(\.name), ["\(L10n.Accessibility.Conversation.ContentAction.visitLink): \(text)"])
        let action = try XCTUnwrap(actions.first)
        XCTAssertTrue(try XCTUnwrap(action.actionHandler)(action))
        XCTAssertTrue(recorder.openedURLs.isEmpty)
        XCTAssertTrue(systemURLs.isEmpty)
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(alerts.first?.message?.contains(url.absoluteString), true)
    }

    func testAccessibilityActionForPlainURLIsRejectedAfterTextChanged() throws {
        let recorder = InteractionRecorder()
        sut.interactionDelegate = recorder
        sut.attributedText = NSAttributedString(string: "see https://wire.com")
        let action = try XCTUnwrap(sut.makeAccessibilityLinkActions { _ in true }.first)

        sut.attributedText = NSAttributedString(string: "see https://wire.de!")

        XCTAssertFalse(try XCTUnwrap(action.actionHandler)(action))
        XCTAssertTrue(recorder.openedURLs.isEmpty)
    }

    func testAccessibilityActionsRejectChangedLinksAndInvalidatedConfigurations() throws {
        let recorder = InteractionRecorder()
        sut.interactionDelegate = recorder
        let url = URL(string: "https://example.com/first")!
        sut.attributedText = NSAttributedString(string: "details", attributes: [.link: url])
        let oldAction = try XCTUnwrap(sut.makeAccessibilityLinkActions { _ in true }.first)
        sut.attributedText = NSAttributedString(
            string: "details",
            attributes: [.link: URL(string: "https://example.com/second")!]
        )
        XCTAssertFalse(try XCTUnwrap(oldAction.actionHandler)(oldAction))

        let reusedAction = try XCTUnwrap(sut.makeAccessibilityLinkActions { _ in true }.first)
        sut.invalidateAccessibilityLinkActions()
        XCTAssertFalse(try XCTUnwrap(reusedAction.actionHandler)(reusedAction))
        XCTAssertTrue(recorder.openedURLs.isEmpty)
    }

    func testAccessibilityActionsRecheckAvailabilityAndHandledResult() throws {
        let recorder = InteractionRecorder()
        sut.interactionDelegate = recorder
        sut.attributedText = NSAttributedString(
            string: "details",
            attributes: [.link: URL(string: "https://example.com")!]
        )
        var isAvailable = true
        let action = try XCTUnwrap(sut.makeAccessibilityLinkActions { _ in isAvailable }.first)
        isAvailable = false
        XCTAssertFalse(try XCTUnwrap(action.actionHandler)(action))
        XCTAssertTrue(recorder.openedURLs.isEmpty)

        isAvailable = true
        recorder.handlesLinks = false
        XCTAssertFalse(try XCTUnwrap(action.actionHandler)(action))
        XCTAssertEqual(recorder.openedURLs.count, 1)
    }

    func testAccessibilityActionsDoNotRetainTextView() throws {
        let recorder = InteractionRecorder()
        weak var textView: LinkInteractionTextView?
        let action = try autoreleasepool {
            let view = LinkInteractionTextView(frame: .zero, textContainer: nil)
            view.interactionDelegate = recorder
            view.attributedText = NSAttributedString(
                string: "details",
                attributes: [.link: URL(string: "https://example.com")!]
            )
            textView = view
            return try XCTUnwrap(view.makeAccessibilityLinkActions { _ in true }.first)
        }

        XCTAssertNil(textView)
        XCTAssertFalse(try XCTUnwrap(action.actionHandler)(action))
        XCTAssertTrue(recorder.openedURLs.isEmpty)
    }

    func testAccessibilityMarkdownActionUsesConfirmationInsteadOfOpeningURL() throws {
        let recorder = InteractionRecorder()
        sut.interactionDelegate = recorder
        let url = URL(string: "https://example.com/destination")!
        sut.attributedText = NSAttributedString(
            string: "details",
            attributes: [.markdownID: Markdown.link, .link: url]
        )
        var alerts: [UIAlertController] = []
        sut.presentConfirmationAlert = { alerts.append($0) }
        let action = try XCTUnwrap(sut.makeAccessibilityLinkActions { _ in true }.first)

        XCTAssertTrue(try XCTUnwrap(action.actionHandler)(action))
        XCTAssertTrue(recorder.openedURLs.isEmpty)
        XCTAssertEqual(alerts.count, 1)
        let alert = try XCTUnwrap(alerts.first)
        XCTAssertEqual(alert.title, L10n.Localizable.Content.Message.OpenLinkAlert.title)
        XCTAssertTrue(alert.message?.contains(url.absoluteString) == true)
    }

    func testThatItOpensNormalLinks() {
        ["http://www.wire.com", "x-apple-data-detectors:some-detected-data", "tel:12345678", "mailto:bob@example.com"]
            .forEach {
                // GIVEN
                let str = $0
                let url = URL(string: str)!
                sut.attributedText = NSAttributedString(string: str, attributes: [.link: url])
                // WHEN
                let shouldOpenURL = sut.delegate!.textView!(
                    sut,
                    shouldInteractWith: url,
                    in: NSRange(location: 0, length: str.count),
                    interaction: .invokeDefaultAction
                )
                // THEN
                XCTAssertTrue(shouldOpenURL)
            }
    }

    func testThatItDoesNotPreviewNormalLinks() {
        ["http://www.wire.com", "x-apple-data-detectors:some-detected-data", "tel:12345678", "mailto:bob@example.com"]
            .forEach {
                // GIVEN
                let str = $0
                let url = URL(string: str)!
                sut.attributedText = NSAttributedString(string: str, attributes: [.link: url])
                // WHEN
                let shouldOpenURL = sut.delegate!.textView!(
                    sut,
                    shouldInteractWith: url,
                    in: NSRange(location: 0, length: str.count),
                    interaction: .preview
                )
                // THEN
                XCTAssertFalse(shouldOpenURL)
            }
    }

    // Note: Markdown links should not be opened directly, but only after
    // confirmation from the user.

    func testThatItDoesNotOpenMarkdownLinks() {
        ["http://www.wire.com", "x-apple-data-detectors:some-detected-data", "tel:12345678", "mailto:bob@example.com"]
            .forEach {
                // GIVEN
                let str = "I'm a markdown link!"
                let url = URL(string: $0)!
                let attrs: [NSAttributedString.Key: Any] = [.markdownID: Markdown.link, .link: url]
                sut.attributedText = NSAttributedString(string: str, attributes: attrs)
                // WHEN
                let shouldOpenURL = sut.delegate!.textView!(
                    sut,
                    shouldInteractWith: url,
                    in: NSRange(location: 0, length: str.count),
                    interaction: .invokeDefaultAction
                )
                // THEN
                XCTAssertFalse(shouldOpenURL)
            }
    }

    func testThatItDoesNotOpenStylizedMarkdownLinks() {
        // GIVEN
        let str = "I'm a markdown link!"
        let url = URL(string: "http://www.wire.com")!

        let markdownId: Markdown = [.bold, .italic, .link]
        let attrs: [NSAttributedString.Key: Any] = [.markdownID: markdownId, .link: url]
        sut.attributedText = NSAttributedString(string: str, attributes: attrs)

        // WHEN
        let shouldOpenURL = sut.delegate!.textView!(
            sut,
            shouldInteractWith: url,
            in: NSRange(location: 0, length: str.count),
            interaction: .invokeDefaultAction
        )

        // THEN
        XCTAssertFalse(shouldOpenURL)
    }

    func testThatItDoesNotPreviewMarkdownLinks() {
        ["http://www.wire.com", "x-apple-data-detectors:some-detected-data", "tel:12345678", "mailto:bob@example.com"]
            .forEach {
                // GIVEN
                let str = "I'm a markdown link!"
                let url = URL(string: $0)!
                let attrs: [NSAttributedString.Key: Any] = [.markdownID: Markdown.link, .link: url]
                sut.attributedText = NSAttributedString(string: str, attributes: attrs)
                // WHEN
                let shouldOpenURL = sut.delegate!.textView!(
                    sut,
                    shouldInteractWith: url,
                    in: NSRange(location: 0, length: str.count),
                    interaction: .preview
                )
                // THEN
                XCTAssertFalse(shouldOpenURL)
            }
    }
}

private final class InteractionRecorder: TextViewInteractionDelegate {
    var openedURLs: [URL] = []
    var handlesLinks = true

    func textView(_ textView: LinkInteractionTextView, open url: URL) -> Bool {
        openedURLs.append(url)
        return handlesLinks
    }

    func textViewDidLongPress(_ textView: LinkInteractionTextView) {}
}

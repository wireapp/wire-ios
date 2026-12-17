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

import UIKit
import WireDataModel

protocol TextViewInteractionDelegate: AnyObject {
    func textView(_ textView: LinkInteractionTextView, open url: URL) -> Bool
    func textViewDidLongPress(_ textView: LinkInteractionTextView)
}

final class LinkInteractionTextView: UITextView {
    weak var interactionDelegate: TextViewInteractionDelegate?
    private var accessibilityLinkGeneration = UUID()

    /// Makes previously created actions do nothing, for example after the cell was reused for another message.
    func invalidateAccessibilityLinkActions() {
        accessibilityLinkGeneration = UUID()
    }

    /// Presents the confirmation alert for markdown links. Replaceable in tests, so no alert is shown on screen.
    var presentConfirmationAlert: (UIAlertController) -> Void = { $0.presentOverAll(animated: true) }

    /// Opens phone numbers, email addresses and street addresses found in the text.
    /// Replaceable in tests, so no real app is opened.
    var openSystemURL: (URL) -> Void = { UIApplication.shared.open($0) }

    /// Creates one VoiceOver action per link, mention, phone number, email address and street address.
    ///
    /// Links and mentions use the app's normal link interaction route. Phone numbers, email addresses and street
    /// addresses are opened by the system, like a tap on them does.
    func makeAccessibilityLinkActions(
        isAvailable: @escaping (URL) -> Bool
    ) -> [UIAccessibilityCustomAction] {
        guard let attributedText, interactionDelegate != nil else { return [] }
        let generation = accessibilityLinkGeneration
        var actions: [UIAccessibilityCustomAction] = []
        var destinations: Set<String> = []
        var names: [String: Int] = [:]

        for link in accessibilityLinks(in: attributedText) {
            let url = link.url
            let range = link.range
            guard isAvailable(url) else { continue }

            // Skip repeated links with the same destination and text, and number links that share a visible text
            // but lead elsewhere, so every action name is unique.
            let text = attributedText.attributedSubstring(from: range).string
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty,
                  destinations.insert("\(url.absoluteString)\n\(text)").inserted
            else { continue }

            let baseName = "\(link.kind.actionTitle(for: url)): \(Self.actionNameText(for: text))"
            let count = (names[baseName] ?? 0) + 1
            names[baseName] = count
            let name = count == 1 ? baseName : "\(baseName) (\(count.formatted()))"

            actions.append(UIAccessibilityCustomAction(name: name) { [weak self] _ in
                // The action may run long after it was created: only act if the text it was made for is still shown.
                guard let self,
                      generation == accessibilityLinkGeneration,
                      let currentText = self.attributedText,
                      NSMaxRange(range) <= currentText.length,
                      currentText.attributedSubstring(from: range).string
                          .trimmingCharacters(in: .whitespacesAndNewlines) == text,
                      isAvailable(url)
                else { return false }

                return performAccessibilityAction(for: link, in: currentText)
            })
        }
        return actions
    }

    private struct AccessibilityLink {

        enum Kind {
            /// A link or mention attributed by the message formatter.
            case attributed
            case web
            case phoneNumber
            case email
            case address

            func actionTitle(for url: URL) -> String {
                switch self {
                case .attributed where url.isMention:
                    L10n.Accessibility.Conversation.ContentAction.openProfile
                case .attributed, .web:
                    L10n.Accessibility.Conversation.ContentAction.visitLink
                case .phoneNumber:
                    L10n.Accessibility.Conversation.ContentAction.call
                case .email:
                    L10n.Accessibility.Conversation.ContentAction.sendEmail
                case .address:
                    L10n.Accessibility.Conversation.ContentAction.showInMaps
                }
            }
        }

        let kind: Kind
        let url: URL
        let range: NSRange
    }

    private static let contentDetector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType([.link, .phoneNumber, .address]).rawValue
    )

    /// Returns the formatter's attributed links, plus the links, phone numbers, email addresses and street
    /// addresses that only UITextView's data detection would make interactive.
    ///
    /// The text view detects those asynchronously after the text is set, which is usually after the actions were
    /// created, and may add its own `.link` attributes for them. Those system attributes are ignored, so the
    /// actions don't depend on that timing.
    private func accessibilityLinks(in text: NSAttributedString) -> [AccessibilityLink] {
        let fullRange = NSRange(location: 0, length: text.length)
        var links: [AccessibilityLink] = []
        text.enumerateAttribute(.link, in: fullRange) { value, range, _ in
            // Markdown links keep their attribute whatever the scheme, so they still get the confirmation alert.
            guard let url = value as? URL,
                  !dataDetectedURLSchemes.contains(url.scheme ?? "")
                  || text.ranges(containing: .link, inRange: range) == [range]
            else { return }
            links.append(AccessibilityLink(kind: .attributed, url: url, range: range))
        }

        let attributedRanges = links.map(\.range)
        let detectedLinks = (Self.contentDetector?.matches(in: text.string, range: fullRange) ?? [])
            .compactMap { match -> AccessibilityLink? in
                guard !attributedRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 })
                else { return nil }
                return detectedLink(for: match, in: text.string)
            }

        return (links + detectedLinks).sorted { $0.range.location < $1.range.location }
    }

    private func detectedLink(for match: NSTextCheckingResult, in text: String) -> AccessibilityLink? {
        switch match.resultType {
        case .link:
            guard let url = match.url else { return nil }
            switch url.scheme?.lowercased() {
            case "mailto":
                return AccessibilityLink(kind: .email, url: url, range: match.range)
            case "tel":
                // A typed `tel:` URL is a phone number, which the text view's link interaction doesn't open.
                let number = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path
                guard let telURL = number.flatMap(Self.telURL(forPhoneNumber:)) else { return nil }
                return AccessibilityLink(kind: .phoneNumber, url: telURL, range: match.range)
            default:
                return AccessibilityLink(kind: .web, url: url, range: match.range)
            }

        case .phoneNumber:
            guard let url = match.phoneNumber.flatMap(Self.telURL(forPhoneNumber:)) else { return nil }
            return AccessibilityLink(kind: .phoneNumber, url: url, range: match.range)

        case .address:
            guard let addressRange = Range(match.range, in: text) else { return nil }
            var components = URLComponents()
            components.scheme = "maps"
            components.host = ""
            components.queryItems = [URLQueryItem(name: "q", value: String(text[addressRange]))]
            guard let url = components.url else { return nil }
            return AccessibilityLink(kind: .address, url: url, range: match.range)

        default:
            return nil
        }
    }

    /// Shortens long link texts in the middle, so the action name stays readable but still starts with the
    /// visible text.
    static func actionNameText(for text: String) -> String {
        let maximumLength = 80
        guard text.count > maximumLength else { return text }
        return "\(text.prefix(maximumLength - 21))…\(text.suffix(20))"
    }

    /// Builds a `tel:` URL from a detected phone number, so the call prompt shows the number from the message.
    ///
    /// Decimal digits of any script become ASCII digits and a leading plus sign is kept. Spaces, dashes and common
    /// separators are skipped, and an extension or pause (e.g. "ext. 12", "x12", ",") is dropped. Any other
    /// character, such as the letters of a vanity number, returns `nil` rather than a URL for a partial number.
    /// A trunk prefix after the country code, as in "+49 (0)30 1234567", is dropped because it isn't dialled from
    /// abroad.
    static func telURL(forPhoneNumber phoneNumber: String) -> URL? {
        let withoutTrunkPrefix = phoneNumber.replacingOccurrences(
            of: "^(\\s*[+\u{FF0B}]\\s*\\d{1,3})\\s*[(\u{FF08}]\\s*[0\u{FF10}]\\s*[)\u{FF09}]",
            with: "$1 ",
            options: .regularExpression
        )
        let characters = Array(withoutTrunkPrefix)
        var number = ""
        for (index, character) in characters.enumerated() {
            if number.isEmpty, character == "+" || character == "\u{FF0B}" {
                number.append("+")
            } else if let digit = Self.decimalDigit(of: character) {
                number.append(String(digit))
            } else if Self.isPhoneNumberSeparator(character) {
                continue
            } else if Self.isExtensionOrPause(at: index, in: characters) {
                break
            } else {
                return nil
            }
        }
        guard number.contains(where: \.isNumber) else { return nil }
        return URL(string: "tel:\(number)")
    }

    private static func isPhoneNumberSeparator(_ character: Character) -> Bool {
        character.isWhitespace
            || character.unicodeScalars.allSatisfy { $0.properties.generalCategory == .dashPunctuation }
            || "\u{2212}./()\u{FF0E}\u{FF0F}\u{FF08}\u{FF09}".contains(character)
    }

    /// Whether a pause or wait marker, or "x", "ext" or "extension" followed by the extension's digits, starts at
    /// the given index.
    private static func isExtensionOrPause(at index: Int, in characters: [Character]) -> Bool {
        if ",;#".contains(characters[index]) { return true }
        let rest = String(characters[index...]).lowercased()
        guard let marker = ["extension", "ext", "x"].first(where: { rest.hasPrefix($0) }) else { return false }
        let extensionNumber = rest.dropFirst(marker.count).drop { $0 == "." || $0.isWhitespace }
        return extensionNumber.first.flatMap(Self.decimalDigit(of:)) != nil
    }

    private static func decimalDigit(of character: Character) -> Int? {
        guard character.unicodeScalars.count == 1,
              let scalar = character.unicodeScalars.first,
              scalar.properties.numericType == .decimal,
              let value = scalar.properties.numericValue
        else { return nil }
        return Int(value)
    }

    private func performAccessibilityAction(for link: AccessibilityLink, in currentText: NSAttributedString) -> Bool {
        switch link.kind {
        case .attributed:
            var currentRange = NSRange()
            let currentURL = currentText.attribute(
                .link,
                at: link.range.location,
                longestEffectiveRange: &currentRange,
                in: NSRange(location: 0, length: currentText.length)
            ) as? URL
            guard currentURL == link.url, currentRange == link.range else { return false }
            return performDefaultLinkInteraction(for: link.url, in: link.range).isSuccess

        case .web:
            return performDefaultLinkInteraction(for: link.url, in: link.range).isSuccess

        case .phoneNumber, .email, .address:
            guard !UIMenuController.shared.isMenuVisible else { return false }
            openSystemURL(link.url)
            return true
        }
    }

    /// Whether the text may be copied or dragged out (ephemeral messages and clipboard restrictions).
    var isCopyAllowed: () -> Bool = { true }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(copy(_:)) || action == #selector(cut(_:)), !isCopyAllowed() { return false }
        return super.canPerformAction(action, withSender: sender)
    }

    override var selectedTextRange: UITextRange? {
        get {
            guard !ProcessInfo.processInfo.isiOSAppOnMac else { return super.selectedTextRange }
            return nil
        }
        set {
            guard !ProcessInfo.processInfo.isiOSAppOnMac else {
                super.selectedTextRange = newValue
                return
            }
            // no-op on iOS: prevents accidental text selection when tapping a message
        }
    }

    // URLs with these schemes should be handled by the os.
    fileprivate let dataDetectedURLSchemes = ["x-apple-data-detectors", "tel", "mailto"]

    /// Creates a text view backed by a `BlockquoteLayoutManager` so that
    /// markdown blockquotes render with a vertical accent bar on the left.
    static func withBlockquoteBars() -> LinkInteractionTextView {
        let storage = NSTextStorage()
        let layoutManager = BlockquoteLayoutManager()
        let container = NSTextContainer(size: CGSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        ))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        return LinkInteractionTextView(frame: .zero, textContainer: container)
    }

    private var blockquoteLayoutManager: BlockquoteLayoutManager? {
        layoutManager as? BlockquoteLayoutManager
    }

    var blockquoteBarColor: UIColor? {
        get { blockquoteLayoutManager?.barColor }
        set { if let color = newValue { blockquoteLayoutManager?.barColor = color } }
    }

    var codeBackgroundColor: UIColor? {
        get { blockquoteLayoutManager?.codeBackgroundColor }
        set { if let color = newValue { blockquoteLayoutManager?.codeBackgroundColor = color } }
    }

    func applyMarkdownColors(_ baseColor: UIColor) {
        blockquoteBarColor = baseColor.withAlphaComponent(0.6)
        codeBackgroundColor = baseColor.withAlphaComponent(0.12)
    }

    override init(
        frame: CGRect,
        textContainer: NSTextContainer?
    ) {
        super.init(frame: frame, textContainer: textContainer)
        delegate = self

        textDragDelegate = self
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Corrects the intrinsic width for text where every line is indented.
    ///
    /// UITextView sizes itself to the width of the laid-out text (`usedRect.width`) and ignores where
    /// that text starts (`usedRect.minX`). That is fine as long as at least one line starts at the leading
    /// edge. Single-item markdown lists and single-paragraph blockquotes indent every line, though, so the
    /// view would be narrower than its text by exactly that indent: the text then wraps at the narrower
    /// width while the height stays as measured, and the last line is clipped (WPB-27203).
    ///
    /// Adding the smallest paragraph indent restores the width the text needs. Text with any unindented
    /// paragraph is returned unchanged, and the correction does not depend on `bounds`.
    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        let indent = attributedText?.minimumLeadingIndent ?? 0
        guard indent > 0, size.width != UIView.noIntrinsicMetric else { return size }

        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : UIScreen.main.scale
        return CGSize(width: ceil((size.width + indent) * scale) / scale, height: size.height)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // On macOS let the text view receive all hits so text can be selected with cursor.
        guard !ProcessInfo.processInfo.isiOSAppOnMac else { return super.point(inside: point, with: event) }
        let isInside = super.point(inside: point, with: event)
        guard !UIMenuController.shared.isMenuVisible else { return false }
        guard let position = characterRange(at: point), isInside else { return false }
        let index = offset(from: beginningOfDocument, to: position.start)
        return urlAttribute(at: index)
    }

    private func urlAttribute(at index: Int) -> Bool {
        guard attributedText.length > 0 else { return false }
        let attributes = attributedText.attributes(at: index, effectiveRange: nil)
        return attributes[.link] != nil
    }

    /// Returns an alert controller configured to open the given URL.
    private func confirmationAlert(for url: URL) -> UIAlertController {
        let alert = UIAlertController(
            title: L10n.Localizable.Content.Message.OpenLinkAlert.title,
            message: L10n.Localizable.Content.Message.OpenLinkAlert.message(url.absoluteString),
            preferredStyle: .alert
        )

        let okAction = UIAlertAction(title: L10n.Localizable.Content.Message.OpenLinkAlert.open, style: .default) { _ in
            _ = self.interactionDelegate?.textView(self, open: url)
        }

        alert.addAction(.cancel())
        alert.addAction(okAction)
        return alert
    }

    private func isMarkdownLink(in range: NSRange) -> Bool {
        attributedText.ranges(containing: .link, inRange: range) == [range]
    }

    /// An alert is shown (asking the user if they wish to open the url) if the
    /// link in the specified range is a markdown link.
    fileprivate func showAlertIfNeeded(for url: URL, in range: NSRange) -> Bool {
        // only show alert if the link is a markdown link
        guard isMarkdownLink(in: range) else {
            return false
        }

        presentConfirmationAlert(confirmationAlert(for: url))
        return true
    }

    private enum LinkInteractionResult {
        case blocked
        case confirmationPresented
        case handled
        case systemDefault

        var isSuccess: Bool {
            switch self {
            case .handled, .confirmationPresented: true
            case .blocked, .systemDefault: false
            }
        }
    }

    private func performDefaultLinkInteraction(for url: URL, in range: NSRange) -> LinkInteractionResult {
        guard !UIMenuController.shared.isMenuVisible else { return .blocked }
        if showAlertIfNeeded(for: url, in: range) { return .confirmationPresented }
        if dataDetectedURLSchemes.contains(url.scheme ?? "") { return .systemDefault }
        return interactionDelegate?.textView(self, open: url) == true ? .handled : .systemDefault
    }
}

extension LinkInteractionTextView: UITextViewDelegate {

    func textView(
        _ textView: UITextView,
        shouldInteractWith textAttachment: NSTextAttachment,
        in characterRange: NSRange,
        interaction: UITextItemInteraction
    ) -> Bool {
        guard interaction == .presentActions else { return true }
        interactionDelegate?.textViewDidLongPress(self)
        return false
    }

    func textView(
        _ textView: UITextView,
        shouldInteractWith URL: URL,
        in characterRange: NSRange,
        interaction: UITextItemInteraction
    ) -> Bool {
        // present system context preview
        if  UIApplication.shared.canOpenURL(URL),
            interaction == .presentActions,
            !isMarkdownLink(in: characterRange),
            Settings.isClipboardEnabled {
            return true
        }

        switch interaction {
        case .invokeDefaultAction:
            return performDefaultLinkInteraction(for: URL, in: characterRange) == .systemDefault

        case .presentActions,
             .preview:
            // do not allow peeking links, as it blocks showing the menu for replies
            interactionDelegate?.textViewDidLongPress(self)
            return false

        @unknown default:
            interactionDelegate?.textViewDidLongPress(self)
            return false
        }
    }
}

// MARK: - UITextDragDelegate

extension LinkInteractionTextView: UITextDragDelegate {

    func textDraggableView(
        _ textDraggableView: UIView & UITextDraggable,
        itemsForDrag dragRequest: UITextDragRequest
    ) -> [UIDragItem] {

        func isMentionLink(_ attributeTuple: (NSAttributedString.Key, Any)) -> Bool {
            attributeTuple.0 == NSAttributedString.Key.link && (attributeTuple.1 as? NSURL)?.scheme == Mention
                .mentionScheme
        }

        guard isCopyAllowed() else { return [] }

        if let attributes = textStyling(at: dragRequest.dragRange.start, in: .forward) {
            if attributes.contains(where: isMentionLink) {
                return []
            }
        }

        return dragRequest.suggestedItems
    }

}

// MARK: - Leading indent

private extension NSAttributedString {

    /// The smallest leading indent of any line, or `0` if any paragraph starts at the leading edge.
    var minimumLeadingIndent: CGFloat {
        guard length > 0 else { return 0 }

        var indent = CGFloat.greatestFiniteMagnitude
        enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: length)) { value, _, stop in
            let style = value as? NSParagraphStyle
            indent = min(indent, style?.firstLineHeadIndent ?? 0, style?.headIndent ?? 0)
            if indent <= 0 { stop.pointee = true }
        }
        return max(indent, 0)
    }
}

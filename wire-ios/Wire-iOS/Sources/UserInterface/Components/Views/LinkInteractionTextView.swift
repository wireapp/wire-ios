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

    func invalidateAccessibilityLinkActions() {
        accessibilityLinkGeneration = UUID()
    }

    /// Creates one action per link, using the app's normal link interaction route.
    /// Phone numbers, email addresses and other system data detector results require UITextView's native
    /// interaction instead and get no action.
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
            guard !dataDetectedURLSchemes.contains(url.scheme ?? ""),
                  isAvailable(url)
            else { continue }

            let text = attributedText.attributedSubstring(from: range).string
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty,
                  destinations.insert("\(url.absoluteString)\n\(text)").inserted
            else { continue }

            let title = url.isMention
                ? L10n.Localizable.Meta.Menu.openSelfProfile
                : L10n.Localizable.Content.Message.OpenLinkAlert.title
            let baseName = "\(title): \(text)"
            let count = (names[baseName] ?? 0) + 1
            names[baseName] = count
            let name = count == 1 ? baseName : "\(baseName) (\(count.formatted()))"

            actions.append(UIAccessibilityCustomAction(name: name) { [weak self] _ in
                guard let self,
                      generation == accessibilityLinkGeneration,
                      let currentText = self.attributedText,
                      NSMaxRange(range) <= currentText.length,
                      currentText.attributedSubstring(from: range).string
                      .trimmingCharacters(in: .whitespacesAndNewlines) == text,
                      isAvailable(url),
                      accessibilityLinks(in: currentText).contains(link)
                else { return false }

                switch performDefaultLinkInteraction(for: url, in: range) {
                case .handled, .confirmationPresented: return true
                case .blocked, .systemDefault: return false
                }
            })
        }
        return actions
    }

    private struct AccessibilityLink: Equatable {
        let url: URL
        let range: NSRange
    }

    private static let webLinkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Returns the attributed links, plus links that only UITextView's data detection would turn into links.
    ///
    /// Plain URLs in message text don't carry a `.link` attribute: the text view detects them asynchronously
    /// after the text is set, which is usually after the actions were created. Detecting them here makes the
    /// actions independent of that timing.
    private func accessibilityLinks(in text: NSAttributedString) -> [AccessibilityLink] {
        let fullRange = NSRange(location: 0, length: text.length)
        var links: [AccessibilityLink] = []
        text.enumerateAttribute(.link, in: fullRange) { value, range, _ in
            guard let url = value as? URL else { return }
            links.append(AccessibilityLink(url: url, range: range))
        }

        let attributedRanges = links.map(\.range)
        let detectedLinks = (Self.webLinkDetector?.matches(in: text.string, range: fullRange) ?? [])
            .compactMap { match -> AccessibilityLink? in
                guard let url = match.url,
                      !attributedRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 })
                else { return nil }
                return AccessibilityLink(url: url, range: match.range)
            }

        return (links + detectedLinks).sorted { $0.range.location < $1.range.location }
    }

    override var selectedTextRange: UITextRange? {
        get { nil }
        set { /* no-op */ }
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

        confirmationAlert(for: url).presentOverAll(animated: true)
        return true
    }

    private enum LinkInteractionResult {
        case blocked
        case confirmationPresented
        case handled
        case systemDefault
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

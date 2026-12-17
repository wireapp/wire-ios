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
import WireDesign
import WireFoundation
import WireLocators
import WireMessagingDomain
import WireSyncEngine

/// A single-cell view that renders a quoted reply and the replying message text
/// as one unified bubble, avoiding any visual seam between the two parts.
final class ConversationReplyWithTextCell: UIView, ConversationMessageCell, TextViewInteractionDelegate {

    // MARK: - Configuration

    struct Configuration: Equatable {
        var quotedMessage: ZMConversationMessage?
        let accentColor: AccentColor
        let messageReplyAttachmentsViewModel: MessageReplyAttachmentsViewModel?
        let attributedText: NSAttributedString
        let isObfuscated: Bool
        let userSession: UserSession?
        var isSentBySelfUser: Bool = false
        var senderAccentColor: WireAccentColor = .default
        var quotedMessageWasDeleted: Bool = false

        static func == (lhs: Configuration, rhs: Configuration) -> Bool {
            lhs.accentColor == rhs.accentColor
                && lhs.quotedMessage == rhs.quotedMessage
                && lhs.isSentBySelfUser == rhs.isSentBySelfUser
                && lhs.isObfuscated == rhs.isObfuscated
                && lhs.quotedMessageWasDeleted == rhs.quotedMessageWasDeleted
                && lhs.attributedText.isEqual(to: rhs.attributedText)
        }
    }

    // MARK: - Subviews

    private let replyContentView = ConversationReplyContentView()

    /// Wraps the reply content view and the left-side accent bar.
    /// Keeps its own corner radius and border so it looks like an inset nested element.
    private lazy var replyContainer: ReplyRoundCornersView = {
        let view = ReplyRoundCornersView(containedView: replyContentView)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var messageTextView: LinkInteractionTextView = {
        let view = LinkInteractionTextView.withBlockquoteBars()
        view.isEditable = false
        view.isSelectable = true
        view.isCopyAllowed = { [weak self] in self?.message?.canBeCopied ?? false }
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isUserInteractionEnabled = true
        view.accessibilityIdentifier = "Message"
        view.accessibilityElementsHidden = false
        view.dataDetectorTypes = [.link, .address, .phoneNumber]
        view.linkTextAttributes = [.foregroundColor: UIColor.accent()]
        view.setContentHuggingPriority(.required, for: .vertical)
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        view.interactionDelegate = self
        view.textDragInteraction?.isEnabled = false
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    // MARK: - Properties

    var isSelected = false

    weak var message: ZMConversationMessage? {
        didSet {
            guard let message else { return }
            let isOwn = message.isSentBySelfUser
            let accentColor = message.senderUser?.wireAccentColor ?? .default
            applyStyle(isSentBySelfUser: isOwn, accentColor: accentColor)
            configureTextColor(forOwnMessage: isOwn)
        }
    }

    weak var delegate: ConversationMessageCellDelegate?
    weak var actionController: ConversationMessageActionController?
    private var accentColorChangeHandler: AccentColorChangeHandler?
    private var isObfuscated = true
    private var canOpenQuotedMessage = false
    private var isAccessibilityConfigured = false
    /// Kept to build the reply's label when VoiceOver asks for it.
    private var accessibilityQuotedMessage: ZMConversationMessage?

    var contentAccessibilityActions: [UIAccessibilityCustomAction] {
        guard !isObfuscated else { return [] }
        let linkActions = messageTextView.makeAccessibilityLinkActions { [weak self] url in
            guard let self, !isObfuscated else { return false }
            return !url.isMention || message?.textMessageData?.mentions.contains {
                $0.location == url.mentionLocation
            } == true
        }
        guard canOpenQuotedMessage else { return linkActions }

        // The whole bubble is one VoiceOver element, so a double tap can't reach the quote box.
        let openQuotedMessage = UIAccessibilityCustomAction(
            name: L10n.Accessibility.Conversation.Reply.openOriginal
        ) { [weak self] _ in
            guard let self, canOpenQuotedMessage, message != nil else { return false }
            onReplyTap()
            return true
        }
        return [openQuotedMessage] + linkActions
    }

    func prepareForReuse() {
        isObfuscated = true
        canOpenQuotedMessage = false
        isAccessibilityConfigured = false
        accessibilityQuotedMessage = nil
        messageTextView.invalidateAccessibilityLinkActions()
        replyContentView.onPrepareForReuse()
    }

    /// The cell description resets the label to `nil`, so the reply's own label is used as a fallback.
    /// It is built on demand because the quoted attachments' availability can change after configuration.
    override var accessibilityLabel: String? {
        get { super.accessibilityLabel ?? (isAccessibilityConfigured ? makeReplyAccessibilityLabel() : nil) }
        set { super.accessibilityLabel = newValue }
    }

    /// VoiceOver reads the bubble as one element, but UI tests still look for the quote's and the text's subviews.
    override var automationElements: [Any]? {
        get { [replyContainer, messageTextView] }
        set { super.automationElements = newValue }
    }

    var selectionView: UIView? { self }

    var selectionRect: CGRect {
        messageTextView.layoutManager.usedRect(for: messageTextView.textContainer)
    }

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Setup

    private func setup() {
        layer.cornerRadius = ConversationMessageContainerView.bubbleCornerRadius
        layer.masksToBounds = true

        replyContainer.addTarget(self, action: #selector(onReplyTap), for: .touchUpInside)

        addSubview(replyContainer)
        addSubview(messageTextView)

        setupConstraints()
    }

    private func setupConstraints() {
        let insets = ConversationMessageContainerView.bubbleEdgeInsets
        let replyInset: CGFloat = 8

        NSLayoutConstraint.activate([
            // Reply container is inset from the outer bubble edges
            replyContainer.topAnchor.constraint(equalTo: topAnchor, constant: replyInset),
            replyContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: replyInset),
            replyContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -replyInset),

            // Text view sits below the reply container
            messageTextView.topAnchor.constraint(equalTo: replyContainer.bottomAnchor, constant: insets.top),
            messageTextView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            messageTextView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            messageTextView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom)
        ])
    }

    // MARK: - ConversationMessageCell

    func configure(with object: Configuration, animated: Bool) {
        isObfuscated = object.isObfuscated
        canOpenQuotedMessage = object.quotedMessage != nil && !object.quotedMessageWasDeleted
        messageTextView.invalidateAccessibilityLinkActions()
        var replyConfig = ConversationReplyContentView.Configuration(
            quotedMessage: object.quotedMessage,
            accentColor: object.accentColor,
            messageReplyAttachmentsViewModel: object.messageReplyAttachmentsViewModel,
            isSentBySelfUser: object.isSentBySelfUser,
            senderAccentColor: object.senderAccentColor,
            quotedMessageWasDeleted: object.quotedMessageWasDeleted
        )
        replyConfig.delegate = delegate
        replyContentView.configure(with: replyConfig)
        applyEmbeddedSenderStyle(object: object)

        let mutableText = NSMutableAttributedString(attributedString: object.attributedText)
        mutableText.mergeLineSpacing(3)
        messageTextView.attributedText = mutableText

        messageTextView.accessibilityIdentifier = object.isObfuscated
            ? Locators.ActiveConversationPage.selfDeletedMessage.rawValue
            : Locators.ActiveConversationPage.message.rawValue

        applyStyle(isSentBySelfUser: object.isSentBySelfUser, accentColor: object.senderAccentColor)
        configureTextColor(forOwnMessage: object.isSentBySelfUser)
        addAccentColorChangeObserver(userSession: object.userSession)
        setupAccessibility(object: object)
    }

    // MARK: - Styling

    private func applyStyle(isSentBySelfUser: Bool, accentColor: WireAccentColor) {

        backgroundColor = isSentBySelfUser
            ? ColorTheme.OwnChatBubbles.primary(accentColor)
            : ColorTheme.OthersChatBubbles.primary
        replyContainer.backgroundColor = isSentBySelfUser
            ? ColorTheme.OwnChatBubbles.secondary(accentColor)
            : ColorTheme.OthersChatBubbles.secondary
        replyContainer.layer.borderWidth = 0
        replyContainer.layer.maskedCorners = [
            .layerMinXMinYCorner, .layerMaxXMinYCorner,
            .layerMinXMaxYCorner, .layerMaxXMaxYCorner
        ]
        replyContainer.setAccentBarHidden(true)
    }

    /// Applies the embedded-cell-specific styling to the reply content view after it has been configured:
    /// - Adds a reply-arrow icon next to the quoted sender's name, colored with the quoted sender's accent color.
    /// - Dims the timestamp slightly.
    private func applyEmbeddedSenderStyle(object: Configuration) {

        let iconColor: UIColor = object.isSentBySelfUser ? ColorTheme.OwnChatBubbles.onPrimary : ColorTheme
            .OthersChatBubbles.onPrimary
        let quotedAccentColor = object.quotedMessage?.senderUser?.wireAccentColor ?? .default
        let senderColor = object.isSentBySelfUser ? ColorTheme.OwnChatBubbles
            .primaryOnSecondary(quotedAccentColor) : ColorTheme.OthersChatBubbles.primaryOnSecondary(quotedAccentColor)

        if let name = object.quotedMessage?.senderName {
            let replyIcon = UIImage(named: "ReplyIcon")!.withTintColor(iconColor, renderingMode: .alwaysTemplate)
            let attachment = NSTextAttachment()
            attachment.image = replyIcon
            attachment.bounds = CGRect(x: 0, y: -1, width: 10, height: 10)
            let combined = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
            combined.append(NSAttributedString(
                string: " \(name)",
                attributes: [.foregroundColor: senderColor, .font: UIFont.mediumSemiboldFont]
            ))
            replyContentView.senderComponent.label.attributedText = combined
        } else {
            replyContentView.senderComponent.senderName = object.quotedMessage?.senderName
            replyContentView.senderComponent.label.textColor = senderColor
        }

        replyContentView.timestampLabel.textColor = iconColor
    }

    private func configureTextColor(forOwnMessage ownMessage: Bool) {
        let ownColor = ColorTheme.OwnChatBubbles.onPrimary
        let otherColor = ColorTheme.OthersChatBubbles.onPrimary

        let textColor: UIColor = ownMessage ? ownColor : otherColor
        let linkColor: UIColor = ownMessage ? ownColor : otherColor

        let linkAttributes: [NSAttributedString.Key: Any] = ownMessage
            ? [
                .foregroundColor: linkColor,
                .underlineColor: linkColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ]
            : [.foregroundColor: linkColor]

        messageTextView.textColor = textColor
        messageTextView.linkTextAttributes = linkAttributes
        messageTextView.applyMarkdownColors(textColor)
    }

    private func addAccentColorChangeObserver(userSession: UserSession?) {
        guard accentColorChangeHandler == nil, let userSession else { return }
        accentColorChangeHandler = AccentColorChangeHandler
            .addObserver(userSession: userSession) { [weak self] _ in
                guard let self, let message else { return }
                let isOwn = message.isSentBySelfUser
                let accentColor = message.senderUser?.wireAccentColor ?? .default
                applyStyle(isSentBySelfUser: isOwn, accentColor: accentColor)
                configureTextColor(forOwnMessage: isOwn)
            }
    }

    /// Exposes the whole bubble as one element, like `ConversationTextMessageCell`, so VoiceOver reads the quote
    /// and the reply together and offers the cell's actions only once.
    private func setupAccessibility(object: Configuration) {
        isAccessibilityElement = true
        isAccessibilityConfigured = true
        accessibilityQuotedMessage = object.quotedMessage
        accessibilityHint = nil
    }

    private func makeReplyAccessibilityLabel() -> String {
        let senderName = accessibilityQuotedMessage?.senderName
        let quote = [
            senderName.map { L10n.Accessibility.Conversation.Reply.description($0) }
                ?? L10n.Localizable.Content.Message.originalLabel,
            replyContentView.senderComponent.isHidden ? nil : replyContentView.senderComponent.indicatorLabel,
            replyContentView.contentTextView.isHidden ? nil : replyContentView.contentTextView.attributedText?.string,
            quotedMediaDescription(for: accessibilityQuotedMessage),
            replyContentView.restrictionLabel.isHidden ? nil : replyContentView.restrictionLabel.text,
            replyContentView.timestampLabel.isHidden ? nil : replyContentView.timestampLabel.text
        ]
        let parts = quote + [messageTextView.attributedText.string]

        return parts
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// Describes a quoted image, video or attachment, which the quote shows without text.
    private func quotedMediaDescription(for quotedMessage: ZMConversationMessage?) -> String? {
        typealias MessagePreview = L10n.Localizable.Conversation.InputBar.MessagePreview
        if !replyContentView.assetThumbnail.isHidden {
            return quotedMessage?.isVideo == true ? MessagePreview.video : MessagePreview.image
        }
        guard !replyContentView.contentAttachmentsView.isHidden else { return nil }
        // Matches the preview, which hides deleted and recycled files and updates once their availability is known.
        return replyContentView.messageReplyAttachmentView?.accessibilitySummary
    }

    // MARK: - Reply tap

    @objc
    private func onReplyTap() {
        guard let message else { return }
        delegate?.perform(action: .openQuote, for: message, view: self)
    }

    // MARK: - TextViewInteractionDelegate

    func textView(_ textView: LinkInteractionTextView, open url: URL) -> Bool {
        if url.isMention {
            guard let message,
                  let mention = message.textMessageData?.mentions.first(where: { $0.location == url.mentionLocation })
            else { return false }
            return openMention(mention)
        }
        return url.open()
    }

    func openMention(_ mention: Mention) -> Bool {
        guard let user = mention.user else { return false }
        delegate?.conversationMessageWantsToOpenUserDetails(
            self,
            user: user,
            sourceView: messageTextView,
            frame: selectionRect
        )
        return true
    }

    func textViewDidLongPress(_ textView: LinkInteractionTextView) {
        guard !UIMenuController.shared.isMenuVisible else { return }
        if !Settings.isClipboardEnabled {
            menuPresenter?.showSecuredMenu()
        } else {
            menuPresenter?.showMenu()
        }
    }
}

// MARK: - Description

final class ConversationReplyWithTextCellDescription: ConversationMessageCellDescription {
    typealias View = ConversationReplyWithTextCell

    var configuration: View.Configuration

    var topMargin: CGFloat = 8

    let supportsActions: Bool = true
    let containsHighlightableContent: Bool = true
    let shouldAlignMessageContentForBubbles: Bool = true

    let accessibilityIdentifier: String? = nil
    let accessibilityLabel: String? = nil

    weak var message: ZMConversationMessage? {
        didSet {
            configuration.isSentBySelfUser = message?.isSentBySelfUser ?? false
            configuration.senderAccentColor = message?.senderUser?.wireAccentColor ?? .default
            if let quotedMessage = message?.textMessageData?.quoteMessage {
                configuration.quotedMessage = quotedMessage
            }
        }
    }

    weak var delegate: ConversationMessageCellDelegate?
    weak var actionController: ConversationMessageActionController?

    init(
        quotedMessage: ZMConversationMessage?,
        accentColor: AccentColor,
        messageReplyAttachmentsViewModel: MessageReplyAttachmentsViewModel?,
        attributedText: NSAttributedString,
        isObfuscated: Bool,
        userSession: UserSession?,
        isSentBySelfUser: Bool = false,
        senderAccentColor: WireAccentColor = .blue,
        quotedMessageWasDeleted: Bool = false
    ) {
        self.configuration = View.Configuration(
            quotedMessage: quotedMessage,
            accentColor: accentColor,
            messageReplyAttachmentsViewModel: messageReplyAttachmentsViewModel,
            attributedText: attributedText,
            isObfuscated: isObfuscated,
            userSession: userSession,
            isSentBySelfUser: isSentBySelfUser,
            senderAccentColor: senderAccentColor,
            quotedMessageWasDeleted: quotedMessageWasDeleted
        )
    }
}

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
import UIKit
import WireCommonComponents
import WireDataModel
import WireDesign
import WireFoundation
import WireMessagingDomain
import WireSyncEngine

final class ConversationReplyContentView: UIView {
    typealias FileSharingRestrictions = L10n.Localizable.FeatureConfig.FileSharingRestrictions
    typealias MessagePreview = L10n.Localizable.Conversation.InputBar.MessagePreview
    let numberOfLinesLimit: Int = 4

    struct Configuration: Equatable {
        enum Content {
            case text(NSAttributedString)
            case imagePreview(thumbnail: PreviewableImageResource, isVideo: Bool)
            case multipart(text: NSAttributedString?, attachments: [MultipartMessageData.Attachment])
        }

        var quotedMessage: ZMConversationMessage?
        let accentColor: AccentColor
        let messageReplyAttachmentsViewModel: MessageReplyAttachmentsViewModel?
        weak var delegate: ConversationMessageCellDelegate?
        var isSentBySelfUser: Bool = false
        var senderAccentColor: WireAccentColor = .default

        /// `true` when there is a quote but the quoted message is `nil` because it was deleted
        /// (as opposed to a quote we cannot resolve / are not allowed to see).
        var quotedMessageWasDeleted: Bool = false

        static func == (lhs: Configuration, rhs: Configuration) -> Bool {
            lhs.accentColor == rhs.accentColor &&
                lhs.quotedMessage == rhs.quotedMessage &&
                lhs.isSentBySelfUser == rhs.isSentBySelfUser &&
                lhs.quotedMessageWasDeleted == rhs.quotedMessageWasDeleted
        }

        var showDetails: Bool {
            guard let message = quotedMessage else { return false }
            return message.isText
                || message.isLocation
                || message.isAudio
                || message.isImage
                || message.isVideo
                || message.isFile
        }

        var isEdited: Bool {
            quotedMessage?.updatedAt != nil
        }

        var senderName: String? {
            quotedMessage?.senderName
        }

        var timestamp: String? {
            quotedMessage?.formattedOriginalReceivedDate()
        }

        var showRestriction: Bool {
            guard let message = quotedMessage,
                  !message.canBeShared else {
                return false
            }
            return true
        }

        var restrictionDescription: String? {
            guard let message = quotedMessage,
                  !message.canBeShared else {
                return nil
            }

            if message.isAudio {
                return FileSharingRestrictions.audio
            } else if message.isImage {
                return FileSharingRestrictions.picture
            } else if message.isVideo {
                return FileSharingRestrictions.video
            } else if message.isFile {
                return FileSharingRestrictions.file
            } else {
                return nil
            }
        }

        var content: Content {
            setupContent()
        }

        var contentType: String {
            guard let message = quotedMessage else {
                return "quote.type.unavailable"
            }
            return "quote.type.\(message.typeString)"
        }

        private func setupContent() -> Content {
            let textColor: UIColor = isSentBySelfUser ? ColorTheme.OwnChatBubbles.onPrimary : ColorTheme
                .OthersChatBubbles.onPrimary
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.smallSemiboldFont,
                .foregroundColor: textColor
            ]
            // A nil quote means the original message is not in our copy of the conversation: it
            // was either deleted or we simply cannot see it (e.g. joined the conversation later).
            // The two are distinguished upstream via `quotedMessageWasDeleted`.
            guard quotedMessage != nil else {
                let attributes: [NSAttributedString.Key: AnyObject] = [
                    .font: UIFont.mediumFont.italic,
                    .foregroundColor: textColor
                ]
                let string = quotedMessageWasDeleted
                    ? L10n.Localizable.Content.Message.Reply.deletedMessage
                    : L10n.Localizable.Content.Message.Reply.brokenMessage
                return .text(NSAttributedString(string: string, attributes: attributes))
            }
            switch quotedMessage {
            case let message? where message.isMultipart:
                let data = message.textMessageData
                var text: NSAttributedString?
                if let data, message.text?.isEmpty == false {
                    text = NSAttributedString
                        .formatForPreview(
                            message: data,
                            inputMode: false,
                            textColor: textColor,
                            accentColor: accentColor
                        )
                }
                let attachments = message.multipartMessageData?.attachments ?? []
                return .multipart(text: text, attachments: attachments)

            case let message? where message.isText:
                let data = message.textMessageData!
                return .text(
                    NSAttributedString
                        .formatForPreview(
                            message: data,
                            inputMode: false,
                            textColor: textColor,
                            accentColor: accentColor
                        )
                )

            case let message? where message.isLocation:
                let location = message.locationMessageData!
                let imageIcon = NSTextAttachment.templateTextAttachment(for: .locationPin)
                let initialString = NSAttributedString(attachment: imageIcon) + "  " +
                    (location.name ?? MessagePreview.location).localizedUppercase
                return .text(initialString && attributes)

            case let message? where message.isAudio:
                let imageIcon = NSTextAttachment.templateTextAttachment(for: .microphone)
                let initialString = NSAttributedString(attachment: imageIcon) + "  " + MessagePreview.audio
                    .localizedUppercase
                return .text(initialString && attributes)

            case let message? where message.isImage && !message.canBeShared:
                let imageIcon = NSTextAttachment.templateTextAttachment(for: .photo)
                let initialString = NSAttributedString(attachment: imageIcon) + "  " + MessagePreview.image
                    .localizedUppercase
                return .text(initialString && attributes)

            case let message? where message.isImage:
                return .imagePreview(thumbnail: message.imageMessageData!.image, isVideo: false)

            case let message? where message.isVideo && !message.canBeShared:
                let imageIcon = NSTextAttachment.templateTextAttachment(for: .camera)
                let initialString = NSAttributedString(attachment: imageIcon) + "  " + MessagePreview.video
                    .localizedUppercase
                return .text(initialString && attributes)

            case let message? where message.isVideo:
                return .imagePreview(thumbnail: message.fileMessageData!.thumbnailImage, isVideo: true)

            case let message? where message.isFile:
                let fileData = message.fileMessageData!
                let imageIcon = NSTextAttachment.templateTextAttachment(for: .document)
                let initialString = NSAttributedString(attachment: imageIcon) + "  " +
                    (fileData.filename ?? MessagePreview.file).localizedUppercase
                return .text(initialString && attributes)

            default:
                let attributes: [NSAttributedString.Key: AnyObject] = [
                    .font: UIFont.mediumFont.italic,
                    .foregroundColor: textColor
                ]
                return .text(NSAttributedString(
                    string: L10n.Localizable.Content.Message.Reply.brokenMessage,
                    attributes: attributes
                ))
            }
        }
    }

    let senderComponent = SenderNameCellComponent()
    let contentTextView = UITextView()
    let timestampLabel = UILabel()
    let restrictionLabel = UILabel()
    let assetThumbnail = ImageResourceThumbnailView()
    let contentAttachmentsView = UIView()
    var messageReplyAttachmentView: MessageReplyAttachmentsView?

    let stackView = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureSubviews()
        configureConstraints()
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init?(coder aDecoder: NSCoder) is not implemented")
    }

    func onPrepareForReuse() {
        messageReplyAttachmentView?.cancelPreviewDownload()
        messageReplyAttachmentView = nil
        contentAttachmentsView.removeSubviews()
    }

    private func configureSubviews() {
        shouldGroupAccessibilityChildren = false

        stackView.axis = .vertical
        stackView.alignment = .leading
        stackView.spacing = 6
        addSubview(stackView)

        senderComponent.label.accessibilityIdentifier = "original.sender"
        senderComponent.indicatorView.accessibilityIdentifier = "original.edit_icon"
        senderComponent.label.font = .mediumSemiboldFont
        senderComponent.label.textColor = SemanticColors.Label.textDefault
        stackView.addArrangedSubview(senderComponent)

        contentTextView.textContainer.lineBreakMode = .byTruncatingTail
        contentTextView.textContainer.maximumNumberOfLines = numberOfLinesLimit
        contentTextView.textContainer.lineFragmentPadding = 0
        contentTextView.isScrollEnabled = false
        contentTextView.isUserInteractionEnabled = false
        contentTextView.textContainerInset = .zero
        contentTextView.isEditable = false
        contentTextView.isSelectable = false
        contentTextView.backgroundColor = .clear
        contentTextView.textColor = SemanticColors.Label.textDefault

        contentTextView.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        stackView.addArrangedSubview(contentTextView)

        restrictionLabel.accessibilityIdentifier = "original.restriction"
        restrictionLabel.font = .smallLightFont
        restrictionLabel.textColor = SemanticColors.Label.textCollectionSecondary
        stackView.addArrangedSubview(restrictionLabel)

        assetThumbnail.shape = .rounded(radius: 4)
        assetThumbnail.setContentCompressionResistancePriority(.required, for: .vertical)
        stackView.addArrangedSubview(assetThumbnail)

        timestampLabel.accessibilityIdentifier = "original.timestamp"
        timestampLabel.font = .mediumFont
        timestampLabel.textColor = SemanticColors.Label.textCollectionSecondary
        timestampLabel.numberOfLines = 1
        timestampLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        stackView.addArrangedSubview(contentAttachmentsView)
        stackView.addArrangedSubview(timestampLabel)
    }

    private func configureConstraints() {
        stackView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            assetThumbnail.heightAnchor.constraint(lessThanOrEqualToConstant: 140),
            contentTextView.widthAnchor.constraint(equalTo: stackView.widthAnchor)
        ])
    }

    func configure(with object: Configuration) {
        senderComponent.isHidden = !object.showDetails
        timestampLabel.isHidden = !object.showDetails
        restrictionLabel.isHidden = !object.showRestriction
        // Removes the previous attachment preview, which would otherwise stay below the new one.
        onPrepareForReuse()
        contentAttachmentsView.isHidden = true

        let quotedAccentColor = object.quotedMessage?.senderUser?.wireAccentColor ?? .default
        if object.isSentBySelfUser {
            senderComponent.label.attributedText = nil
            senderComponent.label.textColor = ColorTheme.OwnChatBubbles.primaryOnSecondary(quotedAccentColor)
            timestampLabel.textColor = ColorTheme.OwnChatBubbles.onSecondary
            senderComponent.senderName = object.senderName
        } else {
            senderComponent.label.attributedText = nil
            senderComponent.label.textColor = ColorTheme.OthersChatBubbles.primaryOnSecondary(quotedAccentColor)
            timestampLabel.textColor = ColorTheme.OthersChatBubbles.onSecondary
            senderComponent.senderName = object.senderName
        }
        senderComponent.indicatorIcon = object.isEdited ? StyleKitIcon.pencil.makeImage(
            size: 8,
            color: SemanticColors.Icon.foregroundDefault
        ) : nil
        senderComponent.indicatorLabel = object.isEdited ? L10n.Localizable.Content.Message.Reply.editedMessage : nil
        timestampLabel.text = object.timestamp
        restrictionLabel.text = object.restrictionDescription?.localizedUppercase

        switch object.content {
        case let .text(attributedContent):
            let mutableAttributedContent = NSMutableAttributedString(attributedString: attributedContent)
            // Trim the string to first four lines to prevent last line narrower spacing issue
            mutableAttributedContent.paragraphTailTruncated()
            contentTextView.attributedText = mutableAttributedContent
                .trimmedToNumberOfLines(numberOfLinesLimit: numberOfLinesLimit)
            contentTextView.isHidden = false
            contentTextView.accessibilityIdentifier = object.contentType
            contentTextView.isAccessibilityElement = true
            assetThumbnail.isHidden = true
            assetThumbnail.isAccessibilityElement = false
            contentAttachmentsView.isHidden = true
        case let .imagePreview(resource, isVideo):
            assetThumbnail.setResource(resource, isVideoPreview: isVideo)
            assetThumbnail.isHidden = false
            assetThumbnail.accessibilityIdentifier = object.contentType
            assetThumbnail.isAccessibilityElement = true
            contentTextView.isHidden = true
            contentTextView.isAccessibilityElement = false
            contentAttachmentsView.isHidden = true
        case let .multipart(text, attachments):
            contentAttachmentsView.isHidden = false
            contentTextView.isHidden = text == nil
            contentTextView.accessibilityIdentifier = object.contentType
            contentTextView.isAccessibilityElement = true
            assetThumbnail.isHidden = true
            assetThumbnail.isAccessibilityElement = false

            if let text {
                let mutableAttributedContent = NSMutableAttributedString(attributedString: text)
                // Trim the string to first four lines to prevent last line narrower spacing issue
                mutableAttributedContent.paragraphTailTruncated()
                contentTextView.attributedText = mutableAttributedContent
                    .trimmedToNumberOfLines(numberOfLinesLimit: numberOfLinesLimit)
            }

            guard let viewModel = object.messageReplyAttachmentsViewModel else {
                return
            }

            let delegate = object.delegate
            messageReplyAttachmentView = MessageReplyAttachmentsView(
                attachments: attachments,
                viewModel: viewModel,
                onSizeChange: { [weak delegate] in
                    delegate?.conversationMessageContentDidChangeSize()
                }
            )

            contentAttachmentsView.addSubview(messageReplyAttachmentView!)
            messageReplyAttachmentView!.fitIn(view: contentAttachmentsView)
        }

    }

}

private extension ZMConversationMessage {
    var typeString: String {
        if isText {
            "text"
        } else if isLocation {
            "location"
        } else if isAudio {
            "audio"
        } else if isImage {
            "image"
        } else if isVideo {
            "video"
        } else if isFile {
            "file"
        } else {
            "unavailable"
        }
    }
}

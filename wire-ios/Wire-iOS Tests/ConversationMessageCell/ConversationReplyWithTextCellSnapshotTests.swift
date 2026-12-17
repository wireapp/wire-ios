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

import GenericMessageProtocol
import WireLinkPreview
import WireMessagingDomainSupport
import XCTest

@testable import Wire

final class ConversationReplyWithTextCellSnapshotTests: ConversationMessageSnapshotTestCase {

    // MARK: - Properties

    private var mockOtherUser: MockUserType!
    private var mockSelfUser: MockUserType!

    // MARK: - setUp / tearDown

    override func setUp() {
        super.setUp()
        mockOtherUser = MockUserType.createConnectedUser(name: "Alice", color: .blue)
        mockSelfUser = MockUserType.createConnectedUser(name: "Me", isSelfUser: true, color: .red)
    }

    override func tearDown() {
        mockOtherUser = nil
        mockSelfUser = nil
        MediaAssetCache.defaultImageCache.cache.removeAllObjects()
        super.tearDown()
    }

    func testReplyAccessibilityDoesNotPromiseUnsupportedGestures() {
        let cell = ConversationReplyWithTextCell(frame: .zero)
        cell.configure(with: .init(
            quotedMessage: nil,
            accentColor: .blue,
            messageReplyAttachmentsViewModel: nil,
            attributedText: NSAttributedString(string: "My reply"),
            isObfuscated: false,
            userSession: nil
        ), animated: false)

        // The label also describes the quote; without a quoted message it starts with "Original message".
        let label = cell.accessibilityLabel ?? ""
        XCTAssertTrue(label.hasPrefix(L10n.Localizable.Content.Message.originalLabel), label)
        XCTAssertTrue(label.hasSuffix("My reply"), label)
        XCTAssertNil(cell.accessibilityHint)
    }

    func testReplyParentActionsComposeLinksAndRefreshOnReconfiguration() throws {
        let previousProvider = SelfUser.provider
        SelfUser.provider = SelfProvider(providedSelfUser: mockSelfUser)
        defer { SelfUser.provider = previousProvider }
        let tableView = UITableView()
        let message = MockMessageFactory.textMessage(withText: "details")
        message.senderUser = mockOtherUser
        let text = NSAttributedString(
            string: "details", attributes: [.link: URL(string: "https://example.com")!]
        )
        let description = ConversationReplyWithTextCellDescription(
            quotedMessage: nil,
            accentColor: .blue,
            messageReplyAttachmentsViewModel: nil,
            attributedText: text,
            isObfuscated: false,
            userSession: nil
        )
        description.message = message
        let controller = ConversationMessageActionController(
            responder: nil, message: message, context: .content, view: tableView
        )
        description.actionController = controller
        description.register(in: tableView)

        let cell = description.makeCell(for: tableView, at: IndexPath(row: 0, section: 0))
        let menuNames = controller.makeAccessibilityActions().map(\.name)
        let actions = try XCTUnwrap(cell.accessibilityCustomActions)
        XCTAssertFalse(menuNames.isEmpty)
        XCTAssertEqual(Array(actions.prefix(menuNames.count)).map(\.name), menuNames)
        XCTAssertEqual(actions.count, menuNames.count + 1)

        description.configuration = .init(
            quotedMessage: nil, accentColor: .blue, messageReplyAttachmentsViewModel: nil,
            attributedText: text, isObfuscated: true, userSession: nil
        )
        description.configureCell(cell)
        XCTAssertEqual(cell.accessibilityCustomActions?.map(\.name), menuNames)

        description.configuration = .init(
            quotedMessage: nil, accentColor: .blue, messageReplyAttachmentsViewModel: nil,
            attributedText: NSAttributedString(string: "No links"), isObfuscated: false, userSession: nil
        )
        description.configureCell(cell)
        XCTAssertEqual(cell.accessibilityCustomActions?.map(\.name), menuNames)
    }

    func testReplyMentionActionsRequireMatchingMessageMetadataAndClearOnReuse() {
        let cell = ConversationReplyWithTextCell(frame: .zero)
        let message = MockMessageFactory.textMessage(withText: "Alice")
        let mention = Mention(range: NSRange(location: 0, length: 5), user: mockOtherUser)
        cell.configure(with: .init(
            quotedMessage: nil, accentColor: .blue, messageReplyAttachmentsViewModel: nil,
            attributedText: NSAttributedString(string: "Alice", attributes: [.link: mention.link]),
            isObfuscated: false, userSession: nil
        ), animated: false)
        cell.message = message
        XCTAssertTrue(cell.contentAccessibilityActions.isEmpty)

        message.backingTextMessageData.mentions = [mention]
        XCTAssertEqual(cell.contentAccessibilityActions.count, 1)
        XCTAssertTrue(cell.contentAccessibilityActions[0].name.contains("Alice"))

        cell.prepareForReuse()
        XCTAssertTrue(cell.contentAccessibilityActions.isEmpty)
    }

    func testReplyIsOneAccessibilityElementWithQuoteAndOpenOriginalAction() throws {
        let quoteUser = MockUserType.createConnectedUser(name: "Bob", color: .green)
        let quote = MockMessageFactory.textMessage(withText: "We should refactor this code")
        quote.senderUser = quoteUser
        quote.conversationLike = SwiftMockConversation()
        quote.serverTimestamp = Date.distantPast
        let cell = ConversationReplyWithTextCell(frame: .zero)
        cell.configure(with: .init(
            quotedMessage: quote, accentColor: .blue, messageReplyAttachmentsViewModel: nil,
            attributedText: NSAttributedString(string: "That's a great point!"),
            isObfuscated: false, userSession: nil
        ), animated: false)
        // The cell description resets the label after configuring the cell.
        cell.accessibilityLabel = nil

        XCTAssertTrue(cell.isAccessibilityElement)
        let label = try XCTUnwrap(cell.accessibilityLabel)
        XCTAssertTrue(label.hasPrefix(L10n.Accessibility.Conversation.Reply.description("Bob")))
        XCTAssertTrue(label.contains("We should refactor this code"))
        XCTAssertTrue(label.hasSuffix("That's a great point!"))
        XCTAssertEqual(
            cell.contentAccessibilityActions.map(\.name),
            [L10n.Accessibility.Conversation.Reply.openOriginal]
        )

        cell.prepareForReuse()
        XCTAssertTrue(cell.contentAccessibilityActions.isEmpty)
    }

    func testReplyAccessibilityLabelDescribesQuotedImage() throws {
        let quote: MockMessage = MockMessageFactory.imageMessage(with: image(inTestBundleNamed: "unsplash_square.jpg"))
        quote.senderUser = mockOtherUser
        let cell = ConversationReplyWithTextCell(frame: .zero)
        cell.configure(with: .init(
            quotedMessage: quote, accentColor: .blue, messageReplyAttachmentsViewModel: nil,
            attributedText: NSAttributedString(string: "Nice shot"),
            isObfuscated: false, userSession: nil
        ), animated: false)
        cell.accessibilityLabel = nil

        let label = try XCTUnwrap(cell.accessibilityLabel)
        XCTAssertTrue(label.contains(L10n.Localizable.Conversation.InputBar.MessagePreview.image))
        XCTAssertTrue(label.hasSuffix("Nice shot"))
    }

    func testReplyKeepsQuoteAndTextReachableForUITests() throws {
        let quote = MockMessageFactory.textMessage(withText: "We should refactor this code")
        quote.senderUser = MockUserType.createConnectedUser(name: "Bob", color: .green)
        let cell = ConversationReplyWithTextCell(frame: .zero)
        cell.configure(with: .init(
            quotedMessage: quote, accentColor: .blue, messageReplyAttachmentsViewModel: nil,
            attributedText: NSAttributedString(string: "That's a great point!"),
            isObfuscated: false, userSession: nil
        ), animated: false)

        XCTAssertTrue(cell.isAccessibilityElement)
        let automationViews = try XCTUnwrap(cell.automationElements as? [UIView])
        func identifiers(in view: UIView) -> [String] {
            [view.accessibilityIdentifier].compactMap(\.self) + view.subviews.flatMap(identifiers(in:))
        }
        let automationIdentifiers = automationViews.flatMap(identifiers(in:))
        XCTAssertTrue(automationIdentifiers.contains("original.sender"))
        XCTAssertTrue(automationIdentifiers.contains("quote.type.text"))
        XCTAssertTrue(automationIdentifiers.contains("message"))
    }

    func testReplyAccessibilityLabelMentionsEditedQuote() throws {
        let quoteUser = MockUserType.createConnectedUser(name: "Bob", color: .green)
        let quote = MockMessageFactory.textMessage(withText: "We should refactor this code")
        quote.senderUser = quoteUser
        quote.updatedAt = Date()
        let cell = ConversationReplyWithTextCell(frame: .zero)
        cell.configure(with: .init(
            quotedMessage: quote, accentColor: .blue, messageReplyAttachmentsViewModel: nil,
            attributedText: NSAttributedString(string: "That's a great point!"),
            isObfuscated: false, userSession: nil
        ), animated: false)
        cell.accessibilityLabel = nil

        let label = try XCTUnwrap(cell.accessibilityLabel)
        XCTAssertTrue(label.hasPrefix(
            L10n.Accessibility.Conversation.Reply.description("Bob")
                + ", " + L10n.Localizable.Content.Message.Reply.editedMessage + ", "
        ))

        quote.updatedAt = nil
        cell.configure(with: .init(
            quotedMessage: quote, accentColor: .blue, messageReplyAttachmentsViewModel: nil,
            attributedText: NSAttributedString(string: "That's a great point!"),
            isObfuscated: false, userSession: nil
        ), animated: false)
        cell.accessibilityLabel = nil

        let uneditedLabel = try XCTUnwrap(cell.accessibilityLabel)
        XCTAssertFalse(uneditedLabel.contains(L10n.Localizable.Content.Message.Reply.editedMessage))
    }

    func testReplyAccessibilityLabelDescribesVisibleQuotedAttachments() throws {
        typealias MessagePreview = L10n.Localizable.Conversation.InputBar.MessagePreview
        // Checked before the latest availability is fetched, so the cached (here: unknown) state is shown.
        let image = makeAttachment { $0.initialMetaData = .image(.with { _ in }) }
        let file = makeAttachment {
            $0.contentType = "application/pdf"
            $0.initialName = "Annual-Report.pdf"
        }

        let singleImageLabel = try XCTUnwrap(makeReplyCell(quotingAttachments: [image]).accessibilityLabel)
        XCTAssertTrue(singleImageLabel.contains(MessagePreview.image), singleImageLabel)

        let singleFileLabel = try XCTUnwrap(makeReplyCell(quotingAttachments: [file]).accessibilityLabel)
        XCTAssertTrue(singleFileLabel.contains("\(MessagePreview.file), Annual-Report"), singleFileLabel)

        let multipleLabel = try XCTUnwrap(makeReplyCell(quotingAttachments: [image, file]).accessibilityLabel)
        XCTAssertTrue(multipleLabel.contains(L10n.Localizable.Content.Message.Reply.Files.count("2")), multipleLabel)
        XCTAssertFalse(multipleLabel.contains(MessagePreview.image), multipleLabel)
        XCTAssertTrue(multipleLabel.hasSuffix("Nice files"), multipleLabel)
    }

    func testReplyAccessibilityLabelUpdatesWhenQuotedAttachmentsBecomeUnavailable() throws {
        let attachments = [
            makeAttachment { $0.initialMetaData = .image(.with { _ in }) },
            makeAttachment { $0.initialMetaData = .image(.with { _ in }) }
        ]
        // The fetch use case finds no nodes, so the preview filters out both attachments.
        let cell = makeReplyCell(quotingAttachments: attachments)
        let filesCount = L10n.Localizable.Content.Message.Reply.Files.count("2")
        let notAvailable = L10n.Localizable.Content.Message.Reply.Files.notAvailable
        let initialLabel = try XCTUnwrap(cell.accessibilityLabel)
        XCTAssertTrue(initialLabel.contains(filesCount), initialLabel)
        XCTAssertFalse(initialLabel.contains(notAvailable), initialLabel)

        // Spins the main run loop so the preview's main-actor task can apply the latest availability.
        let deadline = Date().addingTimeInterval(5)
        while cell.accessibilityLabel?.contains(notAvailable) != true, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        let updatedLabel = try XCTUnwrap(cell.accessibilityLabel)
        XCTAssertFalse(updatedLabel.contains(filesCount), updatedLabel)
        XCTAssertTrue(updatedLabel.hasSuffix("Nice files"), updatedLabel)
    }

    func testReplyContentShowsOnlyTheLatestAttachmentPreview() {
        let fetchCachedNodeUseCase = MockWireDriveFetchCachedNodeUseCaseProtocol()
        fetchCachedNodeUseCase.invokeNodeID_MockMethod = { _ in nil }
        let fetchNodeUseCase = MockWireDriveFetchNodeUseCaseProtocol()
        fetchNodeUseCase.invokeNodeID_MockMethod = { _ in nil }
        let viewModel = MessageReplyAttachmentsViewModel(
            fetchCachedNodeUseCase: fetchCachedNodeUseCase,
            fetchNodeUseCase: fetchNodeUseCase
        )
        func configuration(quoting quote: MockMessage) -> ConversationReplyContentView.Configuration {
            quote.senderUser = mockOtherUser
            return .init(
                quotedMessage: quote,
                accentColor: .blue,
                messageReplyAttachmentsViewModel: viewModel,
                isSentBySelfUser: false,
                senderAccentColor: .default,
                quotedMessageWasDeleted: false
            )
        }
        let attachmentQuote: MockMessage = MockMessageFactory.multipartMessage(attachments: [
            makeAttachment { $0.initialMetaData = .image(.with { _ in }) }
        ])
        let view = ConversationReplyContentView()

        view.configure(with: configuration(quoting: attachmentQuote))
        view.configure(with: configuration(quoting: attachmentQuote))
        XCTAssertEqual(view.contentAttachmentsView.subviews.count, 1)

        view.configure(with: configuration(quoting: MockMessageFactory.textMessage(withText: "Plain text")))
        XCTAssertTrue(view.contentAttachmentsView.subviews.isEmpty)
        XCTAssertNil(view.messageReplyAttachmentView)
    }

    // MARK: - Text quote variations

    /// Other user replies to another user's text message (default blue accent color).
    func testOtherUserReplyToTextMessage() {
        let quoteUser = MockUserType.createConnectedUser(name: "Bob", color: .green)
        let message = makeReplyMessage(
            replyText: "That's a great point!",
            quoteText: "We should refactor this code",
            quoteSender: quoteUser,
            replySender: mockOtherUser
        )
        verify(message: message, allColorSchemes: true)
    }

    /// Self user replies to another user's text message.
    func testSelfUserReplyToTextMessage() {
        let message = makeReplyMessage(
            replyText: "I am responsible",
            quoteText: "Who is responsible for this!",
            quoteSender: mockOtherUser,
            replySender: mockSelfUser
        )
        verify(message: message, allColorSchemes: true)
    }

    /// Self user with purple accent color replies to another user.
    func testSelfUserReplyToTextMessage_purpleAccent() {
        let selfUser = MockUserType.createConnectedUser(name: "Me", isSelfUser: true, color: .purple)
        let message = makeReplyMessage(
            replyText: "Great discussion!",
            quoteText: "This is the original message",
            quoteSender: mockOtherUser,
            replySender: selfUser
        )
        verify(message: message, allColorSchemes: true)
    }

    /// Inline code in the reply text must only highlight the code span itself,
    /// not extend the background across the full line width.
    func testReplyWithInlineCodeInReplyText() {
        let message = makeReplyMessage(
            replyText: "This is a test with a variable name `BACKEND_NAME` test here",
            quoteText: "This is a quote without inline code",
            quoteSender: mockOtherUser,
            replySender: mockSelfUser
        )
        verify(message: message, allColorSchemes: true)
    }

    /// Reply to a quote that contains an @-mention of another user.
    func testReplyToMessageWithOtherMention() {
        let quote = MockMessageFactory.textMessage(withText: "@Bruno is the annual report ready to go?")
        quote.backingTextMessageData.mentions = [
            Mention(range: NSRange(location: 0, length: 6), user: mockOtherUser)
        ]
        let reply = makeReply(replyText: "Almost done", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Reply to a quote that contains an @-mention of the self user (different highlight).
    func testReplyToMessageWithSelfMention() {
        let quote = MockMessageFactory.textMessage(withText: "@selfUser is the annual report ready to go?")
        quote.backingTextMessageData.mentions = [
            Mention(range: NSRange(location: 0, length: 9), user: mockSelfUser)
        ]
        let reply = makeReply(replyText: "On it", quote: quote, replySender: mockOtherUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Long quoted text gets truncated to 4 lines in the preview.
    func testReplyToLongTextIsTruncatedAfterFourLines() {
        let longText = "@Bruno do we have the latest mockup files ready to go for the annual report? Once we have the copy finalized I would like to drop it in and get this out as quickly as possible. We can also add more lines to the test message if we need."
        let quote = MockMessageFactory.textMessage(withText: longText)
        quote.backingTextMessageData.mentions = [
            Mention(range: NSRange(location: 0, length: 6), user: mockOtherUser)
        ]
        let reply = makeReply(replyText: "Let me check", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Markdown headers in the quote do not change font in the preview.
    func testReplyToMarkdownText() {
        let markdown = """
        # Summary of Today's Meeting Upcoming due dates:
        - Jan 4, final copy in review
        - Jan 15, final layout with copy
        - Jan 20, release on website
        """
        let quote = MockMessageFactory.textMessage(withText: markdown)
        let reply = makeReply(replyText: "Thanks for the summary", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Markdown numbered list without headers.
    func testReplyToMarkdownText_noHeaders() {
        let markdown = """
        1. Annual report status: We need to get the final copy finished before we can finalize a layout.
        2. Board meeting: Steph will begin brainstorming for the next project.
        """
        let quote = MockMessageFactory.textMessage(withText: markdown)
        let reply = makeReply(replyText: "Got it", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Quote containing only emoji.
    func testReplyToEmojiOnlyMessage() {
        let quote = MockMessageFactory.textMessage(withText: "🌮🌮🌮")
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "Yum", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Edit badge is shown when the quoted message was edited.
    func testReplyToEditedMessage() {
        let quote = MockMessageFactory.textMessage(withText: "@Bruno is the annual report ready to go?")
        quote.backingTextMessageData.mentions = [
            Mention(range: NSRange(location: 0, length: 6), user: mockOtherUser)
        ]
        quote.updatedAt = Date()
        let reply = makeReply(replyText: "Yes", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    // MARK: - Link preview quote

    /// Reply to a message that is a bare link preview.
    func testReplyToLinkPreviewMessage() {
        let url = "https://apple.com/de/apple-pay"
        let quote = MockMessageFactory.textMessage(withText: url)
        quote.backingTextMessageData.backingLinkPreview = LinkMetadata(
            originalURLString: url,
            permanentURLString: url,
            resolvedURLString: url,
            offset: 0
        )
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "Cool link", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Reply to a message that has both text and a link preview.
    func testReplyToLinkPreviewWithText() {
        let url = "https://apple.com/de/apple-pay"
        let quote = MockMessageFactory.textMessage(withText: "There you go! https://apple.com/de/apple-pay")
        quote.backingTextMessageData.backingLinkPreview = LinkMetadata(
            originalURLString: url,
            permanentURLString: url,
            resolvedURLString: url,
            offset: 14
        )
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "Thanks!", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    // MARK: - Rich content quote types

    /// Reply to an image message — square image thumbnail in the preview.
    func testReplyToImageMessage_square() {
        let image = image(inTestBundleNamed: "unsplash_square.jpg")
        let quote: MockMessage = MockMessageFactory.imageMessage(with: image)
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "Nice shot", quote: quote, replySender: mockSelfUser)
        verify(message: reply, waitForImagesToLoad: true, allColorSchemes: true)
    }

    /// Reply to an image message — portrait image thumbnail in the preview.
    func testReplyToImageMessage_portrait() {
        let image = image(inTestBundleNamed: "unsplash_vertical_pano.jpg")
        let quote: MockMessage = MockMessageFactory.imageMessage(with: image)
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "Nice shot", quote: quote, replySender: mockSelfUser)
        verify(message: reply, waitForImagesToLoad: true, allColorSchemes: true)
    }

    /// Reply to an image message — panoramic image thumbnail in the preview.
    func testReplyToImageMessage_pano() {
        let image = image(inTestBundleNamed: "unsplash_pano.jpg")
        let quote: MockMessage = MockMessageFactory.imageMessage(with: image)
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "Nice shot", quote: quote, replySender: mockSelfUser)
        verify(message: reply, waitForImagesToLoad: true, allColorSchemes: true)
    }

    /// Reply to an image message with empty image data.
    func testReplyToImageMessage_nullImage() {
        let quote: MockMessage = MockMessageFactory.imageMessage(with: UIImage())
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "Hmm", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Reply to a video message — thumbnail in the preview.
    func testReplyToVideoMessage() {
        let preview = image(inTestBundleNamed: "unsplash_square.jpg")
        let quote: MockMessage = MockMessageFactory.fileTransferMessage()
        quote.backingFileMessageData!.filename = "Video.mp4"
        quote.backingFileMessageData!.mimeType = "video/mp4"
        quote.backingFileMessageData!.previewData = preview.jpegData(compressionQuality: 1)
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "Cool video", quote: quote, replySender: mockSelfUser)
        verify(message: reply, waitForImagesToLoad: true, allColorSchemes: true)
    }

    /// Reply to a file message — filename + document icon in the preview.
    func testReplyToFileMessage() {
        let quote: MockMessage = MockMessageFactory.fileTransferMessage()
        quote.backingFileMessageData!.filename = "Annual Report.pdf"
        quote.backingFileMessageData!.mimeType = "application/pdf"
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "Reading now", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Other user replies to an audio message (mic icon must always be white in the reply box).
    func testOtherUserReplyToAudioMessage() {
        let audioSender = MockUserType.createConnectedUser(name: "Bob", color: .amber)
        let quote = MockMessageFactory.audioMessage(sender: audioSender)!
        let reply = makeReply(replyText: "I loved that voice message!", quote: quote, replySender: mockOtherUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Self user replies to an audio message.
    func testSelfUserReplyToAudioMessage() {
        let quote = MockMessageFactory.audioMessage(sender: mockOtherUser)!
        let reply = makeReply(replyText: "Good point in that recording", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Reply to a location message — location pin + name in the preview.
    func testReplyToLocationMessage() {
        let quote: MockMessage = MockMessageFactory.locationMessage()
        quote.backingLocationMessageData.name = "Rosenthaler Str. 40-41, 10178 Berlin"
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "On my way", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// A long location name should not be truncated mid-line.
    func testReplyToLocationMessage_longName() {
        let quote: MockMessage = MockMessageFactory.locationMessage()
        quote.backingLocationMessageData.name = "Hackesher Markt, Rosenthaler Str. 40-41, 10178 Berlin, Germany"
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "On my way", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Reply to a message type that cannot be quoted (e.g. ping) shows the "broken message" preview.
    func testReplyToUnsupportedMessage() {
        let quote: MockMessage = MockMessageFactory.pingMessage()
        quote.senderUser = mockOtherUser
        let reply = makeReply(replyText: "What?", quote: quote, replySender: mockSelfUser)
        verify(message: reply, allColorSchemes: true)
    }

    /// Reply to a message whose original was deleted (quoteMessage is nil, hasQuote is true and
    /// the deleted tombstone is resolvable). Shows "Deleted message".
    func testReplyToDeletedMessage() {
        let reply = MockMessageFactory.textMessage(withText: "Sorry, was that for me?")
        reply.senderUser = mockSelfUser
        reply.backingTextMessageData.hasQuote = true
        reply.backingTextMessageData.quoteMessage = nil
        reply.backingTextMessageData.quotedMessageIsDeleted = true
        verify(message: reply, allColorSchemes: true)
    }

    /// Reply to a message the user cannot see (quoteMessage is nil, hasQuote is true and the
    /// original isn't in the user's copy of the conversation). Shows "You cannot see this message".
    func testReplyToUnseenMessage() {
        let reply = MockMessageFactory.textMessage(withText: "Sorry, was that for me?")
        reply.senderUser = mockSelfUser
        reply.backingTextMessageData.hasQuote = true
        reply.backingTextMessageData.quoteMessage = nil
        reply.backingTextMessageData.quotedMessageIsDeleted = false
        verify(message: reply, allColorSchemes: true)
    }

    // MARK: - Helpers

    private func makeAttachment(configure: (inout CellAsset) -> Void) -> Attachment {
        Attachment.with {
            $0.content = .cellAsset(.with {
                $0.uuid = UUID().uuidString
                configure(&$0)
            })
        }
    }

    private func makeReplyCell(quotingAttachments attachments: [Attachment]) -> ConversationReplyWithTextCell {
        let quote: MockMessage = MockMessageFactory.multipartMessage(attachments: attachments)
        quote.senderUser = mockOtherUser
        let fetchCachedNodeUseCase = MockWireDriveFetchCachedNodeUseCaseProtocol()
        fetchCachedNodeUseCase.invokeNodeID_MockMethod = { _ in nil }
        let fetchNodeUseCase = MockWireDriveFetchNodeUseCaseProtocol()
        fetchNodeUseCase.invokeNodeID_MockMethod = { _ in nil }
        let viewModel = MessageReplyAttachmentsViewModel(
            fetchCachedNodeUseCase: fetchCachedNodeUseCase,
            fetchNodeUseCase: fetchNodeUseCase
        )

        let cell = ConversationReplyWithTextCell(frame: .zero)
        cell.configure(with: .init(
            quotedMessage: quote, accentColor: .blue, messageReplyAttachmentsViewModel: viewModel,
            attributedText: NSAttributedString(string: "Nice files"),
            isObfuscated: false, userSession: nil
        ), animated: false)
        // The cell description resets the label after configuring the cell.
        cell.accessibilityLabel = nil
        return cell
    }

    private func makeReplyMessage(
        replyText: String,
        quoteText: String,
        quoteSender: MockUserType,
        replySender: MockUserType
    ) -> MockMessage {
        let quote = MockMessageFactory.textMessage(withText: quoteText)
        quote.senderUser = quoteSender
        return makeReply(replyText: replyText, quote: quote, replySender: replySender)
    }

    private func makeReply(
        replyText: String,
        quote: MockMessage,
        replySender: MockUserType
    ) -> MockMessage {
        let conversation = SwiftMockConversation()
        quote.conversationLike = conversation
        quote.serverTimestamp = Date.distantPast

        let message = MockMessageFactory.textMessage(withText: replyText)
        message.senderUser = replySender
        message.backingTextMessageData.hasQuote = true
        message.backingTextMessageData.quoteMessage = quote
        return message
    }
}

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

import WireDesign
import WireTestingPackage
import XCTest

@testable import Wire

final class MessageToolboxViewTests: CoreDataSnapshotTestCase {

    // MARK: - Properties

    private var snapshotHelper: SnapshotHelper!
    private var message: MockMessage!
    private var sut: MessageToolboxView!
    private let backgroundColor = SemanticColors.View.backgroundConversationView

    // MARK: - setUp

    override func setUp() {
        super.setUp()
        snapshotHelper = SnapshotHelper()
        SelfUser.setupMockSelfUser()

        message = MockMessageFactory.textMessage(withText: "Hello")
        message.deliveryState = .sent
        message.conversation = otherUserConversation

        sut = MessageToolboxView()
        sut.frame = CGRect(x: 0, y: 0, width: 375, height: 28)
    }

    // MARK: - tearDown

    override func tearDown() {
        snapshotHelper = nil
        sut = nil
        message = nil

        super.tearDown()
    }

    // MARK: - Timestamp Accessibility

    func testTimestampAccessibilityIncludesDateWithoutChangingVisibleTime() {
        let timestamp = Date(timeIntervalSince1970: 1_729_600_740)
        message.serverTimestamp = timestamp
        message.updatedAt = timestamp.addingTimeInterval(60)

        sut.configureForMessage(message)

        XCTAssertEqual(sut.detailsLabel.text, message.formattedReceivedTime())
        XCTAssertEqual(
            sut.detailsLabel.accessibilityLabel,
            L10n.Localizable.MessageDetails.subtitleSendDate(
                Message.spellOutDateTimeFormatter.string(from: timestamp)
            )
        )
        XCTAssertFalse(sut.detailsLabel.isHidden)
    }

    func testTimestampAccessibilityIsClearedWhenReusedForMessageWithoutDate() {
        message.serverTimestamp = Date(timeIntervalSince1970: 1_729_600_740)
        sut.configureForMessage(message)
        XCTAssertNotNil(sut.detailsLabel.accessibilityLabel)

        let nextMessage: MockMessage = MockMessageFactory.textMessage(withText: "No timestamp")
        nextMessage.serverTimestamp = nil
        nextMessage.deliveryState = .sent
        nextMessage.senderUser = MockUserType.createUser(name: "Bruno")
        sut.configureForMessage(nextMessage)

        XCTAssertTrue(sut.detailsLabel.isHidden)
        XCTAssertEqual(sut.detailsLabel.accessibilityLabel ?? "", "")
    }

    func testTimestampAccessibilityIsClearedWhenMessageIsPending() {
        message.serverTimestamp = Date(timeIntervalSince1970: 1_729_600_740)
        sut.configureForMessage(message)
        XCTAssertNotNil(sut.detailsLabel.accessibilityLabel)

        message.deliveryState = .pending
        sut.configureForMessage(message)

        XCTAssertTrue(sut.detailsLabel.isHidden)
        XCTAssertEqual(sut.detailsLabel.accessibilityLabel ?? "", "")
    }

    func testTimestampAccessibilityIsClearedWhenShowingCallList() {
        message.serverTimestamp = Date(timeIntervalSince1970: 1_729_600_740)
        sut.configureForMessage(message)
        XCTAssertNotNil(sut.detailsLabel.accessibilityLabel)

        let systemMessageData = MockSystemMessageData(systemMessageType: .missedCall, reason: .none)
        message.backingSystemMessageData = systemMessageData
        sut.configureForMessage(message)

        XCTAssertEqual(sut.detailsLabel.accessibilityLabel ?? "", sut.detailsLabel.text ?? "")
    }

    // MARK: - Written Earlier

    func testTimestampShowsWrittenTimeWhenMessageWasWrittenEarlier() throws {
        let sentDate = Date(timeIntervalSince1970: 1_729_600_740)
        let writtenDate = sentDate.addingTimeInterval(-WrittenEarlierHint.threshold - 60)
        message.serverTimestamp = sentDate
        message.clientCreatedAt = writtenDate

        sut.configureForMessage(message)

        let sentTime = try XCTUnwrap(message.formattedReceivedTime())
        XCTAssertEqual(
            sut.detailsLabel.text,
            L10n.Localizable.Content.Message.timestampWrittenEarlier(
                sentTime,
                Message.shortTimeFormatter.string(from: writtenDate)
            )
        )
        XCTAssertEqual(
            sut.detailsLabel.accessibilityLabel,
            L10n.Localizable.MessageDetails.subtitleSendDate(Message.spellOutDateTimeFormatter.string(from: sentDate))
                + "\n"
                + L10n.Localizable.MessageDetails
                .subtitleWrittenDate(Message.spellOutDateTimeFormatter.string(from: writtenDate))
        )
    }

    func testTimestampShowsWrittenDateWhenMessageWasWrittenOnAnotherDay() throws {
        let sentDate = Date(timeIntervalSince1970: 1_729_600_740)
        let writtenDate = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -2, to: sentDate))
        message.serverTimestamp = sentDate
        message.clientCreatedAt = writtenDate

        sut.configureForMessage(message)

        let sentTime = try XCTUnwrap(message.formattedReceivedTime())
        XCTAssertEqual(
            sut.detailsLabel.text,
            L10n.Localizable.Content.Message.timestampWrittenEarlier(
                sentTime,
                Message.shortDateTimeFormatter.string(from: writtenDate)
            )
        )
    }

    func testTimestampDoesNotShowWrittenTimeBelowThreshold() {
        let sentDate = Date(timeIntervalSince1970: 1_729_600_740)
        message.serverTimestamp = sentDate
        message.clientCreatedAt = sentDate.addingTimeInterval(-WrittenEarlierHint.threshold + 60)

        sut.configureForMessage(message)

        XCTAssertEqual(sut.detailsLabel.text, message.formattedReceivedTime())
        XCTAssertEqual(
            sut.detailsLabel.accessibilityLabel,
            L10n.Localizable.MessageDetails.subtitleSendDate(Message.spellOutDateTimeFormatter.string(from: sentDate))
        )
    }

    func testTimestampIgnoresWrittenTimeLaterThanSentTime() {
        let sentDate = Date(timeIntervalSince1970: 1_729_600_740)
        message.serverTimestamp = sentDate
        message.clientCreatedAt = sentDate.addingTimeInterval(WrittenEarlierHint.threshold + 60)

        sut.configureForMessage(message)

        XCTAssertEqual(sut.detailsLabel.text, message.formattedReceivedTime())
    }

    // MARK: - Message Status Accessibility

    func testMessageStatusAccessibilityLabelsUpdateWithDeliveryState() {
        message.senderUser = MockUserType.createSelfUser(name: "Alice")
        message.conversationLike = otherUserConversation

        let cases: [(ZMDeliveryState, String)] = [
            (.pending, L10n.Accessibility.Conversation.MessageStatus.sending),
            (.sent, L10n.Accessibility.Conversation.MessageStatus.sent),
            (.delivered, L10n.Accessibility.Conversation.MessageStatus.delivered),
            (.read, L10n.Accessibility.Conversation.MessageStatus.seen)
        ]

        for (state, expectedLabel) in cases {
            message.deliveryState = state

            sut.configureForMessage(message, animated: false)

            XCTAssertFalse(sut.statusContainerView.isHidden)
            XCTAssertTrue(sut.statusContainerView.isAccessibilityElement)
            XCTAssertEqual(sut.statusContainerView.accessibilityLabel, expectedLabel)
        }
    }

    func testGroupReadCountAccessibilityLabelUpdatesWithReceipts() {
        message.senderUser = MockUserType.createSelfUser(name: "Alice")
        message.conversation = createGroupConversation()
        message.conversationLike = message.conversation
        message.deliveryState = .read

        for count in [1, 2, 12] {
            message.readReceipts = (0 ..< count).map { _ in MockReadReceipt(user: otherUser) }

            sut.configureForMessage(message, animated: false)

            XCTAssertFalse(sut.statusContainerView.isHidden)
            XCTAssertEqual(
                sut.statusContainerView.accessibilityLabel,
                L10n.Accessibility.Conversation.MessageStatus.seenByMultiple(count)
            )
        }
    }

    func testMessageStatusHasEnglishAndGermanTranslations() throws {
        let cases: [(String, [String])] = [
            ("Base", ["Sending", "Sent", "Delivered", "Read", "Read by 12"]),
            ("de", ["Wird gesendet", "Gesendet", "Zugestellt", "Gelesen", "Gelesen von 12"])
        ]
        let statuses = ["sending", "sent", "delivered", "seen", "seenByMultiple"]

        for (language, expectedLabels) in cases {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))

            for (status, expectedLabel) in zip(statuses, expectedLabels) {
                let format = bundle.localizedString(
                    forKey: "conversation.messageStatus.\(status)",
                    value: nil,
                    table: "Accessibility"
                )
                let label = status == "seenByMultiple" ? String(format: format, 12) : format
                XCTAssertEqual(label, expectedLabel, "\(language): \(status)")
            }
        }
    }

    // MARK: - Snapshot Tests

    func testThatItConfiguresWithFailedToSend() {
        // GIVEN
        message.deliveryState = .failedToSend

        // WHEN
        sut.configureForMessage(message, animated: false)

        // THEN
        verifyInWidths(
            matching: sut,
            widths: [defaultIPhoneSize.width],
            snapshotBackgroundColor: backgroundColor
        )
    }

    func testThatItConfiguresWithFailedToSendAndReason() {
        let testCases: [ExpirationReason] = [.cancelled, .timeout, .federationRemoteError]

        for reason in testCases {
            // GIVEN
            message.deliveryState = .failedToSend
            message.conversationLike = otherUserConversation
            message.expirationReason = reason
            message.conversation?.domain = "anta.wire.link"

            // WHEN
            sut.configureForMessage(message, animated: false)

            // THEN
            verifyInWidths(
                matching: sut,
                widths: [defaultIPhoneSize.width],
                snapshotBackgroundColor: backgroundColor,
                named: "\(reason)"
            )
        }
    }

    func testThatItConfiguresWith1To1ConversationReadReceipt() {
        // GIVEN
        message.deliveryState = .read

        let readReceipt = MockReadReceipt(user: otherUser)
        readReceipt.serverTimestamp = Date(timeIntervalSince1970: 12_345_678_564)
        message.readReceipts = [readReceipt]

        // WHEN
        sut.configureForMessage(message, animated: false)

        // THEN
        snapshotHelper.verify(matching: sut)
    }

    func testThatItConfiguresWithGroupConversationReadReceipt() {
        // GIVEN
        message.conversation = createGroupConversation()
        message.deliveryState = .read

        let readReceipt = MockReadReceipt(user: otherUser)
        message.readReceipts = [readReceipt]

        // WHEN
        sut.configureForMessage(message, animated: false)

        // THEN
        snapshotHelper.verify(matching: sut)
    }

    // MARK: - Tap Gesture

    func testThatItOpensReceipts() {
        // WHEN
        message.conversation = createTeamGroupConversation()
        message.conversationLike = message.conversation
        sut.configureForMessage(message, animated: false)

        // THEN
        XCTAssertEqual(sut.preferredDetailsDisplayMode(), .receipts)
    }

    func testThatItDisplaysTimestamp_Countdown_OtherUser() {
        // GIVEN
        message.conversation = createGroupConversation()
        message.senderUser = MockUserType.createUser(name: "Bruno")
        message.isEphemeral = true
        message.destructionDate = Date().addingTimeInterval(10)

        // WHEN
        sut.configureForMessage(message, animated: false)

        // THEN
        snapshotHelper.verify(matching: sut)
    }

    func testThatItDisplaysTimestamp_ReadReceipts_Countdown_SelfUser() {
        // GIVEN
        message.conversation = createGroupConversation()
        message.senderUser = MockUserType.createSelfUser(name: "Alice")
        message.readReceipts = [MockReadReceipt(user: otherUser)]
        message.deliveryState = .read
        message.isEphemeral = true
        message.destructionDate = Date().addingTimeInterval(10)

        // WHEN
        sut.configureForMessage(message, animated: false)

        // THEN
        snapshotHelper.verify(matching: sut)
    }

}

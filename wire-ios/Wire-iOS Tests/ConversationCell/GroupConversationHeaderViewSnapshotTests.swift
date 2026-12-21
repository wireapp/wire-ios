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

import WireDataModel
import WireDesign
import WireTestingPackage
import XCTest
@testable import Wire

final class GroupConversationHeaderViewSnapshotTests: ZMSnapshotTestCase {

    // MARK: - Properties

    private var snapshotHelper: SnapshotHelper!

    // MARK: - setUp / tearDown

    override func setUp() {
        super.setUp()
        snapshotHelper = SnapshotHelper()
    }

    override func tearDown() {
        snapshotHelper = nil
        super.tearDown()
    }

    // MARK: - Snapshot Tests

    /// Named group — self is creator, other participants listed.
    func testNamedGroup_selfCreator_withParticipants() {
        let conversation = makeConversation(displayName: "Group Chat", participantNames: ["Alice", "Bob"])
        snapshotHelper
            .withUserInterfaceStyle(.light)
            .verify(matching: makeView(conversation: conversation))
    }

    /// Named group — self is creator with no other participants: the "with —" row must not appear.
    func testNamedGroup_selfCreator_noOtherParticipants() {
        let conversation = makeConversation(displayName: "Solo Group", participantNames: [])
        snapshotHelper
            .withUserInterfaceStyle(.light)
            .verify(matching: makeView(conversation: conversation))
    }

    /// Named group — another user is the creator.
    func testNamedGroup_otherCreator() {
        let otherUser = ZMUser.insertNewObject(in: uiMOC)
        otherUser.name = "Charlie"
        otherUser.remoteIdentifier = UUID()
        let conversation = makeConversation(
            displayName: "Charlie's Group",
            creator: otherUser,
            participantNames: ["Alice"]
        )
        snapshotHelper
            .withUserInterfaceStyle(.light)
            .verify(matching: makeView(conversation: conversation))
    }

    /// Group with guests allowed — shows the GuestsAllowedView beneath the started cell.
    func testGroup_guestsAllowed() {
        let conversation = makeConversation(displayName: "Open Group", participantNames: ["Alice"])
        conversation.allowGuests = true
        let selfUser = makeSelfUser(isTeamMember: true, canAddUsers: true)
        snapshotHelper
            .withUserInterfaceStyle(.light)
            .verify(matching: makeView(conversation: conversation, selfUser: selfUser))
    }

    /// Group with drive enabled and guests allowed — shows the shared drive and message timer cells.
    func testGroup_guestsAllowed_withDriveEnabled() {
        let selfUser = makeSelfUser(isTeamMember: true, canAddUsers: true)
        let conversation = makeConversation(
            displayName: "Open Group",
            teamID: selfUser.teamIdentifier,
            participantNames: ["Alice"]
        )
        conversation.allowGuests = true
        conversation.cellsState = .ready
        snapshotHelper
            .withUserInterfaceStyle(.light)
            .verify(matching: makeView(conversation: conversation, selfUser: selfUser))
    }

    /// Channel — uses channel-specific heading text.
    func testChannel() {
        let conversation = makeConversation(displayName: "My Channel", participantNames: ["Alice", "Bob"])
        conversation.groupType = .channel
        snapshotHelper
            .withUserInterfaceStyle(.light)
            .verify(matching: makeView(conversation: conversation))
    }

    /// Dark mode variant.
    func testNamedGroup_selfCreator_withParticipants_darkMode() {
        let conversation = makeConversation(displayName: "Group Chat", participantNames: ["Alice", "Bob"])
        snapshotHelper
            .withUserInterfaceStyle(.dark)
            .verify(matching: makeView(conversation: conversation))
    }

    func testNamedGroupStartAccessibilityIncludesHeadingAndParticipants() throws {
        let conversation = makeConversation(displayName: "Group Test", participantNames: ["Alice", "Bob"])
        let description = ConversationStartedSystemMessageCellDescription(conversation: conversation)
        let heading = try XCTUnwrap(description.configuration.title?.string)
        let participants = try XCTUnwrap(description.configuration.message?.string)
        let expected = heading + "\n" + participants

        XCTAssertTrue(heading.contains("Group Test"))
        XCTAssertTrue(participants.contains("Alice"))
        XCTAssertTrue(participants.contains("Bob"))
        XCTAssertEqual(description.accessibilityLabel, expected)
        let cell = ConversationStartedSystemMessageCellDescription.View()
        description.configureContentView(cell)
        XCTAssertEqual(cell.accessibilityLabel, expected)
        try assertGroupHeaderAccessibility(conversation: conversation, expectedLabel: expected)
    }

    func testNamedGroupStartWithoutParticipantsRetainsAccessibleHeading() throws {
        let conversation = makeConversation(displayName: "Solo Group Test")
        let description = ConversationStartedSystemMessageCellDescription(conversation: conversation)
        let heading = try XCTUnwrap(description.configuration.title?.string)

        XCTAssertNil(description.configuration.message)
        XCTAssertTrue(heading.contains("Solo Group Test"))
        XCTAssertEqual(description.accessibilityLabel, heading)
        let tableView = UITableView()
        description.register(in: tableView)
        let adapter = try XCTUnwrap(description.makeCell(for: tableView, at: IndexPath(row: 0, section: 0))
            as? ConversationMessageCellTableViewAdapter<ConversationStartedSystemMessageCellDescription>)
        description.configureCell(adapter)
        XCTAssertEqual(adapter.cellView.accessibilityLabel, heading)
        try assertGroupHeaderAccessibility(conversation: conversation, expectedLabel: heading)
    }

    /// Without a user-defined name, the names of the other participants are used as the group name.
    func testUnnamedGroupStartAccessibilityIncludesHeadingAndParticipants() throws {
        let conversation = makeConversation(participantNames: ["Alice", "Bob"])
        let description = ConversationStartedSystemMessageCellDescription(conversation: conversation)
        let heading = try XCTUnwrap(description.configuration.title?.string)
        let participants = try XCTUnwrap(description.configuration.message?.string)

        XCTAssertTrue(heading.contains("Alice, Bob"))
        XCTAssertTrue(participants.contains("Alice"))
        XCTAssertTrue(participants.contains("Bob"))
        try assertGroupHeaderAccessibility(
            conversation: conversation,
            expectedLabel: heading + "\n" + participants
        )
    }

    func testUnnamedGroupStartWithoutParticipantsRetainsAccessibleMessage() throws {
        let conversation = makeConversation()
        let description = ConversationStartedSystemMessageCellDescription(conversation: conversation)
        let message = try XCTUnwrap(description.configuration.message?.string)

        XCTAssertNil(description.configuration.title)
        XCTAssertFalse(message.isEmpty)
        try assertGroupHeaderAccessibility(conversation: conversation, expectedLabel: message)
    }

    // MARK: - Helpers

    private func assertGroupHeaderAccessibility(
        conversation: ZMConversation,
        expectedLabel: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        func startedCell(in view: UIView) -> ConversationStartedSystemMessageCellDescription.View? {
            if let cell = view as? ConversationStartedSystemMessageCellDescription.View { return cell }
            return view.subviews.lazy.compactMap { startedCell(in: $0) }.first
        }

        let header = makeView(conversation: conversation)
        let cell = try XCTUnwrap(startedCell(in: header), file: file, line: line)
        XCTAssertTrue(cell.isAccessibilityElement, file: file, line: line)
        XCTAssertEqual(cell.accessibilityLabel, expectedLabel, file: file, line: line)
        XCTAssertTrue(cell.topContentView.subviews.allSatisfy { !$0.isAccessibilityElement }, file: file, line: line)
        XCTAssertFalse(cell.textLabel.isAccessibilityElement, file: file, line: line)
        XCTAssertFalse(cell.imageView.isAccessibilityElement, file: file, line: line)
    }

    private func makeSelfUser(isTeamMember: Bool = false, canAddUsers: Bool = false) -> MockUserType {
        let selfUser = MockUserType.createDefaultSelfUser()
        if isTeamMember {
            selfUser.teamIdentifier = UUID()
        }
        selfUser.canAddUserToConversation = canAddUsers
        return selfUser
    }

    private func makeConversation(
        displayName: String? = nil,
        creator: ZMUser? = nil,
        teamID: UUID? = nil,
        participantNames: [String] = []
    ) -> ZMConversation {
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID()
        conversation.conversationType = .group
        conversation.userDefinedName = displayName
        conversation.teamRemoteIdentifier = teamID

        let creatorUser = creator ?? ZMUser.selfUser(in: uiMOC)
        // `creator` is readonly in the public API; use KVC to set it from tests.
        conversation.setValue(creatorUser, forKey: "creator")
        conversation.addParticipantAndUpdateConversationState(user: creatorUser, role: nil)

        for name in participantNames {
            let user = ZMUser.insertNewObject(in: uiMOC)
            user.name = name
            user.remoteIdentifier = UUID()
            conversation.addParticipantAndUpdateConversationState(user: user, role: nil)
        }

        return conversation
    }

    private func makeView(
        conversation: ZMConversation,
        selfUser: MockUserType? = nil
    ) -> UIView {
        let selfUser = selfUser ?? makeSelfUser()
        let headerView = GroupConversationHeaderView(
            conversation: conversation,
            selfUser: selfUser
        )
        headerView.translatesAutoresizingMaskIntoConstraints = false

        let containerWidth: CGFloat = 375
        let container = UIView()
        container.backgroundColor = SemanticColors.View.backgroundConversationList
        container.addSubview(headerView)
        NSLayoutConstraint.activate([
            headerView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            headerView.topAnchor.constraint(equalTo: container.topAnchor),
            headerView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        let size = container.systemLayoutSizeFitting(
            CGSize(width: containerWidth, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        container.frame = CGRect(origin: .zero, size: CGSize(width: containerWidth, height: size.height))
        return container
    }
}

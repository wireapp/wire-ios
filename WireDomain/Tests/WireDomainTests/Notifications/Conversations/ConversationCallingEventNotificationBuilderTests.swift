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
import WireDataModel
import WireDataModelSupport
import WireNetworkSupport
import WireTestingPackage
import XCTest

@testable import WireDomain
@testable import WireDomainSupport
@testable import WireNetwork

final class ConversationCallingEventNotificationBuilderTests: XCTestCase {
    private var sut: ConversationCallingEventNotificationBuilder!
    private var conversationLocalStore: MockConversationLocalStoreProtocol!
    private var userLocalStore: MockUserLocalStoreProtocol!
    private var conversationsAPI: MockConversationsAPI!

    private var stack: CoreDataStack!
    private var coreDataStackHelper: CoreDataStackHelper!
    private var modelHelper: ModelHelper!
    private var defaults: UserDefaults!

    private var context: NSManagedObjectContext {
        stack.syncContext
    }

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: UUID.mockID1.uuidString)!
        conversationLocalStore = MockConversationLocalStoreProtocol()
        userLocalStore = MockUserLocalStoreProtocol()
        conversationsAPI = MockConversationsAPI()
        modelHelper = ModelHelper()
        coreDataStackHelper = CoreDataStackHelper()
        stack = try await coreDataStackHelper.createStack()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: UUID.mockID1.uuidString)
        defaults = nil
        stack = nil
        sut = nil
        conversationLocalStore = nil
        userLocalStore = nil
        conversationsAPI = nil
        try coreDataStackHelper.cleanupDirectory()
        modelHelper = nil
        coreDataStackHelper = nil
    }

    // MARK: - CallKit Tests

    func testCallContentDecodesRemoteMuteWithoutAVSFields() throws {
        var calling = Calling()
        calling.content = """
        {"type":"REMOTEMUTE","data":{"targets":{"wire.com":{"user-id":["client-id"]}}}}
        """

        let content = try XCTUnwrap(CallContent.decode(from: calling))
        XCTAssertEqual(content.remoteMuteTargets, ["wire.com": ["user-id": ["client-id"]]])
        XCTAssertFalse(content.isIncomingCall)

        for invalid in [
            "{\"type\":\"REMOTEMUTE\"}",
            "{\"type\":\"REMOTEMUTE\",\"data\":{\"targets\":[]}}",
            "{\"type\":\"CONFSTART\",\"resp\":false}",
            "{\"type\":\"CONFSTART\",\"src_clientid\":\"client-id\"}"
        ] {
            calling.content = invalid
            XCTAssertNil(CallContent.decode(from: calling), invalid)
        }
    }

    func testCallContentDecodesConferenceTimestampWithoutDroppingCall() {
        let timestamps: [(String, String?)] = [
            ("\"1000\"", "1000"),
            ("1000", nil),
            ("{\"unexpected\":true}", nil)
        ]

        for (timestamp, expected) in timestamps {
            var calling = Calling()
            calling.content = """
            {
                "type": "CONFSTART",
                "src_clientid": "clientid",
                "resp": false,
                "timestamp": \(timestamp)
            }
            """

            let content = CallContent.decode(from: calling)
            XCTAssertEqual(content?.type, CallContent.CallType.confStart)
            XCTAssertEqual(content?.conferenceTimestamp, expected)
        }
    }

    func testFreshMLSGroupCallResolvesAndPersistsWelcomePlaceholder() async throws {
        try await checkFreshMLSGroupCall(.matchingGroup)
    }

    func testFreshMLSGroupCallDoesNotResolvePlaceholderForDifferentMLSGroup() async throws {
        try await checkFreshMLSGroupCall(.differentMLSGroup)
    }

    func testFreshMLSGroupCallDoesNotRingWhenBackendGroupIsMuted() async throws {
        try await checkFreshMLSGroupCall(.mutedGroup)
    }

    func testFreshMLSGroupCallFallsBackToTextWhenCallKitBecomesUnavailable() async throws {
        try await checkFreshMLSGroupCall(.callKitUnavailable)
    }

    func testFreshMLSGroupCallRollsBackWhenConcurrentSaveWins() async throws {
        try await checkFreshMLSGroupCall(.concurrentSave)
    }

    func testStaleMLSPlaceholderRefreshReturnsNilAfterDeletion() async throws {
        try await checkFreshMLSGroupCall(.deletedPlaceholder)
    }

    private enum FreshMLSGroupResponse {
        case matchingGroup
        case differentMLSGroup
        case mutedGroup
        case callKitUnavailable
        case concurrentSave
        case deletedPlaceholder
    }

    private func checkFreshMLSGroupCall(_ response: FreshMLSGroupResponse) async throws {
        let recipient = Scaffolding.selfUserID
        let sender = Scaffolding.userID
        let conversationID = Scaffolding.conversationID
        let groupID = MLSGroupID(Data([1, 2, 3]))
        let groupName = Scaffolding.conversationName
        coreDataStackHelper = CoreDataStackHelper(localDomain: conversationID.domain, isFederationEnabled: true)
        stack = try await coreDataStackHelper.createStack(inMemoryStore: false)
        let syncContext = stack.syncContext
        let messageLocalStore = MockMessageLocalStoreProtocol()
        let conversationStore = ConversationLocalStore(
            context: syncContext,
            mlsService: nil,
            messageLocalStore: messageLocalStore,
            localDomain: conversationID.domain,
            isFederationEnabled: true
        )
        let userStore = UserLocalStore(
            context: syncContext,
            messageLocalStore: messageLocalStore,
            userDefaults: defaults
        )
        await syncContext.perform { [self] in
            modelHelper.createSelfUser(id: recipient.id, domain: recipient.domain, in: syncContext)
            modelHelper.createUser(
                id: sender.id,
                domain: sender.domain,
                name: Scaffolding.senderName,
                in: syncContext
            )
        }
        await conversationStore.createMLSConversation(
            conversationID: conversationID.id,
            conversationDomain: conversationID.domain,
            mlsGroupID: groupID
        )
        let placeholder = try await syncContext.perform {
            let placeholder = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID.id, domain: conversationID.domain, in: syncContext
            ))
            XCTAssertTrue(placeholder.needsToBeUpdatedFromBackend)
            XCTAssertTrue(placeholder.isPendingInitialFetch)
            XCTAssertEqual(placeholder.mlsGroupID, groupID)
            XCTAssertEqual(placeholder.mlsStatus, .ready)
            XCTAssertFalse(placeholder.isSelfAnActiveMember)
            return placeholder
        }
        let appReader: (stack: CoreDataStack, conversation: ZMConversation)?
        switch response {
        case .matchingGroup, .concurrentSave, .deletedPlaceholder:
            let reader = CoreDataStack(
                account: stack.account,
                applicationContainer: stack.applicationContainer,
                localDomain: conversationID.domain,
                isFederationEnabled: true
            )
            try await reader.load()
            let placeholder = try await reader.viewContext.perform {
                let conversation = try XCTUnwrap(ZMConversation.fetch(
                    with: conversationID.id, domain: conversationID.domain, in: reader.viewContext
                ))
                XCTAssertTrue(conversation.isPendingInitialFetch)
                XCTAssertEqual(conversation.conversationType, .invalid)
                XCTAssertEqual(conversation.mlsStatus, .ready)
                XCTAssertEqual(conversation.mlsGroupID, groupID)
                return conversation
            }
            appReader = (reader, placeholder)
        case .differentMLSGroup, .mutedGroup, .callKitUnavailable:
            appReader = nil
        }

        if response == .deletedPlaceholder {
            let (appStack, appPlaceholder) = try XCTUnwrap(appReader)
            try await syncContext.perform {
                syncContext.delete(placeholder)
                try syncContext.save()
            }
            await appStack.viewContext.perform {
                XCTAssertTrue(appPlaceholder.isPendingInitialFetch)
                XCTAssertEqual(appPlaceholder.conversationType, .invalid)
                XCTAssertEqual(appPlaceholder.mlsStatus, .ready)
                XCTAssertEqual(appPlaceholder.mlsGroupID, groupID)
                XCTAssertNil(appPlaceholder.refreshedForIncomingCall())
            }
            return
        }

        defaults.set(true, forKey: "isAVSReady")
        defaults.set(true, forKey: "isCallKitAvailable")
        let responseGroupID = response == .differentMLSGroup ? MLSGroupID(Data([4, 5, 6])) : groupID
        let mutedStatus: MutedMessageOptionValue = response == .mutedGroup ? .all : .none
        let backendResponse = ConversationList(
            found: [.init(
                qualifiedID: conversationID,
                type: .group,
                messageProtocol: .mls,
                mlsGroupID: responseGroupID.description,
                members: .init(
                    others: [.init(qualifiedID: sender, conversationRole: "wire_member")],
                    selfMember: .init(
                        qualifiedID: recipient,
                        conversationRole: "wire_member",
                        mutedStatus: Int(mutedStatus.rawValue),
                        mutedReference: .now
                    )
                ),
                name: groupName,
                groupType: .group
            )],
            notFound: [],
            failed: []
        )
        let concurrentName = "Name saved by app sync"
        let saveAttempt: XCTestExpectation?
        var saveObserver: NSObjectProtocol?
        defer {
            if let saveObserver {
                NotificationCenter.default.removeObserver(saveObserver)
            }
        }

        switch response {
        case .callKitUnavailable:
            let defaults = try XCTUnwrap(defaults)
            conversationsAPI.getConversationsFor_MockMethod = { _ in
                defaults.set(false, forKey: "isCallKitAvailable")
                return backendResponse
            }
            saveAttempt = nil

        case .concurrentSave:
            let (appStack, appPlaceholder) = try XCTUnwrap(appReader)
            conversationsAPI.getConversationsFor_MockMethod = { _ in
                try await appStack.viewContext.perform {
                    appPlaceholder.userDefinedName = concurrentName
                    try appStack.viewContext.save()
                }
                return backendResponse
            }
            let expectation = expectation(description: "The extension tries to save the metadata")
            saveAttempt = expectation
            saveObserver = NotificationCenter.default.addObserver(
                forName: .NSManagedObjectContextWillSave,
                object: syncContext,
                queue: nil
            ) { _ in
                if syncContext.updatedObjects.contains(placeholder), placeholder.conversationType == .group {
                    expectation.fulfill()
                }
            }

        default:
            conversationsAPI.getConversationsFor_MockValue = backendResponse
            saveAttempt = nil
        }

        sut = ConversationCallingEventNotificationBuilder(
            context: .init(conversationLocalStore: conversationStore, userLocalStore: userStore),
            validator: .init(
                userLocalStore: userStore,
                conversationLocalStore: conversationStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: recipient.id
        )
        var calling = Calling()
        calling.content = setupCallingContentMock(type: "CONFSTART")

        let notification = await sut.buildContent(
            calling: calling,
            at: .now,
            conversationID: conversationID,
            senderID: sender
        )

        switch (response, notification) {
        case let (.matchingGroup, .callKit(payload)):
            XCTAssertEqual(payload["conversationID"] as? String, conversationID.id.uuidString)
            XCTAssertEqual(payload["shouldRing"] as? Bool, true)
        case (.matchingGroup, _):
            XCTFail("Expected an incoming CallKit notification for the new MLS group")
        case let (.differentMLSGroup, .text(content)),
             let (.callKitUnavailable, .text(content)),
             let (.concurrentSave, .text(content)):
            XCTAssertEqual(content.categoryIdentifier, NotificationCategory.incomingCall.rawValue)
        case (.differentMLSGroup, _), (.callKitUnavailable, _), (.concurrentSave, _):
            XCTFail("Expected the text fallback for \(response)")
        case (.mutedGroup, _):
            XCTAssertNil(notification)
        case (.deletedPlaceholder, _):
            XCTFail("The deleted placeholder should fail before notification building")
        }
        XCTAssertEqual(conversationsAPI.getConversationsFor_Invocations, [[conversationID]])

        if let saveAttempt {
            await fulfillment(of: [saveAttempt], timeout: 1)
            await syncContext.perform {
                XCTAssertFalse(syncContext.hasChanges)
                XCTAssertEqual(placeholder.conversationType, .invalid)
                XCTAssertTrue(placeholder.isPendingInitialFetch)
            }
        }

        if response == .matchingGroup, let (appStack, appPlaceholder) = appReader {
            try await appStack.viewContext.perform {
                XCTAssertEqual(appPlaceholder.conversationType, .invalid)
                appPlaceholder.userDefinedName = "Unsaved app name"
                let refreshed = try XCTUnwrap(appPlaceholder.refreshedForIncomingCall())
                XCTAssertEqual(refreshed.conversationType, .group)
                XCTAssertEqual(refreshed.messageProtocol, .mls)
                XCTAssertTrue(refreshed.isSelfAnActiveMember)
                XCTAssertEqual(refreshed.userDefinedName, "Unsaved app name")
            }
        }

        let readStack = try XCTUnwrap(response == .concurrentSave ? appReader?.stack : stack)
        let readContext = readStack.newBackgroundContext()
        try await readContext.perform {
            let conversation = try XCTUnwrap(ZMConversation.fetch(
                with: conversationID.id, domain: conversationID.domain, in: readContext
            ))
            XCTAssertEqual(conversation.mlsGroupID, groupID)
            XCTAssertEqual(conversation.mlsStatus, .ready)
            let remainsPending = response == .differentMLSGroup || response == .concurrentSave
            if response == .concurrentSave {
                XCTAssertEqual(conversation.userDefinedName, concurrentName)
            }
            XCTAssertEqual(conversation.needsToBeUpdatedFromBackend, remainsPending)
            XCTAssertEqual(conversation.isPendingInitialFetch, remainsPending)
            XCTAssertEqual(conversation.isSelfAnActiveMember, !remainsPending)
            guard !remainsPending else { return }

            XCTAssertEqual(conversation.conversationType, .group)
            XCTAssertEqual(conversation.groupType, .group)
            XCTAssertEqual(conversation.messageProtocol, .mls)
            XCTAssertEqual(conversation.userDefinedName, groupName)
            XCTAssertEqual(conversation.mutedMessageTypesIncludingAvailability, response == .mutedGroup ? .all : .none)
            XCTAssertEqual(
                Set(conversation.localParticipants.compactMap(\.remoteIdentifier)),
                Set([recipient.id, sender.id])
            )
        }
    }

    func testGenerateCallKitNotification_Is_Group_Conversation_And_Is_Team_User() async throws {

        // Mock

        let isGroup = true
        let isTeam = true

        await setupMock(isGroup: isGroup, isTeam: isTeam)
        let callKitTestUsecases = getCallKitTestUseCases()

        for callKitTestUsecase in callKitTestUsecases {
            if case .endingCall = callKitTestUsecase {
                let mockHandle =
                    "\(Scaffolding.accountID.uuidString.lowercased())+\(Scaffolding.conversationID.id.uuidString.lowercased())"
                defaults.set([mockHandle], forKey: "knownCalls")
            }

            var calling = Calling()
            calling.content = callKitTestUsecase.json

            sut = ConversationCallingEventNotificationBuilder(
                context: .init(
                    conversationLocalStore: conversationLocalStore,
                    userLocalStore: userLocalStore
                ),
                validator: .init(
                    userLocalStore: userLocalStore,
                    conversationLocalStore: conversationLocalStore,
                    conversationsAPI: conversationsAPI,
                    userDefaults: defaults
                ),
                accountID: Scaffolding.accountID
            )

            let eventTimestamp = Date.now
            let userNotification = await sut.buildContent(
                calling: calling,
                at: eventTimestamp,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )

            if case let .callKit(payload) = userNotification {
                XCTAssertEqual(payload["eventTimestamp"] as? TimeInterval, eventTimestamp.timeIntervalSince1970)
            }

            try await internalCallKitTest_assertNotificationContent(
                testUsecase: callKitTestUsecase,
                content: try XCTUnwrap(userNotification),
                isGroup: isGroup,
                isTeam: isTeam
            )
        }
    }

    /// A meeting is joined deliberately from the meetings list, so a meeting call must
    /// produce no notification at all: neither a ringing CallKit one when it starts, nor
    /// a "called" one when it ends.
    func testGenerateNotification_Is_Meeting_Conversation_Produces_No_Notification() async throws {

        // Mock

        await setupMock(isGroup: true, isTeam: true, isMeeting: true)

        sut = ConversationCallingEventNotificationBuilder(
            context: .init(
                conversationLocalStore: conversationLocalStore,
                userLocalStore: userLocalStore
            ),
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: Scaffolding.accountID
        )

        conversationsAPI.getConversationsFor_MockValue = .init(
            found: [.init(groupType: .meeting)], notFound: [], failed: []
        )

        for needsBackendUpdate in [false, true] {
            conversationLocalStore.conversationNeedsBackendUpdate_MockValue = needsBackendUpdate
            conversationLocalStore.isMeetingConversation_MockValue = !needsBackendUpdate
            for type in ["SETUP", "GROUPSTART", "CONFSTART", "CANCEL"] {
                var calling = Calling()
                calling.content = setupCallingContentMock(type: type)

                // When

                let userNotification = await sut.buildContent(
                    calling: calling,
                    at: .now,
                    conversationID: Scaffolding.conversationID,
                    senderID: Scaffolding.userID
                )

                // Then

                XCTAssertNil(userNotification)
            }
        }
        XCTAssertEqual(conversationsAPI.getConversationsFor_Invocations, Array(
            repeating: [Scaffolding.conversationID], count: 4
        ))
    }

    func testGenerateCallKitNotification_Is_Group_Conversation_And_Is_Personal_User() async throws {

        // Mock

        let isGroup = true
        let isTeam = false

        await setupMock(isGroup: isGroup, isTeam: isTeam)
        let callKitTestUsecases = getCallKitTestUseCases()

        for callKitTestUsecase in callKitTestUsecases {
            if case .endingCall = callKitTestUsecase {
                let mockHandle =
                    "\(Scaffolding.accountID.uuidString.lowercased())+\(Scaffolding.conversationID.id.uuidString.lowercased())"
                defaults.set([mockHandle], forKey: "knownCalls")
            }

            var calling = Calling()
            calling.content = callKitTestUsecase.json

            sut = ConversationCallingEventNotificationBuilder(
                context: .init(
                    conversationLocalStore: conversationLocalStore,
                    userLocalStore: userLocalStore
                ),
                validator: .init(
                    userLocalStore: userLocalStore,
                    conversationLocalStore: conversationLocalStore,
                    conversationsAPI: conversationsAPI,
                    userDefaults: defaults
                ),
                accountID: Scaffolding.accountID
            )

            let userNotification = await sut.buildContent(
                calling: calling,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )

            try await internalCallKitTest_assertNotificationContent(
                testUsecase: callKitTestUsecase,
                content: try XCTUnwrap(userNotification),
                isGroup: isGroup,
                isTeam: isTeam
            )
        }
    }

    func testGenerateCallKitNotification_Is_OneOnOne_Conversation_And_Team() async throws {

        // Mock

        let isGroup = false
        let isTeam = true

        await setupMock(isGroup: isGroup, isTeam: isTeam)
        let callKitTestUsecases = getCallKitTestUseCases()

        for callKitTestUsecase in callKitTestUsecases {
            if case .endingCall = callKitTestUsecase {
                let mockHandle =
                    "\(Scaffolding.accountID.uuidString.lowercased())+\(Scaffolding.conversationID.id.uuidString.lowercased())"
                defaults.set([mockHandle], forKey: "knownCalls")
            }

            var calling = Calling()
            calling.content = callKitTestUsecase.json

            sut = ConversationCallingEventNotificationBuilder(
                context: .init(
                    conversationLocalStore: conversationLocalStore,
                    userLocalStore: userLocalStore
                ),
                validator: .init(
                    userLocalStore: userLocalStore,
                    conversationLocalStore: conversationLocalStore,
                    conversationsAPI: conversationsAPI,
                    userDefaults: defaults
                ),
                accountID: Scaffolding.accountID
            )

            let userNotification = await sut.buildContent(
                calling: calling,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )

            try await internalCallKitTest_assertNotificationContent(
                testUsecase: callKitTestUsecase,
                content: try XCTUnwrap(userNotification),
                isGroup: isGroup,
                isTeam: isTeam
            )
        }
    }

    func testGenerateCallKitNotification_Should_Build_Notification_Returns_False() async {
        // Mock

        let isGroup = false
        let isTeam = true

        await setupMock(isGroup: isGroup, isTeam: isTeam)

        // An example payload that will be treated as an `unhandled` case.
        let unhandledCallJson = """
        {
            "type": "REMOTEMUTE",
            "data": { "targets": { "wire.com": { "user-id": ["client-id"] } } }
        }
        """

        var calling = Calling()
        calling.content = unhandledCallJson

        sut = ConversationCallingEventNotificationBuilder(
            context: .init(
                conversationLocalStore: conversationLocalStore,
                userLocalStore: userLocalStore
            ),
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: .mockID1
        )

        let userNotification = await sut.buildContent(
            calling: calling,
            at: .now,
            conversationID: Scaffolding.conversationID,
            senderID: Scaffolding.userID
        )

        XCTAssertNil(userNotification)
    }

    // MARK: - "Regular" notification call tests

    func testMissedGroupCallKeepsIncomingCaller() async throws {
        let callerID = UserID(id: .mockID4, domain: "caller.example.com")
        for isMLS in [false, true] {
            for suppressStart in [false, true] {
                let eventBuilder = try await makeConversationEventBuilder()
                let caller = await context.perform { [self] in modelHelper.createUser(in: context) }
                let sender = try XCTUnwrap(userLocalStore.fetchOrCreateUserIdDomain_MockValue)
                userLocalStore.fetchOrCreateUserIdDomain_MockMethod = { id, domain in
                    id == callerID.id && domain == callerID.domain ? caller : sender
                }
                userLocalStore.nameFor_MockMethod = { $0 === caller ? "User A" : "User B" }

                var start = Calling()
                start.content = setupCallingContentMock(type: "CONFSTART")
                conversationLocalStore.conversationMutedMessageTypesIncludingAvailability_MockValue =
                    .some(suppressStart ? .all : .none)
                _ = try await eventBuilder.buildContent(event: makeMessageEvent(
                    GenericMessage(content: start), senderID: callerID, isMLS: isMLS
                ))

                conversationLocalStore.conversationMutedMessageTypesIncludingAvailability_MockValue = .some(.none)
                var end = Calling()
                end.content = """
                {"type":"CONFEND","src_userid":"\(Scaffolding.userID.id)","src_clientid":"client","resp":false}
                """
                let notifications = try await eventBuilder.buildContent(event: makeMessageEvent(
                    GenericMessage(content: end), senderID: Scaffolding.userID, isMLS: isMLS
                ))
                guard let notification = notifications?.first, case let .text(content) = notification else {
                    XCTFail("Expected a missed-call notification (MLS: \(isMLS), muted: \(suppressStart))")
                    continue
                }
                XCTAssertEqual(content.body, "User A called")
                XCTAssertEqual(content.userInfo["senderIDString"] as? String, callerID.id.uuidString)
            }
        }
    }

    func testGroupCallEndedAfterSelfStartedOrAnsweredElsewhereDoesNotShowMissedCall() async throws {
        let eventBuilder = try await makeConversationEventBuilder()

        for isMLS in [false, true] {
            for responded in [false, true] {
                let unreadCount = conversationLocalStore.increaseUnreadCountFor_Invocations.count
                var selfStart = Calling()
                selfStart.content = setupCallingContentMock(type: "CONFSTART", responded: responded)
                if isMLS {
                    selfStart.qualifiedConversationID.id = UUID().uuidString
                    selfStart.qualifiedConversationID.domain = Scaffolding.conversationID.domain
                }
                let selfNotification = try await eventBuilder.buildContent(event: makeMessageEvent(
                    GenericMessage(content: selfStart),
                    senderID: Scaffolding.selfUserID,
                    isMLS: isMLS
                ))
                XCTAssertNil(selfNotification)

                var end = selfStart
                end.content = setupCallingContentMock(type: "CONFEND")
                let endNotification = try await eventBuilder.buildContent(event: makeMessageEvent(
                    GenericMessage(content: end),
                    senderID: Scaffolding.userID,
                    isMLS: isMLS
                ))
                XCTAssertNil(endNotification, "A call started or answered elsewhere must not appear missed")
                XCTAssertEqual(conversationLocalStore.increaseUnreadCountFor_Invocations.count, unreadCount)

                end.content = setupCallingContentMock(type: "CONFEND", conferenceTimestamp: "2000")
                let nextEndNotification = try await eventBuilder.buildContent(event: makeMessageEvent(
                    GenericMessage(content: end),
                    senderID: Scaffolding.userID,
                    isMLS: isMLS
                ))
                guard let notification = nextEndNotification?.first, case let .text(content) = notification else {
                    XCTFail("A later unanswered call must still appear missed")
                    continue
                }
                XCTAssertEqual(content.categoryIdentifier, NotificationCategory.missedCall.rawValue)
            }
        }
    }

    func testSuppressedMessageEventsDoNotBuildNotificationsOrIncreaseUnreadCount() async throws {
        let textBuilder = MockConversationTextMessageNotificationBuilderProtocol()
        let eventBuilder = try await makeConversationEventBuilder(textBuilder: textBuilder)
        var end = Calling()
        end.content = setupCallingContentMock(type: "CONFEND")

        let cases: [(senderID: UserID, muted: Bool, lastRead: Date?)] = [
            (Scaffolding.selfUserID, false, nil),
            (Scaffolding.userID, true, nil),
            (Scaffolding.userID, false, .distantFuture)
        ]
        for testCase in cases {
            conversationLocalStore.conversationMutedMessageTypesIncludingAvailability_MockValue =
                .some(testCase.muted ? .all : .none)
            conversationLocalStore.lastReadServerTimestamp_MockMethod = { _ in testCase.lastRead }

            for message in [GenericMessage(content: Text(content: "Hello")), GenericMessage(content: end)] {
                let notifications = try await eventBuilder.buildContent(event: makeMessageEvent(
                    message,
                    senderID: testCase.senderID,
                    isMLS: false
                ))
                XCTAssertNil(notifications)
            }
        }

        XCTAssertTrue(textBuilder.buildContentTextConversationIDSenderID_Invocations.isEmpty)
        XCTAssertTrue(conversationLocalStore.increaseUnreadCountFor_Invocations.isEmpty)
    }

    func testSelfAnswerBeforeGroupConversationMetadataLoadsDoesNotShowMissedCall() async throws {
        await setupMock(isGroup: false, isTeam: false)
        defaults.set(false, forKey: "isCallKitAvailable")
        conversationsAPI.getConversationsFor_MockValue = .init(
            found: [.init(groupType: .group)], notFound: [], failed: []
        )

        let otherUser = try XCTUnwrap(userLocalStore.fetchOrCreateUserIdDomain_MockValue)
        let selfUser = try XCTUnwrap(userLocalStore.fetchSelfUser_MockValue)
        sut = ConversationCallingEventNotificationBuilder(
            context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: Scaffolding.accountID
        )

        for metadataResolvesBeforeEnd in [false, true] {
            conversationLocalStore.conversationNeedsBackendUpdate_MockValue = true
            conversationLocalStore.isGroupConversation_MockValue = false
            userLocalStore.fetchOrCreateUserIdDomain_MockValue = selfUser

            var selfAnswer = Calling()
            selfAnswer.content = setupCallingContentMock(type: "CONFSTART", responded: true)
            let selfNotification = await sut.buildContent(
                calling: selfAnswer,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )
            XCTAssertNil(selfNotification)

            if metadataResolvesBeforeEnd {
                conversationLocalStore.conversationNeedsBackendUpdate_MockValue = false
                conversationLocalStore.isGroupConversation_MockValue = true
            }
            userLocalStore.fetchOrCreateUserIdDomain_MockValue = otherUser

            var end = Calling()
            end.content = setupCallingContentMock(type: "CONFEND")
            let endNotification = await sut.buildContent(
                calling: end,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )
            XCTAssertNil(endNotification, "A call answered elsewhere must not appear missed while metadata loads")
        }
    }

    func testNewGroupCallDoesNotInheritAnsweredElsewhereState() async throws {
        await setupMock(isGroup: true, isTeam: false)
        defaults.set(false, forKey: "isCallKitAvailable")

        let otherUser = try XCTUnwrap(userLocalStore.fetchOrCreateUserIdDomain_MockValue)
        let selfUser = try XCTUnwrap(userLocalStore.fetchSelfUser_MockValue)
        sut = ConversationCallingEventNotificationBuilder(
            context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: Scaffolding.accountID
        )

        let timestampCases: [(String?, String?)] = [
            ("1000", "2000"),
            (nil, "2000"),
            ("1000", nil),
            (nil, nil)
        ]

        for (selfTimestamp, newTimestamp) in timestampCases {
            userLocalStore.fetchOrCreateUserIdDomain_MockValue = selfUser
            var selfStart = Calling()
            selfStart.content = setupCallingContentMock(
                type: "CONFSTART",
                responded: true,
                conferenceTimestamp: selfTimestamp
            )
            _ = await sut.buildContent(
                calling: selfStart,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )

            userLocalStore.fetchOrCreateUserIdDomain_MockValue = otherUser
            var newStart = Calling()
            newStart.content = setupCallingContentMock(type: "CONFSTART", conferenceTimestamp: newTimestamp)
            _ = await sut.buildContent(
                calling: newStart,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )

            var end = Calling()
            end.content = setupCallingContentMock(type: "CONFEND")
            let endNotification = await sut.buildContent(
                calling: end,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )

            guard let endNotification, case let .text(content) = endNotification else {
                XCTFail("A new unanswered call should show as missed, even if a timestamp is missing")
                continue
            }
            XCTAssertEqual(content.categoryIdentifier, NotificationCategory.missedCall.rawValue)
        }
    }

    func testLateStartInSameConferencePreservesAnsweredElsewhereState() async throws {
        await setupMock(isGroup: true, isTeam: false)
        defaults.set(false, forKey: "isCallKitAvailable")

        let otherUser = try XCTUnwrap(userLocalStore.fetchOrCreateUserIdDomain_MockValue)
        let selfUser = try XCTUnwrap(userLocalStore.fetchSelfUser_MockValue)
        sut = ConversationCallingEventNotificationBuilder(
            context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: Scaffolding.accountID
        )

        userLocalStore.fetchOrCreateUserIdDomain_MockValue = selfUser
        var selfStart = Calling()
        selfStart.content = setupCallingContentMock(type: "CONFSTART", responded: true)
        _ = await sut.buildContent(
            calling: selfStart,
            at: .now,
            conversationID: Scaffolding.conversationID,
            senderID: Scaffolding.userID
        )

        userLocalStore.fetchOrCreateUserIdDomain_MockValue = otherUser
        var lateStart = Calling()
        lateStart.content = setupCallingContentMock(type: "CONFSTART")
        _ = await sut.buildContent(
            calling: lateStart,
            at: .now,
            conversationID: Scaffolding.conversationID,
            senderID: Scaffolding.userID
        )

        var end = Calling()
        end.content = setupCallingContentMock(type: "CONFEND")
        let endNotification = await sut.buildContent(
            calling: end,
            at: .now,
            conversationID: Scaffolding.conversationID,
            senderID: Scaffolding.userID
        )
        XCTAssertNil(endNotification)
    }

    func testOneOnOneStartDoesNotSetConferenceAnsweredElsewhereState() async throws {
        await setupMock(isGroup: false, isTeam: false)
        defaults.set(false, forKey: "isCallKitAvailable")

        let otherUser = try XCTUnwrap(userLocalStore.fetchOrCreateUserIdDomain_MockValue)
        let selfUser = try XCTUnwrap(userLocalStore.fetchSelfUser_MockValue)
        sut = ConversationCallingEventNotificationBuilder(
            context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: Scaffolding.accountID
        )

        userLocalStore.fetchOrCreateUserIdDomain_MockValue = selfUser
        var selfStart = Calling()
        selfStart.content = setupCallingContentMock(type: "SETUP", responded: true)
        _ = await sut.buildContent(
            calling: selfStart,
            at: .now,
            conversationID: Scaffolding.conversationID,
            senderID: Scaffolding.userID
        )

        userLocalStore.fetchOrCreateUserIdDomain_MockValue = otherUser
        var end = Calling()
        end.content = setupCallingContentMock(type: "CANCEL")
        let endNotification = await sut.buildContent(
            calling: end,
            at: .now,
            conversationID: Scaffolding.conversationID,
            senderID: Scaffolding.userID
        )

        guard let endNotification, case let .text(content) = endNotification else {
            return XCTFail("A 1:1 call must not inherit conference state")
        }
        XCTAssertEqual(content.categoryIdentifier, NotificationCategory.missedCall.rawValue)
    }

    func testGenerateCallNotification_Is_Group_Conversation_And_Is_Team_User() async throws {

        // Mock

        let isGroup = true
        let isTeam = true

        await setupMock(isGroup: isGroup, isTeam: isTeam)
        conversationLocalStore.conversationNeedsBackendUpdate_MockValue = true
        conversationsAPI.getConversationsFor_MockValue = .init(
            found: [.init(groupType: .group)], notFound: [], failed: []
        )
        let callingTestUsecases = getCallingTestUseCases()
        defaults.set(false, forKey: "isCallKitAvailable")

        for callingTestUsecase in callingTestUsecases {
            var calling = Calling()
            calling.content = callingTestUsecase.json

            sut = ConversationCallingEventNotificationBuilder(
                context: .init(
                    conversationLocalStore: conversationLocalStore,
                    userLocalStore: userLocalStore
                ),
                validator: .init(
                    userLocalStore: userLocalStore,
                    conversationLocalStore: conversationLocalStore,
                    conversationsAPI: conversationsAPI,
                    userDefaults: defaults
                ),
                accountID: .mockID1
            )

            let userNotification = await sut.buildContent(
                calling: calling,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )

            try await internalTest_assertNotificationContent(
                try XCTUnwrap(userNotification),
                callingTestUsecase: callingTestUsecase,
                isGroup: isGroup,
                isTeam: isTeam
            )
        }
    }

    func testGenerateCallNotification_Is_Group_Conversation_And_Is_Personal_User() async throws {

        // Mock

        let isGroup = true
        let isTeam = false

        await setupMock(isGroup: isGroup, isTeam: isTeam)
        let callingTestUsecases = getCallingTestUseCases()
        defaults.set(false, forKey: "isCallKitAvailable")

        for callingTestUsecase in callingTestUsecases {
            var calling = Calling()
            calling.content = callingTestUsecase.json

            sut = ConversationCallingEventNotificationBuilder(
                context: .init(
                    conversationLocalStore: conversationLocalStore,
                    userLocalStore: userLocalStore
                ),
                validator: .init(
                    userLocalStore: userLocalStore,
                    conversationLocalStore: conversationLocalStore,
                    conversationsAPI: conversationsAPI,
                    userDefaults: defaults
                ),
                accountID: .mockID1
            )

            let userNotification = await sut.buildContent(
                calling: calling,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )

            try await internalTest_assertNotificationContent(
                try XCTUnwrap(userNotification),
                callingTestUsecase: callingTestUsecase,
                isGroup: isGroup,
                isTeam: isTeam
            )
        }

    }

    func testGenerateCallNotification_Is_OneOnOne_Conversation_And_Team() async throws {

        // Mock

        let isGroup = false
        let isTeam = true

        await setupMock(isGroup: isGroup, isTeam: isTeam)
        let callingTestUsecases = getCallingTestUseCases()
        defaults.set(false, forKey: "isCallKitAvailable")

        for callingTestUsecase in callingTestUsecases {
            var calling = Calling()
            calling.content = callingTestUsecase.json

            sut = ConversationCallingEventNotificationBuilder(
                context: .init(
                    conversationLocalStore: conversationLocalStore,
                    userLocalStore: userLocalStore
                ),
                validator: .init(
                    userLocalStore: userLocalStore,
                    conversationLocalStore: conversationLocalStore,
                    conversationsAPI: conversationsAPI,
                    userDefaults: defaults
                ),
                accountID: .mockID1
            )

            // When
            let userNotification = await sut.buildContent(
                calling: calling,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )

            // Then
            try await internalTest_assertNotificationContent(
                try XCTUnwrap(userNotification),
                callingTestUsecase: callingTestUsecase,
                isGroup: isGroup,
                isTeam: isTeam
            )
        }

    }

    func testGenerateCallNotification_It_Does_Not_Generate_Notification_When_Timed_Out() async throws {

        // Mock

        let isGroup = false
        let isTeam = true

        await setupMock(isGroup: isGroup, isTeam: isTeam, isTimeout: true)
        let callingContent = setupCallingContentMock(type: "SETUP")

        var calling = Calling()
        calling.content = callingContent

        // When

        sut = ConversationCallingEventNotificationBuilder(
            context: .init(
                conversationLocalStore: conversationLocalStore,
                userLocalStore: userLocalStore
            ),
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: .mockID1
        )

        let userNotification = await sut.buildContent(
            calling: calling,
            at: .now,
            conversationID: Scaffolding.conversationID,
            senderID: Scaffolding.userID
        )

        // Then, not display calling notification because timed out
        XCTAssertNil(userNotification)
        XCTAssertTrue(conversationsAPI.getConversationsFor_Invocations.isEmpty)

        conversationLocalStore.conversationNeedsBackendUpdate_MockValue = true
        conversationLocalStore.fetchServerTimeDelta_MockValue = 0
        conversationsAPI.getConversationsFor_MockMethod = { _ in
            try await Task.sleep(for: .seconds(3))
            return .init(found: [.init(groupType: .group)], notFound: [], failed: [])
        }

        let expiredDuringLookup = await sut.buildContent(
            calling: calling,
            at: .now.addingTimeInterval(-29),
            conversationID: Scaffolding.conversationID,
            senderID: Scaffolding.userID
        )

        XCTAssertEqual(conversationsAPI.getConversationsFor_Invocations.count, 1)
        XCTAssertNil(expiredDuringLookup)
    }

    func testGenerateCallNotification_IsOneOnOne_Team_Should_Build_Notification_Returns_False() async {
        // Mock

        let isGroup = false
        let isTeam = true

        await setupMock(isGroup: isGroup, isTeam: isTeam)

        // An example payload that will be treated as an `unhandled` case.
        let unhandledCallJson = """
        {
            "type": "REJECT",
            "src_clientid": "clientid",
            "resp": true,
            "props": { "videosend": "false" }
        }
        """

        var calling = Calling()
        calling.content = unhandledCallJson

        // When

        sut = ConversationCallingEventNotificationBuilder(
            context: .init(
                conversationLocalStore: conversationLocalStore,
                userLocalStore: userLocalStore
            ),
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: .mockID1
        )

        let userNotification = await sut.buildContent(
            calling: calling,
            at: .now,
            conversationID: Scaffolding.conversationID,
            senderID: Scaffolding.userID
        )

        // Then
        XCTAssertNil(userNotification)
    }

    func testGenerateCallNotification_MissingConversationMetadata_ProducesNoNotification() async throws {
        await setupMock(isGroup: false, isTeam: true)
        conversationLocalStore.conversationNeedsBackendUpdate_MockValue = true
        conversationsAPI.getConversationsFor_MockValue = .init(
            found: [], notFound: [], failed: [Scaffolding.conversationID]
        )

        sut = ConversationCallingEventNotificationBuilder(
            context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: Scaffolding.accountID
        )

        var calling = Calling()
        calling.content = setupCallingContentMock(type: "CONFSTART")

        for error in [nil, URLError(.notConnectedToInternet)] {
            conversationsAPI.getConversationsFor_MockError = error
            let notification = await sut.buildContent(
                calling: calling,
                at: .now,
                conversationID: Scaffolding.conversationID,
                senderID: Scaffolding.userID
            )
            XCTAssertNil(notification)
        }
    }

    // MARK: - Internal tests assertion helpers

    private func internalCallKitTest_assertNotificationContent(
        testUsecase: CallKitTestUseCase,
        content: UserNotification,
        isGroup: Bool,
        isTeam: Bool
    ) async throws {

        guard case let .callKit(callKitPayload) = content else {
            return XCTFail()
        }

        XCTAssertEqual(callKitPayload["accountID"] as! String, Scaffolding.accountID.uuidString)
        XCTAssertEqual(callKitPayload["conversationID"] as! String, Scaffolding.conversationID.id.uuidString)

        switch testUsecase {
        case .incomingAudioCall:
            XCTAssertEqual(callKitPayload["shouldRing"] as! Bool, true)
            XCTAssertEqual(callKitPayload["hasVideo"] as! Bool, false)
        case .incomingVideoCall:
            XCTAssertEqual(callKitPayload["shouldRing"] as! Bool, true)
            XCTAssertEqual(callKitPayload["hasVideo"] as! Bool, true)
        case .endingCall:
            XCTAssertEqual(callKitPayload["shouldRing"] as! Bool, false)
            XCTAssertEqual(callKitPayload["hasVideo"] as! Bool, false)
        }

        let callerName = if isGroup {
            isTeam ? "\(Scaffolding.conversationName) in \(Scaffolding.teamName)" :
                "\(Scaffolding.conversationName)"

        } else {
            isTeam ? "\(Scaffolding.senderName) in \(Scaffolding.teamName)" : "\(Scaffolding.senderName)"
        }

        XCTAssertEqual(callKitPayload["callerName"] as! String, callerName)

    }

    private func internalTest_assertNotificationContent(
        _ content: UserNotification,
        callingTestUsecase: CallingTestUseCase,
        isGroup: Bool,
        isTeam: Bool
    ) async throws {
        guard case let .text(notificationContent) = content else {
            return XCTFail()
        }

        // Title
        if isGroup {
            XCTAssertEqual(
                notificationContent.title,
                isTeam ? "\(Scaffolding.conversationName) in \(Scaffolding.teamName)" :
                    "\(Scaffolding.conversationName)"
            )
        } else {
            XCTAssertEqual(
                notificationContent.title,
                isTeam ? "\(Scaffolding.senderName) in \(Scaffolding.teamName)" : "\(Scaffolding.senderName)"
            )
        }

        // Body
        switch callingTestUsecase {
        case .incomingAudioCall:
            XCTAssertEqual(
                notificationContent.body,
                isGroup ? "\(Scaffolding.senderName) is calling" : "Incoming call"
            )
        case .incomingVideoCall:
            XCTAssertEqual(
                notificationContent.body,
                isGroup ? "\(Scaffolding.senderName) is calling with video" : "Incoming video call"
            )
        case .missedCall:
            XCTAssertEqual(
                notificationContent.body,
                isGroup ? "\(Scaffolding.senderName) called" : "Missed call"
            )
        }

        // Category
        switch callingTestUsecase {
        case .incomingAudioCall, .incomingVideoCall:
            XCTAssertEqual(
                notificationContent.categoryIdentifier,
                NotificationCategory.incomingCall.rawValue
            )
        case .missedCall:
            XCTAssertEqual(
                notificationContent.categoryIdentifier,
                NotificationCategory.missedCall.rawValue
            )
        }

        // Sound

        switch callingTestUsecase {
        case .incomingAudioCall, .incomingVideoCall:
            XCTAssertEqual(
                notificationContent.sound,
                UNNotificationSound(named: .init("ringing_from_them_long.caf"))
            )
        case .missedCall:
            XCTAssertEqual(
                notificationContent.sound,
                UNNotificationSound(named: .init("default"))
            )
        }

        // Thread ID
        XCTAssertEqual(
            notificationContent.threadIdentifier,
            Scaffolding.conversationID.id.uuidString.lowercased()
        )

        // User info
        XCTAssertEqual(notificationContent.userInfo["selfUserIDString"] as! String, UUID.mockID1.uuidString)
        XCTAssertNil(notificationContent.userInfo["senderIDString"])
        XCTAssertEqual(notificationContent.userInfo["conversationIDString"] as! String, UUID.mockID2.uuidString)
    }

    // MARK: - Tested use cases

    private enum CallingTestUseCase {
        case incomingAudioCall(String)
        case incomingVideoCall(String)
        case missedCall(String)

        var json: String {
            switch self {
            case let .incomingAudioCall(string):
                string
            case let .incomingVideoCall(string):
                string
            case let .missedCall(string):
                string
            }
        }
    }

    private func getCallingTestUseCases() -> [CallingTestUseCase] {
        let startAudioCallJson = setupCallingContentMock(type: "SETUP")
        let startVideoCallJson = setupCallingContentMock(type: "SETUP", isVideo: true)
        let endCallJson = setupCallingContentMock(type: "CANCEL")

        return [
            .incomingAudioCall(startAudioCallJson),
            .incomingVideoCall(startVideoCallJson),
            .missedCall(endCallJson)
        ]

    }

    // MARK: - Mocks

    private func setupCallingContentMock(
        type: String,
        isVideo: Bool = false,
        responded: Bool = false,
        conferenceTimestamp: String? = "1000"
    ) -> String {
        let timestamp = conferenceTimestamp.map { "\"\($0)\"" } ?? "null"
        return """
        {
            "type": "\(type)",
            "src_clientid": "clientid",
            "resp": \(responded),
            "timestamp": \(timestamp),
            "props": { "videosend": "\(isVideo)" }
        }
        """
    }

    // MARK: - CallKit tests use cases

    private enum CallKitTestUseCase {
        case incomingAudioCall(String)
        case incomingVideoCall(String)
        case endingCall(String)

        var json: String {
            switch self {
            case let .incomingAudioCall(string):
                string
            case let .incomingVideoCall(string):
                string
            case let .endingCall(string):
                string
            }
        }
    }

    private func getCallKitTestUseCases() -> [CallKitTestUseCase] {
        let startAudioCallJson = setupCallingContentMock(type: "SETUP")
        let startVideoCallJson = setupCallingContentMock(type: "SETUP", isVideo: true)
        let endCallJson = setupCallingContentMock(type: "CANCEL")

        return [
            .incomingAudioCall(startAudioCallJson),
            .incomingVideoCall(startVideoCallJson),
            .endingCall(endCallJson)
        ]

    }

    // MARK: - Mocks

    private func makeConversationEventBuilder(
        textBuilder: MockConversationTextMessageNotificationBuilderProtocol = .init()
    ) async throws -> ConversationEventNotificationBuilder {
        await setupMock(isGroup: true, isTeam: false)
        defaults.set(false, forKey: "isCallKitAvailable")
        let selfUser = try XCTUnwrap(userLocalStore.fetchSelfUser_MockValue)
        let otherUser = try XCTUnwrap(userLocalStore.fetchOrCreateUserIdDomain_MockValue)
        userLocalStore.fetchOrCreateUserIdDomain_MockMethod = { id, _ in
            id == Scaffolding.accountID ? selfUser : otherUser
        }
        userLocalStore.isSelfUserIdDomain_MockMethod = { id, _ in
            (selfUser, id == Scaffolding.accountID)
        }
        conversationLocalStore.isSelfConversation_MockValue = false
        conversationLocalStore.lastReadServerTimestamp_MockMethod = { _ in nil }
        textBuilder.buildContentTextConversationIDSenderID_MockValue = .text(UNMutableNotificationContent())
        sut = ConversationCallingEventNotificationBuilder(
            context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                conversationsAPI: conversationsAPI,
                userDefaults: defaults
            ),
            accountID: Scaffolding.accountID
        )
        let messageBuilder = ConversationMessageAddEventNotificationBuilder(
            context: .init(conversationLocalStore: conversationLocalStore),
            validator: .init(conversationLocalStore: conversationLocalStore),
            conversationCallingEventNotificationBuilder: sut,
            conversationAudioMessageNotificationBuilder: MockConversationAudioMessageNotificationBuilderProtocol(),
            conversationEphemeralMessageNotificationBuilder: MockConversationEphemeralMessageNotificationBuilderProtocol(
            ),
            conversationFileUploadMessageNotificationBuilder: MockConversationFileUploadMessageNotificationBuilderProtocol(
            ),
            conversationHiddenMessageNotificationBuilder: MockConversationHiddenMessageNotificationBuilderProtocol(),
            conversationImageMessageNotificationBuilder: MockConversationImageMessageNotificationBuilderProtocol(),
            conversationLocationMessageNotificationBuilder: MockConversationLocationMessageNotificationBuilderProtocol(
            ),
            conversationPingMessageNotificationBuilder: MockConversationPingMessageNotificationBuilderProtocol(),
            conversationVideoMessageNotificationBuilder: MockConversationVideoMessageNotificationBuilderProtocol(),
            conversationTextMessageNotificationBuilder: textBuilder,
            protobufMessageDecoder: ProtobufMessageDecoder()
        )
        return ConversationEventNotificationBuilder(
            validator: .init(
                userLocalStore: userLocalStore,
                conversationLocalStore: conversationLocalStore,
                messageLocalStore: MockMessageLocalStoreProtocol()
            ),
            answeredElsewhereCallTracker: .init(userDefaults: defaults),
            accountID: Scaffolding.accountID,
            conversationMessageAddEventNotificationBuilder: messageBuilder,
            conversationMemberLeaveEventNotificationBuilder: .init(
                context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
                validator: .init(userLocalStore: userLocalStore)
            ),
            conversationMemberJoinEventNotificationBuilder: .init(
                context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
                validator: .init(
                    userLocalStore: userLocalStore,
                    conversationLocalStore: conversationLocalStore,
                    conversationsAPI: conversationsAPI
                )
            ),
            conversationCreateEventNotificationBuilder: .init(
                context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
                validator: .init(userLocalStore: userLocalStore)
            ),
            conversationDeleteEventNotificationBuilder: .init(
                context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
                validator: .init(conversationLocalStore: conversationLocalStore)
            ),
            conversationMessageTimerUpdateEventNotificationBuilder: .init(
                context: .init(conversationLocalStore: conversationLocalStore, userLocalStore: userLocalStore),
                validator: .init()
            )
        )
    }

    private func makeMessageEvent(
        _ message: GenericMessage,
        senderID: UserID,
        isMLS: Bool
    ) throws -> ConversationEvent {
        let encodedMessage = try message.serializedData().base64EncodedString()
        if isMLS {
            return .mlsMessageAdd(.init(
                conversationID: Scaffolding.conversationID,
                senderID: senderID,
                subconversation: "",
                message: "",
                timestamp: .now,
                decryptedMessages: [.init(message: encodedMessage, senderClientID: "other-client")]
            ))
        }
        return .proteusMessageAdd(.init(
            conversationID: Scaffolding.conversationID,
            senderID: senderID,
            timestamp: .now,
            message: .init(encryptedMessage: "", decryptedMessage: encodedMessage),
            externalData: nil,
            messageSenderClientID: "other-client",
            messageRecipientClientID: "this-client"
        ))
    }

    private func setupMock(
        isGroup: Bool,
        isTeam: Bool,
        isTimeout: Bool = false,
        isMeeting: Bool = false
    ) async {

        defaults.set(true, forKey: "isAVSReady")
        defaults.set(true, forKey: "isCallKitAvailable")

        let conversation = await context.perform { [self] in
            modelHelper.createGroupConversation(in: context)
        }
        conversationLocalStore.fetchOrCreateConversationIdDomain_MockValue = conversation
        conversationLocalStore.conversationMutedMessageTypesIncludingAvailability_MockValue = .some(.none)
        conversationLocalStore.lastReadServerTimestamp_MockValue = .now
        userLocalStore.fetchOrCreateUserIdDomain_MockValue = await context.perform { [self] in
            modelHelper.createUser(in: context)
        }
        conversationLocalStore.isConversationForcedReadOnly_MockValue = false
        conversationLocalStore.conversationNeedsBackendUpdate_MockValue = false
        conversationLocalStore.qualifiedIDFor_MockValue = .init(
            uuid: Scaffolding.conversationID.id, domain: Scaffolding.conversationID.domain
        )
        userLocalStore.nameFor_MockValue = Scaffolding.senderName
        conversationLocalStore.nameFor_MockValue = Scaffolding.conversationName
        conversationLocalStore.isGroupConversation_MockValue = isGroup
        conversationLocalStore.isMeetingConversation_MockValue = isMeeting
        userLocalStore.fetchSelfUser_MockValue = await context.perform { [self] in
            modelHelper.createSelfUser(in: context)
        }
        conversationLocalStore.isMessageSilencedSenderIDConversation_MockValue = false
        userLocalStore.idFor_MockValue = .mockID1
        userLocalStore.teamNameFor_MockValue = .some(isTeam ? Scaffolding.teamName : nil)
        conversationLocalStore.shouldHideNotification_MockValue = false
        conversationLocalStore.increaseUnreadCountFor_MockMethod = { _ in }
        conversationLocalStore.fetchServerTimeDelta_MockValue = isTimeout ? .oneHour : .oneSecond
    }

    private enum Scaffolding {

        static let senderName = "User1"
        static let conversationName = "Conversation1"
        static let teamName = "Team1"
        static let conversationID = WireNetwork.QualifiedID(id: .mockID2, domain: "domain.com")
        static let userID = UserID(id: .mockID3, domain: "domain.com")
        static let accountID = UUID.mockID10
        static let selfUserID = UserID(id: accountID, domain: "domain.com")
    }

}

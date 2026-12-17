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

import Combine
import Foundation
import WireDataModelSupport
import WireTesting
import WireTestingPackage

@testable import WireDomain
@testable import WireSyncEngine
@testable import WireSyncEngineSupport

final class ZMUserSessionTests: ZMUserSessionTestsBase {

    private var cancellables: Set<AnyCancellable>!

    override func setUp() {
        super.setUp()
        cancellables = []
    }

    override func tearDown() {
        super.tearDown()
        cancellables = nil
    }

    func testTearDownCompletesAllCallers() {
        let first = expectation(description: "first teardown completed")
        let second = expectation(description: "second teardown completed")
        let pendingWork = syncMOC.enterAllGroups()
        let context = uiMOC

        sut.tearDown {
            context.performAndWait {
                XCTAssertFalse(context.zm_isUserInterfaceContext)
            }
            first.fulfill()
        }
        sut.tearDown {
            context.performAndWait {
                XCTAssertFalse(context.zm_isUserInterfaceContext)
            }
            second.fulfill()
        }

        XCTAssertTrue(sut.isTornDown)
        XCTAssertTrue(context.zm_isUserInterfaceContext)
        syncMOC.leaveAllGroups(pendingWork)
        wait(for: [first, second], timeout: 10)
    }

    @MainActor
    func testTearDownCancelsGroupedMLSRequestBeforeClosingStore() async {
        mockFetchBackendMLSPublicKeysActionHandler = nil
        let context = sut.notificationContext
        let requested = expectation(description: "MLS request submitted")
        let cancelled = expectation(description: "MLS request cancelled")
        let completed = expectation(description: "teardown completed")
        let token = NotificationInContext.addObserver(
            name: FetchBackendMLSPublicKeysAction.notificationName,
            context: context
        ) { _ in requested.fulfill() }
        defer { withExtendedLifetime(token) {} }

        WaitingGroupTask(context: syncMOC) {
            var action = FetchBackendMLSPublicKeysAction()
            do {
                _ = try await action.perform(in: context)
                XCTFail("Expected cancellation")
            } catch is CancellationError {
                cancelled.fulfill()
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
        await fulfillment(of: [requested], timeout: 2)
        sut.tearDown { completed.fulfill() }
        await fulfillment(of: [cancelled, completed], timeout: 10)
        XCTAssertTrue(sut.isTornDown)
    }

    func testThatMeetingsAvailabilityFollowsBackendFeatureStatus() {
        let features: [(name: Feature.Name, isEnabled: KeyPath<ZMUserSession, Bool>)] = [
            (.meetings, \.isMeetingsEnabled),
            (.meetingsPremium, \.isMeetingsPremiumEnabled)
        ]
        let testCases: [(status: Feature.Status, isEnabled: Bool)] = [
            (.enabled, true),
            (.disabled, false)
        ]

        for feature in features {
            XCTAssertFalse(sut[keyPath: feature.isEnabled])
            for testCase in testCases {
                syncMOC.performAndWait {
                    Feature.updateOrCreate(havingName: feature.name, in: syncMOC) {
                        $0.status = testCase.status
                    }
                }
                uiMOC.refreshAllObjects()

                XCTAssertEqual(sut[keyPath: feature.isEnabled], testCase.isEnabled)
            }
        }
    }

    func testThatSyncContextReturnsSelfForLinkedSyncContext() {
        // GIVEN
        XCTAssertNotNil(sut.syncManagedObjectContext)
        // WHEN & THEN
        coreDataStack.syncContext.performAndWait {
            XCTAssertEqual(self.sut.syncManagedObjectContext, self.sut.syncManagedObjectContext.zm_sync)
        }
    }

    func testThatUIContextReturnsSelfForLinkedUIContext() {
        // GIVEN
        XCTAssertNotNil(sut.managedObjectContext)
        // WHEN & THEN
        XCTAssertEqual(sut.managedObjectContext, sut.managedObjectContext.zm_userInterface)
    }

    func testThatSyncContextReturnsLinkedUIContext() {
        // GIVEN
        XCTAssertNotNil(sut.syncManagedObjectContext)
        // WHEN & THEN
        coreDataStack.syncContext.performAndWait {
            XCTAssertEqual(self.sut.syncManagedObjectContext.zm_userInterface, self.sut.managedObjectContext)
        }
    }

    func testThatUIContextReturnsLinkedSyncContext() {
        // GIVEN
        XCTAssertNotNil(sut.managedObjectContext)
        // WHEN & THEN
        XCTAssertEqual(sut.managedObjectContext.zm_sync, sut.syncManagedObjectContext)
    }

    func testRemoteMuteRequiresSelfClientActiveCallAndAdmin() throws {
        let domain = "example.com"
        let (selfUserID, clientID) = syncMOC.performAndWait {
            let selfUser = ZMUser.selfUser(in: syncMOC)
            selfUser.domain = domain
            let selfClient = createSelfClient()
            syncMOC.saveOrRollback()
            return (selfUser.remoteIdentifier!.transportString(), selfClient.remoteIdentifier!)
        }
        uiMOC.refreshAllObjects()

        let callCenter = syncMOC.performAndWait {
            createCallCenter(localDomain: domain, isFederationEnabled: true)
        }

        let selfUser = ZMUser.selfUser(in: uiMOC)
        let conversation = ZMConversation.insertNewObject(in: uiMOC)
        conversation.remoteIdentifier = UUID()
        conversation.domain = domain
        conversation.conversationType = .group
        let otherConversation = ZMConversation.insertNewObject(in: uiMOC)
        otherConversation.remoteIdentifier = UUID()
        otherConversation.domain = domain
        otherConversation.conversationType = .group
        let admin = ZMUser.insertNewObject(in: uiMOC)
        admin.remoteIdentifier = UUID()
        admin.domain = domain
        let adminName = "Admin <Zoë> & Co."
        admin.name = adminName
        let adminRole = Role.create(
            managedObjectContext: uiMOC,
            name: ZMConversation.defaultAdminRoleName,
            conversation: conversation
        )
        conversation.addParticipantAndUpdateConversationState(user: selfUser)
        conversation.addParticipantAndUpdateConversationState(user: admin, role: adminRole)
        uiMOC.saveOrRollback()
        callCenter.setMockCallState(
            .established,
            conversationId: conversation.avsIdentifier!,
            callerId: admin.avsIdentifier,
            isVideo: false
        )

        let conversationID = try XCTUnwrap(conversation.remoteIdentifier)
        let adminID = try XCTUnwrap(admin.remoteIdentifier)
        let adminParticipant = try XCTUnwrap(admin.participantRoles.first)
        let matchingTargets = [domain: [selfUserID: [clientID]]]
        let remoteMuteNotice = expectation(description: "remote mute notices include the sender name")
        remoteMuteNotice.expectedFulfillmentCount = 2
        remoteMuteNotice.assertForOverFulfill = true
        let otherConversationNotice = expectation(description: "remote mute notices are scoped to their conversation")
        otherConversationNotice.isInverted = true
        let noticeObserver = CallRemoteMuteNotification.addObserver(for: conversation, context: uiMOC) { senderName in
            XCTAssertEqual(senderName, adminName)
            remoteMuteNotice.fulfill()
        }
        let otherConversationObserver = CallRemoteMuteNotification.addObserver(
            for: otherConversation,
            context: uiMOC
        ) { _ in
            otherConversationNotice.fulfill()
        }

        func assertMute(
            _ targets: [String: [String: [String]]],
            conversationID: UUID,
            expected: Bool,
            resetMuteState: Bool = true
        ) {
            if resetMuteState {
                callCenter.isMuted = false
            }
            sut.onProcessedCallEvent(callEventInfo: CallEventInfo(
                data: Data(),
                conversationID: conversationID,
                conversationDomain: domain,
                userID: adminID,
                userDomain: domain,
                eventTimestamp: .now,
                clientID: "sender-client",
                remoteMuteTargets: targets
            ))
            let muteCheck = expectation(description: "check remote mute result")
            uiMOC.perform {
                XCTAssertEqual(callCenter.isMuted, expected)
                muteCheck.fulfill()
            }
            wait(for: [muteCheck], timeout: 1)
        }

        assertMute(matchingTargets, conversationID: conversationID, expected: true)
        assertMute(matchingTargets, conversationID: conversationID, expected: true, resetMuteState: false)
        assertMute([domain: [selfUserID: ["other-client"]]], conversationID: conversationID, expected: false)
        assertMute(["other.example": [selfUserID: [clientID]]], conversationID: conversationID, expected: false)
        assertMute([domain: [UUID().transportString(): [clientID]]], conversationID: conversationID, expected: false)
        adminParticipant.role = nil
        assertMute(matchingTargets, conversationID: conversationID, expected: false)
        adminParticipant.role = adminRole
        assertMute(matchingTargets, conversationID: UUID(), expected: false)

        callCenter.removeMockActiveCalls()
        assertMute(matchingTargets, conversationID: conversationID, expected: false)

        wait(for: [remoteMuteNotice, otherConversationNotice], timeout: 1)
        withExtendedLifetime((noticeObserver, otherConversationObserver)) {}
    }

    func testThatTearDownCancelsPendingSends() throws {
        // GIVEN
        let strategyDirectory = try XCTUnwrap(sut.strategyDirectory as? MockStrategyDirectory)

        // WHEN
        sut.tearDown()

        // THEN
        XCTAssertEqual(strategyDirectory.cancelPendingSendsCallCount, 1)
    }

    func testThatLinkedUIContextIsNotStrongReferenced() {
        // GIVEN
        let mocSync: NSManagedObjectContext? = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        var mocUI: NSManagedObjectContext? = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)

        mocUI?.zm_sync = mocSync
        mocSync?.performAndWait {
            mocSync?.zm_userInterface = mocUI
        }
        XCTAssertNotNil(mocUI?.zm_sync)
        mocSync?.performAndWait {
            XCTAssertNotNil(mocSync?.zm_userInterface)
        }
        // WHEN
        mocUI = nil

        // THEN
        XCTAssertNotNil(mocSync)
        mocSync?.performAndWait {
            XCTAssertNil(mocSync?.zm_userInterface)
        }
    }

    func testThatLinkedSyncContextIsNotStrongReferenced() {
        // GIVEN
        var mocSync: NSManagedObjectContext? = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        let mocUI: NSManagedObjectContext? = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)

        mocUI?.zm_sync = mocSync
        mocSync?.performAndWait {
            mocSync?.zm_userInterface = mocUI
        }

        XCTAssertNotNil(mocUI?.zm_sync)
        mocSync?.performAndWait {
            XCTAssertNotNil(mocSync?.zm_userInterface)
        }
        // WHEN
        mocSync = nil

        // THEN
        XCTAssertNotNil(mocUI)
        XCTAssertNil(mocUI?.zm_sync)
    }

    func testItSlowSyncsAfterRegisteringClient() async throws {
        // GIVEN
        mockCoreCryptoProvider.registerMlsTransport_MockMethod = { _ in }

        let userClient = await syncMOC.perform {
            self.createSelfClient()
        }

        // WHEN
        await syncMOC.perform {
            self.sut.didRegisterSelfUserClient(userClient)
        }
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))

        // THEN
        let expectation = expectation(description: "wait for trigger slow")
        sut.clientSessionComponent?.syncStateSubject.sink { state in
            if state == .initialSyncing(.pullLastEventID) {
                expectation.fulfill()
            }
        }.store(in: &cancellables)

        wait(for: [expectation])
    }

    func test_didRegisterSelfUserClient_withConsumableNotificationsCapabableEnablesSyncV3() async throws {
        // GIVEN
        mockCoreCryptoProvider.registerMlsTransport_MockMethod = { _ in }
        syncMOC.performAndWait {
            Feature.updateOrCreate(havingName: .consumableNotifications, in: syncMOC) {
                $0.status = .enabled
            }
        }
        let userClient = await syncMOC.perform {
            self.createSelfClient(capabilities: [.consumableNotifications, .legalholdConsent])
        }

        // WHEN
        await syncMOC.perform {
            self.sut.didRegisterSelfUserClient(userClient)
        }

        // THEN
        XCTAssertTrue(sut.journal[.isConsumableNotificationsEnabled])
    }

    func testThatPerformChangesAreDoneSynchronouslyOnTheMainQueue() {
        // GIVEN
        var executed = false
        var contextSaved = false

        // expect
        NotificationCenter.default
            .addObserver(forName: .NSManagedObjectContextDidSave, object: uiMOC, queue: nil) { _ in
                contextSaved = true
            }

        // WHEN
        sut.perform {
            XCTAssertEqual(OperationQueue.current, OperationQueue.main)
            XCTAssertFalse(executed)
            XCTAssertFalse(contextSaved)
            executed = true
            ZMConversation.insertNewObject(in: self.uiMOC) // force a save
        }

        // THEN
        XCTAssertTrue(contextSaved)
        XCTAssertTrue(executed)
    }

    func testThatEnqueueChangesAreDoneAsynchronouslyOnTheMainQueue() {
        // GIVEN
        var executed = false
        var contextSaved = false

        // expect
        NotificationCenter.default
            .addObserver(forName: .NSManagedObjectContextDidSave, object: uiMOC, queue: nil) { _ in
                contextSaved = true
            }

        // WHEN
        sut.enqueue {
            XCTAssertEqual(OperationQueue.current, OperationQueue.main)
            XCTAssertFalse(executed)
            XCTAssertFalse(contextSaved)
            executed = true
            ZMConversation.insertNewObject(in: self.uiMOC) // force a save
        }

        // THEN
        XCTAssertFalse(executed)
        XCTAssertFalse(contextSaved)

        // and WHEN
        spinMainQueue(withTimeout: 0.05)

        // THEN
        XCTAssertTrue(contextSaved)
        XCTAssertTrue(executed)
    }

    func testThatEnqueueChangesAreDoneAsynchronouslyOnTheMainQueueWithCompletionHandler() {
        // GIVEN
        var executed = false
        var blockExecuted = false
        var contextSaved = false

        // expect
        NotificationCenter.default
            .addObserver(forName: .NSManagedObjectContextDidSave, object: uiMOC, queue: nil) { _ in
                contextSaved = true
            }

        // WHEN
        sut.enqueue {
            XCTAssertEqual(OperationQueue.current, OperationQueue.main)
            XCTAssertFalse(executed)
            XCTAssertFalse(contextSaved)
            executed = true
            ZMConversation.insertNewObject(in: self.uiMOC) // force a save
        } completionHandler: {
            XCTAssertTrue(executed)
            XCTAssertEqual(OperationQueue.current, OperationQueue.main)
            XCTAssertFalse(blockExecuted)
            XCTAssertTrue(contextSaved)
            blockExecuted = true
        }

        // THEN
        XCTAssertFalse(executed)
        XCTAssertFalse(blockExecuted)
        XCTAssertFalse(contextSaved)

        // and WHEN
        spinMainQueue(withTimeout: 0.05)

        // THEN
        XCTAssertTrue(executed)
        XCTAssertTrue(blockExecuted)
        XCTAssertTrue(contextSaved)
    }

    func testThatEnqueueDelayedChangesAreDoneAsynchronouslyOnTheMainQueueWithCompletionHandler() {
        // GIVEN
        var executed = false
        var blockExecuted = false
        var contextSaved = false

        // expect
        NotificationCenter.default
            .addObserver(forName: .NSManagedObjectContextDidSave, object: uiMOC, queue: nil) { _ in
                contextSaved = true
            }

        // WHEN
        sut.enqueueDelayed {
            XCTAssertEqual(OperationQueue.current, OperationQueue.main)
            XCTAssertFalse(executed)
            XCTAssertFalse(contextSaved)
            executed = true
            ZMConversation.insertNewObject(in: self.uiMOC) // force a save
        } completionHandler: {
            XCTAssertTrue(executed)
            XCTAssertEqual(OperationQueue.current, OperationQueue.main)
            XCTAssertFalse(blockExecuted)
            XCTAssertTrue(contextSaved)
            blockExecuted = true
        }

        // THEN
        XCTAssertFalse(executed)
        XCTAssertFalse(blockExecuted)
        XCTAssertFalse(contextSaved)

        // and WHEN
        let waitExpectation = XCTestExpectation().inverted()
        wait(for: [waitExpectation], timeout: 0.5)

        // THEN
        XCTAssertTrue(executed)
        XCTAssertTrue(blockExecuted)
        XCTAssertTrue(contextSaved)
    }

    func testThatWeSetUserSessionToOnlineWhenWeDidReceiveData() {
        // WHEN
        sut.didGoOffline()
        sut.didReceiveData()

        // THEN
        wait(forConditionToBeTrue: self.sut.networkState == .onlineSynchronizing, timeout: 5)
    }

    func testThatWeSetUserSessionToOfflineWhenARequestFails() {
        // WHEN
        sut.didGoOffline()

        // THEN
        wait(forConditionToBeTrue: self.sut.networkState == .offline, timeout: 5)
    }

    func testThatWeDoNotSetUserSessionToSyncDoneWhenSyncIsDoneIfWeWereNotSynchronizing() {
        // WHEN
        sut.didGoOffline()

        syncMOC.performAndWait {
            sut.didFinishIncrementalSync(isRecovering: false)
        }
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 1))

        // THEN
        wait(forConditionToBeTrue: self.sut.networkState == .offline, timeout: 5)
    }

    func testThatWeSetUserSessionToSynchronizingWhenSyncIsStarted() {
        // WHEN
        syncMOC.performAndWait {
            sut.didStartIncrementalSync()
        }

        // THEN
        wait(forConditionToBeTrue: self.sut.networkState == .onlineSynchronizing, timeout: 5)
    }

    func testThatWeCanGoBackOnlineAfterGoingOffline() {
        // WHEN
        sut.didGoOffline()

        // THEN
        wait(forConditionToBeTrue: self.sut.networkState == .offline, timeout: 5)

        // WHEN
        sut.didReceiveData()

        // THEN
        wait(forConditionToBeTrue: self.sut.networkState == .onlineSynchronizing, timeout: 5)
    }

    func testThatWeCanGoBackOfflineAfterGoingOnline() {
        // WHEN
        sut.didGoOffline()

        // THEN
        wait(forConditionToBeTrue: self.sut.networkState == .offline, timeout: 5)

        // WHEN
        sut.didReceiveData()

        // THEN
        wait(forConditionToBeTrue: self.sut.networkState == .onlineSynchronizing, timeout: 5)

        // WHEN
        sut.didGoOffline()

        // THEN
        wait(forConditionToBeTrue: self.sut.networkState == .offline, timeout: 5)
    }

    func testThatItSetsTheMinimumBackgroundFetchInterval() {
        XCTAssertNotEqual(application.minimumBackgroundFetchInverval, UIApplication.backgroundFetchIntervalNever)
        XCTAssertGreaterThanOrEqual(
            application.minimumBackgroundFetchInverval,
            UIApplication.backgroundFetchIntervalMinimum
        )
        XCTAssertLessThanOrEqual(application.minimumBackgroundFetchInverval, TimeInterval(20 * 60))
    }

    func testThatItMarksTheConversationsAsRead() throws {
        // GIVEN
        let conversationsRange: CountableClosedRange = 1 ... 10

        let conversations: [ZMConversation] = conversationsRange.map { _ in
            self.sut.insertConversationWithUnreadMessage()
        }

        try uiMOC.save()

        // WHEN
        sut.markAllConversationsAsRead()

        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))

        // THEN
        uiMOC.refreshAllObjects()
        XCTAssertEqual(conversations.filter { $0.firstUnreadMessage != nil }.count, 0)
    }

    func test_itRecoversPendingConversationsAfterQuickSyncWhileActive() async throws {
        // GIVEN
        mockMLSService.recoverPendingConversationBatchIfNeeded_MockMethod = {
            self.mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count == 1
        }
        await setUpSessionForPendingConversationRecovery()

        // WHEN
        await syncMOC.perform {
            self.sut.didFinishIncrementalSync(isRecovering: false)
        }

        // THEN
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
        XCTAssertEqual(mockMLSService.uploadKeyPackagesIfNeeded_Invocations.count, 1)
        XCTAssertEqual(mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count, 2)

        // When
        application.applicationState = .background
        await syncMOC.perform {
            self.sut.didFinishIncrementalSync(isRecovering: false)
        }

        // Then
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
        XCTAssertEqual(mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count, 2)
    }

    func test_itRecoversPendingConversationsWhenBecomingActiveAfterQuickSyncWhileInactive() async throws {
        // GIVEN
        mockMLSService.recoverPendingConversationBatchIfNeeded_MockMethod = {
            self.mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count == 1
        }
        await setUpSessionForPendingConversationRecovery()

        // the app is still inactive while foregrounding when the quick sync finishes
        application.applicationState = .inactive
        await syncMOC.perform {
            self.sut.didFinishIncrementalSync(isRecovering: false)
        }
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
        XCTAssertEqual(mockMLSService.uploadKeyPackagesIfNeeded_Invocations.count, 1)
        XCTAssertEqual(mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count, 0)

        // WHEN
        await simulateApplicationDidBecomeActive()

        // THEN
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
        XCTAssertEqual(mockMLSService.uploadKeyPackagesIfNeeded_Invocations.count, 1)
        XCTAssertEqual(mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count, 2)

        // When becoming active again without a deferred recovery
        await simulateApplicationDidBecomeActive()

        // Then
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
        XCTAssertEqual(mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count, 2)
    }

    func test_itResumesPendingConversationRecoveryWhenBecomingActiveAfterBackgroundingBetweenBatches() async throws {
        // GIVEN
        mockMLSService.recoverPendingConversationBatchIfNeeded_MockMethod = {
            let invocationCount = self.mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count
            if invocationCount == 1 {
                // the app is backgrounded while the first batch is recovered
                self.application.applicationState = .background
            }
            return invocationCount < 3
        }
        await setUpSessionForPendingConversationRecovery()

        await syncMOC.perform {
            self.sut.didFinishIncrementalSync(isRecovering: false)
        }
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
        XCTAssertEqual(mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count, 1)

        // WHEN
        await simulateApplicationDidBecomeActive()

        // THEN
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
        XCTAssertEqual(mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count, 3)
    }

    func test_itDoesNotDeferPendingConversationRecoveryWhenBackendMLSIsDisabled() async throws {
        // GIVEN
        mockMLSService.recoverPendingConversationBatchIfNeeded_MockMethod = { false }
        await setUpSessionForPendingConversationRecovery()
        sut.journal[.isBackendMLSEnabled] = false

        application.applicationState = .inactive
        await syncMOC.perform {
            self.sut.didFinishIncrementalSync(isRecovering: false)
        }
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))

        // WHEN
        await simulateApplicationDidBecomeActive()

        // THEN
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
        XCTAssertEqual(mockMLSService.recoverPendingConversationBatchIfNeeded_Invocations.count, 0)
    }

    private func setUpSessionForPendingConversationRecovery() async {
        sut.journal[.isBackendMLSEnabled] = true
        mockMLSService.updateKeyMaterialForAllStaleGroupsIfNeeded_MockMethod = {}
        mockCoreCryptoProvider.registerMlsTransport_MockMethod = { _ in }
        await syncMOC.perform { [self, syncMOC] in
            LegacyFeatureRepository(context: syncMOC).storeMLS(.init(status: .enabled))
            let domain = "anta.com"
            ZMUser.selfUser(in: syncMOC).domain = domain
            let selfUserClient = createSelfClient()
            // MLS client has been registered
            selfUserClient.mlsPublicKeys = UserClient.MLSPublicKeys(ed25519: "somekey")
            selfUserClient.needsToUploadMLSPublicKeys = false
            ZMUser.selfUser(in: self.syncMOC).domain = domain
            sut.didRegisterSelfUserClient(selfUserClient)
            syncMOC.saveOrRollback()

            sut.setUpSyncAgent(clientID: selfUserClient.remoteIdentifier!, isNewClient: false)
        }
    }

    @MainActor
    private func simulateApplicationDidBecomeActive() {
        application.applicationState = .active
        application.simulateApplicationDidBecomeActive()
    }

    func test_OnSelfClientInvalidated() async throws {
        // GIVEN
        let applicationStatusDirectory = sut.applicationStatusDirectory
        let clientRegistrationStatus = applicationStatusDirectory.clientRegistrationStatus
        let clientUpdateStatus = applicationStatusDirectory.clientUpdateStatus
        clientRegistrationStatus.emailCredentials = .credentials(
            email: "test@wire.com",
            password: "7@9xIZ"
        )

        clientUpdateStatus.needsToVerifySelfClient = true

        // WHEN
        await sut.onSelfClientInvalidated()

        // THEN
        XCTAssertEqual(clientRegistrationStatus.emailCredentials, nil)
        XCTAssertEqual(clientRegistrationStatus.cookieProvider.isAuthenticated, false)
        XCTAssertEqual(clientUpdateStatus.needsToVerifySelfClient, false)
    }
}

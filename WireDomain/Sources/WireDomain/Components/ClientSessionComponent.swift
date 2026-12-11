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
import UserNotifications
import WireCallingData
import WireCallingDomain
import WireCoreCrypto
import WireDataModel
import WireFoundation
import WireLogging
import WireNetwork

public final class ClientSessionComponent {

    /// Provides callbacks for other modules.
    public struct CompletionHandlers {
        let onProcessedCallEvent: (CallEventInfo) -> Void
        let onMeetingNotification: (UNNotificationContent) async -> Void
        let isApplicationActive: @Sendable () async -> Bool
        let onSelfClientInvalidated: () async -> Void
        let onProcessedTypingUsers: ([ConversationTypingUsersInfo]) -> Void
        let onAuthenticationFailure: @Sendable () -> Void

        public init(
            onProcessedCallEvent: @escaping (CallEventInfo) -> Void,
            onMeetingNotification: @escaping (UNNotificationContent) async -> Void = { _ in },
            isApplicationActive: @escaping @Sendable () async -> Bool,
            onSelfClientInvalidated: @escaping () async -> Void,
            onAuthenticationFailure: @escaping @Sendable () -> Void,
            onProcessedTypingUsers: @escaping ([ConversationTypingUsersInfo]) -> Void,
        ) {
            self.onProcessedCallEvent = onProcessedCallEvent
            self.onMeetingNotification = onMeetingNotification
            self.isApplicationActive = isApplicationActive
            self.onSelfClientInvalidated = onSelfClientInvalidated
            self.onProcessedTypingUsers = onProcessedTypingUsers
            self.onAuthenticationFailure = onAuthenticationFailure
        }
    }

    private let selfUserID: UUID
    private let selfClientID: String

    private let restNetworkService: NetworkService
    private let websocketNetworkService: NetworkService
    private let backendMetadata: ResolvedBackendMetadata

    private let isMLSEnabled: Bool

    private let cookieStorage: any WireNetwork.CookieStorageProtocol
    private let sharedContainerURL: URL?
    private let sharedUserDefaults: UserDefaults
    private let syncContext: NSManagedObjectContext
    private let eventContext: NSManagedObjectContext

    private let earService: any EARServiceInterface
    private let mlsService: any MLSServiceInterface
    private let mlsDecryptionService: any MLSDecryptionServiceInterface
    private let proteusService: any ProteusServiceInterface
    private let coreCryptoProvider: any CoreCryptoProviderProtocol
    private let completionHandlers: CompletionHandlers

    private let faultyMLSRemovalKeysByDomain: [String: [String]]
    private let backgroundTaskExecuter: any BackgroundTaskExecuter

    public init(
        selfUserID: UUID,
        selfClientID: String,
        restNetworkService: NetworkService,
        websocketNetworkService: NetworkService,
        backendMetadata: ResolvedBackendMetadata,
        isMLSEnabled: Bool,
        cookieStorage: any WireNetwork.CookieStorageProtocol,
        sharedContainerURL: URL?,
        sharedUserDefaults: UserDefaults,
        syncContext: NSManagedObjectContext,
        eventContext: NSManagedObjectContext,
        earService: any EARServiceInterface,
        mlsService: any MLSServiceInterface,
        mlsDecryptionService: any MLSDecryptionServiceInterface,
        proteusService: any ProteusServiceInterface,
        coreCryptoProvider: any CoreCryptoProviderProtocol,
        completionHandlers: CompletionHandlers,
        faultyMLSRemovalKeysByDomain: [String: [String]],
        backgroundTaskExecuter: any BackgroundTaskExecuter
    ) {
        self.selfUserID = selfUserID
        self.selfClientID = selfClientID
        self.restNetworkService = restNetworkService
        self.websocketNetworkService = websocketNetworkService
        self.backendMetadata = backendMetadata
        self.cookieStorage = cookieStorage
        self.sharedContainerURL = sharedContainerURL
        self.sharedUserDefaults = sharedUserDefaults
        self.syncContext = syncContext
        self.eventContext = eventContext
        self.earService = earService
        self.mlsService = mlsService
        self.mlsDecryptionService = mlsDecryptionService
        self.proteusService = proteusService
        self.isMLSEnabled = isMLSEnabled
        self.coreCryptoProvider = coreCryptoProvider
        self.completionHandlers = completionHandlers
        self.faultyMLSRemovalKeysByDomain = faultyMLSRemovalKeysByDomain
        self.backgroundTaskExecuter = backgroundTaskExecuter
    }

    public private(set) lazy var authenticationManager = AuthenticationManager(
        userID: selfUserID,
        clientID: selfClientID,
        cookieStorage: cookieStorage,
        networkService: restNetworkService,
        onAuthenticationFailure: completionHandlers.onAuthenticationFailure
    )

    // MARK: - Network API clients

    private var apiVersion: WireNetwork.APIVersion {
        backendMetadata.apiVersion
    }

    private lazy var apiService = APIService(
        networkService: restNetworkService,
        authenticationManager: authenticationManager
    )

    public lazy var accountsAPI = AccountsAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    private lazy var backendMetadataAPI = BackendMetadataAPIBuilder(
        networkService: restNetworkService
    ).makeAPI()

    public private(set) lazy var conversationsAPI = ConversationsAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    private lazy var featureConfigsAPI = FeatureConfigsAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    public lazy var mlsAPI: some MLSAPI = MLSAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    private lazy var pushChannelAPI = PushChannelAPIBuilder(
        pushChannelService: pushChannelService
    ).makeAPI(for: apiVersion)

    private lazy var pushChannelV2API = PushChannelV2APIBuilder(
        pushChannelService: pushChannelService
    ).makeAPI(for: apiVersion)

    public private(set) lazy var searchAPI = SearchAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    private lazy var selfUserAPI = SelfUserAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    public private(set) lazy var meetingsAPI = MeetingsAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    public private(set) lazy var teamsAPI = TeamsAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    private lazy var updateEventsAPI: some UpdateEventsAPI = UpdateEventsAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    public lazy var userClientsAPI = UserClientsAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    private lazy var userConnectionsAPI = ConnectionsAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    public private(set) lazy var usersAPI = UsersAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    private lazy var userPropertiesAPI = UserPropertiesAPIBuilder(
        apiService: apiService
    ).makeAPI(for: apiVersion)

    // MARK: - Local storage

    private lazy var databaseSaver = DatabaseSaver(context: syncContext)

    private lazy var backendConfigLocalStore = BackendConfigLocalStore(
        sharedUserDefaults: sharedUserDefaults
    )

    private lazy var conversationLabelsLocalStore = ConversationLabelsLocalStore(
        context: syncContext
    )

    public private(set) lazy var conversationLocalStore = ConversationLocalStore(
        context: syncContext,
        mlsService: mlsService,
        messageLocalStore: messageLocalStore,
        localDomain: backendMetadata.domain,
        isFederationEnabled: backendMetadata.isFederationEnabled
    )

    public private(set) lazy var featureConfigsLocalStore = FeatureConfigLocalStore(
        context: syncContext
    )

    public private(set) lazy var messageLocalStore: some MessageLocalStoreProtocol = MessageLocalStore(
        context: syncContext
    )

    private lazy var teamLocalStore = TeamLocalStore(
        context: syncContext,
        userLocalStore: userLocalStore
    )

    private lazy var updateEventsLocalStore = UpdateEventsLocalStore(
        eventContext: eventContext,
        syncContext: syncContext,
        userID: selfUserID,
        sharedUserDefaults: sharedUserDefaults
    )

    public private(set) lazy var userClientsLocalStore: some UserClientsLocalStoreProtocol = UserClientsLocalStore(
        context: syncContext
    )

    private lazy var userConnectionsStore = ConnectionsLocalStore(
        context: syncContext,
        isFederationEnabled: backendMetadata.isFederationEnabled
    )

    private lazy var userLocalStore = UserLocalStore(
        context: syncContext,
        messageLocalStore: messageLocalStore,
        userDefaults: sharedUserDefaults
    )

    // MARK: - Pull syncs

    public private(set) lazy var pullAllConversationsSync = PullAllConversationsSync(
        localDomain: backendMetadata.domain,
        isFederationEnabled: backendMetadata.isFederationEnabled,
        isMLSEnabled: isMLSEnabled,
        api: conversationsAPI,
        store: conversationLocalStore,
        journal: journal
    )

    private lazy var pullAllFeatureConfigsSync = PullAllFeatureConfigsSync(
        api: featureConfigsAPI,
        store: featureConfigsLocalStore,
        repository: featureConfigRepository
    )

    private lazy var pullConversationLabelsSync = PullConversationLabelsSync(
        api: userPropertiesAPI,
        store: conversationLabelsLocalStore
    )

    private lazy var pullLastUpdateEventIDSync = PullLastUpdateEventIDSync(
        selfClientID: selfClientID,
        api: updateEventsAPI,
        store: updateEventsLocalStore
    )

    private lazy var pullKnownUsersSync = PullKnownUsersSync(
        api: usersAPI,
        store: userLocalStore
    )

    private lazy var pullMLSOneOnOneSync = PullMLSOneOnOneSync(
        api: conversationsAPI,
        store: conversationLocalStore,
        isFederationEnabled: backendMetadata.isFederationEnabled,
        isMLSEnabled: isMLSEnabled
    )

    private lazy var pullMLSStatusSync = PullMLSStatusSync(
        api: mlsAPI,
        store: backendConfigLocalStore
    )

    private var journal: Journal {
        Journal(
            userID: selfUserID,
            storage: sharedUserDefaults
        )
    }

    private lazy var pullPendingUpdateEventsSync = PullPendingUpdateEventsSync(
        selfClientID: selfClientID,
        api: updateEventsAPI,
        store: updateEventsLocalStore,
        journal: journal,
        decryptor: updateEventDecryptor,
        coreCryptoProvider: coreCryptoProvider
    )

    private lazy var pullSelfLegalholdInfoSync = PullSelfLegalholdInfoSync(
        selfUserID: selfUserID,
        api: teamsAPI,
        store: userLocalStore
    )

    private lazy var pullSelfTeamMembersSync = PullSelfTeamMembersSync(
        api: teamsAPI,
        store: teamLocalStore
    )

    private lazy var pullSelfTeamRolesSync = PullSelfTeamRolesSync(
        api: teamsAPI,
        store: teamLocalStore
    )

    private lazy var pullSelfTeamSync = PullSelfTeamSync(
        api: teamsAPI,
        store: teamLocalStore
    )

    private lazy var pullSelfUserSettingsSync = PullSelfUserSettingsSync(
        api: userPropertiesAPI,
        store: userLocalStore
    )

    private lazy var pullSelfUserSync = PullSelfUserSync(
        api: selfUserAPI,
        store: userLocalStore
    )

    private lazy var pullSelfUserClientsSync = PullSelfUserClientsSync(
        api: userClientsAPI,
        store: userClientsLocalStore
    )

    private lazy var pullUserConnectionsSync = PullUserConnectionsSync(
        api: userConnectionsAPI,
        store: userConnectionsStore
    )

    private lazy var pullServerTimeSync = PullServerTimeSync(
        api: updateEventsAPI,
        store: updateEventsLocalStore
    )

    private lazy var pullMeetingsSync = PullMeetingsSync(
        repository: meetingRepository
    )

    // MARK: - Push syncs

    private lazy var pushSupportedProtocolsSync = PushSupportedProtocolsSync(
        api: selfUserAPI,
        store: userLocalStore
    )

    // MARK: High level syncs

    public private(set) lazy var syncStateSubject = CurrentValueSubject<SyncState, Never>(.idle)
    private(set) lazy var liveBrokenGroupSubject = PassthroughSubject<Set<String>, Never>()

    public private(set) lazy var initialSync = {
        let pullResourcesSync = PullResourcesSync(
            pullSelfUserSync: pullSelfUserSync,
            pullSelfUserClientsSync: pullSelfUserClientsSync,
            pullSelfUserSettingsSync: pullSelfUserSettingsSync,
            pullSelfTeamSync: pullSelfTeamSync,
            pullSelfTeamRolesSync: pullSelfTeamRolesSync,
            pullSelfTeamMembersSync: pullSelfTeamMembersSync,
            pullSelfLegalholdInfoSync: pullSelfLegalholdInfoSync,
            pullUserConnectionsSync: pullUserConnectionsSync,
            pullAllConversationsSync: pullAllConversationsSync,
            pullKnownUsersSync: pullKnownUsersSync,
            pullConversationLabelsSync: pullConversationLabelsSync,
            pullAllFeatureConfigsSync: pullAllFeatureConfigsSync,
            pullMLSStatusSync: pullMLSStatusSync,
            pullMeetingsSync: pullMeetingsSync
        )

        return InitialSync(
            pullLastUpdateEventIDSync: pullLastUpdateEventIDSync,
            pullResourcesSync: pullResourcesSync,
            pushSupportedProtocolsUseCase: pushSupportedProtocolsUseCase,
            oneOnOneResolver: oneOnOneResolver,
            syncStateSubject: syncStateSubject
        )
    }()

    private lazy var pushChannelService = PushChannelService(
        networkService: websocketNetworkService,
        authenticationManager: authenticationManager
    )

    private lazy var mlsGroupRepairAgent = MLSGroupRepairAgent(
        journal: journal,
        mlsService: mlsService
    )

    private lazy var proteusSessionRepairScheduler = ProteusSessionRepairScheduler(
        journal: journal,
        context: syncContext
    )

    public private(set) lazy var incrementalSync = IncrementalSync(
        selfClientID: selfClientID,
        pushChannelAPI: pushChannelAPI,
        updateEventsSync: pullPendingUpdateEventsSync,
        decryptor: updateEventDecryptor,
        updateEventsStore: updateEventsLocalStore,
        messageStore: messageLocalStore,
        processor: updateEventProcessor,
        databaseSaver: databaseSaver,
        syncStateSubject: syncStateSubject,
        liveBrokenGroupSubject: liveBrokenGroupSubject,
        journal: journal,
        mlsGroupRepairAgent: mlsGroupRepairAgent,
        pendingProteusSessionRepairScheduler: proteusSessionRepairScheduler,
        earService: earService,
        backgroundTaskExecuter: backgroundTaskExecuter,
        beforeProcessingLiveEvent: { [weak self] event in
            await self?.handleBeforeProcessingLiveEvent(event)
        }
    )

    public lazy var incrementalSyncV2: IncrementalSyncV2 = if let sharedContainerURL {
        IncrementalSyncV2(
            selfClientID: selfClientID,
            pullServerTimeSync: pullServerTimeSync,
            pushChannelAPI: pushChannelV2API,
            decryptor: updateEventDecryptor,
            updateEventsStore: updateEventsLocalStore,
            messageStore: messageLocalStore,
            processor: updateEventProcessor,
            databaseSaver: databaseSaver,
            syncStateSubject: syncStateSubject,
            liveBrokenGroupSubject: liveBrokenGroupSubject,
            coreCryptoProvider: coreCryptoProvider,
            journal: journal,
            mlsGroupRepairAgent: mlsGroupRepairAgent,
            pendingProteusSessionRepairScheduler: proteusSessionRepairScheduler,
            earService: earService,
            backgroundTaskExecuter: backgroundTaskExecuter,
            createPushChannelState: { [selfClientID] in
                PushChannelState(sharedContainerURL: sharedContainerURL, clientID: selfClientID)
            },
            beforeProcessingLiveEvent: { [weak self] event in
                await self?.handleBeforeProcessingLiveEvent(event)
            }
        )
    } else {
        fatal("you must provide sharedContainerURL - incrementalSyncV2 is not supported in SharingSession")
    }

    public private(set) lazy var mainAppPushChannelCoordinator = MainAppPushChannelCoordinator(
        clientID: selfClientID
    )

    public func consumableNotificationsMigrator() -> ConsumableNotificationsMigrator {
        ConsumableNotificationsMigrator(
            sync: incrementalSync,
            featureConfigRepository: featureConfigRepository,
            userClientsAPI: userClientsAPI,
            userClientsLocalStore: userClientsLocalStore,
            apiVersion: apiVersion,
            journal: Journal(
                userID: selfUserID,
                storage: sharedUserDefaults
            )
        )
    }

    // MARK: - Repositories

    private lazy var conversationLabelsRepository = ConversationLabelsRepository(
        userPropertiesAPI: userPropertiesAPI,
        conversationLabelsLocalStore: conversationLabelsLocalStore
    )

    public private(set) lazy var conversationRepository = ConversationRepository(
        conversationsAPI: conversationsAPI,
        conversationsLocalStore: conversationLocalStore,
        userLocalStore: userLocalStore,
        teamRepository: teamRepository,
        messageRepository: messageRepository,
        localDomain: backendMetadata.domain,
        isFederationEnabled: backendMetadata.isFederationEnabled,
        isMLSEnabled: isMLSEnabled,
        mlsProvider: mlsProvider
    )

    public private(set) lazy var featureConfigRepository = FeatureConfigRepository(
        featureConfigsAPI: featureConfigsAPI,
        featureConfigLocalStore: featureConfigsLocalStore
    )

    private lazy var messageRepository = MessageRepository(
        localStore: messageLocalStore
    )

    private lazy var teamRepository = TeamRepository(
        userRepository: userRepository,
        teamLocalStore: teamLocalStore,
        teamsAPI: teamsAPI
    )

    private lazy var userClientsRepository = UserClientsRepository(
        userClientsAPI: userClientsAPI,
        userRepository: userRepository,
        userClientsLocalStore: userClientsLocalStore
    )

    private lazy var userConnectionsRepository = ConnectionsRepository(
        connectionsAPI: userConnectionsAPI,
        connectionsLocalStore: userConnectionsStore
    )

    private lazy var userRepository = UserRepository(
        usersAPI: usersAPI,
        selfUserAPI: selfUserAPI,
        conversationLabelsRepository: conversationLabelsRepository,
        userLocalStore: userLocalStore
    )

    // MARK: - Update events

    private lazy var updateEventDecryptor = UpdateEventDecryptor(
        proteusService: proteusService,
        mlsService: mlsService,
        mlsDecryptionService: mlsDecryptionService,
        userClientsLocalStore: userClientsLocalStore,
        messageLocalStore: messageLocalStore,
        userLocalStore: userLocalStore,
        conversationLocalStore: conversationLocalStore,
        bufferedMessageRecoveryTracker: BufferedMLSMessageRecoveryTracker(journal: journal),
        proteusSessionRepairScheduler: proteusSessionRepairScheduler
    )

    private lazy var conversationAccessUpdateEventProcessor = ConversationAccessUpdateEventProcessor(
        repository: conversationRepository,
        localStore: conversationLocalStore
    )

    private lazy var conversationCreateEventProcessor = ConversationCreateEventProcessor(
        repository: conversationRepository
    )

    private lazy var conversationDeleteEventProcessor = ConversationDeleteEventProcessor(
        repository: conversationRepository
    )

    private lazy var conversationMemberJoinEventProcessor = ConversationMemberJoinEventProcessor(
        conversationRepository: conversationRepository,
        conversationLocalStore: conversationLocalStore,
        userRepository: userRepository
    )

    private lazy var conversationMemberLeaveEventProcessor = ConversationMemberLeaveEventProcessor(
        repository: conversationRepository,
        meetingLocalStore: MeetingLocalStore(context: syncContext),
        reminderCanceller: MeetingReminderScheduler(),
        accountID: selfUserID
    )

    private lazy var conversationMemberUpdateEventProcessor = ConversationMemberUpdateEventProcessor(
        conversationRepository: conversationRepository,
        userRepository: userRepository,
        localStore: conversationLocalStore,
        messageLocalStore: messageLocalStore
    )

    private lazy var conversationMessageTimerUpdateEventProcessor = ConversationMessageTimerUpdateEventProcessor(
        conversationLocalStore: conversationLocalStore,
        messageLocalStore: messageLocalStore
    )

    private lazy var conversationMLSMessageAddEventProcessor = ConversationMLSMessageAddEventProcessor(
        conversationLocalStore: conversationLocalStore,
        messageLocalStore: messageLocalStore,
        userLocalStore: userLocalStore,
        protobufMessageProcessor: conversationProtobufMessageProcessor,
        onProcessedCallEvent: completionHandlers.onProcessedCallEvent
    )

    private lazy var conversationMLSWelcomeEventProcessor = ConversationMLSWelcomeEventProcessor(
        conversationRepository: conversationRepository,
        conversationLocalStore: conversationLocalStore,
        mlsService: mlsService,
        mlsDecryptionService: mlsDecryptionService,
        oneOnOneResolver: oneOnOneResolver
    )

    private lazy var conversationProteusMessageAddEventProcessor = ConversationProteusMessageAddEventProcessor(
        conversationLocalStore: conversationLocalStore,
        messageLocalStore: messageLocalStore,
        userLocalStore: userLocalStore,
        protobufMessageProcessor: conversationProtobufMessageProcessor,
        onProcessedCallEvent: completionHandlers.onProcessedCallEvent
    )

    private lazy var conversationProtocolUpdateEventProcessor = ConversationProtocolUpdateEventProcessor(
        repository: conversationRepository
    )

    private lazy var conversationReceiptModeUpdateEventProcessor = ConversationReceiptModeUpdateEventProcessor(
        userRepository: userRepository,
        conversationRepository: conversationRepository,
        conversationLocalStore: conversationLocalStore,
        messageRepository: messageRepository
    )

    private lazy var conversationRenameEventProcessor = ConversationRenameEventProcessor(
        repository: conversationRepository
    )

    private lazy var conversationTypingEventProcessor = ConversationTypingEventProcessor(
        conversationRepository: conversationRepository,
        conversationLocalStore: conversationLocalStore,
        userRepository: userRepository,
        onProcessedTypingUsers: completionHandlers.onProcessedTypingUsers
    )

    private lazy var featureConfigUpdateEventProcessor = FeatureConfigUpdateEventProcessor(
        repository: featureConfigRepository,
        onMeetingsDisabled: { [selfUserID] in
            await MeetingReminderScheduler().cancelAll(accountID: selfUserID)
        }
    )

    private lazy var federationConnectionRemovedEventProcessor = FederationConnectionRemovedEventProcessor(
        context: syncContext
    )

    private lazy var federationDeleteEventProcessor = FederationDeleteEventProcessor(
        context: syncContext
    )

    private lazy var userClientAddEventProcessor = UserClientAddEventProcessor(
        repository: userClientsRepository
    )

    private lazy var userClientRemoveEventProcessor = UserClientRemoveEventProcessor(
        userClientsRepository: userClientsRepository,
        calculateSupportedProtocolsUseCase: calculateSupportedProtocolsUseCase,
        pushSupportedProtocolsUseCase: pushSupportedProtocolsUseCase,
        oneOnOneResolver: oneOnOneResolver,
        context: syncContext,
        onSelfClientInvalidated: completionHandlers.onSelfClientInvalidated
    )

    private lazy var userConnectionEventProcessor = UserConnectionEventProcessor(
        context: syncContext,
        connectionsRepository: userConnectionsRepository,
        oneOnOneResolver: oneOnOneResolver
    )

    private lazy var userDeleteEventProcessor = UserDeleteEventProcessor(
        repository: userRepository
    )

    private lazy var userLegalholdDisableEventProcessor = UserLegalholdDisableEventProcessor(
        repository: userRepository
    )

    private lazy var userLegalholdEnableEventProcessor = UserLegalholdEnableEventProcessor(
        context: syncContext,
        userRepository: userRepository,
        userClientsRepository: userClientsRepository
    )

    private lazy var userLegalholdRequestEventProcessor = UserLegalholdRequestEventProcessor(
        repository: userRepository
    )

    private lazy var userPropertiesSetEventProcessor = UserPropertiesSetEventProcessor(
        repository: userRepository
    )

    private lazy var userPropertiesDeleteEventProcessor = UserPropertiesDeleteEventProcessor(
        repository: userRepository
    )

    private lazy var userPushRemoveEventProcessor = UserPushRemoveEventProcessor(
        repository: userRepository
    )

    private lazy var userUpdateEventProcessor = UserUpdateEventProcessor(
        repository: userRepository
    )

    private lazy var teamDeleteEventProcessor = TeamDeleteEventProcessor(
        context: syncContext
    )

    private lazy var teamMemberLeaveEventProcessor = TeamMemberLeaveEventProcessor(
        repository: teamRepository
    )

    private lazy var teamMemberUpdateEventProcessor = TeamMemberUpdateEventProcessor(
        repository: teamRepository
    )

    private lazy var teamCreateEventProcessor = TeamCreateEventProcessor(
        repository: teamRepository
    )

    private lazy var addPermissionEventProcessor = ConversationAddPermissionEventProcessor(
        localStore: conversationLocalStore
    )

    private lazy var mlsResetEventProcessor = ConversationMLSResetEventProcessor(
        mlsService: mlsService,
        conversationLocalStore: conversationLocalStore,
        lockRepository: resetMLSConversationLockRepository
    )

    private lazy var adminlessReminderEventProcessor = ConversationAdminlessReminderEventProcessor(
        repository: conversationRepository
    )

    public private(set) lazy var meetingRepository = MeetingRepository(
        meetingsAPI: meetingsAPI,
        localStore: MeetingLocalStore(context: syncContext),
        onMeetingCreated: reconcileMeetingReminder,
        onMeetingUpdated: reconcileMeetingReminder,
        onMeetingsRefreshed: { [weak self] meetings in
            await self?.reconcileRefreshedMeetingReminders(meetings)
        },
        pullConversation: { [conversationRepository, syncContext] id in
            try await conversationRepository.pullConversation(id: id.id, domain: id.domain)
            await syncContext.perform { _ = syncContext.saveOrRollback() }
        }
    )

    public func joinMeeting(
        domain: String,
        key: String,
        code: String,
        password: String?
    ) async throws -> WireDataModel.QualifiedID {
        let response = try await meetingsAPI.joinMeeting(
            domain: domain,
            key: key,
            code: code,
            password: password
        )

        await conversationRepository.storeConversation(response.conversation.toDomainModel(), timestamp: .now)
        await syncContext.perform { [syncContext] in _ = syncContext.saveOrRollback() }
        await meetingRepository.storeMeeting(response.meeting)

        return response.conversation.qualifiedID?.toDomainModel()
            ?? response.meeting.conversationID.toDomainModel()
    }

    private func reconcileRefreshedMeetingReminders(_ meetings: [Meeting]) async {
        let scheduler = MeetingReminderScheduler()
        guard await featureConfigRepository.isFeatureEnabled(.meetings) else {
            await scheduler.cancelAll(accountID: selfUserID)
            return
        }
        let now = Date.now
        let shouldHideNotification = await conversationLocalStore.shouldHideNotification()
        do {
            try await scheduler.reconcileAll(
                accountID: selfUserID,
                meetings: meetings,
                occurrenceLimit: 5,
                now: now
            ) { meeting, occurrenceStart in
                MeetingReminderNotificationContentBuilder().build(
                    meeting: meeting,
                    occurrenceStart: occurrenceStart,
                    accountID: selfUserID,
                    showMeetingTitle: !shouldHideNotification
                )
            }
        } catch {
            WireLogger.meetings.error("Failed to reconcile refreshed meeting reminders: \(error)")
        }
    }

    private lazy var meetingDeleteEventNotificationBuilder = MeetingDeleteEventNotificationBuilder(
        meetingLocalStore: MeetingLocalStore(context: syncContext),
        userLocalStore: userLocalStore,
        featureConfigLocalStore: featureConfigsLocalStore,
        accountID: selfUserID
    )

    private lazy var meetingMemberAddEventNotificationBuilder = MeetingMemberAddEventNotificationBuilder(
        meetingsAPI: meetingsAPI,
        usersAPI: usersAPI,
        featureConfigLocalStore: featureConfigsLocalStore,
        meetingLocalStore: MeetingLocalStore(context: syncContext),
        accountID: selfUserID
    )

    private lazy var meetingUpdateEventNotificationBuilder = MeetingUpdateEventNotificationBuilder(
        meetingsAPI: meetingsAPI,
        usersAPI: usersAPI,
        featureConfigLocalStore: featureConfigsLocalStore,
        accountID: selfUserID
    )

    private lazy var conversationMemberLeaveEventNotificationBuilder = ConversationMemberLeaveEventNotificationBuilder(
        context: .init(
            conversationLocalStore: conversationLocalStore,
            userLocalStore: userLocalStore,
            conversationsAPI: conversationsAPI,
            meetingLocalStore: MeetingLocalStore(context: syncContext)
        ),
        validator: .init(
            userLocalStore: userLocalStore,
            featureConfigLocalStore: featureConfigsLocalStore
        )
    )

    private lazy var reconcileMeetingReminder: @Sendable (Meeting) async throws -> Void =
        { [selfUserID, conversationLocalStore, featureConfigRepository] meeting in
            let scheduler = MeetingReminderScheduler()
            guard await featureConfigRepository.isFeatureEnabled(.meetings) else {
                await scheduler.cancelAll(accountID: selfUserID)
                return
            }
            let now = Date.now
            let shouldHideNotification = await conversationLocalStore.shouldHideNotification()
            let occurrenceStarts = MeetingReminderOccurrenceCalculator().starts(for: meeting, after: now, limit: 5)
            try await scheduler.reconcile(
                accountID: selfUserID,
                meetingID: meeting.id,
                occurrenceStarts: occurrenceStarts,
                now: now
            ) { occurrenceStart in
                MeetingReminderNotificationContentBuilder().build(
                    meeting: meeting,
                    occurrenceStart: occurrenceStart,
                    accountID: selfUserID,
                    showMeetingTitle: !shouldHideNotification
                )
            }
        }

    /// Updates pending reminders after this account's notification-content setting changes.
    public func refreshMeetingReminderContent(showMeetingTitle: Bool) async {
        let scheduler = MeetingReminderScheduler()
        guard await featureConfigRepository.isFeatureEnabled(.meetings) else {
            await scheduler.cancelAll(accountID: selfUserID)
            return
        }

        if !showMeetingTitle {
            // Clear title-bearing requests first so a failed refresh cannot leave private content pending.
            await scheduler.cancelAll(accountID: selfUserID)
        }

        let meetings = await MeetingLocalStore(context: syncContext).storedMeetings()
        do {
            try await scheduler.reconcileAll(
                accountID: selfUserID,
                meetings: meetings,
                occurrenceLimit: 5
            ) { meeting, occurrenceStart in
                MeetingReminderNotificationContentBuilder().build(
                    meeting: meeting,
                    occurrenceStart: occurrenceStart,
                    accountID: selfUserID,
                    showMeetingTitle: showMeetingTitle
                )
            }
        } catch {
            WireLogger.meetings.error("Failed to refresh meeting reminder content: \(error)")
        }
    }

    private lazy var meetingCreateEventProcessor = MeetingCreateEventProcessor(
        repository: meetingRepository,
        conversationRepository: conversationRepository,
        reconcileReminder: reconcileMeetingReminder,
        cancelReminder: { [selfUserID] meetingID in
            await MeetingReminderScheduler().cancelAll(accountID: selfUserID, meetingID: meetingID)
        }
    )

    private lazy var meetingDeleteEventProcessor = MeetingDeleteEventProcessor(
        repository: meetingRepository,
        reminderCanceller: MeetingReminderScheduler(),
        accountID: selfUserID
    )

    private lazy var meetingUpdateEventProcessor = MeetingUpdateEventProcessor(
        repository: meetingRepository,
        conversationRepository: conversationRepository,
        reconcileReminder: reconcileMeetingReminder,
        cancelReminder: { [selfUserID] meetingID in
            await MeetingReminderScheduler().cancelAll(accountID: selfUserID, meetingID: meetingID)
        }
    )

    private func handleBeforeProcessingLiveEvent(_ event: UpdateEvent) async {
        // Meeting notifications are only shown while the app is foregrounded.
        // Bail before the builders' REST calls so live-event processing isn't
        // blocked on network work whose result would be discarded anyway.
        guard await completionHandlers.isApplicationActive() else { return }

        let notification: UserNotification?
        switch event {
        case let .meeting(.delete(event)):
            notification = await meetingDeleteEventNotificationBuilder.buildContent(event: event)
        case let .meeting(.memberAdd(event)):
            notification = await meetingMemberAddEventNotificationBuilder.buildContent(event: event)
        case let .meeting(.update(event)):
            notification = await meetingUpdateEventNotificationBuilder.buildContent(event: event)
        case let .conversation(.memberLeave(event)):
            notification = await conversationMemberLeaveEventNotificationBuilder
                .buildMeetingCancellationContent(event: event)
        default:
            return
        }
        guard case let .text(content)? = notification else { return }
        guard await userLocalStore.fetchSelfUserAvailability() != .away else { return }
        await completionHandlers.onMeetingNotification(content)
    }

    private lazy var conversationEventProcessor = ConversationEventProcessor(
        accessUpdateEventProcessor: conversationAccessUpdateEventProcessor,
        createEventProcessor: conversationCreateEventProcessor,
        deleteEventProcessor: conversationDeleteEventProcessor,
        memberJoinEventProcessor: conversationMemberJoinEventProcessor,
        memberLeaveEventProcessor: conversationMemberLeaveEventProcessor,
        memberUpdateEventProcessor: conversationMemberUpdateEventProcessor,
        messageTimerUpdateEventProcessor: conversationMessageTimerUpdateEventProcessor,
        mlsMessageAddEventProcessor: conversationMLSMessageAddEventProcessor,
        mlsWelcomeEventProcessor: conversationMLSWelcomeEventProcessor,
        proteusMessageAddEventProcessor: conversationProteusMessageAddEventProcessor,
        protocolUpdateEventProcessor: conversationProtocolUpdateEventProcessor,
        receiptModeUpdateEventProcessor: conversationReceiptModeUpdateEventProcessor,
        renameEventProcessor: conversationRenameEventProcessor,
        typingEventProcessor: conversationTypingEventProcessor,
        addPermissionEventProcessor: addPermissionEventProcessor,
        mlsResetEventProcessor: mlsResetEventProcessor,
        adminlessReminderEventProcessor: adminlessReminderEventProcessor
    )

    private lazy var updateEventProcessor: UpdateEventProcessor = {

        let featureConfigEventProcessor = FeatureConfigEventProcessor(
            updateEventProcessor: featureConfigUpdateEventProcessor
        )

        let federationEventProcessor = FederationEventProcessor(
            connectionRemovedEventProcessor: federationConnectionRemovedEventProcessor,
            deleteEventProcessor: federationDeleteEventProcessor
        )

        let userEventProcessor = UserEventProcessor(
            clientAddEventProcessor: userClientAddEventProcessor,
            clientRemoveEventProcessor: userClientRemoveEventProcessor,
            connectionEventProcessor: userConnectionEventProcessor,
            deleteEventProcessor: userDeleteEventProcessor,
            legalholdDisableEventProcessor: userLegalholdDisableEventProcessor,
            legalholdEnableEventProcessor: userLegalholdEnableEventProcessor,
            legalholdRequestEventProcessor: userLegalholdRequestEventProcessor,
            propertiesSetEventProcessor: userPropertiesSetEventProcessor,
            propertiesDeleteEventProcessor: userPropertiesDeleteEventProcessor,
            pushRemoveEventProcessor: userPushRemoveEventProcessor,
            updateEventProcessor: userUpdateEventProcessor
        )

        let teamEventProcessor = TeamEventProcessor(
            deleteEventProcessor: teamDeleteEventProcessor,
            memberLeaveEventProcessor: teamMemberLeaveEventProcessor,
            memberUpdateEventProcessor: teamMemberUpdateEventProcessor,
            createEventProcessor: teamCreateEventProcessor
        )

        let meetingEventProcessor = MeetingEventProcessor(
            createEventProcessor: meetingCreateEventProcessor,
            deleteEventProcessor: meetingDeleteEventProcessor,
            updateEventProcessor: meetingUpdateEventProcessor
        )

        return UpdateEventProcessor(
            conversationEventProcessor: conversationEventProcessor,
            featureConfigEventProcessor: featureConfigEventProcessor,
            federationEventProcessor: federationEventProcessor,
            userEventProcessor: userEventProcessor,
            teamEventProcessor: teamEventProcessor,
            meetingEventProcessor: meetingEventProcessor
        )
    }()

    // MARK: - Use cases

    private lazy var calculateSupportedProtocolsUseCase = CalculateSupportedProtocolsUseCase(
        featureConfigRepository: featureConfigRepository,
        userClientsLocalStore: userClientsLocalStore,
        userLocalStore: userLocalStore
    )

    private lazy var pushSupportedProtocolsUseCase = PushSupportedProtocolsUseCase(
        pushSupportedProtocolsSync: pushSupportedProtocolsSync,
        calculateSupportedProtocolsUseCase: calculateSupportedProtocolsUseCase
    )

    public func createGroupConversationUseCase() -> some CreateGroupConversationUseCaseProtocol {
        CreateGroupConversationUseCase(
            api: conversationsAPI,
            store: conversationLocalStore,
            mlsService: mlsService,
            context: syncContext,
            localDomain: backendMetadata.domain,
            isFederationEnabled: backendMetadata.isFederationEnabled,
            isMLSEnabled: isMLSEnabled
        )
    }

    public func createChannelUseCase() -> some CreateChannelUseCaseProtocol {
        CreateChannelUseCase(
            api: conversationsAPI,
            store: conversationLocalStore,
            mlsService: mlsService,
            context: syncContext,
            localDomain: backendMetadata.domain,
            isFederationEnabled: backendMetadata.isFederationEnabled
        )
    }

    public func clearConversationContentUseCase(conversationID: WireDataModel
        .QualifiedID) -> ClearConversationContentUseCaseProtocol {
        ClearConversationContentUseCase(
            conversationID: conversationID,
            syncContext: syncContext
        )
    }

    /// Debug-only: simulates receiving a `conversation.adminless-reminder` backend event, routing it through
    /// the same `conversationEventProcessor` a real incoming event would use, so it can be verified without
    /// waiting on the backend to actually send one.
    public func debugSimulateAdminlessReminderEvent(
        conversationID: WireDataModel.QualifiedID,
        scheduledDeletionDate: Date
    ) async throws {
        let event = ConversationAdminlessReminderEvent(
            conversationID: WireNetwork.ConversationID(id: conversationID.uuid, domain: conversationID.domain),
            senderID: WireNetwork.UserID(id: selfUserID, domain: backendMetadata.domain),
            timestamp: Date(),
            scheduledDeletionDate: scheduledDeletionDate
        )

        try await conversationEventProcessor.processEvent(.adminlessReminder(event))
        try await databaseSaver.save()
    }

    // MARK: - Other

    public private(set) lazy var conversationProtobufMessageProcessor = ConversationProtobufMessageProcessor(
        messageLocalStore: messageLocalStore,
        conversationLocalStore: conversationLocalStore,
        userLocalStore: userLocalStore
    )

    public private(set) lazy var oneOnOneResolver = OneOnOneResolver(
        context: syncContext,
        userLocalStore: userLocalStore,
        conversationLocalStore: conversationLocalStore,
        pullMLSOneOnOneSync: pullMLSOneOnOneSync,
        mlsProvider: mlsProvider,
        backgroundTaskExecuter: backgroundTaskExecuter
    )

    private lazy var mlsProvider = MLSProvider(
        service: mlsService,
        isMLSEnabled: isMLSEnabled
    )

    private lazy var resetMLSConversationLockRepository = ResetMLSConversationLockRepository(
        userID: selfUserID
    )

    public lazy var repairFaultyRemovalKeysUsecase = RepairRemovalKeysUseCase(
        faultyMLSRemovalKeysByDomain: faultyMLSRemovalKeysByDomain,
        context: syncContext,
        mlsService: mlsService,
        conversationsAPI: conversationsAPI,
        conversationLocalStore: conversationLocalStore,
        initiateResetUseCase: initiateResetMLSConversationUseCase
    )

    public lazy var initiateResetMLSConversationUseCase = InitiateResetMLSConversationUseCase(
        api: mlsAPI,
        mlsService: mlsService,
        conversationLocalStore: conversationLocalStore,
        conversationRepository: conversationRepository,
        lockRepository: resetMLSConversationLockRepository,
        selfDomain: backendMetadata.domain
    )

    public lazy var mlsTransport: any WireCoreCryptoUniffi.MlsTransport = MLSTransportImpl(
        mlsAPI: mlsAPI,
        conversationEventProcessor: conversationEventProcessor
    )

    public lazy var workAgent: WorkAgent = .init(scheduler: PriorityOrderWorkItemScheduler())

    public lazy var conversationUpdatesGenerator: IncrementalGeneratorProtocol = ConversationUpdatesGenerator(
        repository: conversationRepository,
        context: syncContext,
        onConversationUpdated: { [weak self] workItem in

            self?.workAgent.submitItem(workItem)
        }
    )

    public lazy var commitPendingProposalsGenerator: LiveGeneratorProtocol = CommitPendingProposalsGenerator(
        repository: conversationRepository,
        mlsService: mlsService,
        context: syncContext,
        isMLSGroupBroken: { [weak self] groupID in
            self?.isMLSGroupBroken(groupID: groupID) == true
        },
        onCommitPendingProposals: { [weak self] workItem in

            self?.workAgent.submitItem(workItem)
        }
    )

    public lazy var invalidMLSGroupGenerator: IncrementalGeneratorProtocol = InvalidMLSGroupGenerator(
        context: syncContext,
        mlsService: mlsService,
        conversationLocalStore: conversationLocalStore,
        onInvalidMLSGroup: { [weak self] workItem in

            self?.workAgent.submitItem(workItem)
        }
    )

    public lazy var generatorsDirectory = GeneratorsDirectory(
        generators: [
            conversationUpdatesGenerator,
            commitPendingProposalsGenerator,
            invalidMLSGroupGenerator
        ],
        syncStatePublisher: syncStateSubject.eraseToAnyPublisher()
    )

    private func isMLSGroupBroken(groupID: MLSGroupID) -> Bool {
        let brokenGroupIds = journal[.brokenMLSGroupIDs]
        return brokenGroupIds.contains(groupID.description)
    }

    public lazy var repairFaultyMLSRemovalKeysGenerator = RepairFaultyMLSRemovalKeysGenerator(
        journal: journal,
        repairUseCase: repairFaultyRemovalKeysUsecase,
        workAgent: workAgent
    )

    public func setupLiveMLSBrokenGroups() -> AnyCancellable {
        liveBrokenGroupSubject.sink { [weak self]  liveMLSBrokenGroups in
            guard let self else { return }
            WireLogger.mls.debug("detected during live sync \(liveMLSBrokenGroups.count) broken MLS groups")
            let item = RepairBrokenMLSGroupsItem(repairAgent: mlsGroupRepairAgent)
            Task {
                await self.workAgent.submitItem(item)
            }
        }
    }
}

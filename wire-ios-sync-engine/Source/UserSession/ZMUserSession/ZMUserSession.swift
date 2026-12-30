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
import WireCoreCrypto
import WireDataModel
import WireDomain
public import WireFoundation
import WireLogging
import WireNetwork
import WireRequestStrategy
import WireSystem

protocol UserSessionDelegate: AnyObject, UserSessionAppLockDelegate, UserSessionEncryptionAtRestDelegate,
    UserSessionLogoutDelegate, UserSessionSelfUserClientDelegate {

    func userSessionDidDiscoverBuildIsBlacklisted()

}

enum ZMUserSessionError: Error {
    case selfClientNotReady
}

@objc
public final class ZMOperationLoopTeardownLogging: NSObject {

    @objc
    public static func warnAboutPendingWork() {
        WireLogger.sync.warn("Operation loop teardown is still waiting for pending blocks", attributes: .safePublic)
    }
}

@objcMembers
public final class ZMUserSession: NSObject {

    // MARK: Properties

    private let currentAppVersion: String
    private let currentBuildNumber: String
    public private(set) var isBuildBlacklisted = false
    private var tokens: [Any] = []
    /// True as soon as teardown starts, so callers stop submitting work while shutdown drains.
    public var isTornDown: Bool {
        tearDownLock.withLock { hasStartedTearDown }
    }

    private var hasStartedTearDown = false
    private var hasCompletedTearDown = false
    private let tearDownLock = NSLock()
    private var tearDownCompletions: [() -> Void] = []

    private(set) var isNetworkOnline = true
    private var syncStateCancellable: AnyCancellable?
    private var meetingReminderContentRefreshTask: Task<Void, Never>?

    /// Set when pending MLS conversation recovery stopped because the app was not active.
    ///
    /// Foregrounding resumes the sync while the app is still `.inactive`, so a quick sync can
    /// finish before `didBecomeActive`. Without this flag the skipped recovery would only be
    /// retried after the next sync, e.g. a cold start, leaving newly joined channels unjoined
    /// (WPB-28035). It is resumed in `resumeDeferredPendingConversationRecovery()`.
    @MainActor private var isPendingConversationRecoveryDeferred = false

    public private(set) var coreDataStack: CoreDataStack!

    let application: ZMApplication
    let flowManager: FlowManagerType
    private(set) var mediaManager: MediaManagerType
    public private(set) var transportSession: TransportSessionType
    let storedDidSaveNotifications: ContextDidSaveNotificationPersistence
    let userExpirationObserver: UserExpirationObserver
    private(set) var strategyDirectory: StrategyDirectoryProtocol?
    private(set) var syncStrategy: ZMSyncStrategy?
    private(set) var operationLoop: ZMOperationLoop?
    private(set) var notificationDispatcher: NotificationDispatcher
    private(set) var localNotificationDispatcher: LocalNotificationDispatcher?
    let applicationStatusDirectory: ApplicationStatusDirectory
    private(set) var callStateObserver: CallStateObserver?
    var messageReplyObserver: ManagedObjectContextChangeObserver?
    var likeMesssageObserver: ManagedObjectContextChangeObserver?
    private(set) var urlActionProcessors: [URLActionProcessor]?
    let debugCommands: [String: DebugCommand]

    var recurringActionService: any RecurringActionServiceInterface

    private(set) var coreCryptoProvider: CoreCryptoProviderProtocol
    private(set) var userId: UUID
    let proteusService: ProteusServiceInterface
    private(set) var mlsService: MLSServiceInterface
    let proteusToMLSMigrationCoordinator: ProteusToMLSMigrationCoordinating

    public lazy var featureRepository = LegacyFeatureRepository(context: syncContext)

    let earService: EARServiceInterface

    public private(set) weak var analyticsEventTracker: (any AnalyticsEventTrackerProtocol)?
    private var pendingAnalyticsEvents = [AnalyticsEvent]()

    public internal(set) var appLockController: AppLockType
    private let contextStorage: LAContextStorable

    public let e2eiActivationDateRepository: E2EIActivationDateRepositoryProtocol

    let lastEventIDRepository: LastEventIDRepositoryInterface
    var conversationEventProcessor: ConversationEventProcessor!

    var syncAgent: SyncAgent?

    public var hasCompletedInitialSync: Bool {
        !journal[.isInitialSyncRequired]
    }

    public var topConversationsDirectory: TopConversationsDirectory

    public internal(set) var mlsGroupVerification: (any MLSGroupVerificationProtocol)?

    let analyiticsLogger: WireLogger
    let journal: Journal

    // MARK: Computed Properties

    public var isBackendMLSEnabled: Bool {
        journal[.isBackendMLSEnabled]
    }

    var isPerformingSync = true {
        willSet {
            notificationDispatcher.operationMode = newValue ? .economical : .normal
        }
    }

    public var fileSharingFeature: Feature.FileSharing {
        let featureRepository = LegacyFeatureRepository(context: coreDataStack.viewContext)
        return featureRepository.fetchFileSharing()
    }

    public var selfDeletingMessagesFeature: Feature.SelfDeletingMessages {
        let featureRepository = LegacyFeatureRepository(context: coreDataStack.viewContext)
        return featureRepository.fetchSelfDeletingMessages()
    }

    public var conversationGuestLinksFeature: Feature.ConversationGuestLinks {
        let featureRepository = LegacyFeatureRepository(context: coreDataStack.viewContext)
        return featureRepository.fetchConversationGuestLinks()
    }

    public var classifiedDomainsFeature: Feature.ClassifiedDomains {
        let featureRepository = LegacyFeatureRepository(context: coreDataStack.viewContext)
        return featureRepository.fetchClassifiedDomains()
    }

    public var e2eiFeature: Feature.E2EI {
        let featureRepository = LegacyFeatureRepository(context: coreDataStack.viewContext)
        return featureRepository.fetchE2EI()
    }

    public var mlsFeature: Feature.MLS {
        let featureRepository = LegacyFeatureRepository(context: coreDataStack.viewContext)
        return featureRepository.fetchMLS()
    }

    public var channelsFeature: Feature.Channels {
        let featureRepository = LegacyFeatureRepository(context: coreDataStack.viewContext)
        return featureRepository.fetchChannels()
    }

    public var wireDriveFeature: Feature.Cells {
        let featureRepository = LegacyFeatureRepository(context: coreDataStack.viewContext)
        return featureRepository.fetchCells()
    }

    public var wireDriveBackendURL: URL? {
        let featureRepository = LegacyFeatureRepository(context: coreDataStack.viewContext)
        return featureRepository.fetchCellsInternal()?.config.backend.url
    }

    public var isWireDriveEnabled: Bool {
        let isFeatureEnabled = wireDriveFeature.status == .enabled
        let hasBackendURL = wireDriveBackendURL != nil

        return isFeatureEnabled && hasBackendURL
    }

    public var isMeetingsEnabled: Bool {
        let feature = Feature.fetch(name: .meetings, context: coreDataStack.viewContext)
        return feature?.status == .enabled
    }

    public var isMeetingsPremiumEnabled: Bool {
        let feature = Feature.fetch(name: .meetingsPremium, context: coreDataStack.viewContext)
        return feature?.status == .enabled
    }

    public var conferenceCallingFeature: Feature.ConferenceCalling {
        let featureRepository = LegacyFeatureRepository(context: coreDataStack.viewContext)
        return featureRepository.fetchConferenceCalling()
    }

    public var isEnterpriseUser: Bool {
        conferenceCallingFeature.status == .enabled || DeveloperFlag.channelsHistory.isOn
    }

    public var gracePeriodEndDate: Date? {
        guard
            e2eiFeature.isEnabled,
            let e2eiActivatedAt = e2eiActivationDateRepository.e2eiActivatedAt
        else {
            return nil
        }

        let gracePeriod = TimeInterval(e2eiFeature.config.verificationExpiration)
        return e2eiActivatedAt.addingTimeInterval(gracePeriod)
    }

    public lazy var selfClientCertificateProvider: SelfClientCertificateProviderProtocol =
        SelfClientCertificateProvider(
            getE2eIdentityCertificatesUseCase: getE2eIdentityCertificates,
            context: syncContext,
            localDomain: resolvedBackendMetadata.domain
        )

    public lazy var snoozeCertificateEnrollmentUseCase: SnoozeCertificateEnrollmentUseCaseProtocol =
        SnoozeCertificateEnrollmentUseCase(
            featureRepository: featureRepository,
            featureRepositoryContext: syncContext,
            recurringActionService: recurringActionService,
            accountId: account.userIdentifier
        )

    public lazy var stopCertificateEnrollmentSnoozerUseCase: StopCertificateEnrollmentSnoozerUseCaseProtocol =
        StopCertificateEnrollmentSnoozerUseCase(
            recurringActionService: recurringActionService,
            accountId: account.userIdentifier
        )

    var cRLsChecker: CertificateRevocationListsChecker?

    // swiftlint:disable:next todo_requires_jira_link
    public var managedObjectContext: NSManagedObjectContext { // TODO: jacob we don't want this to be public
        coreDataStack.viewContext
    }

    // swiftlint:disable:next todo_requires_jira_link
    public var syncManagedObjectContext: NSManagedObjectContext { // TODO: jacob we don't want this to be public
        coreDataStack.syncContext
    }

    // swiftlint:disable:next todo_requires_jira_link
    public var sharedContainerURL: URL { // TODO: jacob we don't want this to be public
        coreDataStack.applicationContainer
    }

    // swiftlint:disable:next todo_requires_jira_link
    public var selfUserClient: WireDataModel.UserClient? { // TODO: jacob we don't want this to be public
        ZMUser.selfUser(in: managedObjectContext).selfClient()
    }

    public var userProfile: UserProfile {
        applicationStatusDirectory.userProfileUpdateStatus
    }

    public var userProfileImage: UserProfileImageUpdateProtocol {
        applicationStatusDirectory.userProfileImageUpdateStatus
    }

    public var conversationDirectory: ConversationDirectoryType {
        managedObjectContext.conversationListDirectory()
    }

    // To prevent too eagerly resolving all conversations.
    var didAlreadyResolveAllOneOnOnes = false

    private lazy var networkStateSubject: CurrentValueSubject<NetworkState, Never> = .init(networkState)

    public private(set) var networkState: NetworkState = .online {
        didSet {
            if oldValue != networkState {
                ZMNetworkAvailabilityChangeNotification.notify(
                    networkState: networkState,
                    notificationContext: managedObjectContext.notificationContext
                )
            }
            networkStateSubject.send(networkState)
        }
    }

    public var isNotificationContentHidden: Bool {
        get {
            guard let value = managedObjectContext
                .persistentStoreMetadata(
                    forKey: LocalNotificationDispatcher
                        .ZMShouldHideNotificationContentKey
                ) as? NSNumber else {
                return false
            }

            return value.boolValue
        }
        set {
            managedObjectContext.setPersistentStoreMetadata(
                NSNumber(value: newValue),
                key: LocalNotificationDispatcher.ZMShouldHideNotificationContentKey
            )
            if let clientSessionComponent {
                // Finish the previous refresh first so rapid privacy changes cannot restore an older title policy.
                let previousRefresh = meetingReminderContentRefreshTask
                meetingReminderContentRefreshTask = Task {
                    await previousRefresh?.value
                    await clientSessionComponent.refreshMeetingReminderContent(showMeetingTitle: !newValue)
                }
            }
        }
    }

    /// - Note: this is safe if coredataStack and proteus are ready
    public var getUserClientFingerprint: GetUserClientFingerprintUseCaseProtocol {
        GetUserClientFingerprintUseCase(
            syncContext: coreDataStack.syncContext,
            transportSession: transportSession,
            proteusService: proteusService,
            metadata: resolvedBackendMetadata
        )
    }

    public var resetProteusSession: ResetProteusSessionUseCaseProtocol {
        ResetProteusSessionUseCase(
            syncContext: coreDataStack.syncContext,
            proteusService: proteusService
        )
    }

    lazy var e2eiRepository: E2EIRepositoryInterface = {
        let acmeDiscoveryPath = e2eiFeature.config.acmeDiscoveryUrl ?? ""
        let acmeApi = AcmeAPI(acmeDiscoveryPath: acmeDiscoveryPath)

        return E2EIRepository(
            acmeApi: acmeApi,
            coreCryptoProvider: coreCryptoProvider,
        )
    }()

    public lazy var enrollE2EICertificate: EnrollE2EICertificateUseCaseProtocol = {
        let httpClient = HttpClientImpl(
            transportSession: transportSession,
            queue: syncContext
        )
        let apiProvider = APIProvider(httpClient: httpClient)
        let keyRotator = E2EIKeyPackageRotator(
            coreCryptoProvider: coreCryptoProvider,
            context: syncContext,
            featureRepository: featureRepository
        )

        return EnrollE2EICertificateUseCase(
            e2eiRepository: e2eiRepository,
            apiVersion: resolvedBackendMetadata.apiVersion,
            apiProvider: apiProvider,
            crlURLBuilder: CRLURLBuilder(
                shouldUseProxy: e2eiFeature.config.useProxyOnMobile ?? false,
                proxyURLString: e2eiFeature.config.crlProxy
            ),
            featureRepository: featureRepository,
            keyRotator: keyRotator,
            coreCryptoProvider: coreCryptoProvider,
            localDomain: resolvedBackendMetadata.domain,
            context: syncContext
        )
    }()

    public private(set) var lastE2EIUpdateDateRepository: LastE2EIdentityUpdateDateRepositoryInterface?

    public private(set) lazy var getIsE2eIdentityEnabled: GetIsE2EIdentityEnabledUseCaseProtocol =
        GetIsE2EIdentityEnabledUseCase(
            coreCryptoProvider: coreCryptoProvider,
            featureRespository: featureRepository
        )

    public private(set) lazy var getE2eIdentityCertificates: GetE2eIdentityCertificatesUseCaseProtocol =
        GetE2eIdentityCertificatesUseCase(
            coreCryptoProvider: coreCryptoProvider,
            syncContext: syncContext
        )

    @MainActor
    public private(set) lazy var isE2EICertificateEnrollmentRequired: IsE2EICertificateEnrollmentRequiredProtocol =
        IsE2EICertificateEnrollmentRequiredUseCase(
            isE2EIdentityEnabled: e2eiFeature.isEnabled,
            selfClientCertificateProvider: selfClientCertificateProvider,
            gracePeriodEndDate: gracePeriodEndDate
        )

    public lazy var removeUserClient: RemoveUserClientUseCaseProtocol? = {
        let httpClient = HttpClientImpl(
            transportSession: transportSession,
            queue: syncContext
        )
        let apiProvider = APIProvider(httpClient: httpClient)
        guard let apiVersion = resolvedBackendMetadata.apiVersion else {
            WireLogger.backend.warn("apiVersion not resolved")

            return nil
        }

        return RemoveUserClientUseCase(
            userClientAPI: apiProvider.userClientAPI(apiVersion: apiVersion),
            syncContext: syncContext
        )
    }()

    public lazy var changeUsername: ChangeUsernameUseCaseProtocol =
        ChangeUsernameUseCase(userProfile: applicationStatusDirectory.userProfileUpdateStatus)

    public var createGroupConversationUseCase: (some CreateGroupConversationUseCaseProtocol)? {
        clientSessionComponent?.createGroupConversationUseCase()
    }

    public var createChannelUseCase: (some CreateChannelUseCaseProtocol)? {
        clientSessionComponent?.createChannelUseCase()
    }

    private lazy var mlsClientManager = MLSClientManager(
        coreCryptoProvider: coreCryptoProvider,
        mlsService: mlsService
    )

    private lazy var checkBlacklistWorker: Worker? = .checkBlacklist(
        useCase: userSessionComponent.makeIsBuildBlacklistedUseCase(),
        onIsBuildBlacklisted: { [weak self] in
            guard let self else { return }

            isBuildBlacklisted = true
            delegate?.userSessionDidDiscoverBuildIsBlacklisted()
        }
    )

    private var updateBackendMetadataWorker: Worker?

    let logFilesProvider: LogFilesProviding

    // MARK: Dependency Injection

    let dependencies: UserSessionDependencies

    // MARK: Delegates

    weak var delegate: UserSessionDelegate?

    // swiftlint:disable:next todo_requires_jira_link
    // TODO: remove this property and move functionality to separate protocols under UserSessionDelegate
    public weak var sessionManager: SessionManagerType?

    var callStateObserverToken: AnyObject?

    private(set) var userSessionComponent: UserSessionComponent!
    public private(set) var clientSessionComponent: ClientSessionComponent?

    private let backgroundTaskExecuter: any BackgroundTaskExecuter

    private let networkReachability = NetworkReachability()
    private var networkInterfaceSwitchCancellable: AnyCancellable?
    private var isNetworkReachableCancellable: AnyCancellable?
    private var liveMLSBrokenGroupsCancellable: AnyCancellable?
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Initialize

    init(
        userId: UUID,
        restNetworkService: NetworkService,
        websocketNetworkService: NetworkService,
        blacklistNetworkService: NetworkService,
        backendMetadata: ResolvedBackendMetadata,
        transportSession: any TransportSessionType,
        mediaManager: any MediaManagerType,
        flowManager: any FlowManagerType,
        application: ZMApplication,
        currentAppVersion: String,
        currentBuildNumber: String,
        coreDataStack: CoreDataStack,
        earService: any EARServiceInterface,
        mlsService: any MLSServiceInterface,
        proteusToMLSMigrationCoordinator: any ProteusToMLSMigrationCoordinating,
        sharedUserDefaults: UserDefaults,
        sharedContainerURL: URL,
        appLock: any AppLockType,
        coreCryptoProvider: any CoreCryptoProviderProtocol,
        lastEventIDRepository: any LastEventIDRepositoryInterface,
        lastE2EIUpdateDateRepository: any LastE2EIdentityUpdateDateRepositoryInterface,
        e2eiActivationDateRepository: any E2EIActivationDateRepositoryProtocol,
        applicationStatusDirectory: ApplicationStatusDirectory,
        contextStorage: LAContextStorable,
        recurringActionService: any RecurringActionServiceInterface,
        dependencies: UserSessionDependencies,
        journal: Journal,
        logFilesProvider: LogFilesProviding,
        cookieStorage: any WireNetwork.CookieStorageProtocol,
        faultyMLSRemovalKeysByDomain: [String: [String]],
        updateBackendMetadataUseCase: any UpdateBackendMetadataUseCaseProtocol,
        backgroundTaskExecuter: any BackgroundTaskExecuter
    ) {
        self.application = application
        self.backgroundTaskExecuter = backgroundTaskExecuter
        self.currentAppVersion = currentAppVersion
        self.currentBuildNumber = currentBuildNumber
        self.flowManager = flowManager
        self.mediaManager = mediaManager
        self.coreDataStack = coreDataStack
        self.transportSession = transportSession
        self.notificationDispatcher = NotificationDispatcher(managedObjectContext: coreDataStack.viewContext)
        self.storedDidSaveNotifications = ContextDidSaveNotificationPersistence(
            accountContainer: coreDataStack.accountContainer
        )
        self.userExpirationObserver = UserExpirationObserver(managedObjectContext: coreDataStack.viewContext)
        self.topConversationsDirectory = TopConversationsDirectory(managedObjectContext: coreDataStack.viewContext)
        self.debugCommands = ZMUserSession.initDebugCommands()
        self.appLockController = appLock
        self.coreCryptoProvider = coreCryptoProvider
        self.lastEventIDRepository = lastEventIDRepository
        self.userId = userId
        self.lastE2EIUpdateDateRepository = lastE2EIUpdateDateRepository
        self.e2eiActivationDateRepository = e2eiActivationDateRepository
        self.applicationStatusDirectory = applicationStatusDirectory
        self.earService = earService
        self.mlsService = mlsService
        self.proteusService = ProteusService(coreCryptoProvider: coreCryptoProvider)
        self.proteusToMLSMigrationCoordinator = proteusToMLSMigrationCoordinator
        self.contextStorage = contextStorage
        self.recurringActionService = recurringActionService
        self.dependencies = dependencies
        self.analyiticsLogger = .analytics
        self.journal = journal
        self.logFilesProvider = logFilesProvider
        self.updateBackendMetadataWorker = .updateBackendMetadata(useCase: updateBackendMetadataUseCase)

        super.init()

        observeNetworkInterfaceSwitch()

        self.userSessionComponent = UserSessionComponent(
            currentBuildNumber: currentBuildNumber,
            selfUserID: userId,
            cookieStorage: cookieStorage,
            restNetworkService: restNetworkService,
            websocketNetworkService: websocketNetworkService,
            blacklistNetworkService: blacklistNetworkService,
            backendMetaData: backendMetadata,
            isMLSEnabled: isBackendMLSEnabled,
            sharedUserDefaults: sharedUserDefaults,
            sharedContainerURL: sharedContainerURL,
            syncContext: coreDataStack.syncContext,
            eventContext: coreDataStack.eventContext,
            earService: earService,
            mlsService: mlsService,
            mlsDecryptionService: mlsService,
            proteusService: proteusService,
            coreCryptoProvider: coreCryptoProvider,
            faultyMLSRemovalKeysByDomain: faultyMLSRemovalKeysByDomain,
            backgroundTaskExecuter: backgroundTaskExecuter
        )

        self.conversationEventProcessor = ConversationEventProcessor(
            context: coreDataStack.syncContext,
            localDomain: resolvedBackendMetadata.domain,
            isFederationEnabled: resolvedBackendMetadata.isFederationEnabled
        )
    }

    func trackAppOpenAnalyticEventWhenAppBecomesActive() {
        analyticsEventTracker?.trackEvent(.App.open)
    }

    func setup(
        apiVersion: WireNetwork.APIVersion?,
        strategyDirectory: (any StrategyDirectoryProtocol)?,
        syncStrategy: ZMSyncStrategy?,
        operationLoop: ZMOperationLoop?,
        configuration: Configuration,
        isDeveloperModeEnabled: Bool
    ) {
        coreDataStack.linkCaches(dependencies.caches)

        // As we move the flag value from CoreData to UserDefaults, we set an initial value
        earService.setInitialEARFlagValue(viewContext.encryptMessagesAtRest)
        earService.delegate = self
        appLockController.delegate = self
        applicationStatusDirectory.clientRegistrationStatus.registrationStatusDelegate = self

        syncManagedObjectContext.performGroupedAndWait { [self] in
            localNotificationDispatcher = LocalNotificationDispatcher(in: coreDataStack.syncContext)
            configureTransportSession()

            self.strategyDirectory = strategyDirectory ?? createStrategyDirectory()
            self.syncStrategy = syncStrategy ?? createSyncStrategy()
            self.operationLoop = operationLoop ?? createOperationLoop(
                apiVersion: apiVersion,
                isDeveloperModeEnabled: isDeveloperModeEnabled
            )

            urlActionProcessors = createURLActionProcessors()
            callStateObserver = CallStateObserver(
                localNotificationDispatcher: localNotificationDispatcher!,
                contextProvider: self,
                callNotificationStyleProvider: self
            )

            // FIXME: [WPB-5827] inject instead of storing on context - [jacob]
            syncManagedObjectContext.proteusService = proteusService
            syncManagedObjectContext.mlsService = mlsService
        }

        setupMLSGroupVerification()
        setupCertificateRevocationLists()

        registerForCalculateBadgeCountNotification()
        registerForBackgroundNotifications()

        enableBackgroundFetch()
        observeChangesOnShareExtension()
        startEphemeralTimers()
        restoreDebugCommandsState()
        configureRecurringActions()

        if let selfUserClient {
            WireLogger.authentication.setClientID(selfUserClient.safeRemoteIdentifier.safeForLoggingDescription)

            // Create and perform sync if there is a self client.
            if let selfClientID = selfUserClient.remoteIdentifier {
                setUpSyncAgent(clientID: selfClientID, isNewClient: false)
            }
        }
    }

    func setUpSyncAgent(clientID: String, isNewClient: Bool) {
        let clientSessionComponent = userSessionComponent.clientSessionComponent(
            clientID: clientID,
            completionHandlers: .init(
                onProcessedCallEvent: { [weak self] in self?.onProcessedCallEvent(callEventInfo: $0) },
                onMeetingNotification: { [weak self] in await self?.handleMeetingNotification($0) },
                isApplicationActive: { [weak self] in
                    guard let application = self?.application else { return false }
                    return await MainActor.run { application.applicationState == .active }
                },
                onSelfClientInvalidated: { [weak self] in await self?.onSelfClientInvalidated() },
                onAuthenticationFailure: { [weak self] in self?.onAuthenticationFailure() },
                onProcessedTypingUsers: { [weak self] in self?.onProcessedTypingUsers(typingUsersInfo: $0) }
            )
        )
        self.clientSessionComponent = clientSessionComponent
        liveMLSBrokenGroupsCancellable = clientSessionComponent.setupLiveMLSBrokenGroups()

        if let syncStateSubject = self.clientSessionComponent?.syncStateSubject {
            observeSyncStateForAVS(syncStateSubject: syncStateSubject)
        }

        let httpClient = HttpClientImpl(
            transportSession: transportSession,
            queue: syncContext
        )
        let apiProvider = APIProvider(httpClient: httpClient)

        if let apiVersion = resolvedBackendMetadata.apiVersion,
           let e2eiAPI = apiProvider.e2eIAPI(apiVersion: apiVersion) {

            let e2eiConfig = coreDataStack.viewContext.performAndWait {
                e2eiFeature.config
            }

            let hooks = PKIEnvironmentTransport(
                selfClientId: clientID,
                e2eiApi: e2eiAPI,
                crlURLbuilder: CRLURLBuilder(
                    shouldUseProxy: e2eiConfig.useProxyOnMobile ?? false,
                    proxyURLString: e2eiConfig.crlProxy
                ),
                oauthAuthenticate: nil
            )

            coreCryptoProvider.registerPkiEnvironmentHooks(hooks)
        }

        observeE2EIActivationDate()

        coreCryptoProvider.registerMlsTransport(clientSessionComponent.mlsTransport)

        let syncAgent = SyncAgent(
            journal: journal,
            coreCryptoProvider: coreCryptoProvider,
            initialSyncProvider: clientSessionComponent,
            incrementalSyncProvider: clientSessionComponent,
            featureConfigRepository: clientSessionComponent.featureConfigRepository,
            syncStateSubject: clientSessionComponent.syncStateSubject,
            pushChannelCoordinator: clientSessionComponent.mainAppPushChannelCoordinator,
            networkStatePublisher: networkStateSubject.eraseToAnyPublisher(),
            backgroundTaskExecuter: backgroundTaskExecuter
        )

        self.syncAgent = syncAgent
        syncAgent.delegate = self

        mlsService.setResetBrokenMLSConversationDelegate(clientSessionComponent.initiateResetMLSConversationUseCase)

        // Finish setting up the final strategies.
        if
            let strategyDirectory = strategyDirectory as? StrategyDirectory,
            let localNotificationDispatcher {
            let incrementalSyncObserver = IncrementalSyncObserver(
                syncAgent: syncAgent,
                notificationContext: notificationContext
            )

            // TODO: [WPB-22986] Remove logging - added this logging temporarily to investigate a hang.
            WireLogger.session.measureTime(
                label: "make client strategies",
                durationKey: .timeInterval,
                attributes: [.isNewClient: isNewClient]
            ) {
                strategyDirectory.makeClientRelatedStrategies(
                    applicationStatusDirectory: applicationStatusDirectory,
                    syncContext: syncContext,
                    transportSession: transportSession,
                    pushMessageHandler: localNotificationDispatcher,
                    flowManager: flowManager,
                    incrementalSyncObserver: incrementalSyncObserver,
                    initiateResetMLSConversationUseCase: clientSessionComponent.initiateResetMLSConversationUseCase,
                    metadata: resolvedBackendMetadata,
                    backgroundTaskExecuter: backgroundTaskExecuter
                )
            }
            syncStrategy?.updateClientContextChangeTrackers()
        }
    }

    public func start() async {
        operationLoop?.resumeEnqueuing()

        await syncContext.perform {
            self.applicationStatusDirectory.clientRegistrationStatus.prepareForClientRegistration()
            self.applicationStatusDirectory.clientUpdateStatus.determineInitialClientStatus()
            self.applicationStatusDirectory.clientRegistrationStatus.determineInitialRegistrationStatus()

            // Proactively keep the self user in sync, which helps add resilience
            // in cases where the self client may otherwise only have limited
            // one time opportunities to discover important changes.
            let selfUser = ZMUser.selfUser(in: self.syncContext)
            selfUser.needsToBeUpdatedFromBackend = true
        }

        RequestAvailableNotification.notifyNewRequestsAvailable(self)

        // Proactively ensure we clean up invalid connection state.
        do {
            let connectionValidator = ConnectionValidator(context: syncContext)
            try await connectionValidator.cleanUpAllInvalidConnections()
        } catch {
            WireLogger.session.error("failed to clean up invalid connections: \(String(describing: error))")
        }

        await startWorkAgentAndGenerators()
        checkBlacklistWorker?.start()
        updateBackendMetadataWorker?.start()
    }

    private func startWorkAgentAndGenerators() async {
        guard let clientSessionComponent else {
            WireLogger.session.warn(
                "no client session component, skipping startWorkAgentAndGenerators",
                attributes: .safePublic
            )
            return
        }

        WireLogger.session.info("start work agent and generators", attributes: .safePublic)

        await clientSessionComponent.workAgent.setAutoStartEnabled(true)
        await clientSessionComponent.workAgent.start()
        clientSessionComponent.generatorsDirectory.observeSyncState()
        clientSessionComponent.syncStateSubject.sink { [weak clientSessionComponent] state in
            if state == .suspended {
                Task {
                    // clear all items, those will be regenerated when sync is resumed
                    await clientSessionComponent?.workAgent.clearSchedulerQueue()
                }
            }
        }.store(in: &cancellables)
        // Initialize the generator to enqueue repair work item if needed
        clientSessionComponent.repairFaultyMLSRemovalKeysGenerator.submitWorkItemIfNeeded()
    }

    public func migrateToConsumableNotificationsIfNeeded() async throws {
        guard let clientSessionComponent else {
            throw ZMUserSessionError.selfClientNotReady
        }

        guard !journal[.isConsumableNotificationsEnabled] else { return }

        let migrator = clientSessionComponent.consumableNotificationsMigrator()
        do {
            try await migrator.migrate()
        } catch ConsumableNotificationsMigrator.Failure.apiVersionTooLow,
              ConsumableNotificationsMigrator.Failure.featureConfigNotEnabled {
            // ignore error
            WireLogger.session.info("skipping migration to consumable-notifications")
        } catch {
            WireLogger.session.error(
                "failed to migrate to consumable-notifications: \(String(describing: error))",
                attributes: .safePublic
            )
        }
    }

    // MARK: - Deinitalize

    deinit {
        userSessionComponent = nil
        syncStateCancellable?.cancel()
        syncStateCancellable = nil
        require(hasCompletedTearDown, "tearDown must complete before the ZMUserSession is deallocated")
    }

    public func tearDown() {
        tearDown(completion: {})
    }

    /// Tears down the session. `completion` is called once the session is completely torn down, i.e. after
    /// pending work has been drained and the core data stack is closed, so it's safe to delete the account data.
    public func tearDown(completion: @escaping () -> Void) {
        var isAlreadyTornDown = false
        let shouldStart = tearDownLock.withLock { () -> Bool in
            if hasCompletedTearDown {
                isAlreadyTornDown = true
                return false
            }
            tearDownCompletions.append(completion)
            guard !hasStartedTearDown else { return false }
            hasStartedTearDown = true
            return true
        }
        guard shouldStart else {
            if isAlreadyTornDown { completion() }
            return
        }

        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, !tearDownLock.withLock({ self.hasCompletedTearDown }) else { return }
            WireLogger.sync.warn("Session teardown is still waiting for pending work", attributes: .safePublic)
        }

        #if DEBUG && targetEnvironment(simulator)
            // TEMP: print thread stacks while teardown is stuck.
            for delay in [6.0, 35.0] {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, !tearDownLock.withLock({ self.hasCompletedTearDown }) else { return }
                    Self.printThreadSample()
                }
            }
        #endif

        syncStateCancellable?.cancel()
        syncStateCancellable = nil
        notificationContext.cancelPendingEntityActions()
        let workAgentStopTask = Task { [clientSessionComponent] in
            await clientSessionComponent?.workAgent.stopAndWait()
            await clientSessionComponent?.workAgent.clearSchedulerQueue()
        }
        tearDownMLSGroupVerification()

        tokens.removeAll()
        application.unregisterObserverForStateChange(self)
        callStateObserver = nil

        // Clear delegates to break retain cycles
        earService.delegate = nil
        appLockController.delegate = nil
        applicationStatusDirectory.clientRegistrationStatus.registrationStatusDelegate = nil

        // Pending messages waiting for the network must stop before the contexts are closed below.
        strategyDirectory?.cancelPendingSends()
        let syncAgentStopTask = syncAgent?.tearDown()
        syncAgent = nil
        syncStrategy?.tearDown()
        syncStrategy = nil
        // The transport session must be torn down before the operation loop: pending request completion
        // handlers are grouped blocks on the sync context, and the operation loop waits for the sync context's
        // dispatch group to be empty. Tearing the transport session down also makes sure the account's background
        // `NSURLSession` doesn't stay alive. After logging in again, a new session with the same identifier is
        // created, and iOS delivers the completion of its background downloads to the leaked one, which doesn't
        // know the request, so the response is silently dropped.
        transportSession.tearDown()

        let loop = operationLoop
        operationLoop = nil
        // Resolved here, on the caller's queue as before, since it accesses a managed object context's user info.
        let callCenterToTearDown = callCenter

        let finishTearDown: @Sendable () -> Void = { [self] in
            // Don't close the stores before the work that was in flight has finished using them.
            Task {
                await workAgentStopTask.value
                await syncAgentStopTask?.value
                syncManagedObjectContext.performGroupedBlock { [self] in
                    completeTearDown(callCenter: callCenterToTearDown)
                }
            }
        }

        if let loop {
            loop.tearDown(completion: finishTearDown)
        } else {
            finishTearDown()
        }
    }

    #if DEBUG && targetEnvironment(simulator)
        private static func printThreadSample() {
            let path = NSTemporaryDirectory() + "teardown-sample-\(UUID().uuidString).txt"
            let arguments = ["/usr/bin/sample", "\(getpid())", "1", "-file", path]
            var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
            defer { argv.forEach { free($0) } }

            var pid = pid_t()
            let status = posix_spawn(&pid, arguments[0], nil, nil, &argv, nil)
            guard status == 0 else {
                print("TEMP sample: could not start, error \(status)")
                return
            }
            waitpid(pid, nil, 0)
            print((try? String(contentsOfFile: path, encoding: .utf8)) ?? "TEMP sample: no output")
        }
    #endif

    private func completeTearDown(callCenter: WireCallCenterV3?) {
        notificationDispatcher.tearDown()
        callCenter?.tearDown()
        coreDataStack.close()
        WireLogger.sync.info("TEMP teardown: core data closed", attributes: .safePublic)
        contextStorage.clear()
        checkBlacklistWorker = nil
        updateBackendMetadataWorker = nil

        // Note: strategyDirectory, legacyUpdateEventProcessor, and urlActionProcessors
        // are left to be cleaned up when ZMUserSession is deallocated to avoid
        // triggering strategy teardowns while async operations may still be running.

        NotificationCenter.default.removeObserver(self)
        WireLogger.authentication.clearClientID()

        let completions = tearDownLock.withLock { () -> [() -> Void] in
            hasCompletedTearDown = true
            let completions = tearDownCompletions
            tearDownCompletions.removeAll()
            return completions
        }
        WireLogger.sync.info("TEMP teardown: finished, completions: \(completions.count)", attributes: .safePublic)
        completions.forEach { $0() }
    }

    // MARK: - Methods

    public func makeAppVersionMigrationService() -> AppVersionMigrationService {
        let allMigrations = makeAppVersionMigrations()

        return AppVersionMigrationService(
            journal: journal,
            currentVersion: SemanticVersion(stringLiteral: currentAppVersion),
            allMigrations: allMigrations
        )
    }

    private func configureTransportSession() {
        transportSession.setNetworkStateDelegate(self)
        transportSession.setAccessTokenRenewalFailureHandler { [weak self] response in
            self?.transportSessionAccessTokenDidFail(response: response)
        }
        transportSession.setAccessTokenRenewalSuccessHandler { [weak self]  _, _ in
            self?.transportSessionAccessTokenDidSucceed()
        }
    }

    private func createStrategyDirectory() -> StrategyDirectoryProtocol {
        StrategyDirectory(
            contextProvider: coreDataStack,
            applicationStatusDirectory: applicationStatusDirectory,
            pushMessageHandler: localNotificationDispatcher!,
            flowManager: flowManager,
            localNotificationDispatcher: localNotificationDispatcher!,
            transportSession: transportSession,
            proteusService: proteusService,
            mlsService: mlsService,
            coreCryptoProvider: coreCryptoProvider,
            searchUsersCache: dependencies.caches.searchUsers,
            metadata: resolvedBackendMetadata
        )
    }

    private func createURLActionProcessors() -> [URLActionProcessor] {
        [
            DeepLinkURLActionProcessor(
                contextProvider: coreDataStack,
                transportSession: transportSession,
                eventProcessor: conversationEventProcessor,
                metadata: resolvedBackendMetadata,
                joinMeeting: { [weak self] domain, key, code, password in
                    guard let self, let clientSessionComponent else {
                        throw ConversationJoinError.unknown
                    }
                    return try await clientSessionComponent.joinMeeting(
                        domain: domain,
                        key: key,
                        code: code,
                        password: password
                    )
                }
            ),
            ConnectToBotURLActionProcessor(
                contextProvider: coreDataStack,
                transportSession: transportSession,
                eventProcessor: conversationEventProcessor,
                searchUsersCache: dependencies.caches.searchUsers,
                metadata: resolvedBackendMetadata
            )
        ]
    }

    private func createSyncStrategy() -> ZMSyncStrategy {
        ZMSyncStrategy(
            contextProvider: coreDataStack,
            notificationsDispatcher: notificationDispatcher,
            operationStatus: applicationStatusDirectory.operationStatus,
            application: application,
            strategyDirectory: strategyDirectory!
        )
    }

    private func createOperationLoop(
        apiVersion: WireNetwork.APIVersion?,
        isDeveloperModeEnabled: Bool
    ) -> ZMOperationLoop {
        ZMOperationLoop(
            transportSession: transportSession,
            requestStrategy: syncStrategy,
            operationStatus: applicationStatusDirectory.operationStatus,
            uiMOC: managedObjectContext,
            syncMOC: syncManagedObjectContext,
            isDeveloperModeEnabled: isDeveloperModeEnabled,
            isSyncV2Enabled: journal[.isSyncV2Enabled],
            apiVersion: apiVersion.map { NSNumber(value: $0.rawValue) }
        )
    }

    private func configureRecurringActions() {
        recurringActionService.registerAction(refreshUsersMissingMetadataAction)
        recurringActionService.registerAction(refreshConversationsMissingMetadataAction)
        recurringActionService.registerAction(updateProteusToMLSMigrationStatusAction)
        recurringActionService.registerAction(refreshTeamMetadataAction)
        recurringActionService.registerAction(refreshFederationCertificatesAction)
    }

    func startRequestLoopTracker() {
        transportSession.requestLoopDetectionCallback = { path in
            Logging.network.warn("Request loop happening at path: \(path)")

            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: .loggingRequestLoop,
                    object: nil,
                    userInfo: ["path": path]
                )
            }
        }
    }

    func setAnalyticsEventTracker(_ tracker: (any AnalyticsEventTrackerProtocol)?) {
        analyticsEventTracker = tracker

        // Track any events that were added before the service was configured.
        if let analyticsEventTracker {
            while !pendingAnalyticsEvents.isEmpty {
                let event = pendingAnalyticsEvents.removeFirst()
                analyticsEventTracker.trackEvent(event)
            }
            setupCallStateObserverForAnalytics()
        } else {
            callStateObserverToken = nil
        }
    }

    private func setupCallStateObserverForAnalytics() {
        callStateObserverToken = WireCallCenterV3.addCallStateObserver(
            observer: self,
            contextProvider: contextProvider
        )
    }

    private func observeNetworkInterfaceSwitch() {
        networkInterfaceSwitchCancellable = networkReachability.interfaceSwitchWhileOnlinePublisher
            .sink { [weak self] _, _ in
                guard let self else { return }
                notifyAVSOfNetworkInterfaceChanged()
            }

        isNetworkReachableCancellable = networkReachability.isOnlinePublisher
            .filter(\.self)
            .sink { [weak self] _ in
                guard let self else { return }
                notifyAVSOfNetworkInterfaceChanged()
            }
    }

    func trackAnalyticsEvent(_ event: AnalyticsEvent) {
        guard let analyticsEventTracker else {
            pendingAnalyticsEvents.append(event)
            return
        }

        analyticsEventTracker.trackEvent(event)
    }

    private func registerForCalculateBadgeCountNotification() {
        tokens
            .append(
                NotificationInContext
                    .addObserver(name: .calculateBadgeCount, context: notificationContext) { [weak self] _ in
                        self?.calculateBadgeCount()
                    }
            )
    }

    /// Count number of conversations with unread messages and update the application icon badge count.
    private func calculateBadgeCount() {
        let accountID = coreDataStack.account.userIdentifier
        let unreadCount = Int(ZMConversation.unreadConversationCount(in: syncManagedObjectContext))
        sessionManager?.updateAppIconBadge(accountID: accountID, unreadCount: unreadCount)
    }

    private func registerForBackgroundNotifications() {
        application.registerObserverForDidEnterBackground(self, selector: #selector(applicationDidEnterBackground(_:)))
        application.registerObserverForWillEnterForeground(
            self,
            selector: #selector(applicationWillEnterForeground(_:))
        )
        application.registerObserverForDidBecomeActive(self, selector: #selector(applicationDidBecomeActive(_:)))

    }

    private func enableBackgroundFetch() {
        // We enable background fetch by setting the minimum interval to something different from
        // UIApplicationBackgroundFetchIntervalNever
        application.setMinimumBackgroundFetchInterval(10.0 * 60.0 + Double.random(in: 0 ..< 300))
    }

    // MARK: - Trigger syncing

    /// Executes specific or regular sync after db migration
    func triggerSync() async {
        let (initialSync, resourcesSync) = await syncContext.perform { (
            self.syncContext.readMigrationNeedsSlowSyncFlag(),
            self.syncContext.readMigrationNeedsSyncResourcesFlag()
        ) }

        if initialSync || journal[.isInitialSyncRequired] {
            await triggerInitialSync()
        } else if resourcesSync {
            await triggerResourcesSync()
        } else if journal[.isConversationSyncRequired] {
            // as wanted this should not be blocking, see AppVersionMigration_4_1_1, AppVersionMigration_4_10_0
            Task {
                let sync = clientSessionComponent?.pullAllConversationsSync
                try? await sync?.pull()
            }
            // trigger the sync in this case too, to get the right sync bar state
            syncAgent?.resume()
        } else {
            syncAgent?.resume()
        }
    }

    public func triggerInitialSync() async {
        do {
            await syncAgent?.suspend()
            try await syncAgent?.performInitialSync()
        } catch {
            WireLogger.sync.error(
                "failed to perform initial sync: \(String(describing: error))",
                attributes: .initialSync
            )
        }
    }

    public func triggerResourcesSync() async {
        do {
            await syncAgent?.suspend()
            try await syncAgent?.performResourceSync()
        } catch {
            WireLogger.sync.error(
                "failed to perform resource sync: \(String(describing: error))",
                attributes: .initialSync
            )
        }
    }

    // Only used for testing
    public func triggerIncrementalSync() {
        Task {
            do {
                try await syncAgent?.performIncrementalSync()
            } catch {
                WireLogger.sync.error(
                    "failed to perform incremental sync: \(String(describing: error))",
                    attributes: .incrementalSync
                )
            }
        }
    }

    // MARK: Progress Events

    // temporary function to simplify call to ConversationEventProcessor
    // might be replaced by something more elegant
    public func processConversationEvents(_ events: [ZMUpdateEvent], completion: (() -> Void)?) {
        WaitingGroupTask(context: syncContext) { [weak self] in
            guard let self else {
                completion?()
                return
            }
            await conversationEventProcessor.processAndSaveConversationEvents(events)
            completion?()
        }
    }

    // MARK: Access Token

    private func renewAccessTokenIfNeeded(for userClient: WireDataModel.UserClient) {
        WireLogger.session.debug("🎟️🔓 renewAccessTokenIfNeeded")
        // apparently it is needed once we got a new userClient so we can send messages
        guard
            let apiVersion = resolvedBackendMetadata.apiVersion,
            apiVersion > .v2,
            let clientID = userClient.remoteIdentifier
        else { return }

        renewAccessToken(with: clientID)
    }

    // MARK: Perform changes

    public func saveOrRollbackChanges() {
        managedObjectContext.saveOrRollback()
    }

    @objc(performChanges:)
    public func perform(_ changes: @escaping () -> Void) {
        managedObjectContext.performGroupedAndWait { [weak self] in
            changes()
            self?.saveOrRollbackChanges()
        }
    }

    @objc(enqueueChanges:)
    public func enqueue(_ changes: @escaping () -> Void) {
        enqueue(changes, completionHandler: nil)
    }

    @objc(enqueueChanges:completionHandler:)
    public func enqueue(_ changes: @escaping () -> Void, completionHandler: (() -> Void)?) {
        managedObjectContext.performGroupedBlock { [weak self] in
            changes()
            self?.saveOrRollbackChanges()
            completionHandler?()
        }
    }

    @objc(enqueueDelayedChanges:completionHandler:)
    public func enqueueDelayed(_ changes: @escaping () -> Void, completionHandler: (() -> Void)?) {
        managedObjectContext.performGroupedBlock { [weak self] in
            changes()
            self?.saveOrRollbackChanges()

            let group = ZMSDispatchGroup(label: "enqueueDelayedChanges")
            self?.managedObjectContext.enqueueDelayedSave(with: group)

            group.notify(on: DispatchQueue.global(qos: .background), block: {
                self?.managedObjectContext.performGroupedBlock {
                    completionHandler?()
                }
            })
        }
    }

    // MARK: Account

    public func initiateUserDeletion() {
        syncManagedObjectContext.performGroupedBlock {
            self.syncManagedObjectContext.setPersistentStoreMetadata(
                NSNumber(value: true),
                key: DeleteAccountRequestStrategy.userDeletionInitiatedKey
            )
            RequestAvailableNotification.notifyNewRequestsAvailable(self)
        }
    }

    // MARK: Caches

    func purgeTemporaryAssets() throws {
        try dependencies.caches.fileAssets.purgeTemporaryAssets()
    }

}

// MARK: - ZMNetworkStateDelegate

extension ZMUserSession: ZMNetworkStateDelegate {

    public func didReceiveData() {
        managedObjectContext.performGroupedBlock { [weak self] in
            self?.isNetworkOnline = true
            self?.updateNetworkState()
        }
    }

    public func didGoOffline() {
        managedObjectContext.performGroupedBlock { [weak self] in
            self?.isNetworkOnline = false
            self?.updateNetworkState()
            self?.saveOrRollbackChanges()

        }
    }

    func updateNetworkState() {
        networkState = switch (isNetworkOnline, isPerformingSync) {
        case (true, true):
            .onlineSynchronizing
        case (true, false):
            .online
        case (false, _):
            .offline
        }
    }

    private func observeSyncStateForAVS(syncStateSubject: CurrentValueSubject<SyncState, Never>) {
        syncStateCancellable = syncStateSubject
            .handleEvents(receiveOutput: { [weak self] state in
                if state == .suspended {
                    self?.notifyAVSDidProcessEvents()
                }
            })
            .map { $0 == .liveSyncing(.ongoing) }
            .removeDuplicates()
            .sink { [weak self] isOngoing in
                guard let self else { return }
                notifyAVSOfLiveSyncState(isLiveSyncOngoing: isOngoing)
            }
    }

    /// Starts the e2ei grace-period clock when e2ei is enabled (unless it is already running)
    /// and clears it when e2ei is disabled.
    private func observeE2EIActivationDate() {
        guard let featureConfigRepository = clientSessionComponent?.featureConfigRepository else { return }

        featureConfigRepository.observeFeatureStates()
            .filter { $0.name == .e2ei }
            .sink { [weak self] featureState in
                guard let self else { return }

                if featureState.isEnabled {
                    if e2eiActivationDateRepository.e2eiActivatedAt == nil {
                        e2eiActivationDateRepository.storeE2EIActivationDate(.now)
                    }
                } else {
                    e2eiActivationDateRepository.removeE2EIActivationDate()
                }
            }
            .store(in: &cancellables)
    }

}

// MARK: - SyncAgent delegate

extension ZMUserSession: SyncAgentDelegate {

    func syncAgentDidStartInitialSync(_ syncAgent: SyncAgent) {
        didStartInitialSync()
    }

    func syncAgentDidFinishInitialSync(_ syncAgent: SyncAgent) {
        didFinishInitialSync()
    }

    func syncAgentDidStartIncrementalSync(_ syncAgent: SyncAgent) {
        didStartIncrementalSync()
    }

    func syncAgentDidFinishIncrementalSync(
        _ syncAgent: SyncAgent,
        isRecovering: Bool
    ) {
        didFinishIncrementalSync(isRecovering: isRecovering)
    }

    func syncAgentDidFailSyncing(_ syncAgent: SyncAgent, error: any Error) {
        // Only show unexpected sync errors for debugging.
        if Bundle.developerModeEnabled, Self.shouldShowSyncErrorAlert(for: error) {
            let onRetry: () -> Void = { [weak self] in
                self?.managedObjectContext.performGroupedBlock {
                    self?.isPerformingSync = true
                    self?.updateNetworkState()
                }

                syncAgent.resume()
            }

            delegate?.clientDidFailSyncing(
                error: error,
                retryHandler: onRetry
            )
        }

        WireLogger.sync.error("failed to perform sync: \(String(describing: error))")

        managedObjectContext.performGroupedBlock { [weak self] in
            self?.isPerformingSync = false
            self?.updateNetworkState()
        }
    }

    static func shouldShowSyncErrorAlert(for error: any Error) -> Bool {
        if case let BackoffRetrier.Failure.exceededMaxAttempts(latestError) = error {
            return shouldShowSyncErrorAlert(for: latestError)
        }
        let error = error as NSError
        return error.domain != NSURLErrorDomain
            || error.code != URLError.notConnectedToInternet.rawValue
    }

    func didStartInitialSync() {
        if !journal[.isSyncV2Enabled], !journal[.isInitialSyncRequired] {
            // in legacy, we need to set this flag here
            journal[.isInitialSyncRequired] = true
        }
        managedObjectContext.performGroupedBlock { [weak self] in
            self?.isPerformingSync = true
            self?.notificationDispatcher.isEnabled = false
            self?.updateNetworkState()
        }
    }

    func didFinishInitialSync() {
        // initialSync includes resolving all 1:1 so mark it as done here
        didAlreadyResolveAllOneOnOnes = true
        managedObjectContext.performGroupedBlock { [weak self] in
            guard let self else { return }

            managedObjectContext.resetMigrationNeedsSlowSyncFlagIfNeeded()
            managedObjectContext.resetMigrationNeedsSyncResoucesFlagIfNeeded()
            if !journal[.isSyncV2Enabled] {
                // in legacy, we need to reset this flag here
                journal[.isInitialSyncRequired] = false
            }
            notificationDispatcher.isEnabled = true
            delegate?.clientCompletedInitialSync(accountId: account.userIdentifier)

            NotificationInContext(
                name: .initialSync,
                context: notificationContext
            ).post()
        }
    }

    func didStartIncrementalSync() {
        WireLogger.sync.info("did start incremental sync", attributes: .incrementalSync)
        Task {
            await showSyncBar(true)
        }
        notifyAVSWillProcessEvents()
    }

    @MainActor
    private func showSyncBar(_ show: Bool) {
        isPerformingSync = show
        updateNetworkState()
    }

    func didFinishIncrementalSync(isRecovering: Bool) {
        WireLogger.sync.info(
            "did finish incremental sync (isRecovering: \(isRecovering))",
            attributes: .incrementalSync
        )

        Task {
            await showSyncBar(false)
        }
        notifyAVSDidProcessEvents()
        WaitingGroupTask(context: syncContext) { [weak self] in
            guard let self else { return }
            await fetchAndStoreFeatureConfig()

            var isE2EIRequired = false
            let featureConfigStore = FeatureConfigLocalStore(context: syncContext)
            if let e2eiFeature = try? await featureConfigStore.fetchFeature(name: .e2ei) {
                isE2EIRequired = await featureConfigStore.isFeatureEnabled(feature: e2eiFeature)
            }

            let (qualifiedSelfClientID, hasRegisteredMLSClient) = await syncContext.perform {
                let selfClient = ZMUser.selfUser(in: self.syncContext).selfClient()
                let hasRegisteredMLSClient = selfClient?.hasRegisteredMLSClient == true

                return (selfClient?.qualifiedClientID, hasRegisteredMLSClient)
            }

            if let qualifiedSelfClientID {

                await mlsClientManager.initializeMLSClientIfNeeded(
                    for: qualifiedSelfClientID,
                    hasRegisteredMLSClient: hasRegisteredMLSClient,
                    mlsFeature: mlsFeature,
                    isBackendMLSEnabled: isBackendMLSEnabled,
                    isE2EIRequired: isE2EIRequired
                )
            } else {
                WireLogger.mls.warn("`qualifiedClientID` is missing for selfClient")
            }

            // always check if need to upload key packages if needed
            await mlsService.uploadKeyPackagesIfNeeded()
            await recoverPendingConversations()
            await resolveOneOnOneConversationsIfNeeded()
            await recurringActionService.performActionsIfNeeded()
        }

        performPostQuickSyncE2EIActions()
    }

    /// Joins pending MLS conversations in batches while the app is active.
    ///
    /// If the app is not active, the remaining recovery is deferred until the app becomes
    /// active again, see `resumeDeferredPendingConversationRecovery()`.
    private func recoverPendingConversations() async {
        while mlsFeature.isEnabled, isBackendMLSEnabled {
            // Read the state and record the deferral in one main-actor step, so that
            // `didBecomeActive` is either observed here or sees the flag afterwards.
            let applicationState = await MainActor.run { [self] in
                let applicationState = application.applicationState
                isPendingConversationRecoveryDeferred = applicationState != .active
                return applicationState
            }

            guard applicationState == .active else {
                WireLogger.mls.info(
                    "deferring pending conversation recovery, application state: \(applicationState.rawValue)"
                )
                return
            }

            guard await mlsService.recoverPendingConversationBatchIfNeeded() else { break }
        }
    }

    /// Resumes pending MLS conversation recovery that was skipped because the app was not active.
    ///
    /// Only runs after `recoverPendingConversations()` deferred it, which happens after the
    /// MLS client initialization and key-package check of `didFinishIncrementalSync`.
    ///
    /// This can run concurrently with an incremental sync started on foreground. If that sync requests
    /// recovery while this one is running, `MLSService` lets this loop continue with another batch, so
    /// conversations the sync marked as pending are joined as well.
    @MainActor
    func resumeDeferredPendingConversationRecovery() {
        guard isPendingConversationRecoveryDeferred else { return }
        isPendingConversationRecoveryDeferred = false

        WireLogger.mls.info("resuming deferred pending conversation recovery")
        WaitingGroupTask(context: syncContext) { [weak self] in
            await self?.recoverPendingConversations()
        }
    }

    private func resolveOneOnOneConversationsIfNeeded() async {
        guard let clientSessionComponent, mlsFeature.isEnabled, !didAlreadyResolveAllOneOnOnes else { return }

        let resolveOneOnOneUseCase = clientSessionComponent.oneOnOneResolver
        do {
            try await resolveOneOnOneUseCase.resolveAllOneOnOneConversations()
            didAlreadyResolveAllOneOnOnes = true
        } catch {
            WireLogger.mls.error("Failed to resolve one on one conversations: \(String(reflecting: error))")
        }
    }

    public func resolveOneOnOneConversation(with userID: WireDataModel
        .QualifiedID) async throws -> OneOnOneConversationResolution {
        guard let clientSessionComponent else {
            return .noAction
        }

        return try await clientSessionComponent.oneOnOneResolver.resolveOneOnOneConversation(with: userID)
    }

    private func performPostQuickSyncE2EIActions() {
        guard mlsFeature.isEnabled else { return }

        checkExpiredCertificateRevocationLists()
        checkE2EICertificateExpiryStatus()
    }

    private func fetchAndStoreFeatureConfig() async {
        do {
            try await clientSessionComponent?.featureConfigRepository.pullFeatureConfigs()
        } catch {
            WireLogger.featureConfigs.error("Failed getFeatureConfigAction: \(String(reflecting: error))")
        }
    }

    func processPendingCallEvents(only onlyCallEvents: Bool) async {
        WireLogger.sync.info(
            "process pending call events (onlyCallEvents: \(onlyCallEvents))",
            attributes: .incrementalSync
        )

        syncAgent?.resume(callEventsOnly: true)
    }

    func notifyAuthenticationInvalidated(_ error: Error) {
        WireLogger.authentication.debug("notifying authentication invalidated")
        managedObjectContext.performGroupedBlock {  [weak self] in
            guard
                let context = self?.managedObjectContext,
                let accountId = ZMUser.selfUser(in: context).remoteIdentifier
            else {
                return
            }

            self?.delegate?.authenticationInvalidated(error as NSError, accountId: accountId)
        }
    }

    func checkE2EICertificateExpiryStatus() {
        Task {
            let isE2EIFeatureEnabled = await managedObjectContext.perform { self.e2eiFeature.isEnabled }
            if isE2EIFeatureEnabled {
                NotificationCenter.default.post(name: .checkForE2EICertificateExpiryStatus, object: nil)
            }
        }
    }
}

// MARK: - ZMClientRegistrationStatusDelegate

extension ZMUserSession: ZMClientRegistrationStatusDelegate {

    public func didRegisterSelfUserClient(_ userClient: WireDataModel.UserClient) {
        registerCurrentPushToken()
        renewAccessTokenIfNeeded(for: userClient)

        managedObjectContext.performGroupedBlock { [weak self] in
            guard
                let context = self?.managedObjectContext,
                let accountId = ZMUser.selfUser(in: context).remoteIdentifier
            else {
                return
            }

            self?.delegate?.clientRegistrationDidSucceed(accountId: accountId)
        }

        let clientID = userClient.safeRemoteIdentifier.safeForLoggingDescription
        WireLogger.authentication.setClientID(clientID)

        // The client was just registered and still needs to perform the
        // initial sync.
        if let selfClientID = userClient.remoteIdentifier {
            setUpSyncAgent(clientID: selfClientID, isNewClient: true)
            // no migration needed from last sync system as it's a new client
            if userClient.isConsumableNotificationsCapable {
                // activate new sync with consumable notifications
                journal[.isConsumableNotificationsEnabled] = true
            }
            // this is a fresh client so we need an initialSync
            journal[.isInitialSyncRequired] = true
            Task {
                await startWorkAgentAndGenerators()
                WireLogger.sync.debug("Triggering initial sync after client registration")
                await triggerSync()
            }
        }
    }

    public func didFailToRegisterSelfUserClient(error: Error) {
        managedObjectContext.performGroupedBlock {  [weak self] in
            guard
                let context = self?.managedObjectContext,
                let accountId = ZMUser.selfUser(in: context).remoteIdentifier
            else {
                return
            }

            self?.delegate?.clientRegistrationDidFail(error as NSError, accountId: accountId)
        }
    }

    public func didDeleteSelfUserClient(error: Error) {
        notifyAuthenticationInvalidated(error)
    }

}

// MARK: - URLActionProcessor

extension ZMUserSession: URLActionProcessor {
    func process(urlAction: URLAction, delegate: PresentationDelegate?) {
        urlActionProcessors?.forEach { $0.process(urlAction: urlAction, delegate: delegate) }
    }
}

// MARK: - ContextProvider

extension ZMUserSession: ContextProvider {

    public var account: Account {
        coreDataStack.account
    }

    public var viewContext: NSManagedObjectContext {
        coreDataStack.viewContext
    }

    public func newBackgroundContext() -> NSManagedObjectContext {
        coreDataStack.newBackgroundContext()
    }

    public var syncContext: NSManagedObjectContext {
        coreDataStack.syncContext
    }

    public var eventContext: NSManagedObjectContext {
        coreDataStack.eventContext
    }
}

// MARK: - NotificationName + LoggingRequestLoopNotificationName

public extension Notification.Name {
    static let loggingRequestLoop = Self("LoggingRequestLoopNotificationName")
}

// MARK: - Callbacks from WireDomain

extension ZMUserSession {

    @Sendable
    public func onAuthenticationFailure() {
        managedObjectContext.performGroupedBlock { [weak self] in
            guard let self else { return }

            let selfUser = ZMUser.selfUser(in: managedObjectContext)

            notifyAuthenticationInvalidated(
                NSError.userSessionError(
                    code: .accessTokenExpired,
                    userInfo: selfUser.loginCredentials.dictionaryRepresentation
                )
            )
        }
    }

    private func onProcessedTypingUsers(
        typingUsersInfo: [ConversationTypingUsersInfo]
    ) {

        viewContext.performGroupedBlock { [viewContext] in
            for typingUserInfo in typingUsersInfo {
                let conversationID = typingUserInfo.conversationID
                let usersID = typingUserInfo.users

                if let conversation = viewContext.object(with: conversationID) as? ZMConversation {

                    let users = usersID.compactMap {
                        viewContext.object(with: $0) as? ZMUser
                    }

                    viewContext.typingUsers?.update(
                        typingUsers: Set(users),
                        in: conversation
                    )

                    conversation.notifyTyping(typingUsers: Set(users))
                }
            }
        }
    }

    func onSelfClientInvalidated() async {
        await syncContext.perform { [self] in
            syncContext.tearDownCryptoStack()

            let clientRegistrationStatus = applicationStatusDirectory.clientRegistrationStatus
            let clientUpdateStatus = applicationStatusDirectory.clientUpdateStatus

            clientRegistrationStatus.emailCredentials = nil
            do {
                try clientRegistrationStatus.cookieProvider.removeCookies()
            } catch {
                let errorDescription = (error as NSError).safeForLoggingDescription
                WireLogger.authentication.error(
                    "Failed to remove cookies: \(errorDescription)",
                    attributes: .safePublic
                )
            }

            let selfUser = ZMUser.selfUser(in: syncContext)
            let clientDeletedRemotelyError = NSError.userSessionError(
                code: .clientDeletedRemotely,
                userInfo: selfUser.loginCredentials.dictionaryRepresentation
            )

            didDeleteSelfUserClient(error: clientDeletedRemotelyError)

            clientUpdateStatus.needsToVerifySelfClient = false
        }
    }

    func onProcessedCallEvent(callEventInfo: CallEventInfo) {
        let serverTimeDelta = syncContext.performAndWait {
            syncContext.serverTimeDelta // serverTimeDelta can only be accessed on the sync context
        }

        viewContext.perform { [weak self] in // callCenter can only be accessed on the ui context
            guard let self, let callCenter else { return }
            let conversationId = AVSIdentifier(
                identifier: callEventInfo.conversationID,
                domain: callEventInfo.conversationDomain,
                isFederationEnabled: resolvedBackendMetadata.isFederationEnabled
            )

            if let targets = callEventInfo.remoteMuteTargets {
                let selfUser = ZMUser.selfUser(in: viewContext)
                guard
                    let domain = selfUser.domain ?? callCenter.localDomain,
                    let userID = selfUser.remoteIdentifier?.transportString(),
                    let clientID = selfUser.selfClient()?.remoteIdentifier,
                    targets[domain]?[userID]?.contains(clientID) == true,
                    callCenter.isActive(conversationId: conversationId),
                    let conversation = ZMConversation.fetch(
                        with: callEventInfo.conversationID,
                        domain: callEventInfo.conversationDomain,
                        in: viewContext
                    ),
                    let sender = ZMUser.fetch(
                        with: callEventInfo.userID,
                        domain: callEventInfo.userDomain,
                        in: viewContext
                    ),
                    sender.isGroupAdmin(in: conversation)
                else { return }

                callCenter.isMuted = true
                CallRemoteMuteNotification(senderName: sender.name).post(
                    in: viewContext.notificationContext,
                    object: conversation
                )
                return
            }

            let userId = AVSIdentifier(
                identifier: callEventInfo.userID,
                domain: callEventInfo.userDomain,
                isFederationEnabled: resolvedBackendMetadata.isFederationEnabled
            )

            let callEvent = CallEvent(
                data: callEventInfo.data,
                currentTimestamp: Date.now.addingTimeInterval(serverTimeDelta),
                serverTimestamp: callEventInfo.eventTimestamp,
                conversationId: conversationId,
                userId: userId,
                clientId: callEventInfo.clientID
            )

            callCenter.processCallEvent(callEvent, senderDomain: callEventInfo.userDomain)
        }

    }
}

extension ZMUserSession {

    private func makeAppVersionMigrations() -> [any AppVersionMigration] {
        var migrations: [any AppVersionMigration] = [
            AppVersionMigration_4_1_1(
                journal: journal,
                logFilesProvider: logFilesProvider
            ),
            AppVersionMigration_4_2_0(
                appGroupIdentifier: Bundle.main.appGroupIdentifier,
                lastEventIDRepository: lastEventIDRepository,
                journal: journal,
                sessionManager: sessionManager
            ),
            AppVersionMigration_4_3_0(
                coreCryptoProvider: coreCryptoProvider
            ),
            AppVersionMigration_4_10_0(
                journal: journal
            ),
            AppVersionMigration_4_12_0(
                journal: journal,
                repairGenerator: clientSessionComponent?.repairFaultyMLSRemovalKeysGenerator
            ),
            AppVersionMigration_4_12_2(
                coreDataStack: coreDataStack,
                coreCryptoProvider: coreCryptoProvider
            ),
            AppVersionMigration_4_18_0(
                coreDataStack: coreDataStack
            ),
            AppVersionMigration_4_26_0(
                coreDataStack: coreDataStack
            )
        ]

        if let clientSessionComponent {
            migrations.append(
                AppVersionMigration_4_12_1(
                    coreDataStack: coreDataStack,
                    api: clientSessionComponent.conversationsAPI,
                    store: clientSessionComponent.conversationLocalStore
                )
            )
        } else {
            // skip migration when first login, ok since there is no bug to fix then
        }

        return migrations
    }

}

public extension ZMUserSession {

    // TODO: [WPB-25551] Clean up testing code
    func _simulateLongCCTransaction(seconds: Int) async throws {
        let coreCrypto = try await coreCryptoProvider.coreCrypto()
        try await coreCrypto.transaction { _ in
            WireLogger.coreCrypto.debug("starting long transaction")
            try await Task.sleep(for: .seconds(seconds))
            WireLogger.coreCrypto.debug("finished long transaction")
        }
    }

}

extension InitiateResetMLSConversationUseCase: WireRequestStrategy.InitiateResetMLSConversationUseCaseProtocol {}

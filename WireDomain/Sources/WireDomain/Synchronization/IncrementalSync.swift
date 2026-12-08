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
import WireDataModel
import WireLogging
import WireNetwork
import WireSystem
import WireUtilities

public struct IncrementalSync: IncrementalSyncProtocol {

    public enum Failure: Error {
        case missedEvents
        case databaseLocked
    }

    private let selfClientID: String
    private let pushChannelAPI: any PushChannelAPI
    private let updateEventsSync: any PullPendingUpdateEventsSyncProtocol
    private let decryptor: any UpdateEventDecryptorProtocol
    private let updateEventsStore: any UpdateEventsLocalStoreProtocol
    private let messageStore: any MessageLocalStoreProtocol
    private let processor: any UpdateEventProcessorProtocol
    private let databaseSaver: any DatabaseSaverProtocol
    private let liveBrokenGroupSubject: PassthroughSubject<Set<String>, Never>
    private let syncStateSubject: CurrentValueSubject<SyncState, Never>
    private let logger = WireLogger.sync
    private let journal: Journal
    private let mlsGroupRepairAgent: MLSGroupRepairAgentProtocol
    private let pendingProteusSessionRepairScheduler: any PendingProteusSessionRepairScheduling
    private let earService: EARServiceInterface
    private let backgroundTaskExecuter: any BackgroundTaskExecuter
    private let beforeProcessingLiveEvent: (UpdateEvent) async -> Void

    public init(
        selfClientID: String,
        pushChannelAPI: any PushChannelAPI,
        updateEventsSync: any PullPendingUpdateEventsSyncProtocol,
        decryptor: any UpdateEventDecryptorProtocol,
        updateEventsStore: any UpdateEventsLocalStoreProtocol,
        messageStore: any MessageLocalStoreProtocol,
        processor: any UpdateEventProcessorProtocol,
        databaseSaver: any DatabaseSaverProtocol,
        syncStateSubject: CurrentValueSubject<SyncState, Never>,
        liveBrokenGroupSubject: PassthroughSubject<Set<String>, Never>,
        journal: Journal,
        mlsGroupRepairAgent: MLSGroupRepairAgentProtocol,
        pendingProteusSessionRepairScheduler: any PendingProteusSessionRepairScheduling,
        earService: EARServiceInterface,
        backgroundTaskExecuter: any BackgroundTaskExecuter,
        beforeProcessingLiveEvent: @escaping (UpdateEvent) async -> Void = { _ in }
    ) {
        self.selfClientID = selfClientID
        self.pushChannelAPI = pushChannelAPI
        self.updateEventsSync = updateEventsSync
        self.decryptor = decryptor
        self.updateEventsStore = updateEventsStore
        self.messageStore = messageStore
        self.processor = processor
        self.databaseSaver = databaseSaver
        self.syncStateSubject = syncStateSubject
        self.liveBrokenGroupSubject = liveBrokenGroupSubject
        self.journal = journal
        self.mlsGroupRepairAgent = mlsGroupRepairAgent
        self.pendingProteusSessionRepairScheduler = pendingProteusSessionRepairScheduler
        self.earService = earService
        self.backgroundTaskExecuter = backgroundTaskExecuter
        self.beforeProcessingLiveEvent = beforeProcessingLiveEvent
    }

    public func perform() async throws -> Token {
        // Abort sync if we're in foreground and database is locked
        if earService.isLocked {
            logger.info(
                "not starting incremental sync: database is locked",
                attributes: .incrementalSyncV2, .safePublic
            )
            throw Failure.databaseLocked
        }

        return try await internalPerform(backgroundAccessibleOnly: false)
    }

    public func performForCallingEventsOnly() async throws -> Token {
        // we'll process only the calling events (they are marked as `backgroundAccessible`)
        try await internalPerform(backgroundAccessibleOnly: true)
    }

    private func internalPerform(backgroundAccessibleOnly: Bool) async throws -> Token {
        try await logger.measureTime(
            label: "new incremental sync",
            attributes: .incrementalSyncV2
        ) {

            // Fetch keys (will return nil if EAR is disabled)
            let publicKeys = try earService.fetchPublicKeys()
            let privateKeys = try earService.fetchPrivateKeys(
                includingPrimary: !backgroundAccessibleOnly
            )

            syncStateSubject.send(.incrementalSyncing(.createPushChannel))
            let pushChannel = try await pushChannelAPI.createPushChannel(clientID: selfClientID)

            logger.info("opening push channel", attributes: .incrementalSyncV2)
            syncStateSubject.send(.incrementalSyncing(.openPushChannel))

            let liveEventStream = try await pushChannel.open()

            let processedEnvelopeIDs: Set<UUID>
            do {
                logger.info("pulling pending update events", attributes: .incrementalSyncV2, .safePublic)
                syncStateSubject.send(.incrementalSyncing(.pullPendingEvents))
                try await updateEventsSync.pull(publicKeys: publicKeys)

                logger.info(
                    "processing stored update events",
                    attributes: .incrementalSyncV2, .safePublic
                )
                syncStateSubject.send(.incrementalSyncing(.processPendingEvents))

                processedEnvelopeIDs = try await processStoredEvents(
                    privateKeys: privateKeys,
                    backgroundAccessibleOnly: backgroundAccessibleOnly
                )
            } catch {
                func tearDown() async {
                    logger.info(
                        "incremental sync interrupted, tearing down...",
                        attributes: .incrementalSyncV2, .safePublic
                    )
                    await pushChannel.close()
                }

                switch error {
                case let apiError as UpdateEventsAPIError:
                    switch apiError {
                    case .notFound, .invalidParameters:
                        // nullifying the last event ID since we missed events and we want to
                        // reset with a full sync (initial + incremental)
                        updateEventsStore.resetLastEventID()
                        try await messageStore.addPotentialGapSystemMessage()
                        await tearDown()
                        throw Failure.missedEvents
                    default:
                        await tearDown()
                        throw error
                    }
                default:
                    await tearDown()
                    throw error
                }
            }

            await mlsGroupRepairAgent.repairConversations()
            await pendingProteusSessionRepairScheduler.schedulePendingRepairs()

            let liveEventTask = Task { @Sendable [self] in
                logger.info("handling live event stream", attributes: .incrementalSyncV2, .safePublic)
                syncStateSubject.send(.liveSyncing(.ongoing))

                do {
                    // because we might be interrupted when in background, we wrap the sync in an expiringActivity that
                    // will cancel the task - not keeping any db operation (sqlite file opened) in suspend mode
                    try await withBackgroundTask(
                        name: "processLiveStream IncrementalSync",
                        executer: backgroundTaskExecuter
                    ) {
                        await processLiveEvents(
                            liveEventStream: liveEventStream,
                            processedEnvelopeIDs: processedEnvelopeIDs,
                            publicKeys: publicKeys
                        )
                    }
                } catch {
                    // if we expire, close everything
                    WireLogger.sync.info(
                        "Error while processing live stream, close push channel",
                        attributes: .incrementalSyncV2
                    )
                    await pushChannel.close()
                }

                logger.info("live event stream did finish", attributes: .incrementalSyncV2)
                syncStateSubject.send(.liveSyncing(.finished))
            }

            return Token(task: liveEventTask, closePushChannel: {
                await pushChannel.close()
            })
        }
    }

    private func processLiveEvents(
        liveEventStream: AsyncThrowingStream<UpdateEventEnvelope, any Error>,
        processedEnvelopeIDs: Set<UUID>,
        publicKeys: EARPublicKeys?
    ) async {
        do {
            for try await var envelope in liveEventStream {
                logger.debug(
                    "received live event envelope",
                    attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id]
                )

                if processedEnvelopeIDs.contains(envelope.id) {
                    logger.debug(
                        "live event already processed, skipping...",
                        attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id]
                    )
                    continue
                }

                if DeveloperFlag.ignoreIncomingEvents.isOn {
                    logger.warn(
                        "ignore incoming events",
                        attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id]
                    )
                    continue
                }

                // Decrypt.
                logger.debug(
                    "decrypting live event envelope",
                    attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id]
                )

                let decryptionEventsResult = await decryptor.decryptEvents(in: envelope, context: nil)

                envelope.events = decryptionEventsResult.events

                let brokenMLSGroupIDs = decryptionEventsResult.brokenMLSGroupIDs
                if !brokenMLSGroupIDs.isEmpty {
                    journal.addValues(brokenMLSGroupIDs, for: .brokenMLSGroupIDs)
                    liveBrokenGroupSubject.send(brokenMLSGroupIDs)
                }

                let index: Int64
                do {
                    // Store.
                    logger.debug(
                        "storing live event envelope",
                        attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id]
                    )
                    index = try await updateEventsStore.indexOfLastEventEnvelope() + 1
                    try await updateEventsStore.persistEventEnvelope(envelope, index: index, publicKeys: publicKeys)
                } catch {
                    logger.error(
                        "failed to store live event envelope: \(String(describing: error))",
                        attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id]
                    )
                    continue
                }

                // Bump the last event id so we don't refetch it.
                if !envelope.isTransient {
                    logger.debug(
                        "updating last event id",
                        attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id]
                    )
                    updateEventsStore.storeLastEventID(id: envelope.id)
                }

                // Process.
                await processLiveEventEnvelope(
                    envelope: envelope,
                    index: index
                )

                do {
                    // Save.
                    try await databaseSaver.save()
                } catch {
                    logger.error("failed to save database: \(String(describing: error))")
                }

            }

        } catch {
            logger.warn("live event stream encountered error: \(String(describing: error))")
        }
    }

    private func processLiveEventEnvelope(
        envelope: UpdateEventEnvelope,
        index: Int64
    ) async {
        // if the database key is nil (`earService.isLocked == true`),
        // we cannot process events that require access to it,
        // so we only process events that we're certain do not need the database key.
        // such events are marked as "background accessible"
        guard !earService.isLocked || envelope.isBackgroundAccessible else {
            logger.info(
                "skipping processing of live event envelope: not accessible in the background",
                attributes: .safePublic,
                .incrementalSyncV2 + [.eventEnvelopeID: envelope.id]
            )
            return
        }

        for event in envelope.events {
            do {
                logger.debug(
                    "processing live event: \(event.name)",
                    attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id, .eventType: event.name]
                )
                await beforeProcessingLiveEvent(event)
                try await processor.processEvent(event)
            } catch {
                logger.error(
                    "failed to process live event: \(String(describing: error))",
                    attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id, .eventType: event.name]
                )
            }
        }

        do {
            // Delete.
            logger.debug(
                "deleting live event envelope",
                attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id]
            )
            try await updateEventsStore.deleteEventEnvelope(atIndex: index)
        } catch {
            logger.error(
                "failed to delete live event envelope: \(String(describing: error))",
                attributes: .incrementalSyncV2 + [.eventEnvelopeID: envelope.id]
            )
        }

        await updateEventsStore.calculateLastUnreadMessages()
    }

    private func processStoredEvents(
        privateKeys: EARPrivateKeys?,
        backgroundAccessibleOnly: Bool
    ) async throws -> Set<UUID> {
        let batchSize: UInt = 500
        var processedEnvelopeIDs = Set<UUID>()

        while true {
            // If we need to abort, do it before processing the next batch.
            try Task.checkCancellation()

            let envelopesWithObjectIDs = try await updateEventsStore.fetchStoredEventEnvelopes(
                limit: batchSize,
                privateKeys: privateKeys,
                backgroundAccessibleOnly: backgroundAccessibleOnly
            )
            let envelopes = envelopesWithObjectIDs.map(\.envelope)
            let envelopesObjectIDs = envelopesWithObjectIDs.map(\.objectID)

            guard !envelopes.isEmpty else {
                break
            }

            logger.info(
                "fetched \(envelopes.count) stored envelopes for processing",
                attributes: .incrementalSyncV2
            )

            let processed = try await processEventEnvelopes(envelopesWithObjectIDs: envelopesWithObjectIDs)
            processedEnvelopeIDs.formUnion(processed)
        }

        return processedEnvelopeIDs
    }

    private typealias EnvelopeWithObjectID = (envelope: UpdateEventEnvelope, objectID: NSManagedObjectID)

    private func processEventEnvelopes(
        envelopesWithObjectIDs: [EnvelopeWithObjectID]
    ) async throws -> Set<UUID> {

        func finishProcessing(processedObjectIds: [NSManagedObjectID]) async throws {
            if processedObjectIds.isEmpty { return }

            try await updateEventsStore.deleteNextPendingEvents(with: processedObjectIds)
            await updateEventsStore.calculateLastUnreadMessages()

            do {
                try await databaseSaver.save()
            } catch {
                logger.error(
                    "failed to save database: \(String(describing: error))",
                    attributes: .incrementalSyncV2
                )
            }
        }

        var processedItems: [EnvelopeWithObjectID] = []

        do {
            for item in envelopesWithObjectIDs {
                // Important: this batch of events may be large so completing
                // the event processing may take time. If the sync is suspended
                // during this loop we may not reach a cancellation check before
                // the app is suspended. Therefore, check for cancellation before
                // EACH event is processed.
                try Task.checkCancellation()

                guard !earService.isLocked || item.envelope.isBackgroundAccessible else {
                    throw Failure.databaseLocked
                }

                for event in item.envelope.events {
                    // In practice there's only one event per envelope, but add
                    // a check here anyway just in case.
                    try Task.checkCancellation()

                    do {
                        logger.debug(
                            "processing pending event: \(event.name)",
                            attributes: .incrementalSyncV2 + [.eventEnvelopeID: item.envelope.id]
                        )
                        try await processor.processEvent(event)
                    } catch {
                        logger.error(
                            "failed to process stored event, dropping: \(error)",
                            attributes: .incrementalSyncV2 + [.eventEnvelopeID: item.envelope.id]
                        )
                    }
                }

                processedItems.append(item)
            }
        } catch {
            WireLogger.sync.warn("aborting stored event processing: \(String(describing: error))")
            try await finishProcessing(processedObjectIds: processedItems.map(\.objectID))
            throw error
        }

        try await finishProcessing(processedObjectIds: processedItems.map(\.objectID))
        return Set(processedItems.map(\.envelope.id))
    }

    /// A token containing the task that processes live events via the push
    /// channel.
    ///
    /// Retain and use this token to cancel the task and close the push channel,
    /// such as when the application enters the background.

    public struct Token {

        let task: Task<Void, Never>
        let closePushChannel: () async -> Void

        public init(
            task: Task<Void, Never>,
            closePushChannel: @escaping () async -> Void
        ) {
            self.task = task
            self.closePushChannel = closePushChannel
        }

        public func suspend() async {
            task.cancel()
            await task.value
            await closePushChannel()
        }
    }

}

extension IncrementalSyncV1: SyncMigratorProtocol {

    // TODO: [WPB-23558] Support EAR in incremental sync v2
    public func migrateFromIncrementalSyncV1() async throws {
        guard !earService.isLocked else {
            throw Failure.databaseLocked
        }

        logger.info("pulling pending update events", attributes: .incrementalSyncV2)
        syncStateSubject.send(.incrementalSyncing(.pullPendingEvents))
        try await updateEventsSync.pull(publicKeys: try earService.fetchPublicKeys())

        logger.info("processing stored update events", attributes: .incrementalSyncV2)
        let privateKeys = try earService.fetchPrivateKeys(includingPrimary: true)
        _ = try await processStoredEvents(
            privateKeys: privateKeys,
            backgroundAccessibleOnly: false
        )
    }
}

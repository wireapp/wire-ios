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

import Foundation
import WireLogging
import WireTransport
import WireUtilities

public class ClientMessageRequestStrategy: NSObject, ZMContextChangeTrackerSource {

    static func shouldBeSentPredicate(context: NSManagedObjectContext) -> NSPredicate {
        let notDelivered = NSPredicate(format: "%K == FALSE", DeliveredKey)
        let notExpired = NSPredicate(format: "%K == 0", ZMMessageIsExpiredKey)
        let fromSelf = NSPredicate(format: "%K == %@", ZMMessageSenderKey, ZMUser.selfUser(in: context))
        return NSCompoundPredicate(andPredicateWithSubpredicates: [notDelivered, notExpired, fromSelf])
    }

    // MARK: - Properties

    let context: NSManagedObjectContext
    let insertedObjectSync: InsertedObjectSync<ClientMessageRequestStrategy>
    let messageSender: MessageSenderInterface
    let messageExpirationTimer: MessageExpirationTimer
    let linkAttachmentsPreprocessor: LinkAttachmentsPreprocessor
    let localNotificationDispatcher: PushMessageHandler
    let reachability: any ReachabilityProvider

    /// Attempts that fail with a transient error while the network seems reachable. Waiting while
    /// offline doesn't count.
    private let maxOnlineRetries = 3

    /// Delay before retrying an attempt that was cancelled, e.g. because the app is in the background.
    private let cancelledRetryDelay = 10

    /// Sends that are still running, so they can be cancelled when the session closes.
    private var sendTasks: [UUID: Task<Void, Never>] = [:]
    private let sendTasksLock = NSLock()

    // MARK: - Life cycle

    public init(
        context: NSManagedObjectContext,
        localNotificationDispatcher: PushMessageHandler,
        messageSender: MessageSenderInterface,
        reachability: any ReachabilityProvider
    ) {
        self.insertedObjectSync = InsertedObjectSync(
            insertPredicate: Self.shouldBeSentPredicate(context: context)
        )

        self.context = context
        self.messageSender = messageSender
        self.localNotificationDispatcher = localNotificationDispatcher
        self.reachability = reachability

        self.messageExpirationTimer = MessageExpirationTimer(
            moc: context,
            entityNames: [ZMClientMessage.entityName(), ZMAssetClientMessage.entityName()],
            localNotificationDispatcher: localNotificationDispatcher
        )

        self.linkAttachmentsPreprocessor = LinkAttachmentsPreprocessor(
            linkAttachmentDetector: LinkAttachmentDetectorHelper.defaultDetector(),
            managedObjectContext: context
        )

        super.init()

        insertedObjectSync.transcoder = self
    }

    deinit {
        self.messageExpirationTimer.tearDown()
    }

    // MARK: - Methods

    public var contextChangeTrackers: [ZMContextChangeTracker] {
        [
            insertedObjectSync,
            messageExpirationTimer,
            linkAttachmentsPreprocessor
        ]
    }
}

// MARK: - Inserted object sync transcoder

extension ClientMessageRequestStrategy: InsertedObjectSyncTranscoder {

    typealias Object = ZMClientMessage

    func insert(
        object: ZMClientMessage,
        isFresh: Bool,
        completion: @escaping () -> Void
    ) {
        // Temp fix for avoiding to send a large amount of last read
        // messages, see: [WPB-17439]
        if
            let conversation = object.conversation,
            conversation.isSelfConversation,
            conversation.messageProtocol == .mls {
            completion()
            return
        }

        let hasRegisteredMLSClient = context.performAndWait {
            let selfClient = ZMUser.selfUser(in: context).selfClient()
            return selfClient?.hasRegisteredMLSClient ?? false
        }

        if !hasRegisteredMLSClient, object.conversation?.messageProtocol == .mls {
            completion()
            return
        }

        let staysPendingWhileOffline = object.staysPendingWhileOffline
        if !isFresh, !staysPendingWhileOffline {
            // This message was not added in this runtime. Rather than send it
            // which may no longer make sense after such as delay, we will
            // expire it so the user can retry.
            WireLogger.messaging.info(
                "expiring stale client message",
                attributes: [.nonce: object.nonce?.safeForLoggingDescription ?? "<nil>"],
                .safePublic
            )
            object.expire(withReason: .timeout)
            context.saveOrRollback()
            // Later messages in the conversation may be waiting for this one to stop blocking them.
            RequestAvailableNotification.notifyNewRequestsAvailable(self)
            completion()
            return
        }
        let logAttributesBuilder = MessageLogAttributesBuilder(context: context)
        let logAttributes = logAttributesBuilder.syncLogAttributes(object)
        WireLogger.messaging.debug("inserting message", attributes: logAttributes)

        // Enter groups to enable waiting for message sending to complete in tests
        let groups = context.enterAllGroupsExceptSecondary()
        let taskID = UUID()
        // The task removes itself under the same lock, so it can't do that before it's stored.
        sendTasksLock.lock()
        defer { sendTasksLock.unlock() }
        sendTasks[taskID] = Task {
            var heldGroups = groups
            defer {
                context.leaveAllGroups(heldGroups)
                self.sendTasksLock.withLock { _ = self.sendTasks.removeValue(forKey: taskID) }
            }
            do {
                try await send(object, staysPendingWhileOffline: staysPendingWhileOffline, groups: &heldGroups)

                let logAttributes = await logAttributesBuilder.logAttributes(object)
                WireLogger.messaging.debug("successfully sent message", attributes: logAttributes)

                await context.perform {
                    object.markAsSent()
                    self.deleteMessageIfNecessary(object)
                }
            } catch PendingMessageError.noLongerNeeded {
                let logAttributes = await logAttributesBuilder.logAttributes(object)
                WireLogger.messaging.info("pending message no longer needs to be sent", attributes: logAttributes)
            } catch PendingMessageError.deadlinePassed {
                let logAttributes = await logAttributesBuilder.logAttributes(object)
                WireLogger.messaging.info("pending message waited too long to be sent", attributes: logAttributes)
                await context.perform {
                    object.expire(withReason: .timeout)
                    self.localNotificationDispatcher.didFailToSend(object)
                }
                // Later messages in the conversation may be waiting for this one to stop blocking them.
                RequestAvailableNotification.notifyNewRequestsAvailable(self)
            } catch PendingMessageError.sessionClosed {
                // The context is being torn down, so leave the message as it is. It's sent after the next login.
                WireLogger.messaging.info("stopped waiting to send pending message because the session closed")
                return
            } catch {
                let logAttributes = await logAttributesBuilder.logAttributes(object)
                WireLogger.messaging.error("failed to send message: \(error)", attributes: logAttributes)
                await context.perform {
                    object.expire(withReason: .other)
                    self.localNotificationDispatcher.didFailToSend(object)

                    if case let NetworkError.invalidRequestError(responseFailure, _) = error,
                       responseFailure.label == .missingLegalholdConsent {
                        self.context.zm_userInterface.performGroupedBlock {
                            NotificationInContext(
                                name: ZMConversation.failedToSendMessageNotificationName,
                                context: self.context.notificationContext
                            ).post()
                        }
                    }
                }
            }

            await context.perform {
                self.messageExpirationTimer.stop(for: object)
                self.context.enqueueDelayedSave()
                // make sure completion is called on same calling thread so syncContext
                completion()
            }
        }
    }

    // MARK: - Pending messages

    private enum PendingMessageError: Error {
        /// The message was deleted, expired or otherwise changed while it was waiting.
        case noLongerNeeded
        /// The message waited longer than `ZMClientMessage.maxPendingDuration`, so it fails and has to be
        /// retried manually.
        case deadlinePassed
        /// The session closed while the message was waiting.
        case sessionClosed
        /// Saving the send attempt failed and rolled it back. Sending anyway would allow replacing the text
        /// in place while recipients may receive it, so the message fails instead.
        case sendAttemptNotPersisted
    }

    /// Sends the message. If it stays pending while offline, transient network failures don't fail it:
    /// it waits until the network may be reachable again and is resent with the same nonce and content.
    /// It fails once its pending deadline has passed.
    ///
    /// - Parameter groups: The context's groups held for this send. They're released while waiting.
    private func send(
        _ message: ZMClientMessage,
        staysPendingWhileOffline: Bool,
        groups: inout [ZMSDispatchGroup]
    ) async throws {
        guard staysPendingWhileOffline else {
            try await context.perform {
                message.sendAttemptStarted = true
                guard self.context.saveOrRollback() else { throw PendingMessageError.sendAttemptNotPersisted }
            }
            try await messageSender.sendMessage(message: message)
            return
        }

        let deadline = await context.perform { message.pendingDeadline }
        var onlineRetries = 0
        while true {
            if !reachability.mayBeReachable {
                await waitWithoutHoldingGroups(&groups) {
                    await self.waitUntilMayBeReachable(before: deadline)
                }
            }
            // The task is only cancelled when the session closes.
            guard !Task.isCancelled else { throw PendingMessageError.sessionClosed }

            let shouldStillBeSent = try await context.perform {
                guard
                    !message.isZombieObject,
                    message.underlyingMessage != nil,
                    Self.shouldBeSentPredicate(context: self.context).evaluate(with: message)
                else {
                    return false
                }
                if let deadline, deadline <= .now {
                    throw PendingMessageError.deadlinePassed
                }

                // From now on the text may reach recipients, so it must no longer be replaced in place.
                // Both happen on this context, so an in-place edit can't interleave with the send.
                // Save even if the marker is already set: it may not be saved yet, and a later failed save
                // would roll it back while this send may deliver the text.
                message.sendAttemptStarted = true
                guard self.context.saveOrRollback() else { throw PendingMessageError.sendAttemptNotPersisted }
                return true
            }
            guard shouldStillBeSent else { throw PendingMessageError.noLongerNeeded }

            do {
                try await messageSender.sendMessage(message: message)
                return
            } catch {
                guard !Task.isCancelled else { throw PendingMessageError.sessionClosed }

                let isOffline = !reachability.mayBeReachable
                // The background task ran out of time, e.g. because the app went to the background.
                let isCancelled = error is CancellationError
                guard
                    isOffline || isCancelled || (Self.isTransientFailure(error) && onlineRetries < maxOnlineRetries)
                else {
                    throw error
                }

                let logAttributes = await MessageLogAttributesBuilder(context: context).logAttributes(message)
                WireLogger.messaging.info(
                    "keeping message pending after transient failure: \(error)",
                    attributes: logAttributes
                )

                // The attempt armed the expiration timer, which must not fire while the message waits.
                await context.perform {
                    self.messageExpirationTimer.stop(for: message)
                    message.removeExpirationDate()
                }

                if isCancelled {
                    await waitWithoutHoldingGroups(&groups) {
                        try? await Task.sleep(for: .seconds(self.cancelledRetryDelay))
                    }
                } else if !isOffline {
                    onlineRetries += 1
                    let delay = 1 << onlineRetries
                    await waitWithoutHoldingGroups(&groups) {
                        try? await Task.sleep(for: .seconds(delay))
                    }
                }
            }
        }
    }

    /// Runs `wait` without holding the context's groups, since tearing down the session waits until they're
    /// empty and a pending message can wait for a long time.
    private func waitWithoutHoldingGroups(
        _ groups: inout [ZMSDispatchGroup],
        _ wait: () async -> Void
    ) async {
        context.leaveAllGroups(groups)
        await wait()
        // If the session closed in the meantime, the context must no longer be used.
        groups = Task.isCancelled ? [] : context.enterAllGroupsExceptSecondary()
    }

    /// Returns once the network may be reachable, the deadline has passed, or the task is cancelled.
    private func waitUntilMayBeReachable(before deadline: Date?) async {
        guard let deadline else {
            await reachability.waitUntilMayBeReachable()
            return
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.reachability.waitUntilMayBeReachable() }
            group.addTask { try? await Task.sleep(for: .seconds(max(deadline.timeIntervalSinceNow, 0))) }
            await group.next()
            group.cancelAll()
        }
    }

    private static func isTransientFailure(_ error: any Error) -> Bool {
        let networkError: NetworkError? = switch error {
        case let error as NetworkError:
            error
        case let MessageSendError.failed(error as NetworkError):
            error
        default:
            nil
        }
        return switch networkError?.response?.result {
        case .tryAgainLater, .expired:
            // A request queued offline can expire before reconnection lets the transport complete it.
            true
        default:
            false
        }
    }

    private func deleteMessageIfNecessary(_ message: ZMClientMessage) {
        guard let underlyingMessage = message.underlyingMessage else { return }

        if underlyingMessage.hasReaction {
            WireLogger.messaging.debug("deleting message: \(message.debugInfo)")
            context.delete(message)
        }

        if underlyingMessage.hasConfirmation {
            // NOTE: this will only be read confirmations since delivery confirmations
            // are not sent using the ClientMessageTranscoder
            WireLogger.messaging.debug("deleting message: \(message.debugInfo)")
            context.delete(message)
        }
    }

}

// MARK: - Tear down

extension ClientMessageRequestStrategy: TearDownCapable {

    public func tearDown() {
        cancelSends()
    }

    /// Cancels the sends that are still running, e.g. pending messages waiting for the network, so they
    /// don't use the context after the session has closed.
    public func cancelSends() {
        let tasks = sendTasksLock.withLock {
            defer { sendTasks.removeAll() }
            return Array(sendTasks.values)
        }
        tasks.forEach { $0.cancel() }
    }
}

// MARK: - Reachability

private extension ReachabilityProvider {

    /// Returns once the network may be reachable, immediately if it already is, or once the task is
    /// cancelled.
    func waitUntilMayBeReachable() async {
        guard !mayBeReachable else { return }

        let waiter = ReachabilityWaiter()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiter.start(continuation, observing: self)
            }
        } onCancel: {
            waiter.finish()
        }
    }
}

/// Resumes a continuation exactly once, when the network may be reachable or the wait is cancelled,
/// and then removes its reachability observer.
private final class ReachabilityWaiter: @unchecked Sendable {

    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var token: Any?
    private var isFinished = false

    func start(_ continuation: CheckedContinuation<Void, Never>, observing reachability: any ReachabilityProvider) {
        lock.lock()
        guard !isFinished else {
            // Cancelled before the wait started.
            lock.unlock()
            continuation.resume()
            return
        }
        self.continuation = continuation
        lock.unlock()

        let token = reachability.addReachabilityObserver(on: nil) { [weak self] provider in
            if provider.mayBeReachable {
                self?.finish()
            }
        }
        lock.withLock {
            // Dropping the token right away removes the observer if the wait already finished.
            if !isFinished {
                self.token = token
            }
        }

        // Reachability may have changed before the observer was registered.
        if reachability.mayBeReachable {
            finish()
        }
    }

    func finish() {
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return
        }
        isFinished = true
        let continuation = continuation
        let token = token
        self.continuation = nil
        self.token = nil
        lock.unlock()

        continuation?.resume()
        // Releasing the token removes the observer.
        withExtendedLifetime(token) {}
    }
}

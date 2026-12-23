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

import WireLogging

/// Fails asset uploads that waited for the network longer than `ZMOTRMessage.maxPendingDuration`, so the user
/// can retry them. Uploads otherwise wait for the network indefinitely. Doesn't apply to self-deleting messages,
/// like for text messages.
///
/// The exception are uploads interrupted in an earlier runtime, which are resumed at launch since all change
/// trackers take part in the initial fetch (WPB-29555). The ones that passed their deadline are failed at launch,
/// also for self-deleting messages, so that nothing the user gave up on long ago is sent
/// without user action (WPB-30213). Release 4.33 got a separate fix for this in `AssetV3UploadRequestStrategy`
/// ("fix: expire stale asset uploads instead of resuming them at startup - WPB-30213"), which wasn't cherry-picked
/// to develop in favor of this one.
///
/// It waits on the continuous clock, which keeps running while the device sleeps, unlike `ZMMessageTimer`.
///
/// `@unchecked Sendable` because its mutable state is only accessed on the context's queue.
final class PendingUploadDeadlineTimer: NSObject, ZMContextChangeTracker, @unchecked Sendable {

    private let context: NSManagedObjectContext
    private weak var applicationStatus: ApplicationStatus?

    /// The waits per uploading message. Only accessed on the context's queue.
    private var waits: [NSManagedObjectID: Task<Void, Never>] = [:]

    init(context: NSManagedObjectContext, applicationStatus: ApplicationStatus) {
        self.context = context
        self.applicationStatus = applicationStatus
    }

    /// Uploads of the self user that haven't finished. Received assets are also in the uploading state until
    /// the sender's upload finishes, so they're excluded.
    private var isUploadingPredicate: NSPredicate {
        NSPredicate(
            format: "version >= 3 && delivered == NO && %K == 0 && transferState == %@ && %K == %@",
            ZMMessageIsExpiredKey,
            NSNumber(value: AssetTransferState.uploading.rawValue),
            ZMMessageSenderKey,
            ZMUser.selfUser(in: context)
        )
    }

    /// Uploads whose request was cancelled when they failed. The response of that request can still arrive,
    /// also after the user retried the upload, and must not fail it again. Only accessed on the context's queue.
    private var cancelledUploads: Set<NSManagedObjectID> = []

    deinit {
        // Waits keep only a weak reference, so nothing else accesses them anymore.
        waits.values.forEach { $0.cancel() }
    }

    /// Whether a response is the one of the request cancelled when the upload failed. It's only reported once,
    /// since the next response is the one of a new request.
    func takeResponseOfCancelledUpload(for message: ZMAssetClientMessage) -> Bool {
        cancelledUploads.remove(message.objectID) != nil
    }

    func fetchRequestForTrackedObjects() -> NSFetchRequest<NSFetchRequestResult>? {
        ZMAssetClientMessage.sortedFetchRequest(with: isUploadingPredicate)
    }

    func addTrackedObjects(_ objects: Set<NSManagedObject>) {
        failUploadsThatPassedPendingDeadline(objects)
        // The uploads were started before the app was launched, so the responses of their requests won't arrive.
        update(objects, requestsCanRespond: false)
    }

    /// Fails the uploads interrupted in an earlier runtime that passed their deadline, instead of resuming them.
    /// Also applies to self-deleting messages - WPB-30213.
    private func failUploadsThatPassedPendingDeadline(_ objects: Set<NSManagedObject>) {
        for case let message as ZMAssetClientMessage in objects
            where !message.isZombieObject
            && isUploadingPredicate.evaluate(with: message)
            && message.hasPassedPendingDeadline {
            // Failing a message also shows "Unsent message" for its conversation in the conversation list. Don't add
            // that here, otherwise many conversations can show it at once for uploads from long ago, e.g. after an
            // app update. The messages are still shown as failed in the conversation - WPB-30931.
            let conversation = message.conversation
            let hadUnreadUnsentMessage = conversation?.hasUnreadUnsentMessage ?? false
            // The uploads were started before the app was launched, so the responses of their requests won't arrive.
            fail(message, requestCanRespond: false)
            conversation?.hasUnreadUnsentMessage = hadUnreadUnsentMessage
        }
    }

    func objectsDidChange(_ objects: Set<NSManagedObject>) {
        update(objects, requestsCanRespond: true)
    }

    /// - Parameter requestsCanRespond: Whether the upload requests of the messages were started by this process,
    ///   so their responses can still arrive after failing the messages.
    private func update(_ objects: Set<NSManagedObject>, requestsCanRespond: Bool) {
        for case let message as ZMAssetClientMessage in objects {
            let objectID = message.objectID
            guard hasUploadDeadline(message), let deadline = message.pendingDeadline else {
                waits.removeValue(forKey: objectID)?.cancel()
                continue
            }
            if deadline <= .now {
                waits.removeValue(forKey: objectID)?.cancel()
                fail(message, requestCanRespond: requestsCanRespond)
            } else if waits[objectID] == nil {
                waits[objectID] = Task { [weak self, context] in
                    try? await Task.sleep(for: .seconds(deadline.timeIntervalSinceNow))
                    guard !Task.isCancelled else { return }
                    await context.perform {
                        guard
                            let self,
                            let message = try? context.existingObject(with: objectID) as? ZMAssetClientMessage
                        else { return }
                        // Check again, since the upload may have finished, been retried or the clock changed.
                        self.waits[objectID] = nil
                        self.update([message], requestsCanRespond: true)
                    }
                }
            }
        }
    }

    private func hasUploadDeadline(_ message: ZMAssetClientMessage) -> Bool {
        !message.isZombieObject && !message.isEphemeral && isUploadingPredicate.evaluate(with: message)
    }

    private func fail(_ message: ZMAssetClientMessage, requestCanRespond: Bool) {
        WireLogger.assets.info(
            "failing upload that waited too long for the network",
            attributes: [.nonce: message.nonce?.safeForLoggingDescription ?? "<nil>"],
            .safePublic
        )
        // An upload request may still be queued, e.g. in the background session. It must not finish or fail
        // the message later, e.g. after the user retried it.
        if let identifier = message.associatedTaskIdentifier {
            applicationStatus?.requestCancellation.cancelTask(with: identifier)
            message.associatedTaskIdentifier = nil
            if requestCanRespond {
                cancelledUploads.insert(message.objectID)
            }
        }
        message.expire(withReason: .timeout)
        context.zm_fileAssetCache.deleteTransportData(for: message)
        context.enqueueDelayedSave()
        // Later messages in the conversation may be waiting for this one to stop blocking them.
        RequestAvailableNotification.notifyNewRequestsAvailable(self)
    }

}

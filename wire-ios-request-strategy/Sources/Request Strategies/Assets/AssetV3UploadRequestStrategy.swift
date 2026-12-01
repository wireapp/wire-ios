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
import WireDataModel
import WireLogging
import WireTransport
import WireUtilities

/// AssetV3UploadRequestStrategy is responsible for uploading all the assets associated with a asset message
/// after they've been preprocessed (downscaled & encrypted). After all the assets have been uploaded
/// transfer state is changed to .uploaded which is the signal that the asset message is ready to be sent.
public final class AssetV3UploadRequestStrategy: AbstractRequestStrategy, ZMContextChangeTrackerSource {

    let requestFactory = AssetRequestFactory()
    var upstreamSync: ZMUpstreamModifiedObjectSync!
    var preprocessor: AssetsPreprocessor
    let pendingUploadDeadlineTimer: PendingUploadDeadlineTimer

    private let featureRepository: LegacyFeatureRepository

    // shortcut: background uploads loop on macOS (iPad design), use foreground there, remove once root cause is fixed
    public var shouldUseBackgroundSession = !ProcessInfo.processInfo.isiOSAppOnMac
    let localDomain: String?
    private let isCloudDomain: Bool

    private var shouldUploadExtraMetaData: Bool {
        guard !isCloudDomain else { return false }
        return managedObjectContext.performAndWait {
            featureRepository.fetchAssetAuditLog().status == .enabled
        }
    }

    public init(
        withManagedObjectContext managedObjectContext: NSManagedObjectContext,
        applicationStatus: ApplicationStatus,
        localDomain: String?,
        isCloudDomain: Bool
    ) {
        self.preprocessor = AssetsPreprocessor(managedObjectContext: managedObjectContext)
        self.pendingUploadDeadlineTimer = PendingUploadDeadlineTimer(
            context: managedObjectContext,
            applicationStatus: applicationStatus
        )
        self.localDomain = localDomain
        self.isCloudDomain = isCloudDomain
        self.featureRepository = LegacyFeatureRepository(context: managedObjectContext)

        super.init(withManagedObjectContext: managedObjectContext, applicationStatus: applicationStatus)
        configuration = .allowsRequestsWhileOnline

        self.upstreamSync = ZMUpstreamModifiedObjectSync(
            transcoder: self,
            entityName: ZMAssetClientMessage.entityName(),
            update: AssetV3UploadRequestStrategy.updatePredicate,
            filter: AssetV3UploadRequestStrategy.filterPredicate,
            keysToSync: [#keyPath(ZMAssetClientMessage.transferState)],
            managedObjectContext: managedObjectContext
        )
    }

    /// `pendingUploadDeadlineTimer` comes first, so that the initial fetch fails uploads that waited too long
    /// before the other trackers pick them up for preprocessing or uploading.
    public var contextChangeTrackers: [ZMContextChangeTracker] {
        [pendingUploadDeadlineTimer, preprocessor, upstreamSync, self]
    }

    public override func nextRequestIfAllowed(for apiVersion: APIVersion) -> ZMTransportRequest? {
        upstreamSync.nextRequest(for: apiVersion)
    }

    private static var updatePredicate: NSPredicate {
        NSPredicate(
            format: "version >= 3 && delivered == NO && transferState == \(AssetTransferState.uploading.rawValue)"
        )
    }

    private static var filterPredicate: NSPredicate {
        NSPredicate(format: "processingState == \(AssetProcessingState.uploading.rawValue)")
    }
}

extension AssetV3UploadRequestStrategy: ZMContextChangeTracker {

    // we need to cancel the requests manually as the upstream modified object sync
    // will not pick up a change to keys which are already being synchronized (transferState)
    // WHEN the user cancels a file upload
    public func objectsDidChange(_ object: Set<NSManagedObject>) {
        let assetClientMessages = object.compactMap { object -> ZMAssetClientMessage? in
            guard let message = object as? ZMAssetClientMessage,
                  message.version >= 3,
                  message.transferState == .uploadingCancelled
            else { return nil }
            return message
        }

        assetClientMessages.forEach(cancelOutstandingUploadRequests)
    }

    public func fetchRequestForTrackedObjects() -> NSFetchRequest<NSFetchRequestResult>? {
        nil
    }

    public func addTrackedObjects(_ objects: Set<NSManagedObject>) {
        // no op
    }

    fileprivate func cancelOutstandingUploadRequests(forMessage message: ZMAssetClientMessage) {
        guard let identifier = message.associatedTaskIdentifier else { return }
        applicationStatus?.requestCancellation.cancelTask(with: identifier)
        message.associatedTaskIdentifier = nil
    }

}

extension AssetV3UploadRequestStrategy: ZMUpstreamTranscoder {

    public func request(
        forInserting managedObject: ZMManagedObject,
        forKeys keys: Set<String>?,
        apiVersion: APIVersion
    ) -> ZMUpstreamRequest? {
        nil // no-op
    }

    public func dependentObjectNeedingUpdate(beforeProcessingObject dependant: ZMManagedObject) -> Any? {
        (dependant as? ZMMessage)?.dependentObjectNeedingUpdateBeforeProcessing
    }

    public func updateInsertedObject(
        _ managedObject: ZMManagedObject,
        request upstreamRequest: ZMUpstreamRequest,
        response: ZMTransportResponse
    ) {
        // no-op
    }

    public func request(
        forUpdating managedObject: ZMManagedObject,
        forKeys keys: Set<String>,
        apiVersion: APIVersion
    ) -> ZMUpstreamRequest? {
        guard let message = managedObject as? ZMAssetClientMessage else {
            WireLogger.assets.error("Could not cast to ZMAssetClientMessage, it is \(type(of: managedObject)))")
            return nil
        }
        guard let asset = message.assets.first(where: { !$0.isUploaded }) else { return nil }

        return requestForUploadingAsset(asset, for: message, apiVersion: apiVersion)
    }

    private func requestForUploadingAsset(
        _ asset: AssetType,
        for message: ZMAssetClientMessage,
        apiVersion: APIVersion
    ) -> ZMUpstreamRequest? {
        let logAttributes: LogAttributes = [
            .public: true,
            .nonce: message.nonce?.safeForLoggingDescription ?? "<nil>"
        ]

        guard let data = asset.encrypted else {
            WireLogger.assets.warn(
                "Encrypted data not available",
                attributes: logAttributes
            )
            return nil
        }

        guard let conversation = message.conversation else {
            WireLogger.assets.warn(
                "Trying to send message that doesn't have a conversation",
                attributes: logAttributes
            )
            return nil
        }

        let retention = AssetRequestFactory.Retention(conversation: conversation)

        var extraMetaData: AssetRequestFactory.AssetAuditLogMetaData?
        if shouldUploadExtraMetaData {
            guard
                let asset = message.underlyingMessage?.assetData?.original,
                let domain = conversation.domain ?? localDomain
            else {
                WireLogger.assets.warn(
                    "should include extra metadata but not able to",
                    attributes: logAttributes
                )
                return nil
            }

            let conversationID = QualifiedID(
                uuid: conversation.remoteIdentifier,
                domain: domain
            )

            extraMetaData = .init(
                conversationID: conversationID,
                fileName: asset.name,
                mimeType: asset.mimeType
            )
        }

        WireLogger.assets.info(
            "sending request for asset",
            attributes: logAttributes
        )
        let request: ZMTransportRequest? = if shouldUseBackgroundSession {
            requestFactory.backgroundUpstreamRequestForAsset(
                message: message,
                withData: data,
                shareable: false,
                retention: retention,
                assetAuditLogMetaData: extraMetaData,
                apiVersion: apiVersion
            )
        } else {
            requestFactory.upstreamRequestForAsset(
                withData: data,
                shareable: false,
                retention: retention,
                assetAuditLogMetaData: extraMetaData,
                apiVersion: apiVersion
            )
        }

        guard let request else {
            return nil
        }

        request.add(ZMTaskCreatedHandler(on: managedObjectContext) { identifier in
            message.associatedTaskIdentifier = identifier
        })

        // So the identifier is only set while the request is in flight. It's set again for the next attempt.
        request.add(ZMCompletionHandler(on: managedObjectContext) { _ in
            message.associatedTaskIdentifier = nil
        })

        request.add(ZMTaskProgressHandler(on: managedObjectContext) { progress in
            message.progress = progress
            self.managedObjectContext.enqueueDelayedSave()
        })

        return ZMUpstreamRequest(keys: [#keyPath(ZMAssetClientMessage.transferState)], transportRequest: request)
    }

    public func updateUpdatedObject(
        _ managedObject: ZMManagedObject,
        requestUserInfo: [AnyHashable: Any]? = nil,
        response: ZMTransportResponse,
        keysToParse: Set<String>
    ) -> Bool {
        if let message = managedObject as? ZMAssetClientMessage {
            // The upload may have finished before it could be cancelled. Then it's processed as usual: a retry
            // sends the message without uploading the asset again.
            _ = pendingUploadDeadlineTimer.takeResponseOfCancelledUpload(for: message)
        }
        guard
            response.result == .success,
            let message = managedObject as? ZMAssetClientMessage,
            let asset = message.assets.first(where: { !$0.isUploaded })
        else {
            WireLogger.assets.warn("response for asset not processed")
            return false
        }

        WireLogger.assets.debug(
            "processing response for asset",
            attributes: [.nonce: message.nonce?.safeForLoggingDescription ?? "<nil>"]
        )
        guard
            let payload = response.payload?.asDictionary(),
            let assetId = payload["key"] as? String
        else {
            fatal("No asset ID present in payload")
        }

        let token = payload["token"] as? String
        let domain = payload["domain"] as? String

        asset.updateWithAssetId(
            assetId,
            token: token,
            domain: domain
        )

        WireLogger.assets.debug(
            "processed response for asset",
            attributes: [.nonce: message.nonce?.safeForLoggingDescription ?? "<nil>"]
        )

        managedObjectContext.zm_fileAssetCache.deleteTransportData(for: message)

        if message.processingState == .done {
            message.updateTransferState(.uploaded, synchronize: false)
            WireLogger.assets.debug(
                "message with asset uploaded",
                attributes: [.nonce: message.nonce?.safeForLoggingDescription ?? "<nil>"]
            )
            return false
        } else {
            // There are more assets to upload
            WireLogger.assets.debug(
                "more assets to upload",
                attributes: [.nonce: message.nonce?.safeForLoggingDescription ?? "<nil>"]
            )

            return true
        }
    }

    public func shouldRetryToSyncAfterFailed(
        toUpdate managedObject: ZMManagedObject,
        request upstreamRequest: ZMUpstreamRequest,
        response: ZMTransportResponse,
        keysToParse keys: Set<String>
    ) -> Bool {
        guard let message = managedObject as? ZMAssetClientMessage else {
            return false
        }
        // The upload already failed when its request was cancelled, and may have been retried since.
        guard !pendingUploadDeadlineTimer.takeResponseOfCancelledUpload(for: message) else {
            return isRetriedUpload(message)
        }

        message.expire(withReason: .other)
        managedObjectContext.zm_fileAssetCache.deleteTransportData(for: message)
        return false
    }

    public func requestExpired(
        for managedObject: ZMManagedObject,
        forKeys keys: Set<String>
    ) {
        guard let message = managedObject as? ZMAssetClientMessage else {
            return
        }
        // The upload already failed when its request was cancelled, and may have been retried since.
        guard !pendingUploadDeadlineTimer.takeResponseOfCancelledUpload(for: message) else {
            if isRetriedUpload(message) {
                // The failed request reset the modified key the retry set, so the upload has to be synced again.
                message.setLocallyModifiedKeys([#keyPath(ZMAssetClientMessage.transferState)])
                upstreamSync.objectsDidChange([message])
                RequestAvailableNotification.notifyNewRequestsAvailable(self)
            }
            return
        }

        message.expire(withReason: .other)
        managedObjectContext.zm_fileAssetCache.deleteTransportData(for: message)
    }

    private func isRetriedUpload(_ message: ZMAssetClientMessage) -> Bool {
        !message.isExpired && message.transferState == .uploading
    }

    public func objectToRefetchForFailedUpdate(of managedObject: ZMManagedObject) -> ZMManagedObject? {
        nil
    }

    public func shouldProcessUpdatesBeforeInserts() -> Bool {
        false
    }

}

// MARK: - Pending upload deadline

/// Fails asset uploads that waited for the network longer than `ZMOTRMessage.maxPendingDuration`, so the user
/// can retry them. Uploads otherwise wait for the network indefinitely. Only applies with the offline pending
/// messages flag enabled, and not to self-deleting messages, like for text messages.
///
/// The exception are uploads interrupted in an earlier runtime, which are resumed at launch since all change
/// trackers take part in the initial fetch (WPB-29555). The ones that passed their deadline are failed at launch
/// also without the flag and for self-deleting messages, so that nothing the user gave up on long ago is sent
/// without user action (WPB-30213). Release 4.33 got a separate fix for this in `AssetV3UploadRequestStrategy`
/// ("fix: expire stale asset uploads instead of resuming them at startup - WPB-30213"), which wasn't cherry-picked
/// to develop in favor of this one.
///
/// It waits on the continuous clock, which keeps running while the device sleeps, unlike `ZMMessageTimer`.
final class PendingUploadDeadlineTimer: NSObject, ZMContextChangeTracker {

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

    /// Not limited to the offline pending messages flag, see `failUploadsThatPassedPendingDeadline(_:)`.
    func fetchRequestForTrackedObjects() -> NSFetchRequest<NSFetchRequestResult>? {
        ZMAssetClientMessage.sortedFetchRequest(with: isUploadingPredicate)
    }

    func addTrackedObjects(_ objects: Set<NSManagedObject>) {
        failUploadsThatPassedPendingDeadline(objects)
        // The uploads were started before the app was launched, so the responses of their requests won't arrive.
        update(objects, requestsCanRespond: false)
    }

    /// Fails the uploads interrupted in an earlier runtime that passed their deadline, instead of resuming them.
    /// Also applies without the offline pending messages flag and to self-deleting messages - WPB-30213.
    private func failUploadsThatPassedPendingDeadline(_ objects: Set<NSManagedObject>) {
        for case let message as ZMAssetClientMessage in objects
            where !message.isZombieObject
            && isUploadingPredicate.evaluate(with: message)
            && message.hasPassedPendingDeadline {
            // The uploads were started before the app was launched, so the responses of their requests won't arrive.
            fail(message, requestCanRespond: false)
        }
    }

    func objectsDidChange(_ objects: Set<NSManagedObject>) {
        update(objects, requestsCanRespond: true)
    }

    /// - Parameter requestsCanRespond: Whether the upload requests of the messages were started by this process,
    ///   so their responses can still arrive after failing the messages.
    private func update(_ objects: Set<NSManagedObject>, requestsCanRespond: Bool) {
        guard DeveloperFlag.offlinePendingMessages.isOn else { return }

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

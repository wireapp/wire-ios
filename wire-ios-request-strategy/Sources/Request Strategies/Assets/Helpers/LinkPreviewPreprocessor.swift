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
import GenericMessageProtocol
import WireDataModel
import WireLinkPreview
import WireLogging
import WireUtilities

@objcMembers
public final class LinkPreviewPreprocessor: LinkPreprocessor<LinkMetadata> {

    fileprivate let linkPreviewDetector: LinkPreviewDetectorType

    public init(linkPreviewDetector: LinkPreviewDetectorType, managedObjectContext: NSManagedObjectContext) {
        self.linkPreviewDetector = linkPreviewDetector
        super.init(managedObjectContext: managedObjectContext)
    }

    public override func fetchRequestForTrackedObjects() -> NSFetchRequest<NSFetchRequestResult>? {
        let predicate = NSPredicate(
            format: "%K == %d",
            ZMClientMessage.linkPreviewStateKey,
            ZMLinkPreviewState.waitingToBeProcessed.rawValue
        )
        return ZMClientMessage.sortedFetchRequest(with: predicate)
    }

    override func objectsToPreprocess(_ object: NSObject) -> ZMClientMessage? {
        guard let message = object as? ZMClientMessage else { return nil }
        return message.linkPreviewState == .waitingToBeProcessed ? message : nil
    }

    override func processLinks(in message: ZMClientMessage, text: String, excluding excludedRanges: [NSRange]) {
        linkPreviewDetector.downloadLinkPreviews(inText: text, excluding: excludedRanges) { [weak self] linkPreviews in
            self?.managedObjectContext.performGroupedBlock {
                self?.didProcessMessage(message, result: linkPreviews)
            }
        }
    }

    override func didProcessMessage(
        _ message: ZMClientMessage,
        result linkPreviews: [LinkMetadata]
    ) {
        finishProcessing(message)

        defer {
            // The change processor is called as a response to a context save,
            // which is why we need to enque a save maually here
            managedObjectContext.enqueueDelayedSave()
        }

        guard
            let preview = linkPreviews.first,
            let messageText = message.textMessageData?.messageText,
            let mentions = message.textMessageData?.mentions,
            !message.isObfuscated
        else {
            message.linkPreviewState = .done
            return
        }

        let updatedText = Text(
            content: messageText,
            mentions: mentions,
            linkPreviews: [preview],
            replyingTo: nil
        )

        let updatedMessage = GenericMessage(
            content: updatedText,
            nonce: message.nonce!,
            expiresAfterTimeInterval: message.deletionTimeout
        )

        do {
            try message.setUnderlyingMessage(updatedMessage)
        } catch {
            WireLogger.assets.warn("Failed to set link preview; resetting state for retry.", attributes: .safePublic)
            message.linkPreviewState = .waitingToBeProcessed
            return
        }

        if let imageData = preview.imageData.first {
            managedObjectContext.zm_fileAssetCache.storeOriginalImage(
                data: imageData,
                for: message
            )
            message.linkPreviewState = .downloaded
        } else {
            message.linkPreviewState = .uploaded
        }
    }

}

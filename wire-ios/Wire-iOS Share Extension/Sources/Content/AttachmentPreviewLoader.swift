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

import AVFoundation
import ImageIO
import MobileCoreServices
import QuickLookThumbnailing
import UIKit
import UniformTypeIdentifiers
import WireDesign

/// The description of the preview that can be displayed for an attachment.

enum PreviewItem {
    case image(UIImage)
    case remoteURL(URL)
    case placeholder(StyleKitIcon)
}

/// Determines the preview for the content that is being shared.
enum AttachmentPreviewLoader {

    /// Fetches the preview item of the main attachment in the background and provided the result to the UI
    /// for displaying it to the user.
    ///
    /// - parameter text: The text of the message. Its first link is used if there is no other link.
    /// - parameter extensionContext: The context holding the shared attachments.
    /// - parameter completionHandler: The block of code that provided the result of the preview lookup.
    /// - parameter item: The preview item for the attachment, if it could be determined.
    /// - parameter displayMode: The special mode in which the preview should displayed, if any.

    static func fetchMainAttachmentPreview(
        text: String?,
        extensionContext: NSExtensionContext?,
        _ completionHandler: @escaping (
            _ item: PreviewItem?,
            _ displayMode: PreviewDisplayMode?
        ) -> Void
    ) {
        func completeTask(_ result: PreviewItem?, _ preferredDisplayMode: PreviewDisplayMode?) {
            DispatchQueue.main.async { completionHandler(result, preferredDisplayMode) }
        }

        DispatchQueue.global(qos: .userInitiated).async {

            guard let attachments = appendLinkFromTextIfNeeded(text: text, extensionContext: extensionContext),
                  let (attachmentType, attachment) = attachments.main else {
                completeTask(nil, nil)
                return
            }

            let numberOfAttachments = attachments.values.reduce(0) { $0 + $1.count }
            let defaultDisplayMode: PreviewDisplayMode? = numberOfAttachments > 1 ? .mixed(numberOfAttachments, nil) :
                nil

            switch attachmentType {

            case .walletPass, .image, .rawFile, .fileUrl:
                loadSystemPreviewForAttachment(attachment, type: attachmentType) { image, preferredDisplayMode in
                    completeTask(image, .combined(defaultDisplayMode, preferredDisplayMode))
                }

            case .video:
                loadSystemPreviewForAttachment(attachment, type: attachmentType) { image, preferredDisplayMode in
                    completeTask(image, .combined(defaultDisplayMode, preferredDisplayMode) ?? .video)
                }

            case .url:
                let displayMode = PreviewDisplayMode.combined(defaultDisplayMode, .placeholder)

                attachment.fetchURL {
                    if let url = $0 {
                        // Providers that only offer `public.file-url` are sorted as URLs.
                        guard !url.isFileURL else {
                            if let thumbnail = securityScopedFileThumbnail(url: url) {
                                completeTask(.image(thumbnail), defaultDisplayMode)
                            } else {
                                completeTask(.placeholder(.document), displayMode)
                            }
                            return
                        }
                        completeTask(.remoteURL(url), displayMode)
                    } else {
                        completeTask(.placeholder(.paperclip), displayMode)
                    }
                }
            }
        }
    }

    private static func appendLinkFromTextIfNeeded(
        text: String?,
        extensionContext: NSExtensionContext?
    ) -> [AttachmentType: [NSItemProvider]]? {

        guard let text,
              var attachments = extensionContext?.attachments else {
            return nil
        }

        let matches = text.URLsInString

        if let match = matches.first,
           let item = NSItemProvider(contentsOf: match),
           attachments.filter(\.hasURL).isEmpty {
            attachments.append(item)
        }

        return attachments.sorted
    }

    /// Loads the system preview for the item, if possible.
    ///
    /// The system preview is only available if the sharing app provides one, which e.g. Photos doesn't.
    /// In that case a thumbnail is created from the attachment itself, and the placeholder icon is the last resort.

    private static func loadSystemPreviewForAttachment(
        _ item: NSItemProvider,
        type: AttachmentType,
        completionHandler: @escaping (PreviewItem, PreviewDisplayMode?) -> Void
    ) {
        item
            .loadPreviewImage(options: [
                NSItemProviderPreferredImageSizeKey: PreviewDisplayMode
                    .pixelSize
            ]) { container, error in
                let systemPreview: UIImage? = switch container {
                case let image as UIImage: image
                case let data as Data: UIImage(data: data)
                default: nil
                }

                if error == nil, let systemPreview {
                    completionHandler(.image(systemPreview), nil)
                    return
                }

                loadThumbnail(for: item, type: type) { thumbnail in
                    if let thumbnail {
                        completionHandler(.image(thumbnail), nil)
                    } else {
                        let fallbackIcon = Self.fallbackIcon(forAttachment: item, ofType: type)
                        completionHandler(.placeholder(fallbackIcon), .placeholder)
                    }
                }
            }
    }

    // MARK: - Thumbnails

    /// Creates a small thumbnail from the attachment.
    ///
    /// Images are not fully decoded, to stay within the memory limit of the extension.
    /// Other files use the QuickLook thumbnail, e.g. the first page of a PDF.
    private static func loadThumbnail(
        for item: NSItemProvider,
        type: AttachmentType,
        completion: @escaping (UIImage?) -> Void
    ) {
        let contentType: UTType
        switch type {
        case .image:
            contentType = .image
        case .video:
            contentType = .movie
        case .rawFile, .walletPass:
            contentType = .content
        case .fileUrl:
            loadFileURLThumbnail(for: item, completion: completion)
            return
        case .url:
            completion(nil)
            return
        }

        guard let typeIdentifier = item.registeredTypeIdentifiers.first(where: {
            UTType($0)?.conforms(to: contentType) == true
        }) else {
            completion(nil)
            return
        }

        // The file is deleted once the handler returns, so the thumbnail is created inside it.
        item.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
            if let url {
                switch type {
                case .image: completion(imageThumbnail(url: url))
                case .video: completion(videoThumbnail(url: url))
                default: completion(fileThumbnail(url: url))
                }
                return
            }

            guard type == .image else {
                completion(nil)
                return
            }

            // Some apps only provide the image data, without a file.
            item.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                let source = data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                completion(source.flatMap(imageThumbnail(source:)))
            }
        }
    }

    private static func imageThumbnail(url: URL) -> UIImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(imageThumbnail(source:))
    }

    private static func imageThumbnail(source: CGImageSource) -> UIImage? {
        let pixelSize = PreviewDisplayMode.pixelSize
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(pixelSize.width, pixelSize.height)
        ]

        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map(UIImage.init(cgImage:))
    }

    private static func videoThumbnail(url: URL) -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = PreviewDisplayMode.pixelSize

        // Waits for the result, because the file is only available until the caller returns.
        let semaphore = DispatchSemaphore(value: 0)
        var thumbnail: UIImage?
        generator.generateCGImageAsynchronously(for: .zero) { image, _, _ in
            thumbnail = image.map(UIImage.init(cgImage:))
            semaphore.signal()
        }
        semaphore.wait()

        return thumbnail
    }

    /// Creates the thumbnail for an attachment that only provides the URL of a file, e.g. from the Files app.
    private static func loadFileURLThumbnail(for item: NSItemProvider, completion: @escaping (UIImage?) -> Void) {
        item.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { url, _ in
            guard let url = url as? URL, url.isFileURL else {
                completion(nil)
                return
            }

            completion(securityScopedFileThumbnail(url: url))
        }
    }

    /// Returns the QuickLook thumbnail of a file that may be outside the extension's sandbox.
    private static func securityScopedFileThumbnail(url: URL) -> UIImage? {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        return fileThumbnail(url: url)
    }

    /// Returns the QuickLook thumbnail of the file, or `nil` if there is none.
    ///
    /// Generic file icons are not used, so that the placeholder is shown instead.
    private static func fileThumbnail(url: URL) -> UIImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: PreviewDisplayMode.size,
            scale: PreviewDisplayMode.pixelSize.width / PreviewDisplayMode.size.width,
            representationTypes: .thumbnail
        )

        // Waits for the result, because the file is only available until the caller returns.
        let semaphore = DispatchSemaphore(value: 0)
        var thumbnail: UIImage?
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
            thumbnail = representation?.uiImage
            semaphore.signal()
        }
        semaphore.wait()

        return thumbnail.map(withBorder)
    }

    /// Adds a thin border, because many thumbnails show a white page, which isn't visible on the white background.
    private static func withBorder(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            image.draw(at: .zero)
            let lineWidth = 1 / image.scale
            UIColor.gray.setStroke()
            context.cgContext.setLineWidth(lineWidth)
            context.cgContext.stroke(CGRect(origin: .zero, size: image.size).insetBy(
                dx: lineWidth / 2,
                dy: lineWidth / 2
            ))
        }
    }

    /// Returns the placeholder icon for the attachment of the specified type.
    private static func fallbackIcon(forAttachment item: NSItemProvider, ofType type: AttachmentType) -> StyleKitIcon {
        switch type {
        case .video:
            .movie
        case .image:
            .photo
        case .walletPass:
            .document
        case .rawFile, .fileUrl:
            if item.hasItemConformingToTypeIdentifier(UTType.audio.identifier) {
                .microphone
            } else {
                .document
            }
        case .url:
            .paperclip
        }
    }
}

// MARK: - PreviewDisplayMode.combined

private extension PreviewDisplayMode {

    /// Combines the current display mode with the current one if they're compatible.
    static func combined(
        _ defaultDisplayMode: PreviewDisplayMode?,
        _ preferredDisplayMode: PreviewDisplayMode?
    ) -> Self? {

        guard let defaultDisplayMode else { return preferredDisplayMode }
        guard case let .mixed(count, _) = defaultDisplayMode else { return defaultDisplayMode }
        return .mixed(count, preferredDisplayMode)
    }
}

// MARK: - Attachment Main

private extension [AttachmentType: [NSItemProvider]] {

    /// Determines the main preview item for the post.
    ///
    /// We determine this using the following rules:
    /// - media = video AND/OR photo
    /// - passes OR media OR file
    /// - passes OR media OR file > URL
    /// - video > photo

    var main: (AttachmentType, NSItemProvider)? {
        let sortedAttachments = self

        for attachmentType in AttachmentType.allCases {
            if let item = sortedAttachments[attachmentType]?.first {
                return (attachmentType, item)
            }
        }

        return nil
    }

}

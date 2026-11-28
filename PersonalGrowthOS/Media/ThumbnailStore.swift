import Foundation
import ImageIO
import UIKit

final class ThumbnailStore {
    private let rootURL: URL
    private let mediaStore: MediaStore
    private let fileManager: FileManager

    init(rootURL: URL, mediaStore: MediaStore, fileManager: FileManager = .default) {
        self.rootURL = rootURL
        self.mediaStore = mediaStore
        self.fileManager = fileManager
    }

    func image(for metadata: ImageMetadata, maximumPixelSize: Int = 512) -> UIImage? {
        guard let originalURL = try? mediaStore.fileURL(for: metadata.relativePath),
              fileManager.fileExists(atPath: originalURL.path) else {
            removeThumbnail(for: metadata.id)
            return nil
        }
        let cacheURL = rootURL.appendingPathComponent("\(metadata.id.uuidString.lowercased()).jpg")
        if let image = UIImage(contentsOfFile: cacheURL.path) {
            return image
        }
        guard let image = Self.downsampledImage(
            at: originalURL,
            maximumPixelSize: maximumPixelSize
        ) else { return nil }
        if let data = image.jpegData(compressionQuality: 0.8) {
            try? fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
            try? data.write(to: cacheURL, options: .atomic)
        }
        return image
    }

    static func downsampledImage(at url: URL, maximumPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return downsample(source, maximumPixelSize: maximumPixelSize)
    }

    static func previewImage(at url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return nil }
        // Budget by area so a tall screenshot can keep more lines at readable resolution.
        let scale = min(1, (8_000_000 / (width * height)).squareRoot())
        let edge = max(1, Int(min(16_384, max(width, height) * scale)))
        return downsample(source, maximumPixelSize: edge, decodeImmediately: true)
    }

    private static func downsample(_ source: CGImageSource, maximumPixelSize: Int,
                                   decodeImmediately: Bool = false) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: decodeImmediately,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    func removeThumbnail(for imageID: UUID) {
        let url = rootURL.appendingPathComponent("\(imageID.uuidString.lowercased()).jpg")
        try? fileManager.removeItem(at: url)
    }

    func reconcile(liveImageIDs: Set<UUID>) throws -> Int {
        guard fileManager.fileExists(atPath: rootURL.path),
              let enumerator = fileManager.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isRegularFileKey]
              ) else { return 0 }
        var removedCount = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true,
                  url.pathExtension.lowercased() == "jpg",
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  !liveImageIDs.contains(id) else { continue }
            try fileManager.removeItem(at: url)
            removedCount += 1
        }
        return removedCount
    }
}

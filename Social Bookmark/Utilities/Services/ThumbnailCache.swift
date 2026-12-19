import Foundation
import ImageIO
import UIKit

/// Decodes `Data` thumbnails off the main thread at the target pixel size using
/// `CGImageSourceCreateThumbnailAtIndex` and caches them in memory with `NSCache`.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 200
        cache.totalCostLimit = 24 * 1024 * 1024 // ~24 MB
        return cache
    }()

    private init() {}

    func cacheKey(for data: Data, maxPixelSize: CGFloat) -> String {
        let bucket = Int((maxPixelSize / 16).rounded(.up)) * 16
        let prefix = data.prefix(32).hashValue
        let suffix = data.suffix(32).hashValue
        return "thumb_\(data.count)_\(prefix)_\(suffix)_\(bucket)"
    }

    func cachedImage(for data: Data, maxPixelSize: CGFloat) -> UIImage? {
        cache.object(forKey: cacheKey(for: data, maxPixelSize: maxPixelSize) as NSString)
    }

    func decodeThumbnail(for data: Data, maxPixelSize: CGFloat) async -> UIImage? {
        let key = cacheKey(for: data, maxPixelSize: maxPixelSize) as NSString
        if let existing = cache.object(forKey: key) {
            return existing
        }

        let targetPixels = max(32, Int(maxPixelSize.rounded(.up)))
        let image: UIImage? = await Task.detached(priority: .userInitiated) {
            let options: [CFString: Any] = [
                kCGImageSourceShouldCache: false
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
                return nil
            }
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: targetPixels
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: cgImage)
        }.value

        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            cache.setObject(image, forKey: key, cost: cost)
        }
        return image
    }
}

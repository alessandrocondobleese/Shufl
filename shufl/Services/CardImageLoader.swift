import Foundation
import ImageIO
import Observation
import UIKit

nonisolated enum CardImageSize: Hashable, Sendable {
    case thumbnail
    case medium
    case full

    var maxPixelSize: Int? {
        switch self {
        case .thumbnail: 220
        case .medium: 480
        case .full: nil
        }
    }
}

private actor ImageDecodeLimiter {
    private let maxConcurrent: Int
    private var activeCount = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(maxConcurrent: Int = 4) {
        self.maxConcurrent = maxConcurrent
    }

    func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if activeCount < maxConcurrent {
            activeCount += 1
            return true
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
        if Task.isCancelled {
            release()
            return false
        }
        return true
    }

    func release() {
        if let next = waiters.first {
            waiters.removeFirst()
            next.resume()
        } else {
            activeCount = max(0, activeCount - 1)
        }
    }
}

@Observable
final class CardImageLoader {
    @ObservationIgnored
    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 600
        cache.totalCostLimit = 128 * 1024 * 1024
        return cache
    }()

    @ObservationIgnored
    private let imageBundleURL: URL?

    @ObservationIgnored
    private let limiter = ImageDecodeLimiter(maxConcurrent: 4)

    init(bundle: Bundle = .main) {
        self.imageBundleURL = bundle.url(forResource: "CardImages", withExtension: "bundle")
    }

    func cachedImage(imageName: String, size: CardImageSize) -> UIImage? {
        cache.object(forKey: cacheKey(imageName: imageName, size: size))
    }

    func loadImage(imageName: String, size: CardImageSize) async -> UIImage? {
        let key = cacheKey(imageName: imageName, size: size)
        if let existing = cache.object(forKey: key) {
            return existing
        }
        guard !Task.isCancelled, let url = imageBundleURL?.appending(path: imageName) else {
            return nil
        }

        let acquired = await limiter.acquire()
        guard acquired else { return nil }
        defer {
            Task { await limiter.release() }
        }

        if let existing = cache.object(forKey: key) {
            return existing
        }
        guard !Task.isCancelled else { return nil }

        let image = await Self.decodeImage(at: url, maxPixelSize: size.maxPixelSize)
        if let image {
            let bytes = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            cache.setObject(image, forKey: key, cost: max(bytes, 1))
        }
        return image
    }

    private func cacheKey(imageName: String, size: CardImageSize) -> NSString {
        "\(imageName)_\(size)" as NSString
    }

    @concurrent
    private static func decodeImage(at url: URL, maxPixelSize: Int?) async -> UIImage? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        if let maxPixelSize {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: cgImage)
        } else {
            let options: [CFString: Any] = [
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: cgImage)
        }
    }
}

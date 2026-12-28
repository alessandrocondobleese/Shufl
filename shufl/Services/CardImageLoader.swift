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
        case .thumbnail: 260
        case .medium: 560
        case .full: nil
        }
    }
}

private actor ImageDecodeLimiter {
    private let maxConcurrent: Int
    private var activeCount = 0
    private var waiterOrder: [UUID] = []
    private var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]

    init(maxConcurrent: Int = 4) {
        self.maxConcurrent = maxConcurrent
    }

    func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if activeCount < maxConcurrent {
            activeCount += 1
            return true
        }
        let token = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                waiterOrder.append(token)
                waiters[token] = continuation
            }
        } onCancel: {
            Task { await self.cancelWaiter(token) }
        }
    }

    private func cancelWaiter(_ token: UUID) {
        guard let continuation = waiters.removeValue(forKey: token) else { return }
        waiterOrder.removeAll { $0 == token }
        continuation.resume(returning: false)
    }

    func release() {
        // LIFO scheduling prioritizes newly visible cards during fast scrolling
        while let nextID = waiterOrder.popLast() {
            if let next = waiters.removeValue(forKey: nextID) {
                next.resume(returning: true)
                return
            }
        }
        activeCount = max(0, activeCount - 1)
    }
}

private actor InFlightImageTasks {
    private struct Entry {
        let token: UUID
        let task: Task<UIImage?, Never>
        var refCount: Int
    }

    private var entries: [String: Entry] = [:]

    func acquire(key: String, create: (UUID) -> Task<UIImage?, Never>) -> Task<UIImage?, Never> {
        if var existing = entries[key], !existing.task.isCancelled {
            existing.refCount += 1
            entries[key] = existing
            return existing.task
        }
        let token = UUID()
        let task = create(token)
        entries[key] = Entry(token: token, task: task, refCount: 1)
        return task
    }

    func release(key: String, cancelIfUnused: Bool) {
        guard var existing = entries[key] else { return }
        existing.refCount -= 1
        if existing.refCount <= 0 {
            if cancelIfUnused {
                existing.task.cancel()
            }
            entries.removeValue(forKey: key)
        } else {
            entries[key] = existing
        }
    }

    func finish(key: String, token: UUID) {
        if entries[key]?.token == token {
            entries.removeValue(forKey: key)
        }
    }
}

@Observable
final class CardImageLoader {
    @ObservationIgnored
    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 450
        cache.totalCostLimit = 80 * 1024 * 1024
        return cache
    }()

    @ObservationIgnored
    private let imageBundleURL: URL?

    @ObservationIgnored
    private let limiter = ImageDecodeLimiter(maxConcurrent: 4)

    @ObservationIgnored
    private let inFlight = InFlightImageTasks()

    @ObservationIgnored
    private var memoryWarningObserver: (any NSObjectProtocol)?

    init(bundle: Bundle = .main) {
        self.imageBundleURL = bundle.url(forResource: "CardImages", withExtension: "bundle")
        let cacheRef = self.cache
        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            cacheRef.removeAllObjects()
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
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

        let keyStr = key as String
        let task = await inFlight.acquire(key: keyStr) { token in
            Task.detached(priority: .userInitiated) { [limiter, cache, inFlight] in
                defer {
                    Task { await inFlight.finish(key: keyStr, token: token) }
                }
                let acquired = await limiter.acquire()
                guard acquired else { return nil }
                defer {
                    Task { await limiter.release() }
                }
                if let cached = cache.object(forKey: key) {
                    return cached
                }
                guard !Task.isCancelled else { return nil }
                let image = await Self.decodeImage(at: url, maxPixelSize: size.maxPixelSize)
                if let image {
                    let bytes = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
                    cache.setObject(image, forKey: key, cost: max(bytes, 1))
                }
                return image
            }
        }
        return await withTaskCancellationHandler {
            let result = await task.value
            await inFlight.release(key: keyStr, cancelIfUnused: false)
            return result
        } onCancel: {
            Task { await self.inFlight.release(key: keyStr, cancelIfUnused: true) }
        }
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

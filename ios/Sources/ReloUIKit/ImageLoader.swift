#if canImport(UIKit)
import UIKit
import ImageIO

public protocol RemoteImageLoading: Sendable {
    func image(source: URL, targetSize: CGSize, scale: CGFloat) async throws -> UIImage
}

enum ImageTarget {
    static func pixels(_ size: CGSize, scale: CGFloat) -> Int {
        // ImageIO uses the longest edge. Buckets prevent adjacent layout proposals from
        // duplicating a download/decode and always round up to avoid blurry thumbnails.
        let extent = max(size.width, size.height) * scale
        guard extent.isFinite else { return 2048 }
        return max(64, Int(ceil(min(2048, max(1, extent)) / 64)) * 64)
    }
}

public enum RemoteImageError: Error { case unsupportedURL, response, tooLarge, invalidImage }

public final class DefaultRemoteImageLoader: NSObject, RemoteImageLoading, URLSessionTaskDelegate, @unchecked Sendable {
    public static let shared = DefaultRemoteImageLoader()
    private let cache = NSCache<NSString, UIImage>(), semaphore = AsyncSemaphore(value: 4)
    private let requests = ImageRequests()
    private let redirectLock = NSLock(); private var redirects: [Int: Int] = [:]
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5; configuration.timeoutIntervalForResource = 5
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()
    public override init() { super.init(); cache.totalCostLimit = 16 * 1024 * 1024 }
    public func image(source: URL, targetSize: CGSize, scale: CGFloat) async throws -> UIImage {
        guard (source.scheme == "http" || source.scheme == "https"), source.user == nil, source.password == nil else { throw RemoteImageError.unsupportedURL }
        let pixels = ImageTarget.pixels(targetSize, scale: scale)
        let key = "\(source.absoluteString)|\(pixels)|\(scale)"
        if let image = cache.object(forKey: key as NSString) { return image }
        return try await requests.image(key: key) { [self] in
            // A request may have been queued while another request filled the cache.
            if let image = cache.object(forKey: key as NSString) { return image }
            return try await download(source: source, pixels: pixels, scale: scale, key: key)
        }
    }
    private func download(source: URL, pixels: Int, scale: CGFloat, key: String) async throws -> UIImage {
        try await semaphore.acquire(); defer { semaphore.release() }
        try Task.checkCancellation()
        let (bytes, response) = try await session.data(from: source)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw RemoteImageError.response }
        guard bytes.count <= 8 * 1024 * 1024 else { throw RemoteImageError.tooLarge }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let provider = CGImageSourceCreateWithData(bytes as CFData, options), CGImageSourceGetCount(provider) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(provider, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 32_768, height <= 32_768, width * height <= 64_000_000 else { throw RemoteImageError.invalidImage }
        let maxPixel = pixels
        let downsample = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel), kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(provider, 0, downsample), cgImage.width * cgImage.height <= 4_100_000 else { throw RemoteImageError.invalidImage }
        let image = UIImage(cgImage: cgImage, scale: scale, orientation: .up)
        cache.setObject(image, forKey: key as NSString, cost: cgImage.bytesPerRow * cgImage.height)
        return image
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirectLock.lock(); let count = (redirects[task.taskIdentifier] ?? 0) + 1; redirects[task.taskIdentifier] = count; redirectLock.unlock()
        let target = request.url
        if task.currentRequest?.url?.scheme == "https", target?.scheme == "http" { completionHandler(nil) }
        else if count > 3 || !["http", "https"].contains(target?.scheme ?? "") || target?.user != nil || target?.password != nil { completionHandler(nil) }
        else { completionHandler(request) }
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) { redirectLock.lock(); redirects.removeValue(forKey: task.taskIdentifier); redirectLock.unlock() }
}

/// Each caller owns a cancellable subscription. One canceled cell must not cancel
/// another cell's identical request; the last departing subscriber releases the work.
actor ImageRequests {
    private struct Entry {
        let generation: UUID, task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<UIImage, any Error>]
    }
    private var entries: [String: Entry] = [:]
    func image(key: String, load: @escaping @Sendable () async throws -> UIImage) async throws -> UIImage {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()); return }
                if var entry = entries[key] {
                    entry.waiters[id] = continuation; entries[key] = entry
                } else {
                    let generation = UUID()
                    let task = Task.detached(priority: .userInitiated) {
                        let result: Result<UIImage, any Error>
                        do { result = .success(try await load()) } catch { result = .failure(error) }
                        await self.complete(key, generation: generation, result: result)
                    }
                    entries[key] = Entry(generation: generation, task: task, waiters: [id: continuation])
                }
            }
        } onCancel: { Task { await self.cancel(key, id: id) } }
    }
    private func complete(_ key: String, generation: UUID, result: Result<UIImage, any Error>) {
        guard let entry = entries[key], entry.generation == generation else { return }
        entries.removeValue(forKey: key)
        for waiter in entry.waiters.values { waiter.resume(with: result) }
    }
    private func cancel(_ key: String, id: UUID) {
        guard var entry = entries[key], let waiter = entry.waiters.removeValue(forKey: id) else { return }
        if entry.waiters.isEmpty { entries.removeValue(forKey: key); entry.task.cancel() }
        else { entries[key] = entry }
        waiter.resume(throwing: CancellationError())
    }
}

final class AsyncSemaphore: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int
    private var waiters: [(UUID, CheckedContinuation<Void, any Error>)] = []
    init(value: Int) { self.value = value }
    func acquire() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                lock.lock()
                if Task.isCancelled { lock.unlock(); continuation.resume(throwing: CancellationError()) }
                else if value > 0 { value -= 1; lock.unlock(); continuation.resume() }
                else { waiters.append((id, continuation)); lock.unlock() }
            }
        } onCancel: { self.cancel(id) }
    }
    private func cancel(_ id: UUID) {
        lock.lock()
        guard let index = waiters.firstIndex(where: { $0.0 == id }) else { lock.unlock(); return }
        let waiter = waiters.remove(at: index).1; lock.unlock()
        waiter.resume(throwing: CancellationError())
    }
    func release() {
        lock.lock()
        if waiters.isEmpty { value += 1; lock.unlock() }
        else { let waiter = waiters.removeFirst().1; lock.unlock(); waiter.resume() }
    }
}
#endif

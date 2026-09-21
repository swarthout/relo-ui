#if canImport(UIKit)
import UIKit
import ImageIO

public protocol RemoteImageLoading: Sendable {
    func image(source: URL, targetSize: CGSize, scale: CGFloat) async throws -> UIImage
}

public enum RemoteImageError: Error { case unsupportedURL, response, tooLarge, invalidImage }

public final class DefaultRemoteImageLoader: NSObject, RemoteImageLoading, URLSessionTaskDelegate, @unchecked Sendable {
    public static let shared = DefaultRemoteImageLoader()
    private let cache = NSCache<NSString, UIImage>(), semaphore = AsyncSemaphore(value: 4)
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
        let pixels = CGSize(width: min(2048, max(1, targetSize.width * scale)), height: min(2048, max(1, targetSize.height * scale)))
        let key = "\(source.absoluteString)|\(Int(pixels.width))x\(Int(pixels.height))" as NSString
        if let image = cache.object(forKey: key) { return image }
        await semaphore.acquire(); defer { semaphore.release() }
        let (bytes, response) = try await session.data(from: source)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw RemoteImageError.response }
        guard bytes.count <= 8 * 1024 * 1024 else { throw RemoteImageError.tooLarge }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let provider = CGImageSourceCreateWithData(bytes as CFData, options), CGImageSourceGetCount(provider) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(provider, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 32_768, height <= 32_768, width * height <= 64_000_000 else { throw RemoteImageError.invalidImage }
        let maxPixel = min(2048, max(pixels.width, pixels.height))
        let downsample = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel), kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(provider, 0, downsample), cgImage.width * cgImage.height <= 4_100_000 else { throw RemoteImageError.invalidImage }
        let image = UIImage(cgImage: cgImage, scale: scale, orientation: .up)
        cache.setObject(image, forKey: key, cost: cgImage.bytesPerRow * cgImage.height)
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

private final class AsyncSemaphore: @unchecked Sendable {
    private let lock = NSLock(); private var value: Int; private var waiters: [CheckedContinuation<Void, Never>] = []
    init(value: Int) { self.value = value }
    func acquire() async { await withCheckedContinuation { continuation in lock.lock(); if value > 0 { value -= 1; lock.unlock(); continuation.resume() } else { waiters.append(continuation); lock.unlock() } } }
    func release() { lock.lock(); if waiters.isEmpty { value += 1; lock.unlock() } else { let waiter = waiters.removeFirst(); lock.unlock(); waiter.resume() } }
}
#endif

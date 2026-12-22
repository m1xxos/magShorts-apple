import ImageIO
import SwiftUI

struct Artwork: View {
    @Environment(Server.self) private var server
    @Environment(\.displayScale) private var displayScale
    @State private var bitmap: CGImage?
    @State private var loadedRequest: ArtworkRequest?
    let address: String?
    var requestSize: CGSize? = nil

    var body: some View {
        GeometryReader { geo in
            let request = ArtworkRequest(address: address, origin: server.origin,
                                         size: requestSize ?? geo.size, scale: displayScale)
            ZStack {
                LinearGradient(colors: [EditorialPalette.clay,
                                        Color(red: 0.22, green: 0.15, blue: 0.12)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if let request, let image = ArtworkLoader.shared.cachedImage(for: request)
                    ?? (loadedRequest?.url == request.url ? bitmap : nil) {
                    Image(decorative: image, scale: displayScale)
                        .resizable().scaledToFill()
                } else {
                    Image(systemName: "text.book.closed").font(.title2).foregroundStyle(.white.opacity(0.65))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .task(id: request) {
                guard let request else { bitmap = nil; loadedRequest = nil; return }
                if loadedRequest?.url != request.url { bitmap = nil; loadedRequest = nil }
                guard loadedRequest != request else { return }
                guard let image = try? await ArtworkLoader.shared.image(for: request), !Task.isCancelled else { return }
                bitmap = image
                loadedRequest = request
            }
        }
        .accessibilityHidden(true)
    }
}

struct ArtworkRequest: Hashable, Sendable {
    let url: URL
    let width: Int
    let height: Int

    init?(address: String?, origin: URL?, size: CGSize, scale: CGFloat) {
        guard let address, !address.isEmpty, let origin,
              var parts = URLComponents(url: origin.appendingPathComponent("api/images"), resolvingAgainstBaseURL: false),
              size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        parts.queryItems = [URLQueryItem(name: "u", value: address)]
        guard let url = parts.url else { return nil }
        self.url = url
        width = Self.bucket(size.width * scale)
        height = Self.bucket(size.height * scale)
    }

    private static func bucket(_ pixels: CGFloat) -> Int {
        let clamped = min(max(pixels, 1), 1_536)
        // Keep small icons and thumbnails cheap while absorbing minor layout changes.
        let step: CGFloat = clamped <= 384 ? 64 : 128
        return Int(ceil(clamped / step) * step)
    }

    fileprivate var cacheKey: NSString { "\(width)x\(height):\(url.absoluteString)" as NSString }

    func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let dimensions = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let originalWidth = dimensions[kCGImagePropertyPixelWidth] as? Double,
              let originalHeight = dimensions[kCGImagePropertyPixelHeight] as? Double,
              originalWidth > 0, originalHeight > 0 else { return nil }
        let orientation = dimensions[kCGImagePropertyOrientation] as? Int ?? 1
        let rotated = (5...8).contains(orientation)
        let displayWidth = rotated ? originalHeight : originalWidth
        let displayHeight = rotated ? originalWidth : originalHeight
        let longest = max(displayWidth, displayHeight)
        let ratio = max(Double(width) / displayWidth, Double(height) / displayHeight)
        let limit = min(longest, 1_536, ceil(longest * ratio))
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(limit)
        ] as CFDictionary)
    }
}

@MainActor
final class ArtworkLoader {
    static let shared = ArtworkLoader()

    private final class Bitmap {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private struct Loading {
        let id = UUID()
        let task: Task<CGImage, Error>
        var waiters: Set<UUID>
    }

    private let cache = NSCache<NSString, Bitmap>()
    private let session: URLSession
    private var loading: [ArtworkRequest: Loading] = [:]

    init() {
        cache.totalCostLimit = 32 * 1_024 * 1_024
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 4 * 1_024 * 1_024, diskCapacity: 32 * 1_024 * 1_024,
                                   diskPath: "MagShortsArtwork")
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
    }

    func cachedImage(for request: ArtworkRequest) -> CGImage? {
        cache.object(forKey: request.cacheKey)?.image
    }

    func image(for request: ArtworkRequest) async throws -> CGImage {
        try Task.checkCancellation()
        if let image = cachedImage(for: request) { return image }

        let waiter = UUID()
        let entry: Loading
        if var existing = loading[request] {
            existing.waiters.insert(waiter)
            entry = existing
        } else {
            let session = self.session
            let task = Task.detached(priority: .userInitiated) {
                let (data, response) = try await session.data(from: request.url)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let image = request.decode(data) else { throw URLError(.cannotDecodeContentData) }
                return image
            }
            entry = Loading(task: task, waiters: [waiter])
        }
        loading[request] = entry
        let loadID = entry.id
        return try await withTaskCancellationHandler {
            defer { release(request, load: loadID, waiter: waiter) }
            let image = try await entry.task.value
            try Task.checkCancellation()
            if cache.object(forKey: request.cacheKey) == nil {
                cache.setObject(Bitmap(image), forKey: request.cacheKey, cost: image.bytesPerRow * image.height)
            }
            return image
        } onCancel: {
            Task { await self.release(request, load: loadID, waiter: waiter) }
        }
    }

    private func release(_ request: ArtworkRequest, load id: UUID, waiter: UUID) {
        guard var entry = loading[request], entry.id == id else { return }
        entry.waiters.remove(waiter)
        if entry.waiters.isEmpty {
            loading.removeValue(forKey: request)
            entry.task.cancel()
        } else {
            loading[request] = entry
        }
    }
}

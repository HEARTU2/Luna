import AppKit
import LunaCore
import SwiftUI

/// Fetches listing artwork from Apple's image hosts. It keeps a small in-memory cache and no cookies.
private actor ArtworkLoader {
    static let shared = ArtworkLoader()

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private var cache: [URL: Data] = [:]
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    func data(for url: URL) async -> Data? {
        if let cached = cache[url] { return cached }
        let limit = 1024 * 1024
        guard isTrustedArtworkURL(url), let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= limit else { return nil }
        if cache.count >= 200 { cache.removeAll() }
        cache[url] = data
        return data
    }
}

struct ArtworkView: View {
    let url: URL?
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "app").font(.system(size: size * 0.45)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .accessibilityHidden(true)
        .task(id: url) {
            image = nil
            guard let url, let data = await ArtworkLoader.shared.data(for: url) else { return }
            image = NSImage(data: data)
        }
    }
}

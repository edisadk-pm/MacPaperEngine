import Foundation
import MacPaperCore

/// A wallpaper offered by an online source, before it is downloaded.
struct OnlineItem: Identifiable, Hashable {
    let provider: Wallpaper.Source.Provider
    let remoteID: String
    var id: String { "\(provider.rawValue).\(remoteID)" }

    let thumbnail: URL
    let pageURL: URL
    let file: URL
    let width: Int
    let height: Int

    var source: Wallpaper.Source {
        Wallpaper.Source(provider: provider, remoteID: remoteID, pageURL: pageURL)
    }
}

struct OnlineResults {
    let items: [OnlineItem]
    let hasMore: Bool
}

enum OnlineError: LocalizedError {
    case rateLimited, offline
    case server(provider: String, status: Int)
    case unreadable(provider: String)

    var errorDescription: String? {
        switch self {
        case .rateLimited: "Too many requests in a short time. Wait a minute and try again."
        case .offline: "You appear to be offline."
        case .server(let provider, let status): "\(provider) isn't responding right now (error \(status))."
        case .unreadable(let provider): "\(provider) sent a reply MacPaperEngine couldn't read."
        }
    }
}

/// Network access for the Online page. Only the app window uses it; the engine never goes online.
enum OnlineHTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        let cache = Paths.root.appendingPathComponent("Cache", isDirectory: true)
        configuration.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 200 << 20, directory: cache)
        configuration.requestCachePolicy = .useProtocolCachePolicy
        // A generic client name: nothing about the user or this Mac.
        configuration.httpAdditionalHeaders = ["User-Agent": "MacPaperEngine/\(Updater.currentVersion)"]
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    static func json(_ request: URLRequest, provider: String) async throws -> Any {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
            throw OnlineError.offline
        }
        // Non-HTTP sources, such as a local file in development, have no status.
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        switch status {
        case 200..<300: break
        case 429: throw OnlineError.rateLimited
        default: throw OnlineError.server(provider: provider, status: status)
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: data) else {
            throw OnlineError.unreadable(provider: provider)
        }
        return parsed
    }

    /// Downloads into MacPaper's own folder and reports progress on the main actor.
    static func download(_ url: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        try FileManager.default.createDirectory(at: Paths.downloads, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "dat" : url.pathExtension.lowercased()
        let destination = Paths.downloads.appendingPathComponent("\(UUID().uuidString).\(ext)")

        final class Box: @unchecked Sendable {
            var observation: NSKeyValueObservation?
            var task: URLSessionDownloadTask?
        }
        let box = Box()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                let task = session.downloadTask(with: url) { temporary, response, error in
                    box.observation = nil
                    if let error {
                        switch (error as? URLError)?.code {
                        case .cancelled?: continuation.resume(throwing: CancellationError())
                        case .notConnectedToInternet?: continuation.resume(throwing: OnlineError.offline)
                        default: continuation.resume(throwing: error)
                        }
                        return
                    }
                    // Non-HTTP sources, such as a local folder in development, have no status.
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                    guard (200..<300).contains(status), let temporary else {
                        continuation.resume(throwing: OnlineError.server(provider: url.host ?? "The server", status: status))
                        return
                    }
                    do {
                        try FileManager.default.moveItem(at: temporary, to: destination)
                        continuation.resume(returning: destination)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                box.observation = task.progress.observe(\.fractionCompleted) { value, _ in
                    let fraction = value.fractionCompleted
                    Task { @MainActor in progress(fraction) }
                }
                box.task = task
                task.resume()
            }
        } onCancel: {
            box.task?.cancel()
        }
    }
}

// MARK: - Wallhaven

/// Wallhaven's public API needs no account. Only images marked safe for work are requested.
enum Wallhaven {
    private static let api = URL(string: "https://wallhaven.cc/api/v1/")!

    static func search(query: String, page: Int) async throws -> OnlineResults {
        var components = URLComponents(url: api.appendingPathComponent("search"), resolvingAgainstBaseURL: false)!
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        components.queryItems = [
            URLQueryItem(name: "categories", value: "111"),
            URLQueryItem(name: "purity", value: "100"),
            URLQueryItem(name: "atleast", value: "1920x1080"),
            URLQueryItem(name: "ratios", value: "landscape"),
            URLQueryItem(name: "sorting", value: trimmed.isEmpty ? "toplist" : "relevance"),
            URLQueryItem(name: "page", value: String(page)),
        ] + (trimmed.isEmpty ? [URLQueryItem(name: "topRange", value: "1M")] : [URLQueryItem(name: "q", value: trimmed)])

        let json = try await OnlineHTTP.json(URLRequest(url: components.url!), provider: "Wallhaven")
        guard let root = json as? [String: Any], let data = root["data"] as? [[String: Any]] else {
            throw OnlineError.unreadable(provider: "Wallhaven")
        }
        let items = data.compactMap { entry -> OnlineItem? in
            guard let id = entry["id"] as? String,
                  (entry["purity"] as? String) == "sfw",
                  let page = (entry["url"] as? String).flatMap(URL.init(string:)),
                  let file = (entry["path"] as? String).flatMap(URL.init(string:)),
                  let thumbs = entry["thumbs"] as? [String: String],
                  let thumbnail = (thumbs["large"] ?? thumbs["original"]).flatMap(URL.init(string:)) else { return nil }
            return OnlineItem(provider: .wallhaven, remoteID: id, thumbnail: thumbnail, pageURL: page, file: file,
                              width: entry["dimension_x"] as? Int ?? 0, height: entry["dimension_y"] as? Int ?? 0)
        }
        let meta = root["meta"] as? [String: Any]
        let last = meta?["last_page"] as? Int ?? page
        return OnlineResults(items: items, hasMore: page < last)
    }

    /// The name and uploader for one wallpaper. Best effort: the download goes ahead without them.
    static func details(id: String) async -> (title: String?, author: String?) {
        guard let json = try? await OnlineHTTP.json(URLRequest(url: api.appendingPathComponent("w/\(id)")), provider: "Wallhaven"),
              let data = (json as? [String: Any])?["data"] as? [String: Any] else { return (nil, nil) }
        let tag = (data["tags"] as? [[String: Any]])?.first?["name"] as? String
        let author = (data["uploader"] as? [String: Any])?["username"] as? String
        return (tag.map(capitalizedWords), author)
    }

    private static func capitalizedWords(_ text: String) -> String {
        text.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

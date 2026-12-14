import Foundation
import Observation
import UIKit

enum AppLanguage: String, CaseIterable {
    case english = "en"
    case russian = "ru"

    static let preferenceKey = "app.language"

    var title: String { self == .english ? "English" : "Русский" }
    var locale: Locale { Locale(identifier: rawValue) }

    static var current: AppLanguage {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(AppLanguage.init(rawValue:)) ?? .english
    }

    static func text(_ key: String, _ arguments: CVarArg...) -> String {
        let language = current
        let bundle = Bundle.main.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:))
        let value = bundle?.localizedString(forKey: key, value: key, table: nil) ?? key
        return arguments.isEmpty ? value : String(format: value, locale: language.locale, arguments: arguments)
    }
}

struct Story: Codable, Identifiable, Hashable {
    let id: Int
    let link: String
    let title: String
    let summary: String?
    let image_url: String?
    let feed_title: String?
    let published_at: String?
}

struct SavedStory: Decodable {
    let id: Int
    let article_id: Int?
    let link: String
    let title: String
    let summary: String?
    let image_url: String?
    let feed_title: String?
    let published_at: String?

    var story: Story {
        Story(id: article_id ?? -id, link: link, title: title, summary: summary,
              image_url: image_url, feed_title: feed_title, published_at: published_at)
    }
}

struct Folder: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let feed_count: Int
    let preview_images: [String]?
    let include_in_main: Int?
    let include_in_digest: Int?
}

struct Feed: Decodable, Identifiable, Hashable {
    let id: Int
    let title: String
    let folder_id: Int?
    let enabled: Int?
    let failures: Int?
    let site_url: String?
    let url: String?
}

struct Ranked: Decodable { let articles: [Story] }
struct ArticleHeading: Decodable, Identifiable {
    let id: String
    let text: String
    let level: Int
}

struct BodyText: Decodable {
    let html: String?
    let status: String
    let headings: [ArticleHeading]?
    let reading_minutes: Int?
}
struct ArticleHighlight: Codable, Identifiable {
    let id: Int
    let quote: String
    let note: String?
    let orphaned: Bool?
}
struct Account: Decodable { let username: String }
struct Ack: Decodable { }

private struct StoryEvent: Encodable {
    let action: String
    let link: String
    let title: String
    let seconds: Int?
}

struct ServerError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// API credentials should only accompany requests to the configured endpoint.
private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@Observable @MainActor
final class Server {
    var address = UserDefaults.standard.string(forKey: "server") ?? ""
    var account: Account?
    var restoring = true
    var restoreError: String?
    var saved: [Story] = []
    var pending = Set<String>()
    var notice: String?
    private var readingProgress = UserDefaults.standard.dictionary(forKey: "readingProgress") as? [String: Double] ?? [:]
    private var epoch = UUID()
    private var savedRevision = 0
    private let session = URLSession(configuration: .default, delegate: RedirectPolicy(), delegateQueue: nil)

    var origin: URL? {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", parts.host?.isEmpty == false,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        return parts.url
    }

    func request<T: Decodable>(_ path: String, query: [String: String] = [:],
                               method: String = "GET", data: Data? = nil) async throws -> T {
        guard let origin, var parts = URLComponents(url: origin.appendingPathComponent("api/" + path),
                                                    resolvingAgainstBaseURL: false) else {
            throw ServerError(message: AppLanguage.text("Enter the HTTPS address of your magShorts server."))
        }
        let generation = epoch
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = parts.url else { throw URLError(.badURL) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 100)
        req.httpMethod = method
        req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if data != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (bytes, response) = try await session.data(for: req)
        guard generation == epoch else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 401 {
            if path != "auth/login" { reset() }
            throw ServerError(message: AppLanguage.text(path == "auth/login" ? "Check your username and password." : "Sign in again."))
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = try? JSONDecoder().decode([String: String].self, from: bytes)["error"]
            throw ServerError(message: detail ?? AppLanguage.text("The server returned error %lld.", http.statusCode))
        }
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    func restore() async {
        restoring = true
        restoreError = nil
        defer { restoring = false }
        guard let origin, HTTPCookieStorage.shared.cookies(for: origin)?.contains(where: { $0.name == "ms_session" }) == true else { return }
        do { account = try await request("me") }
        catch { if HTTPCookieStorage.shared.cookies(for: origin)?.contains(where: { $0.name == "ms_session" }) == true {
            restoreError = error.localizedDescription
        } }
    }

    func login(_ username: String, _ password: String, register: Bool = false) async throws {
        let data = try JSONEncoder().encode(["username": username, "password": password])
        let endpoint = register ? "auth/register" : "auth/login"
        let user: Account = try await request(endpoint, method: "POST", data: data)
        UserDefaults.standard.set(address, forKey: "server")
        account = user
    }

    func logout() async throws {
        let _: Ack = try await request("auth/logout", method: "POST")
        reset()
    }

    func forgetSession() {
        restoreError = nil
        reset()
    }

    private func reset() {
        epoch = UUID()
        savedRevision += 1
        if let origin {
            for cookie in HTTPCookieStorage.shared.cookies(for: origin) ?? [] where cookie.name == "ms_session" {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        account = nil
        saved = []
        pending = []
        notice = nil
    }

    func loadSaved() async throws {
        let revision = savedRevision
        let rows: [SavedStory] = try await request("reading-list")
        if revision == savedRevision { saved = rows.map(\.story) }
    }

    func toggle(_ story: Story) async {
        _ = await updateSaved(story, shouldSave: !isSaved(story))
    }

    func isSaved(_ story: Story) -> Bool { saved.contains { $0.link == story.link } }

    @discardableResult
    func save(_ story: Story) async -> Bool {
        await updateSaved(story, shouldSave: true)
    }

    private func updateSaved(_ story: Story, shouldSave: Bool) async -> Bool {
        guard isSaved(story) != shouldSave else { return true }
        guard pending.insert(story.link).inserted else { return false }
        defer { pending.remove(story.link) }
        do {
            if !shouldSave {
                let _: Ack = try await request("reading-list", query: ["link": story.link], method: "DELETE")
                saved.removeAll { $0.link == story.link }
            } else {
                let _: Ack = try await request("reading-list", method: "POST", data: JSONEncoder().encode(story))
                saved.removeAll { $0.link == story.link }
                saved.insert(story, at: 0)
            }
            savedRevision += 1
            return true
        } catch {
            if !Task.isCancelled { notice = error.localizedDescription }
            return false
        }
    }

    @discardableResult
    func event(_ action: String, story: Story, seconds: Int? = nil) async -> Bool {
        let body = StoryEvent(action: action, link: story.link, title: story.title, seconds: seconds)
        let response: Ack? = try? await request("events", method: "POST", data: JSONEncoder().encode(body))
        return response != nil
    }

    func recordReadingTime(_ seconds: Int, story: Story) {
        guard account != nil else { return }
        let generation = epoch
        var backgroundTask = UIBackgroundTaskIdentifier.invalid
        let finish: @MainActor @Sendable () -> Void = {
            guard backgroundTask != .invalid else { return }
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "Record reading time", expirationHandler: finish
        )
        Task {
            defer { finish() }
            guard epoch == generation else { return }
            await event("read", story: story, seconds: seconds)
        }
    }

    func progress(for story: Story) -> Double {
        readingProgress[progressKey(for: story)] ?? 0
    }

    func setProgress(_ value: Double, for story: Story) {
        guard account != nil, value.isFinite else { return }
        readingProgress[progressKey(for: story)] = min(1, max(0, value))
        UserDefaults.standard.set(readingProgress, forKey: "readingProgress")
    }

    private func progressKey(for story: Story) -> String {
        [origin?.absoluteString ?? "", account?.username ?? "", story.link].joined(separator: "\n")
    }
}

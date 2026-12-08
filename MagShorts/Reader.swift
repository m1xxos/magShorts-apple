import SwiftUI
import WebKit

struct Reader: View {
    @Environment(Server.self) private var server
    @Environment(\.dismiss) private var dismiss
    let story: Story
    @State private var content: BodyText?
    @State private var loading = true
    @State private var issue: String?

    private var original: URL? {
        guard let url = URL(string: story.link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let html = content?.html, !html.isEmpty, let origin = server.origin {
                    ArticleHTML(html: html, story: story, origin: origin)
                    if content?.status == "partial" { fallback }
                } else if loading { ProgressView("Загружаем статью…").frame(maxHeight: .infinity) }
                else {
                    ContentUnavailableView {
                        Label(story.title, systemImage: "doc.text")
                    } description: { Text(issue ?? "Полный текст доступен у издателя.") } actions: { fallback }
                }
            }
            .navigationTitle(story.feed_title ?? "Статья")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть", systemImage: "xmark") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    SaveButton(story: story)
                    if let original { ShareLink(item: original) }
                }
            }
            .task {
                async let log: Void = server.event("open", story: story)
                await load(force: false)
                await log
            }
        }
    }

    @ViewBuilder private var fallback: some View {
        HStack {
            if let original { Link("Открыть оригинал", destination: original) }
            if story.id > 0 {
                Button("Повторить") { Task { await load(force: true) } }.disabled(loading)
            }
        }.padding()
    }

    private func load(force: Bool) async {
        loading = true
        defer { loading = false }
        guard story.id > 0 else { return }
        do {
            let path = "articles/\(story.id)/content"
            if !force {
                let cache: BodyText = try await server.request(path)
                content = cache
                if cache.status == "ok" || cache.status == "failed" { return }
            }
            content = try await server.request(path, query: force ? ["retry": "1"] : [:], method: "POST")
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}

private struct ArticleHTML: UIViewRepresentable {
    let html: String
    let story: Story
    let origin: URL
    @Environment(\.dynamicTypeSize) private var typeSize

    final class Coordinator: NSObject, WKNavigationDelegate {
        var document = ""
        var task: Task<Void, Never>?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated {
                if let url = action.request.url, ["http", "https"].contains(url.scheme ?? "") {
                    UIApplication.shared.open(url)
                }
                decisionHandler(.cancel)
            } else { decisionHandler(.allow) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let size = UIFont.preferredFont(forTextStyle: .body, compatibleWith: view.traitCollection).pointSize
        let document = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: data:; style-src 'unsafe-inline'; base-uri 'none'">
        <style>:root{color-scheme:light dark}body{max-width:38em;margin:auto;padding:16px 22px 60px;
        font:\(size)px/1.6 ui-serif,Georgia,serif;overflow-wrap:anywhere}h1{font-size:1.9em;line-height:1.12}
        img,figure,video{max-width:100%;height:auto;margin-inline:0}pre,table{display:block;overflow:auto}
        a{color:LinkText} figcaption{font:0.85em -apple-system,sans-serif;opacity:.7}</style></head>
        <body><h1>\(escape(story.title))</h1>\(html)</body></html>
        """
        let coordinator = context.coordinator
        guard coordinator.document != document else { return }
        coordinator.document = document
        coordinator.task?.cancel()
        coordinator.task = Task { @MainActor in
            for cookie in HTTPCookieStorage.shared.cookies(for: origin) ?? [] where cookie.name == "ms_session" {
                await view.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
            }
            guard !Task.isCancelled else { return }
            view.loadHTMLString(document, baseURL: origin)
        }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.task?.cancel()
        view.stopLoading()
    }

    private func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

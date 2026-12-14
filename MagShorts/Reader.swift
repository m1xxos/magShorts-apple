import AVFoundation
import NaturalLanguage
import SwiftUI
import WebKit

struct Reader: View {
    @Environment(Server.self) private var server
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    let story: Story
    var pushed = false
    @State private var content: BodyText?
    @State private var loading = true
    @State private var issue: String?
    @AppStorage("reader.sizeStep") private var sizeStep = 0
    @AppStorage("reader.serif") private var serif = true
    @State private var showingAppearance = false
    @State private var showingContents = false
    @State private var jump: ReaderJump?
    @State private var highlights: [ArticleHighlight] = []
    @State private var selectedQuote: String?
    @State private var clearSelectionRequest: UUID?
    @State private var showingHighlights = false
    @State private var queuedNote: NoteDraft?
    @State private var draft: NoteDraft?
    @State private var notePending = false
    @State private var noteError: String?
    @State private var highlightRevision = 0
    @State private var speech = ArticleSpeech()
    @State private var speechRequest: UUID?
    @State private var articleVisible = false
    @State private var readingSession = ReadingSession()

    private var original: URL? {
        guard let url = URL(string: story.link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    private var isReading: Bool {
        articleVisible && phase == .active && !showingAppearance && !showingContents
            && !showingHighlights && draft == nil
    }

    @ViewBuilder var body: some View {
        if pushed {
            reader
                .toolbar(.visible, for: .navigationBar)
                .toolbar(.hidden, for: .tabBar)
        } else {
            NavigationStack { reader }.presentationSizing(.page)
        }
    }

    private var reader: some View {
            VStack(spacing: 0) {
                if let html = content?.html, !html.isEmpty, let origin = server.origin {
                    ArticleHTML(html: html, story: story, origin: origin,
                                minutes: content?.reading_minutes, sizeStep: sizeStep, serif: serif, jump: jump,
                                highlights: highlights.filter { $0.orphaned != true }.map(\.quote),
                                clearSelectionRequest: clearSelectionRequest,
                                onSelectedQuote: selectionChanged,
                                speechRequest: speechRequest,
                                onSpeechText: speech.start,
                                initialProgress: server.progress(for: story),
                                onProgress: { server.setProgress($0, for: story) })
                    .ignoresSafeArea(.container, edges: speech.active || content?.status == "partial" ? [] : .bottom)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if speech.active { miniPlayer }
                    }
                    .overlay(alignment: .bottomTrailing) { selectionActions }
                    .onAppear { articleVisible = true }
                    .onDisappear { articleVisible = false }
                    if content?.status == "partial" { fallback }
                } else if loading { ProgressView("Loading article…").frame(maxHeight: .infinity) }
                else {
                    ContentUnavailableView {
                        Label(story.title, systemImage: "doc.text")
                    } description: {
                        if let issue { Text(issue) }
                        else { Text("You can open the full article at the publisher.") }
                    } actions: { fallback }
                }
            }
            .background(EditorialPalette.paper.ignoresSafeArea(.container, edges: .bottom))
            .navigationTitle(story.feed_title ?? AppLanguage.text("Article"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !pushed {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let headings = content?.headings, !headings.isEmpty {
                        Button("Contents", systemImage: "list.bullet.indent") {
                            showingContents = true
                        }
                        .popover(isPresented: $showingContents) { contents(headings) }
                    }
                    if content?.html?.isEmpty == false {
                        Button("Appearance", systemImage: "textformat") { showingAppearance = true }
                            .popover(isPresented: $showingAppearance) { appearance }
                    }
                    SaveButton(story: story)
                    Menu("More", systemImage: "ellipsis") {
                        if content?.html?.isEmpty == false {
                            Button("Listen", systemImage: "headphones") { speechRequest = UUID() }
                                .disabled(speech.active)
                            Button("Highlights and notes", systemImage: "text.quote") { showingHighlights = true }
                        }
                        if let original { ShareLink(item: original) }
                    }
                }
            }
            .sheet(isPresented: $showingHighlights, onDismiss: {
                draft = queuedNote
                queuedNote = nil
            }) {
                NavigationStack {
                    List(highlights) { item in
                        Button {
                            queuedNote = NoteDraft(existingID: item.id, quote: item.quote, note: item.note ?? "")
                            showingHighlights = false
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.quote).font(.system(.body, design: .serif))
                                if let note = item.note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
                            }.multilineTextAlignment(.leading)
                        }
                    }
                    .overlay {
                        if highlights.isEmpty { ContentUnavailableView("No highlights yet", systemImage: "text.quote") }
                    }
                    .navigationTitle("Highlights and notes")
                    .toolbar { Button("Done") { showingHighlights = false } }
                }
            }
            .sheet(item: $draft, onDismiss: { noteError = nil }) { item in noteEditor(item) }
            .alert("Text selection", isPresented: Binding(
                get: { noteError != nil && draft == nil },
                set: { if !$0 { noteError = nil } }
            )) { Button("OK") { noteError = nil } } message: { Text(noteError ?? "") }
            .task {
                async let log = server.event("open", story: story)
                async let quotes: Void = loadHighlights()
                await load(force: false)
                _ = await log
                await quotes
            }
        .onChange(of: isReading, initial: true) { _, active in updateReadingTime(active: active) }
        .onDisappear {
            updateReadingTime(active: false)
            speech.stop()
        }
        .tint(EditorialPalette.clay)
    }

    private func updateReadingTime(active: Bool) {
        if let seconds = readingSession.update(active: active) {
            server.recordReadingTime(seconds, story: story)
        }
    }

    @ViewBuilder private var selectionActions: some View {
        if let quote = selectedQuote, draft == nil {
            HStack(spacing: 4) {
                Button("Highlight", systemImage: "highlighter") {
                    Task { await highlight(quote) }
                }
                .buttonStyle(.glassProminent)
                Button("Note", systemImage: "square.and.pencil") {
                    startNote(quote)
                    clearSelection()
                }
                .buttonStyle(.glass)
            }
            .controlSize(.regular)
            .disabled(notePending)
            .padding(16)
            .transition(.opacity)
        }
    }

    private func clearSelection() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            selectedQuote = nil
        }
        clearSelectionRequest = UUID()
    }

    private func selectionChanged(_ quote: String?) {
        if (selectedQuote == nil) != (quote == nil) {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { selectedQuote = quote }
        } else { selectedQuote = quote }
    }

    private var miniPlayer: some View {
        HStack(spacing: 12) {
            Button(LocalizedStringKey(speech.paused ? "Resume" : "Pause"),
                   systemImage: speech.paused ? "play.fill" : "pause.fill") { speech.toggle() }
                .labelStyle(.iconOnly)
            Text(story.title).font(.subheadline.weight(.medium)).lineLimit(1)
            Spacer(minLength: 0)
            Button("Close player", systemImage: "xmark") { speech.stop() }
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private struct NoteDraft: Identifiable {
        let id = UUID()
        let existingID: Int?
        let quote: String
        var note: String = ""
    }

    private func startNote(_ selection: String) {
        guard selection.utf16.count <= 5_000 else {
            noteError = AppLanguage.text("Select fewer than 5,000 characters.")
            return
        }
        if let saved = highlights.first(where: { $0.quote == selection }) {
            draft = NoteDraft(existingID: saved.id, quote: saved.quote, note: saved.note ?? "")
        } else {
            draft = NoteDraft(existingID: nil, quote: selection)
        }
    }

    private func highlight(_ quote: String) async {
        guard quote.utf16.count <= 5_000 else {
            noteError = AppLanguage.text("Select fewer than 5,000 characters.")
            return
        }
        guard !notePending else { return }
        guard !highlights.contains(where: { $0.quote == quote }) else {
            clearSelection()
            return
        }
        notePending = true
        defer { notePending = false }
        do {
            try await createHighlight(quote, note: "")
            clearSelection()
        } catch { noteError = error.localizedDescription }
    }

    private func createHighlight(_ quote: String, note: String) async throws {
        var fields = ["link": story.link, "article_title": story.title, "quote": quote, "note": note]
        fields["feed_title"] = story.feed_title
        fields["published_at"] = story.published_at
        let saved: ArticleHighlight = try await server.request("highlights", method: "POST",
                                                              data: JSONEncoder().encode(fields))
        highlightRevision += 1
        highlights.append(saved)
    }

    private func loadHighlights() async {
        let revision = highlightRevision
        do {
            let rows: [ArticleHighlight] = try await server.request("highlights", query: ["link": story.link])
            if revision == highlightRevision { highlights = rows }
        }
        catch { if !Task.isCancelled { server.notice = error.localizedDescription } }
    }

    private func noteEditor(_ item: NoteDraft) -> some View {
        NavigationStack {
            Form {
                Section("Quote") { Text(item.quote).font(.system(.body, design: .serif)) }
                Section("Note") {
                    TextEditor(text: Binding(get: { draft?.note ?? "" }, set: { draft?.note = $0 }))
                        .frame(minHeight: 100)
                }
                if let noteError { Text(noteError).foregroundStyle(.red) }
                if item.existingID != nil {
                    Button("Delete highlight", role: .destructive) { Task { await saveNote(delete: true) } }
                }
            }
            .disabled(notePending)
            .navigationTitle("Note")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { draft = nil }.disabled(notePending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await saveNote() } }.disabled(notePending)
                }
            }
        }
        .interactiveDismissDisabled(notePending)
    }

    private func saveNote(delete: Bool = false) async {
        guard let item = draft, !notePending else { return }
        notePending = true
        defer { notePending = false }
        do {
            if let id = item.existingID {
                let data = delete ? nil : try JSONEncoder().encode(["note": item.note])
                let _: Ack = try await server.request("highlights/\(id)", method: delete ? "DELETE" : "PATCH", data: data)
                highlightRevision += 1
                if delete { highlights.removeAll { $0.id == id } }
                else {
                    highlights = highlights.map {
                        $0.id == id ? ArticleHighlight(id: id, quote: item.quote, note: item.note, orphaned: $0.orphaned) : $0
                    }
                }
            } else {
                try await createHighlight(item.quote, note: item.note)
            }
            draft = nil
        } catch { noteError = error.localizedDescription }
    }

    private func contents(_ headings: [ArticleHeading]) -> some View {
        NavigationStack {
            List(headings) { heading in
                Button {
                    jump = ReaderJump(headingID: heading.id)
                    showingContents = false
                } label: {
                    Text(heading.text)
                        .padding(.leading, CGFloat(min(max(heading.level - 2, 0), 3)) * 12)
                }
            }
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { showingContents = false } }
        }
        .frame(idealWidth: 350, idealHeight: 420)
        .presentationDetents([.medium, .large])
    }

    private var appearance: some View {
        Form {
            Stepper("Text size: \(100 + sizeStep * 10)%", value: $sizeStep, in: -1...4)
            Toggle("Serif type", isOn: $serif)
        }
        .frame(idealWidth: 320, idealHeight: 180)
        .presentationDetents([.medium])
    }

    @ViewBuilder private var fallback: some View {
        HStack {
            if let original { Link("Open original", destination: original) }
            if story.id > 0 {
                Button("Try again") { Task { await load(force: true) } }.disabled(loading)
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

private struct ReadingSession {
    private var startedAt: ContinuousClock.Instant?
    private var elapsed: Duration = .zero

    mutating func update(active: Bool, now: ContinuousClock.Instant = .now) -> Int? {
        if active {
            if startedAt == nil { startedAt = now }
            return nil
        }
        if let startedAt {
            elapsed += startedAt.duration(to: now)
            self.startedAt = nil
        }
        let seconds = elapsed.components.seconds
        guard seconds >= 5 else { return nil }
        elapsed = .zero
        return Int(min(seconds, 3_600))
    }
}

@Observable @MainActor
private final class ArticleSpeech: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var utteranceID: ObjectIdentifier?
    private(set) var paused = false
    var active: Bool { utteranceID != nil }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func start(_ text: String?) {
        guard let text, !text.isEmpty, !active else { return }
        let utterance = AVSpeechUtterance(string: text)
        if let language = NLLanguageRecognizer.dominantLanguage(for: String(text.prefix(4_000))) {
            utterance.voice = AVSpeechSynthesisVoice(language: language.rawValue)
        }
        utteranceID = ObjectIdentifier(utterance)
        synthesizer.speak(utterance)
    }

    func toggle() {
        if paused {
            if synthesizer.continueSpeaking() { paused = false }
        } else if synthesizer.pauseSpeaking(at: .immediate) { paused = true }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        utteranceID = nil
        paused = false
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finished = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, utteranceID == finished else { return }
            utteranceID = nil
            paused = false
        }
    }
}

private struct ReaderJump: Equatable {
    let id = UUID()
    let headingID: String
}

private struct ArticleHTML: UIViewRepresentable {
    let html: String
    let story: Story
    let origin: URL
    let minutes: Int?
    let sizeStep: Int
    let serif: Bool
    let jump: ReaderJump?
    let highlights: [String]
    let clearSelectionRequest: UUID?
    let onSelectedQuote: (String?) -> Void
    let speechRequest: UUID?
    let onSpeechText: (String?) -> Void
    let initialProgress: Double
    let onProgress: (Double) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct Document: Equatable {
        let html: String
        let title: String
        let source: String?
        let minutes: Int?
        let origin: URL
        let language: AppLanguage
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var document: Document?
        var task: Task<Void, Never>?
        var ready = false
        var size: CGFloat = 19
        var serif = true
        var reduceMotion = false
        var jump: ReaderJump?
        var highlights: [String] = []
        var clearSelectionRequest: UUID?
        var onSelectedQuote: ((String?) -> Void)?
        var speechRequest: UUID?
        var onSpeechText: ((String?) -> Void)?
        var initialProgress: Double = 0
        var onProgress: ((Double) -> Void)?
        private var appliedHighlights: [String] = []
        private var consumedSelection: UUID?
        private var consumedSpeech: UUID?
        private var appliedJump: ReaderJump?
        private var appliedSize: CGFloat?
        private var appliedSerif: Bool?

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let quote = message.body as? String else { return }
            onSelectedQuote?(quote.isEmpty ? nil : quote)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            appliedSize = nil
            appliedSerif = nil
            appliedHighlights = []
            applySettings(to: webView)
            let scroll = webView.scrollView
            let distance = scrollDistance(in: scroll)
            if initialProgress > 0, distance > 0 {
                let offset = distance * CGFloat(initialProgress) - scroll.adjustedContentInset.top
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: offset), animated: false)
            }
        }

        func saveProgress(from scroll: UIScrollView) {
            guard ready else { return }
            let distance = scrollDistance(in: scroll)
            guard distance > 0 else { return }
            let position = (scroll.contentOffset.y + scroll.adjustedContentInset.top) / distance
            onProgress?(Double(position))
        }

        private func scrollDistance(in scroll: UIScrollView) -> CGFloat {
            scroll.contentSize.height + scroll.adjustedContentInset.top + scroll.adjustedContentInset.bottom - scroll.bounds.height
        }

        func applySettings(to webView: WKWebView) {
            guard ready else { return }
            clearSelection(in: webView)
            readSpeech(in: webView)
            renderHighlights(in: webView)
            let target = appliedJump == jump ? nil : jump?.headingID
            guard target != nil || appliedSize != size || appliedSerif != serif else { return }
            appliedJump = jump
            appliedSize = size
            appliedSerif = serif
            let script = """
            const root = document.documentElement;
            root.dataset.font = serif ? 'serif' : 'sans';
            const rule = [...document.styleSheets[0].cssRules].find(rule => rule.selectorText === ':root');
            rule.style.setProperty('--reading-size', size + 'px');
            if (heading) {
              document.getElementById(heading)?.scrollIntoView({behavior: reduce ? 'auto' : 'smooth'});
            }
            """
            webView.callAsyncJavaScript(
                script,
                arguments: ["size": Double(size), "serif": serif, "heading": target ?? "", "reduce": reduceMotion],
                in: nil, in: .defaultClient, completionHandler: nil
            )
        }

        private func readSpeech(in webView: WKWebView) {
            guard let speechRequest, speechRequest != consumedSpeech else { return }
            consumedSpeech = speechRequest
            webView.callAsyncJavaScript(
                "return document.getElementById('article-text')?.innerText.trim() ?? '';",
                arguments: [:], in: nil, in: .defaultClient
            ) { [weak self] result in
                self?.onSpeechText?((try? result.get()) as? String)
            }
        }

        private func clearSelection(in webView: WKWebView) {
            guard let clearSelectionRequest, clearSelectionRequest != consumedSelection else { return }
            consumedSelection = clearSelectionRequest
            webView.callAsyncJavaScript(
                "window.getSelection()?.removeAllRanges();",
                arguments: [:], in: nil, in: .defaultClient, completionHandler: nil
            )
        }

        private func renderHighlights(in webView: WKWebView) {
            guard appliedHighlights != highlights else { return }
            appliedHighlights = highlights
            webView.callAsyncJavaScript(
                #"""
                if (!CSS.highlights) return;
                if (!quotes.length) {
                  CSS.highlights.delete('magshorts');
                  return;
                }
                const article = document.getElementById('article-text');
                if (globalThis.magShortsArticleIndex?.article !== article) {
                  const walker = document.createTreeWalker(article, NodeFilter.SHOW_TEXT);
                  let text = '';
                  const nodes = [];
                  while (walker.nextNode()) {
                    const node = walker.currentNode;
                    nodes.push({ node, start: text.length });
                    text += node.data;
                  }
                  const gaps = [];
                  let removed = 0;
                  const normalized = text.replace(/\s+/g, (run, originalStart) => {
                    if (run.length > 1) {
                      const offset = originalStart - removed;
                      removed += run.length - 1;
                      gaps.push({ offset, removed });
                    }
                    return ' ';
                  });
                  globalThis.magShortsArticleIndex = { article, nodes, normalized, gaps };
                }
                const { nodes, normalized, gaps } = globalThis.magShortsArticleIndex;
                function originalOffset(index, inclusiveEnd) {
                  let lower = 0, upper = gaps.length;
                  while (lower < upper) {
                    const mid = Math.floor((lower + upper) / 2);
                    if (gaps[mid].offset < index || (inclusiveEnd && gaps[mid].offset === index)) lower = mid + 1;
                    else upper = mid;
                  }
                  return index + (lower > 0 ? gaps[lower - 1].removed : 0);
                }
                const ranges = [];
                for (const quote of quotes) {
                  const phrase = quote.trim().replace(/\s+/g, ' ');
                  if (!phrase) continue;
                  const match = normalized.indexOf(phrase);
                  if (match < 0 || normalized.indexOf(phrase, match + 1) >= 0) continue;
                  const start = originalOffset(match, false);
                  const stop = originalOffset(match + phrase.length - 1, true);
                  const from = nodes.findLast(entry => entry.start <= start);
                  const to = nodes.findLast(entry => entry.start <= stop);
                  if (!from || !to) continue;
                  const range = document.createRange();
                  range.setStart(from.node, start - from.start);
                  range.setEnd(to.node, stop - to.start + 1);
                  ranges.push(range);
                }
                CSS.highlights.set('magshorts', new Highlight(...ranges));
                """#,
                arguments: ["quotes": highlights], in: nil, in: .defaultClient, completionHandler: nil
            )
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated {
                if let url = action.request.url, let current = webView.url,
                   url.fragment != nil,
                   URLComponents(url: url, resolvingAgainstBaseURL: false)?.path == current.path,
                   url.host == current.host {
                    decisionHandler(.allow)
                    return
                }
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
        config.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "articleSelection")
        let selectionScript = """
        const article = document.getElementById('article-text');
        let lastSelection = '';
        document.addEventListener('selectionchange', () => {
            const selection = window.getSelection();
            const valid = selection && article?.contains(selection.anchorNode) && article.contains(selection.focusNode);
            const quote = valid ? selection.toString().trim() : '';
            if (quote === lastSelection) return;
            lastSelection = quote;
            window.webkit.messageHandlers.articleSelection.postMessage(quote);
        });
        """
        config.userContentController.addUserScript(WKUserScript(
            source: selectionScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isOpaque = false
        view.underPageBackgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.11, green: 0.105, blue: 0.096, alpha: 1)
                : UIColor(red: 0.98, green: 0.976, blue: 0.961, alpha: 1)
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let size = UIFontMetrics(forTextStyle: .body).scaledValue(
            for: 19 * (1 + CGFloat(sizeStep) / 10),
            compatibleWith: UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        )
        let coordinator = context.coordinator
        coordinator.size = size
        coordinator.serif = serif
        coordinator.jump = jump
        coordinator.reduceMotion = reduceMotion
        coordinator.highlights = highlights
        coordinator.clearSelectionRequest = clearSelectionRequest
        coordinator.onSelectedQuote = onSelectedQuote
        coordinator.speechRequest = speechRequest
        coordinator.onSpeechText = onSpeechText
        coordinator.initialProgress = initialProgress
        coordinator.onProgress = onProgress
        let document = Document(html: html, title: story.title, source: story.feed_title,
                                minutes: minutes, origin: origin, language: AppLanguage.current)
        guard coordinator.document != document else {
            coordinator.applySettings(to: view)
            return
        }
        coordinator.document = document
        coordinator.ready = false
        coordinator.task?.cancel()
        let markup = renderDocument()
        coordinator.task = Task { @MainActor in
            for cookie in HTTPCookieStorage.shared.cookies(for: origin) ?? [] where cookie.name == "ms_session" {
                await view.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
            }
            guard !Task.isCancelled else { return }
            view.loadHTMLString(markup, baseURL: origin)
        }
    }

    private func renderDocument() -> String {
        let byline = [story.feed_title, minutes.map { AppLanguage.text("%lld min read", $0) }]
            .compactMap { $0 }.map(escape).joined(separator: " · ")
        return """
        <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: data:; style-src 'unsafe-inline'; base-uri 'none'">
        <style>
        :root{color-scheme:light dark;--reading-size:19px;--paper:#faf9f5;--surface:#fff;
        --ink:#1f1e1b;--muted:#55524a;--line:#e8e5dc;--link:#9a4126;
        --reading-font:ui-serif,Georgia,serif}
        :root[data-font=sans]{--reading-font:-apple-system,sans-serif}
        @media(prefers-color-scheme:dark){:root{--paper:#1c1b19;--surface:#242320;
        --ink:#f2f0e9;--muted:#c5c0b5;--line:#433f37;--link:#eea48b}}
        *{box-sizing:border-box}
        body{margin:0;padding:12px clamp(10px,2.7vw,32px) max(48px,env(safe-area-inset-bottom));
        background:var(--paper);color:var(--ink);
        font:var(--reading-size)/1.62 var(--reading-font);overflow-wrap:anywhere;-webkit-text-size-adjust:100%}
        main{width:100%;max-width:clamp(640px, 36em, 880px);margin:auto;
        padding:clamp(16px,4vw,36px);background:var(--surface);border:1px solid var(--line);border-radius:24px}
        header{border-bottom:1px solid var(--line);padding-bottom:0.9em;margin-bottom:1.1em}
        .byline{font:0.73em/1.45 -apple-system,sans-serif;color:var(--muted);margin:0 0 0.8em}
        h1{font-size:1.8em;line-height:1.13;letter-spacing:-.025em;margin:0;text-wrap:pretty}
        h2,h3,h4{line-height:1.24;scroll-margin-top:16px}
        p{margin:0 0 1.05em}
        img,figure,video{max-width:100%;height:auto;margin-inline:0}
        pre,table{display:block;max-width:100%;overflow:auto}
        a{color:var(--link);text-underline-offset:.14em}
        ::highlight(magshorts){background:#f3e0d8;color:#1f1e1b}
        figcaption{font:0.85em/1.45 -apple-system,sans-serif;color:var(--muted)}
        </style></head>
        <body><main><header><p class="byline">\(byline)</p><h1>\(escape(story.title))</h1></header>
        <div id="article-text">\(html)</div></main></body></html>
        """
    }

    private var contentSizeCategory: UIContentSizeCategory {
        switch typeSize {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        @unknown default: .large
        }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "articleSelection", contentWorld: .defaultClient)
        coordinator.saveProgress(from: view.scrollView)
        coordinator.task?.cancel()
        view.stopLoading()
    }

    private func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

import SwiftUI

@main
struct MagShortsApp: App {
    @State private var server = Server()

    var body: some Scene {
        WindowGroup {
            ZStack {
                if server.restoring { ProgressView("Подключение…") }
                else if let problem = server.restoreError {
                    VStack {
                        Failure(message: problem) { Task { await server.restore() } }
                        Button("Сменить сервер") { server.forgetSession() }.padding()
                    }
                } else if server.account == nil { SignIn() }
                else { Home() }
            }
            .environment(server)
            .task { if server.restoring { await server.restore() } }
        }
    }
}

struct Failure: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("Не удалось загрузить", systemImage: "wifi.exclamationmark")
        } description: { Text(message) } actions: { Button("Повторить", action: retry) }
    }
}

private struct SignIn: View {
    @Environment(Server.self) private var server
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var register = false

    var body: some View {
        @Bindable var server = server
        NavigationStack {
            EditorialPage {
                EditorialPanel {
                    Label("Сервер magShorts", systemImage: "server.rack").font(.headline)
                    TextField("https://magshorts.example.com", text: $server.address)
                        .keyboardType(.URL).textContentType(.URL)
                }
                EditorialPanel {
                    Text("Учётная запись").font(.headline)
                    TextField("Имя пользователя", text: $username).textContentType(.username)
                    Divider()
                    SecureField("Пароль", text: $password).textContentType(register ? .newPassword : .password)
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button {
                    busy = true
                    Task {
                        defer { busy = false }
                        do { try await server.login(username, password, register: register) }
                        catch { self.error = error.localizedDescription }
                    }
                } label: { if busy { ProgressView() } else { Text(register ? "Создать аккаунт" : "Войти").frame(maxWidth: .infinity) } }
                .buttonStyle(.glassProminent)
                .disabled(username.isEmpty || password.isEmpty || server.address.isEmpty)
                Button(register ? "Уже есть аккаунт" : "Создать аккаунт") {
                    register.toggle()
                    error = nil
                }.buttonStyle(.glass)
            }
            .safeAreaPadding(.horizontal, 12)
            .disabled(busy).textInputAutocapitalization(.never).autocorrectionDisabled()
            .navigationTitle("magShorts")
        }.tint(EditorialPalette.clay)
    }
}

private enum Area { case library, shorts, saved }

private struct Home: View {
    @Environment(Server.self) private var server
    @State private var area: Area = UIDevice.current.userInterfaceIdiom == .pad ? .library : .shorts
    @State private var ready = false
    @State private var problem: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if ready {
                TabView(selection: $area) {
                    Tab("Библиотека", systemImage: "books.vertical", value: Area.library) { Library() }
                    Tab("Shorts", systemImage: "rectangle.stack", value: Area.shorts) { Shorts(active: area == .shorts) }
                    Tab("Сохранённое", systemImage: "bookmark", value: Area.saved) { Saved() }
                }
                .tint(EditorialPalette.clay)
            } else if let problem { Failure(message: problem) { Task { await refresh() } } }
            else { ProgressView() }
        }
        .task { await refresh() }
        .onChange(of: phase) { _, value in
            if value == .active && ready { Task { await refresh() } }
        }
        .alert("magShorts", isPresented: Binding(get: { server.notice != nil },
                                                 set: { if !$0 { server.notice = nil } })) {
            Button("Закрыть") { server.notice = nil }
        } message: { Text(server.notice ?? "") }
    }

    private func refresh() async {
        problem = nil
        do { try await server.loadSaved(); ready = true }
        catch { if ready { server.notice = error.localizedDescription } else { problem = error.localizedDescription } }
    }
}

struct SaveButton: View {
    @Environment(Server.self) private var server
    let story: Story
    var body: some View {
        let saved = server.saved.contains { $0.link == story.link }
        Button { Task { await server.toggle(story) } } label: {
            Label(saved ? "Убрать из сохранённого" : "Сохранить", systemImage: saved ? "bookmark.fill" : "bookmark")
        }
        .disabled(server.pending.contains(story.link))
    }
}

struct Artwork: View {
    @Environment(Server.self) private var server
    let address: String?

    private var imageURL: URL? {
        guard let address, !address.isEmpty, let origin = server.origin,
              var parts = URLComponents(url: origin.appendingPathComponent("api/images"), resolvingAgainstBaseURL: false)
        else { return nil }
        parts.queryItems = [URLQueryItem(name: "u", value: address)]
        return parts.url
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [EditorialPalette.clay,
                                        Color(red: 0.22, green: 0.15, blue: 0.12)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "text.book.closed").font(.title2).foregroundStyle(.white.opacity(0.65))
                if let url = imageURL {
                    AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.clear }
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
        }.accessibilityHidden(true)
    }
}

struct StoryRow: View {
    let story: Story
    var body: some View {
        HStack(spacing: 14) {
            Artwork(address: story.image_url).frame(width: 76, height: 82).clipShape(.rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 5) {
                if let source = story.feed_title { Text(source).font(.caption).foregroundStyle(.secondary) }
                Text(story.title).font(.headline).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }.contentShape(Rectangle())
    }
}

private struct Saved: View {
    @Environment(Server.self) private var server
    @State private var selected: Story?
    @State private var quotes = false
    @State private var query = ""
    @State private var annotations: [SavedQuote] = []
    @State private var quoteIssue: String?
    @State private var loadedQuotes = false

    private struct SavedQuote: Decodable, Identifiable {
        let id: Int
        let article_id: Int?
        let article_title: String
        let feed_title: String?
        let link: String
        let quote: String
        let note: String?

        var story: Story {
            Story(id: article_id ?? -id, link: link, title: article_title, summary: nil,
                  image_url: nil, feed_title: feed_title, published_at: nil)
        }
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matches(_ text: String) -> Bool { term.isEmpty || text.localizedStandardContains(term) }

    var body: some View {
        NavigationStack {
            EditorialPage {
                Picker("Сохранённое", selection: $quotes) {
                    Text("Статьи").tag(false)
                    Text("Цитаты").tag(true)
                }.pickerStyle(.segmented).padding(5).glassEffect(.regular, in: .capsule)
                if quotes { quoteRows } else { savedRows }
            }
            .searchable(text: $query, prompt: quotes ? "Цитаты и заметки" : "Сохранённые статьи")
            .refreshable {
                if quotes { await loadQuotes() }
                else {
                    do { try await server.loadSaved() } catch { server.notice = error.localizedDescription }
                }
            }
            .task(id: quotes) { if quotes { await loadQuotes() } }
            .navigationTitle("Сохранённое")
            .sheet(item: $selected, onDismiss: { if quotes { Task { await loadQuotes() } } }) { Reader(story: $0) }
        }
    }

    @ViewBuilder private var savedRows: some View {
        let stories = server.saved.filter { matches($0.title) || matches($0.feed_title ?? "") }
        if stories.isEmpty { empty }
        ForEach(stories, id: \.link) { story in
            EditorialPanel {
                HStack {
                    Button { selected = story } label: { StoryRow(story: story) }.buttonStyle(.plain)
                    SaveButton(story: story).labelStyle(.iconOnly).buttonStyle(.glass)
                }
                let progress = server.progress(for: story)
                if progress >= 0.02 {
                    Button { selected = story } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Продолжить · \(progress, format: .percent.precision(.fractionLength(0)))")
                                .font(.caption.weight(.semibold))
                            ProgressView(value: progress)
                        }
                    }.buttonStyle(.plain).foregroundStyle(EditorialPalette.clay)
                }
            }
        }
    }

    @ViewBuilder private var quoteRows: some View {
        if let quoteIssue { Failure(message: quoteIssue) { Task { await loadQuotes() } } }
        else if !loadedQuotes { ProgressView().frame(maxWidth: .infinity) }
        else {
            let visible = annotations.filter { matches($0.quote) || matches($0.note ?? "") || matches($0.article_title) }
            if visible.isEmpty { empty }
            ForEach(visible) { annotation in
                Button { selected = annotation.story } label: {
                    EditorialPanel {
                        Text(annotation.article_title).font(.caption).foregroundStyle(.secondary)
                        Text(annotation.quote).font(.system(.body, design: .serif))
                        if let note = annotation.note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
                    }.multilineTextAlignment(.leading)
                }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if term.isEmpty {
            ContentUnavailableView(quotes ? "Пока нет цитат" : "Пока нет сохранённых статей",
                                   systemImage: quotes ? "text.quote" : "bookmark")
        } else { ContentUnavailableView.search(text: term) }
    }

    private func loadQuotes() async {
        do {
            annotations = try await server.request("highlights")
            quoteIssue = nil
            loadedQuotes = true
        } catch { if !Task.isCancelled { quoteIssue = error.localizedDescription } }
    }
}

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

    var body: some View {
        @Bindable var server = server
        NavigationStack {
            Form {
                Section("Сервер magShorts") {
                    TextField("https://magshorts.example.com", text: $server.address)
                        .keyboardType(.URL).textContentType(.URL)
                }
                Section("Учётная запись") {
                    TextField("Имя пользователя", text: $username).textContentType(.username)
                    SecureField("Пароль", text: $password).textContentType(.password)
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button {
                    busy = true
                    Task {
                        defer { busy = false }
                        do { try await server.login(username, password) }
                        catch { self.error = error.localizedDescription }
                    }
                } label: { if busy { ProgressView() } else { Text("Войти") } }
                .disabled(username.isEmpty || password.isEmpty || server.address.isEmpty)
            }
            .disabled(busy).textInputAutocapitalization(.never).autocorrectionDisabled()
            .navigationTitle("magShorts")
        }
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
    var body: some View {
        NavigationStack {
            List(server.saved, id: \.link) { story in
                Button { selected = story } label: { StoryRow(story: story) }.buttonStyle(.plain)
                    .swipeActions { SaveButton(story: story).tint(.orange) }
            }
            .overlay {
                if server.saved.isEmpty { ContentUnavailableView("Здесь будут сохранённые статьи", systemImage: "bookmark") }
            }
            .refreshable {
                do { try await server.loadSaved() } catch { server.notice = error.localizedDescription }
            }
            .navigationTitle("Сохранённое")
            .sheet(item: $selected) { Reader(story: $0) }
        }
    }
}

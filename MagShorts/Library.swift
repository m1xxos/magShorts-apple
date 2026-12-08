import SwiftUI

private enum Shelf: Hashable {
    case library, all, forYou, folder(Folder), feed(Feed)

    var title: String {
        switch self {
        case .library: "Библиотека"
        case .all: "Все публикации"
        case .forYou: "Для вас"
        case .folder(let folder): folder.name
        case .feed(let feed): feed.title
        }
    }
}

struct Library: View {
    @Environment(Server.self) private var server
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var folders: [Folder] = []
    @State private var feeds: [Feed] = []
    @State private var shelf: Shelf? = .library
    @State private var path: [Shelf] = []
    @State private var compact: NavigationSplitViewColumn = .detail
    @State private var issue: String?
    @Namespace private var transition

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compact) {
            List(selection: $shelf) {
                Label("Библиотека", systemImage: "books.vertical").tag(Shelf.library)
                Label("Для вас", systemImage: "sparkles").tag(Shelf.forYou)
                Label("Все публикации", systemImage: "newspaper").tag(Shelf.all)
                Section("Папки") {
                    ForEach(folders) { folder in Label(folder.name, systemImage: "folder").tag(Shelf.folder(folder)) }
                }
                Section("Источники") {
                    ForEach(feeds) { feed in Label(feed.title, systemImage: "dot.radiowaves.left.and.right").tag(Shelf.feed(feed)) }
                }
            }
            .navigationTitle("magShorts")
            .toolbar {
                Menu {
                    Button("Выйти", systemImage: "rectangle.portrait.and.arrow.right") {
                        Task { do { try await server.logout() } catch { server.notice = error.localizedDescription } }
                    }
                } label: { Label("Учётная запись", systemImage: "person.crop.circle") }
            }
        } detail: {
            NavigationStack(path: $path) {
                page(shelf ?? .library)
                    .navigationDestination(for: Shelf.self) { target in
                        if case let .folder(folder) = target, !reduceMotion {
                            page(target).navigationTransition(.zoom(sourceID: folder.id, in: transition))
                        } else { page(target) }
                    }
            }
        }
        .onChange(of: shelf) { _, _ in path = []; compact = .detail }
        .task { await loadIndex() }
    }

    private func page(_ target: Shelf) -> some View {
        StoryList(shelf: target) {
            if target == .library {
                if let issue { Failure(message: issue) { Task { await loadIndex() } } }
                if !folders.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 16)], spacing: 20) {
                        ForEach(folders) { folder in
                            NavigationLink(value: Shelf.folder(folder)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    FolderArt(folder: folder).frame(height: 110)
                                    Text(folder.name).font(.headline)
                                    Text("Источников: \(folder.feed_count)").font(.caption).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(FolderPress())
                            .matchedTransitionSource(id: folder.id, in: transition)
                        }
                    }.padding(.vertical, 12)
                }
                Text("Последние статьи").font(.title2.bold())
            } else if case let .folder(folder) = target {
                FolderArt(folder: folder).frame(width: 170, height: 110)
            }
        }
        .id(target)
    }

    private func loadIndex() async {
        do {
            async let groups: [Folder] = server.request("folders")
            async let subscriptions: [Feed] = server.request("feeds")
            (folders, feeds) = try await (groups, subscriptions)
            issue = nil
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }
}

private struct FolderPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 1.035 : 1)
            .rotationEffect(.degrees(configuration.isPressed && !reduceMotion ? -2 : 0))
            .opacity(configuration.isPressed && reduceMotion ? 0.8 : 1)
            .animation(.spring(duration: 0.24), value: configuration.isPressed)
    }
}

private struct FolderArt: View {
    @Environment(Server.self) private var server
    @State private var olderServerImages: [String] = []
    let folder: Folder
    var body: some View {
        let covers = Array((folder.preview_images ?? olderServerImages).prefix(3))
        ZStack {
            if covers.isEmpty {
                RoundedRectangle(cornerRadius: 16).fill(.blue.opacity(0.13))
                Image(systemName: "folder.fill").font(.largeTitle).foregroundStyle(.blue)
            } else {
                ForEach(Array(covers.indices.reversed()), id: \.self) { i in
                    Artwork(address: covers[i])
                        .clipShape(.rect(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).stroke(.background, lineWidth: 2) }
                        .rotationEffect(.degrees(Double(i) * 4))
                        .offset(x: CGFloat(i) * 6, y: CGFloat(-i) * 3)
                }.padding(12)
            }
        }
        .accessibilityHidden(true)
        .task(id: folder.id) {
            guard folder.preview_images == nil, folder.feed_count > 0 else { return }
            let query = ["folder": String(folder.id), "limit": "40"]
            guard let articles: [Story] = try? await server.request("articles", query: query),
                  !Task.isCancelled else { return }
            var seen = Set<String>()
            olderServerImages = Array(articles.compactMap(\.image_url).filter {
                !$0.isEmpty && seen.insert($0).inserted
            }.prefix(3))
        }
    }
}

private struct StoryList<Header: View>: View {
    @Environment(Server.self) private var server
    let shelf: Shelf
    @ViewBuilder let header: () -> Header
    @State private var stories: [Story] = []
    @State private var offset = 0
    @State private var more = true
    @State private var loading = false
    @State private var issue: String?
    @State private var selected: Story?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 15) {
                header()
                ForEach(stories) { story in
                    Button { selected = story } label: { StoryRow(story: story) }.buttonStyle(.plain)
                    Divider()
                }
                if let issue { Failure(message: issue) { Task { await load(reset: false) } } }
                else if loading { ProgressView().frame(maxWidth: .infinity) }
                else if stories.isEmpty { ContentUnavailableView("Пока нет статей", systemImage: "newspaper") }
                else if more {
                    Button("Загрузить ещё") { Task { await load(reset: false) } }.buttonStyle(.glass)
                }
            }.padding().frame(maxWidth: 920)
        }
        .navigationTitle(shelf.title)
        .sheet(item: $selected) { Reader(story: $0) }
        .task { if stories.isEmpty { await load(reset: true) } }
        .refreshable { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let start = reset ? 0 : offset
        var query = ["limit": "40", "offset": String(start)]
        do {
            let page: [Story]
            switch shelf {
            case .forYou:
                let ranked: Ranked = try await server.request("recommendations", query: query)
                page = ranked.articles
            default:
                if case let .folder(folder) = shelf { query["folder"] = String(folder.id) }
                if case let .feed(feed) = shelf { query["feed"] = String(feed.id) }
                page = try await server.request("articles", query: query)
            }
            try Task.checkCancellation()
            var seen = Set(reset ? [] : stories.map(\.id))
            stories = (reset ? [] : stories) + page.filter { seen.insert($0.id).inserted }
            offset = start + page.count
            more = page.count == 40
            issue = nil
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }
}

import SwiftUI

enum EditorialPalette {
    static let paper = adaptive(0xfaf9f5, 0x1c1b19)
    static let card = adaptive(0xffffff, 0x242320)
    static let inset = adaptive(0xf2f0e9, 0x302d28)
    static let line = adaptive(0xe8e5dc, 0x433f37)
    static let clay = adaptive(0xc96442, 0xeea48b)
    static let selected = adaptive(0x9a4126, 0x9a4126)

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

private enum Shelf: Hashable {
    case library, all, forYou, folder(Folder), feed(Feed)

    var title: String {
        switch self {
        case .library: AppLanguage.text("Library")
        case .all: AppLanguage.text("All publications")
        case .forYou: AppLanguage.text("For you")
        case .folder(let folder): folder.name
        case .feed(let feed): feed.title
        }
    }
}

struct Library: View {
    @Environment(Server.self) private var server
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var folders: [Folder] = []
    @State private var feeds: [Feed] = []
    @State private var shelf: Shelf? = .library
    @State private var path: [Shelf] = []
    @State private var compact: NavigationSplitViewColumn = .detail
    @State private var issue: String?
    @State private var section: AppSection?
    @Namespace private var transition

    var body: some View {
        Group {
            if widthClass == .compact {
                detail(root: .library)
            } else {
                NavigationSplitView(preferredCompactColumn: $compact) {
                    sidebar
                } detail: {
                    detail(root: shelf ?? .library)
                }
            }
        }
        .tint(EditorialPalette.clay)
        .sheet(item: $section) { SectionScreen(section: $0) }
        .onChange(of: section) { previous, current in
            if current == nil, previous == .sources || previous == .discover {
                Task { await loadIndex() }
            }
        }
        .onChange(of: shelf) { _, _ in path = []; compact = .detail }
        .task { await loadIndex() }
    }

    private func detail(root: Shelf) -> some View {
        NavigationStack(path: $path) {
            page(root)
                .navigationDestination(for: Shelf.self) { target in
                    if case let .folder(folder) = target, !reduceMotion {
                        page(target).navigationTransition(.zoom(sourceID: folder.id, in: transition))
                    } else { page(target) }
                }
        }
    }

    private var sidebar: some View {
        List(selection: $shelf) { sidebarRows }
            .scrollContentBackground(.hidden)
            .background {
                LinearGradient(colors: [EditorialPalette.clay.opacity(0.10), EditorialPalette.inset],
                               startPoint: .top, endPoint: .bottom)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 224, max: 272)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 0) {
                        Text("mag")
                        Text("Shorts").foregroundStyle(EditorialPalette.clay)
                    }
                    .font(.headline.weight(.heavy))
                    .accessibilityLabel("magShorts")
                }
                ToolbarItem(placement: .primaryAction) { accountMenu }
            }
    }

    @ViewBuilder private var sidebarRows: some View {
        Section {
            ForEach(AppSection.allCases) { entry in
                Button { section = entry } label: { Label(entry.title, systemImage: entry.icon) }
                    .buttonStyle(.plain)
            }
        }
        Label("Library", systemImage: "books.vertical").tag(Shelf.library)
        Label("For you", systemImage: "sparkles").tag(Shelf.forYou)
        Label("All publications", systemImage: "newspaper").tag(Shelf.all)
        Section("Folders") {
            ForEach(folders) { folder in
                Label(folder.name, systemImage: "folder").tag(Shelf.folder(folder))
            }
        }
        Section("Sources") {
            ForEach(feeds) { feed in
                FeedLabel(feed: feed).tag(Shelf.feed(feed))
            }
        }
    }

    private var accountMenu: some View {
        Menu {
            Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") {
                Task {
                    do { try await server.logout() }
                    catch { server.notice = error.localizedDescription }
                }
            }
        } label: { Label("Account", systemImage: "person.crop.circle") }
    }

    private func page(_ target: Shelf) -> some View {
        StoryList(shelf: target, openSection: { section = $0 }) {
            if target == .library {
                if let issue { Failure(message: issue) { Task { await loadIndex() } } }
                if widthClass == .compact { quickLinks }
                if !folders.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 252), spacing: 16)], spacing: 14) {
                        ForEach(folders) { folder in
                            NavigationLink(value: Shelf.folder(folder)) {
                                FolderTile(folder: folder)
                            }
                            .buttonStyle(FolderPress())
                            .matchedTransitionSource(id: folder.id, in: transition)
                        }
                    }.padding(.vertical, 12)
                }
                Text("Latest articles").font(.title2.bold())
            } else if case let .folder(folder) = target {
                FolderTile(folder: folder).frame(maxWidth: 430, alignment: .leading)
                Text("Latest articles").font(.title2.bold())
            }
        }
        .id(target)
    }

    private var quickLinks: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack { quickLink(.digest); quickLink(.sources) }
                VStack(alignment: .leading) { quickLink(.digest); quickLink(.sources) }
            }
            DisclosureGroup("Publications") {
                VStack(alignment: .leading, spacing: 12) {
                    NavigationLink(value: Shelf.forYou) { Label("For you", systemImage: "sparkles") }
                    NavigationLink(value: Shelf.all) { Label("All publications", systemImage: "newspaper") }
                    ForEach(feeds) { feed in
                        NavigationLink(value: Shelf.feed(feed)) { FeedLabel(feed: feed) }
                    }
                }.padding(.top, 9)
            }.padding(.horizontal, 4)
        }
    }

    private func quickLink(_ entry: AppSection) -> some View {
        Button { section = entry } label: { Label(entry.title, systemImage: entry.icon) }
            .buttonStyle(.glass)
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

struct FeedLabel: View {
    let feed: Feed

    var body: some View {
        HStack(spacing: 9) {
            favicon
            Text(feed.title)
        }
    }

    private var faviconURL: URL? {
        guard let address = feed.site_url ?? feed.url,
              var parts = URLComponents(string: address),
              let host = parts.host, !host.isEmpty else { return nil }
        parts.scheme = "https"
        parts.path = "/favicon.ico"
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        return parts.url
    }

    private var favicon: some View {
        AsyncImage(url: faviconURL) { phase in
            if let icon = phase.image { icon.resizable().scaledToFit() }
            else {
                Text(feed.title.prefix(1).uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditorialPalette.clay)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(EditorialPalette.inset)
            }
        }
        .frame(width: 23, height: 23)
        .clipShape(.rect(cornerRadius: 5))
        .accessibilityHidden(true)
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

private struct FolderTile: View {
    let folder: Folder

    var body: some View {
        VStack(spacing: 10) {
            FolderArt(folder: folder).frame(height: 120)
            ViewThatFits(in: .horizontal) {
                HStack { name; Spacer(); count }
                VStack(alignment: .leading, spacing: 3) { name; count }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .background(EditorialPalette.inset.gradient, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(EditorialPalette.line) }
        .contentShape(.rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }

    private var name: some View { Text(folder.name).font(.headline) }
    private var count: some View {
        Text("Sources: \(folder.feed_count)").font(.caption).foregroundStyle(.secondary)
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
                Image(systemName: "folder.fill").font(.largeTitle).foregroundStyle(EditorialPalette.clay)
            } else {
                GeometryReader { geometry in
                    let width = min(170, geometry.size.width * 0.62)
                    ZStack {
                        ForEach(Array(covers.indices.reversed()), id: \.self) { i in
                            Artwork(address: covers[i])
                                .frame(width: width, height: width * 0.55)
                                .clipShape(.rect(cornerRadius: 10))
                                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white, lineWidth: 2) }
                                .shadow(color: .black.opacity(0.18), radius: 5, y: 4)
                                .rotationEffect(.degrees([0, -11, 11][i]))
                                .offset(x: width * [0, -0.24, 0.24][i], y: i == 0 ? -4 : 4)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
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

private enum StoryDensity: String, CaseIterable {
    case cards, list, compact

    var label: String {
        switch self {
        case .cards: AppLanguage.text("Cards")
        case .list: AppLanguage.text("List")
        case .compact: AppLanguage.text("Compact")
        }
    }

    var icon: String {
        switch self {
        case .cards: "square.grid.2x2"
        case .list: "list.bullet"
        case .compact: "list.bullet.indent"
        }
    }
}

private struct LibraryStoryCard: View {
    let story: Story

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if story.image_url != nil {
                Color.clear.aspectRatio(2, contentMode: .fit)
                    .overlay { Artwork(address: story.image_url) }
            }
            VStack(alignment: .leading, spacing: 6) {
                if let source = story.feed_title {
                    Text(source).font(.caption).foregroundStyle(.secondary)
                }
                Text(story.title)
                    .font(.system(.headline, design: .serif))
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(13)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .multilineTextAlignment(.leading)
        .background(EditorialPalette.card)
        .clipShape(.rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(EditorialPalette.line) }
        .contentShape(.rect(cornerRadius: 14))
    }
}

private struct StoryList<Header: View>: View {
    @Environment(Server.self) private var server
    let shelf: Shelf
    let openSection: (AppSection) -> Void
    @ViewBuilder let header: () -> Header
    @State private var stories: [Story] = []
    @State private var offset = 0
    @State private var more = true
    @State private var loading = false
    @State private var issue: String?
    @State private var selected: Story?
    @State private var search = ""
    @State private var matches: [Story] = []
    @State private var searching = false
    @State private var searchIssue: String?
    @AppStorage("library.density") private var density: StoryDensity = .cards
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var widthClass
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 15) {
                if query.isEmpty {
                    header()
                    storyGrid(stories)
                    if let issue { Failure(message: issue) { Task { await load(reset: false) } } }
                    else if loading { ProgressView().frame(maxWidth: .infinity) }
                    else if stories.isEmpty { ContentUnavailableView("No articles yet", systemImage: "newspaper") }
                    else if more {
                        Button("Load more") { Task { await load(reset: false) } }.buttonStyle(.glass)
                    }
                } else if let searchIssue {
                    Failure(message: searchIssue) { Task { await find(query) } }
                } else if searching {
                    ProgressView().frame(maxWidth: .infinity)
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    storyGrid(matches)
                }
            }.padding(20).frame(maxWidth: 1120)
        }
        .background(EditorialPalette.paper)
        .navigationTitle(shelf.title)
        .searchable(text: $search, prompt: "Search titles and tags")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Layout", selection: $density) {
                        ForEach(StoryDensity.allCases, id: \.self) { mode in
                            Label(mode.label, systemImage: mode.icon).tag(mode)
                        }
                    }
                } label: { Label(density.label, systemImage: density.icon) }
                .accessibilityLabel("Feed layout")
            }
            if widthClass == .compact {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Sections", systemImage: "ellipsis") {
                        ForEach(AppSection.allCases) { entry in
                            Button(entry.title, systemImage: entry.icon) { openSection(entry) }
                        }
                    }
                }
            }
        }
        .sheet(item: $selected) { Reader(story: $0) }
        .task { if stories.isEmpty { await load(reset: true) } }
        .task(id: query) { await find(query) }
        .refreshable { await load(reset: true) }
    }

    @ViewBuilder private func storyGrid(_ articles: [Story]) -> some View {
        if density == .cards && !textSize.isAccessibilitySize {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 13)], spacing: 13) {
                ForEach(articles) { story in
                    Button { selected = story } label: { LibraryStoryCard(story: story) }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                }
            }
        } else {
            ForEach(articles) { story in
                Button { selected = story } label: {
                    if density == .compact {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(story.title).font(.headline)
                            if let source = story.feed_title { Text(source).font(.caption).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    } else { StoryRow(story: story) }
                }.buttonStyle(.plain).multilineTextAlignment(.leading)
                Divider()
            }
        }
    }

    private func find(_ term: String) async {
        searchIssue = nil
        matches = []
        guard !term.isEmpty else { searching = false; return }
        searching = true
        defer { if query == term { searching = false } }
        do {
            try await Task.sleep(for: .milliseconds(260))
            let rows: [Story] = try await server.request("search", query: ["q": term])
            try Task.checkCancellation()
            guard query == term else { return }
            matches = rows
        } catch { if !Task.isCancelled, query == term { searchIssue = error.localizedDescription } }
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

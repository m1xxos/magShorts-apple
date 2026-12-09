import SwiftUI

struct Shorts: View {
    @Environment(Server.self) private var server
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    let active: Bool
    @State private var stories: [Story] = []
    @State private var position: Int?
    @State private var selected: Story?
    @State private var sent = Set<String>()
    @State private var loading = false
    @State private var end = false
    @State private var issue: String?
    @State private var folders: [Folder] = []
    @State private var folderID: Int?
    @State private var deck = UUID()
    @Namespace private var transition

    var body: some View {
        NavigationStack {
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(stories) { story in
                        ZStack(alignment: .bottomLeading) {
                            Artwork(address: story.image_url)
                            LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.94)],
                                           startPoint: .top, endPoint: .bottom)
                            VStack(alignment: .leading, spacing: 10) {
                                if let source = story.feed_title {
                                    Text(source).font(.subheadline.weight(.semibold))
                                }
                                Text(story.title).font(.system(.largeTitle, design: .serif).weight(.semibold))
                                    .lineLimit(textSize.isAccessibilitySize ? 3 : 5)
                                if !textSize.isAccessibilitySize, let summary = story.summary, !summary.isEmpty {
                                    Text(summary).font(.body).lineLimit(3)
                                }
                                HStack {
                                    Button("Читать", systemImage: "book") { selected = story }
                                        .buttonStyle(.glassProminent)
                                        .tint(EditorialPalette.clay)
                                    SaveButton(story: story).labelStyle(.iconOnly).buttonStyle(.glass)
                                }.controlSize(.large)
                            }
                            .foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 2)
                            .padding(20)
                        }
                        .clipShape(.rect(cornerRadius: 26))
                        .padding(.horizontal, 10)
                        .padding(.top, 37)
                        .padding(.bottom, 8)
                        .containerRelativeFrame([.vertical, .horizontal])
                        .clipped().id(story.id)
                        .matchedTransitionSource(id: story.id, in: transition)
                    }
                    if !stories.isEmpty && (end || issue != nil) {
                        status.containerRelativeFrame([.vertical, .horizontal]).id(Int.min)
                    }
                }.scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .overlay { if stories.isEmpty { status } }
            .overlay(alignment: .top) { filters }
            .background(EditorialPalette.inset)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selected) { story in
                if reduceMotion { Reader(story: story) }
                else { Reader(story: story).navigationTransition(.zoom(sourceID: story.id, in: transition)) }
            }
            .task(id: active) {
                guard active, folders.isEmpty else { return }
                folders = (try? await server.request("folders")) ?? []
            }
            .task(id: active ? deck : nil) { if active && stories.isEmpty { await load() } }
            .task(id: active ? position : nil) {
                guard active, let position, let index = stories.firstIndex(where: { $0.id == position }) else { return }
                let story = stories[index]
                if sent.insert(story.link).inserted {
                    Task { await server.event("view", story: story) }
                }
                if index >= stories.count - 3 && !end { Task { await load() } }
            }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                filter("Все", id: nil)
                ForEach(folders) { folder in filter(folder.name, id: folder.id) }
            }.padding(.horizontal, 13)
        }.scrollIndicators(.hidden)
    }

    private func filter(_ title: String, id: Int?) -> some View {
        Button {
            guard folderID != id else { return }
            folderID = id
            stories = []
            position = nil
            issue = nil
            end = false
            loading = false
            deck = UUID()
        } label: {
            Text(title).font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.glass)
        .tint(folderID == id ? EditorialPalette.clay.opacity(0.42) : .clear)
        .accessibilityAddTraits(folderID == id ? .isSelected : [])
    }

    @ViewBuilder private var status: some View {
        if let issue { Failure(message: issue) { Task { await load() } } }
        else if loading || !end { ProgressView() }
        else {
            ContentUnavailableView {
                Label("Все шоты просмотрены", systemImage: "checkmark.circle")
            } actions: { Button("Обновить") { Task { await load() } } }
        }
    }

    private func load() async {
        guard !loading else { return }
        let currentDeck = deck
        let query = folderID.map { ["limit": "40", "folder": String($0)] } ?? ["limit": "40"]
        loading = true
        defer { if currentDeck == deck { loading = false } }
        do {
            let ranked: Ranked = try await server.request("shorts", query: query)
            try Task.checkCancellation()
            guard currentDeck == deck else { return }
            var seen = Set(stories.map(\.link))
            let fresh = ranked.articles.filter { seen.insert($0.link).inserted }
            let atEnd = position == Int.min
            stories += fresh
            end = fresh.isEmpty || ranked.articles.count < 40
            if position == nil || atEnd, let first = fresh.first { position = first.id }
            issue = nil
        } catch { if !Task.isCancelled, currentDeck == deck { issue = error.localizedDescription } }
    }
}

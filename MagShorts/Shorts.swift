import SwiftUI

struct Shorts: View {
    @Environment(Server.self) private var server
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let active: Bool
    @State private var stories: [Story] = []
    @State private var position: Int?
    @State private var selected: Story?
    @State private var sent = Set<String>()
    @State private var loading = false
    @State private var end = false
    @State private var issue: String?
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
                            VStack(alignment: .leading, spacing: 12) {
                                if let source = story.feed_title {
                                    Text(source).font(.subheadline.weight(.semibold))
                                }
                                Text(story.title).font(.system(.largeTitle, design: .serif).weight(.semibold))
                                    .lineLimit(4)
                                if let summary = story.summary, !summary.isEmpty {
                                    Text(summary).font(.body).lineLimit(3)
                                }
                                HStack {
                                    Button("Читать", systemImage: "book") { selected = story }
                                        .buttonStyle(.glassProminent)
                                    SaveButton(story: story).labelStyle(.iconOnly).buttonStyle(.glass)
                                }.controlSize(.large)
                            }
                            .foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 2)
                            .padding(22)
                        }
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
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selected) { story in
                if reduceMotion { Reader(story: story) }
                else { Reader(story: story).navigationTransition(.zoom(sourceID: story.id, in: transition)) }
            }
            .task(id: active) { if active && stories.isEmpty { await load() } }
            .task(id: active ? position : nil) {
                guard active, let position, let index = stories.firstIndex(where: { $0.id == position }) else { return }
                let story = stories[index]
                if sent.insert(story.link).inserted { await server.event("view", story: story) }
                if index >= stories.count - 3 && !end { Task { await load() } }
            }
        }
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
        loading = true
        defer { loading = false }
        do {
            let ranked: Ranked = try await server.request("shorts", query: ["limit": "40"])
            try Task.checkCancellation()
            var seen = Set(stories.map(\.link))
            let fresh = ranked.articles.filter { seen.insert($0.link).inserted }
            let atEnd = position == Int.min
            stories += fresh
            end = fresh.isEmpty || ranked.articles.count < 40
            if position == nil || atEnd, let first = fresh.first { position = first.id }
            issue = nil
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }
}

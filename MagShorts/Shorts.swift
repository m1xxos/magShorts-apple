import SwiftUI

struct Shorts: View {
    @Environment(Server.self) private var server
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    let active: Bool

    @State private var stories: [Story] = []
    @State private var position: Int?
    @State private var visibleIDs: [Int] = []
    @State private var phase: ScrollPhase = .idle
    @State private var selected: Story?
    @State private var recorded = Set<String>()
    @State private var recording = Set<String>()
    @State private var loading = false
    @State private var end = false
    @State private var issue: String?
    @State private var folders: [Folder] = []
    @State private var folderID: Int?
    @State private var deck = UUID()
    @State private var savedToast: Int?
    @State private var savedPulse = 0
    @State private var toastTask: Task<Void, Never>?
    @Namespace private var transition

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filters
                feed
            }
            .background(EditorialPalette.inset)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selected) { story in
                if reduceMotion { Reader(story: story, pushed: true) }
                else {
                    Reader(story: story, pushed: true)
                        .navigationTransition(.zoom(sourceID: story.id, in: transition))
                }
            }
        }
        .task(id: active) {
            guard active else { return }
            if folders.isEmpty { folders = (try? await server.request("folders")) ?? [] }
            recordVisibleStory()
        }
        .task(id: active ? deck : nil) { if active && stories.isEmpty { await load() } }
        .sensoryFeedback(.success, trigger: savedPulse)
        .onDisappear { toastTask?.cancel(); savedToast = nil }
    }

    private var feed: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(stories) { story in
                    card(story)
                        .containerRelativeFrame([.vertical, .horizontal])
                        .id(story.id)
                }
                if !stories.isEmpty && (end || issue != nil) {
                    status.containerRelativeFrame([.vertical, .horizontal]).id(Int.min)
                }
            }.scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        .scrollPosition(id: $position)
        .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.95) { ids in
            visibleIDs = ids
            recordVisibleStory()
        }
        .onScrollPhaseChange { _, newPhase in
            phase = newPhase
            recordVisibleStory()
        }
        .overlay { if stories.isEmpty { status } }
    }

    private func card(_ story: Story) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Button { selected = story } label: { cardPreview(story) }
                .buttonStyle(.plain)
                .accessibilityLabel(story.title)
                .accessibilityHint("Open article")
            SaveButton(story: story)
                .labelStyle(.iconOnly)
                .controlSize(.large)
                .buttonStyle(.glass)
                .foregroundStyle(.white)
                .padding(20)
        }
        .overlay(alignment: .topTrailing) {
            if savedToast == story.id {
                Label("Article saved", systemImage: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .padding(12)
                    .foregroundStyle(.primary)
                    .background(EditorialPalette.card, in: Capsule())
                    .padding(16)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .allowsHitTesting(false)
            }
        }
        .clipShape(.rect(cornerRadius: 26))
        .matchedTransitionSource(id: story.id, in: transition)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .gesture(SaveSwipe { Task { await save(story) } })
        .accessibilityAction(named: Text("Save")) { Task { await save(story) } }
    }

    private func cardPreview(_ story: Story) -> some View {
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
                Label("Read", systemImage: "arrow.up.right")
                    .font(.subheadline.weight(.semibold))
                    .padding(.vertical, 11)
                    .padding(.horizontal, 15)
                    .glassEffect(.regular.tint(EditorialPalette.clay), in: .capsule)
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .shadow(color: .black.opacity(0.35), radius: 2)
            .padding(20)
        }
        .contentShape(Rectangle())
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                filter("All", id: nil)
                ForEach(folders) { folder in filter(LocalizedStringKey(folder.name), id: folder.id) }
            }.padding(.horizontal, 13).padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .background(EditorialPalette.paper)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func filter(_ title: LocalizedStringKey, id: Int?) -> some View {
        let isSelected = folderID == id
        return Button {
            guard !isSelected else { return }
            folderID = id
            stories = []
            position = nil
            visibleIDs = []
            issue = nil
            end = false
            loading = false
            deck = UUID()
        } label: {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .white : .primary)
                .padding(.horizontal, 15)
                .frame(minHeight: 44)
                .background(isSelected ? EditorialPalette.selected : EditorialPalette.card, in: Capsule())
                .overlay { Capsule().strokeBorder(EditorialPalette.line.opacity(isSelected ? 0 : 1)) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var status: some View {
        if let issue { Failure(message: issue) { Task { await load() } } }
        else if loading || !end { ProgressView() }
        else {
            ContentUnavailableView {
                Label("You're all caught up", systemImage: "checkmark.circle")
            } actions: { Button("Refresh") { Task { await load() } } }
        }
    }

    private func save(_ story: Story) async {
        guard await server.save(story) else { return }
        toastTask?.cancel()
        withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
            savedToast = story.id
        }
        savedPulse += 1
        toastTask = Task {
            try? await Task.sleep(for: .seconds(1.3))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { savedToast = nil }
        }
    }

    private func recordVisibleStory() {
        guard active, selected == nil, phase == .idle, let id = visibleIDs.first,
              let index = stories.firstIndex(where: { $0.id == id }) else { return }
        let story = stories[index]
        let currentDeck = deck
        if !recorded.contains(story.link), recording.insert(story.link).inserted {
            Task {
                // Commit an impression only once a page has finished settling.
                // Until then it must remain eligible on the server.
                if await server.event("view", story: story) { recorded.insert(story.link) }
                recording.remove(story.link)
                guard currentDeck == deck, active, !end,
                      let current = stories.firstIndex(where: { $0.id == visibleIDs.first }),
                      current >= stories.count - 3 else { return }
                await load()
            }
        } else if recorded.contains(story.link), index >= stories.count - 3, !end {
            Task { if currentDeck == deck { await load() } }
        }
    }

    private func load() async {
        guard !loading else { return }
        let currentDeck = deck
        var query = ["limit": "40"]
        if let folderID { query["folder"] = String(folderID) }
        loading = true
        defer { if currentDeck == deck { loading = false } }
        do {
            let ranked: Ranked = try await server.request("shorts", query: query)
            try Task.checkCancellation()
            guard currentDeck == deck else { return }
            var seen = Set(stories.map(\.link))
            var ids = Set(stories.map(\.id))
            let fresh = ranked.articles.filter { seen.insert($0.link).inserted && ids.insert($0.id).inserted }
            let wasEmpty = stories.isEmpty
            let atEnd = position == Int.min
            stories += fresh
            end = fresh.isEmpty || ranked.articles.count < 40
            if (wasEmpty || atEnd), let first = fresh.first { position = first.id }
            issue = nil
        } catch { if !Task.isCancelled, currentDeck == deck { issue = error.localizedDescription } }
    }
}

private struct SaveSwipe: UIGestureRecognizerRepresentable {
    let action: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UISwipeGestureRecognizer {
        let gesture = UISwipeGestureRecognizer()
        gesture.direction = .right
        gesture.delegate = context.coordinator
        return gesture
    }

    func handleUIGestureRecognizerAction(_ recognizer: UISwipeGestureRecognizer, context: Context) {
        if recognizer.state == .recognized { action() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // A horizontal save can be recognized without taking over vertical paging.
            otherGestureRecognizer.view is UIScrollView
        }
    }
}

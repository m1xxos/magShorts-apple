import SwiftUI

struct Shorts: View {
    @Environment(Server.self) private var server
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.displayScale) private var displayScale
    let active: Bool

    @State private var stories: [Story] = []
    @State private var position: Int?
    @State private var visibleIDs: [Int] = []
    @State private var phase: ScrollPhase = .idle
    @State private var selected: Story?
    @State private var recorded = Set<String>()
    @State private var recording = Set<String>()
    @State private var loadingRequest: UUID?
    @State private var refreshing = false
    @State private var pull: RefreshPull = .idle
    @State private var end = false
    @State private var issue: String?
    @State private var folders: [Folder] = []
    @State private var folderID: Int?
    @State private var restoredFilter = false
    @State private var deck = UUID()
    @State private var savedToast: Int?
    @State private var savedPulse = 0
    @State private var toastTask: Task<Void, Never>?
    @Namespace private var transition

    private var loading: Bool { loadingRequest != nil }
    private let cardInset = CGSize(width: 10, height: 7)
    private let loadMoreThreshold = 5

    private var filterPreference: String {
        ["shorts.folder", server.origin?.appendingPathComponent("api/shorts").absoluteString ?? "",
         server.account?.username ?? ""].joined(separator: "\n")
    }

    var body: some View {
        let loadDeck = active && restoredFilter ? deck : nil
        NavigationStack {
            VStack(spacing: 0) {
                filters
                GeometryReader { geometry in
                    feed(pageSize: geometry.size)
                }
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
            if !restoredFilter {
                folderID = UserDefaults.standard.object(forKey: filterPreference) as? Int
                restoredFilter = true
            }
            if folders.isEmpty, let available: [Folder] = try? await server.request("folders"),
               !Task.isCancelled {
                folders = available
                if let folderID, !available.contains(where: { $0.id == folderID }) {
                    selectFilter(nil)
                }
            }
            recordVisibleStory()
        }
        .task(id: loadDeck) {
            guard loadDeck == deck, stories.isEmpty, !Task.isCancelled else { return }
            await load()
        }
        .sensoryFeedback(.success, trigger: savedPulse)
        .onDisappear { toastTask?.cancel(); savedToast = nil }
    }

    private func feed(pageSize: CGSize) -> some View {
        let artworkSize = CGSize(width: pageSize.width - 2 * cardInset.width,
                                 height: pageSize.height - 2 * cardInset.height)
        return ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(stories) { story in
                    card(story, artworkSize: artworkSize)
                        .containerRelativeFrame([.vertical, .horizontal])
                        .id(story.id)
                }
                if stories.isEmpty || end || issue != nil {
                    status.containerRelativeFrame([.vertical, .horizontal]).id(Int.min)
                }
            }
            .scrollTargetLayout()
            .background(alignment: .top) {
                FastShortsDeceleration()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.always)
        .scrollTargetBehavior(ShortsPaging())
        .scrollPosition(id: $position, anchor: .top)
        .onScrollGeometryChange(for: RefreshPull.self) { geometry in
            RefreshPull(distance: -geometry.contentOffset.y - geometry.contentInsets.top)
        } action: { _, next in
            if phase == .interacting, !refreshing { pull = next }
        }
        .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.95) { ids in
            visibleIDs = ids
            recordVisibleStory()
        }
        .onScrollPhaseChange { previous, newPhase, context in
            phase = newPhase
            if previous == .interacting, newPhase != .interacting {
                let geometry = context.geometry
                let release = RefreshPull(distance: -geometry.contentOffset.y - geometry.contentInsets.top)
                let shouldRefresh = pull == .ready || release == .ready
                pull = .idle
                if shouldRefresh { Task { await load(refresh: true) } }
            }
            recordVisibleStory()
        }
        .background {
            ForEach(upcomingArtwork(size: artworkSize), id: \.self) { request in
                Color.clear
                    .frame(width: 0, height: 0)
                    .task { _ = try? await ArtworkLoader.shared.image(for: request) }
            }
        }
        .overlay(alignment: .top) { refreshIndicator }
        .accessibilityAction(named: Text("Refresh")) { Task { await load(refresh: true) } }
    }

    private func upcomingArtwork(size: CGSize) -> [ArtworkRequest] {
        guard active, selected == nil, !stories.isEmpty else { return [] }
        let current = stories.firstIndex { $0.id == position } ?? (position == Int.min ? stories.count - 1 : 0)
        let requests = stories[current..<min(current + 3, stories.count)].compactMap {
            ArtworkRequest(address: $0.image_url, origin: server.origin, size: size, scale: displayScale)
        }
        var seen = Set<ArtworkRequest>()
        return requests.filter { seen.insert($0).inserted }
    }

    @ViewBuilder private var refreshIndicator: some View {
        if refreshing || pull != .idle {
            HStack(spacing: 8) {
                if refreshing {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Refreshing…")
                } else {
                    Image(systemName: pull == .ready ? "arrow.up" : "arrow.down").accessibilityHidden(true)
                    if pull == .ready { Text("Release to refresh") }
                    else { Text("Pull to refresh") }
                }
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(EditorialPalette.card, in: Capsule())
            .padding(.top, 12)
            .allowsHitTesting(false)
        }
    }

    private func card(_ story: Story, artworkSize: CGSize) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Button { selected = story } label: { cardPreview(story, artworkSize: artworkSize) }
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
        .modifier(SwipeToSave { Task { await save(story) } })
        .matchedTransitionSource(id: story.id, in: transition)
        .padding(.horizontal, cardInset.width)
        .padding(.vertical, cardInset.height)
        .accessibilityAction(named: Text("Save")) { Task { await save(story) } }
    }

    private func cardPreview(_ story: Story, artworkSize: CGSize) -> some View {
        ZStack(alignment: .bottomLeading) {
            Artwork(address: story.image_url, requestSize: artworkSize)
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
            selectFilter(id)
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

    private func selectFilter(_ id: Int?) {
        guard folderID != id else { return }
        folderID = id
        UserDefaults.standard.set(id, forKey: filterPreference)
        stories = []
        position = nil
        visibleIDs = []
        issue = nil
        end = false
        loadingRequest = nil
        refreshing = false
        pull = .idle
        deck = UUID()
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
        guard active, selected == nil, !refreshing, phase == .idle, let id = visibleIDs.first,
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
                      current >= stories.count - loadMoreThreshold else { return }
                await load()
            }
        } else if recorded.contains(story.link), index >= stories.count - loadMoreThreshold, !end {
            Task { if currentDeck == deck { await load() } }
        }
    }

    private func load(refresh: Bool = false) async {
        guard active, restoredFilter, refresh ? !refreshing : !loading else { return }
        let requestID = UUID()
        let currentDeck = deck
        var query = ["limit": "40"]
        if let folderID { query["folder"] = String(folderID) }
        loadingRequest = requestID
        refreshing = refresh
        defer {
            if loadingRequest == requestID {
                loadingRequest = nil
                refreshing = false
            }
        }
        do {
            let ranked: Ranked = try await server.request("shorts", query: query)
            try Task.checkCancellation()
            guard currentDeck == deck, loadingRequest == requestID else { return }
            var seen = Set(refresh ? [] : stories.map(\.link))
            var ids = Set(refresh ? [] : stories.map(\.id))
            let fresh = ranked.articles.filter { seen.insert($0.link).inserted && ids.insert($0.id).inserted }
            let wasEmpty = stories.isEmpty
            let atEnd = position == Int.min
            if refresh, !fresh.isEmpty {
                stories = fresh
                position = fresh.first?.id
            } else if !refresh {
                stories += fresh
                if (wasEmpty || atEnd), let first = fresh.first { position = first.id }
            }
            end = fresh.isEmpty || ranked.articles.count < 40
            issue = nil
        } catch {
            guard !Task.isCancelled, currentDeck == deck, loadingRequest == requestID else { return }
            if refresh, !stories.isEmpty { server.notice = error.localizedDescription }
            else { issue = error.localizedDescription }
        }
    }
}

private struct ShortsPaging: ScrollTargetBehavior {
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let height = context.containerSize.height
        guard height > 0 else { return }
        let start = (context.originalTarget.rect.minY / height).rounded() * height
        let distance = target.rect.minY - start
        let threshold = height * 0.22
        let step: CGFloat
        if distance >= threshold { step = height }
        else if distance <= -threshold { step = -height }
        else { step = 0 }

        let lastOffset = max(0, context.contentSize.height - height)
        target.rect.origin.y = min(max(0, start + step), lastOffset)
        target.anchor = .top
    }
}

private struct FastShortsDeceleration: UIViewRepresentable {
    func makeUIView(context: Context) -> Marker { Marker() }

    func updateUIView(_ view: Marker, context: Context) { view.applyRate() }

    final class Marker: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyRate()
        }

        func applyRate() {
            guard window != nil else { return }
            // Configure this feed's scroll view without taking over its delegate.
            var ancestor = superview
            while let view = ancestor {
                if let scrollView = view as? UIScrollView {
                    if scrollView.decelerationRate != .fast { scrollView.decelerationRate = .fast }
                    return
                }
                ancestor = view.superview
            }
        }
    }
}

private enum RefreshPull: Equatable {
    case idle, pulling, ready

    init(distance: CGFloat) {
        if distance >= 58 { self = .ready }
        else if distance >= 12 { self = .pulling }
        else { self = .idle }
    }
}

private struct SwipeToSave: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var distance: CGFloat = 0
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .offset(x: reduceMotion ? 0 : min(distance, 172) * 0.58)
            .background(alignment: .leading) {
                if !reduceMotion {
                    ZStack(alignment: .leading) {
                        EditorialPalette.selected
                        bookmark
                    }
                }
            }
            .overlay(alignment: .leading) {
                if reduceMotion { bookmark }
            }
            .clipShape(.rect(cornerRadius: 26))
            .contentShape(.rect(cornerRadius: 26))
            .gesture(SaveSwipe(onChange: { distance = $0 }, onEnd: finish))
    }

    private var bookmark: some View {
        Image(systemName: distance >= SaveSwipe.threshold ? "bookmark.fill" : "bookmark")
            .font(.title2.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(EditorialPalette.selected, in: Circle())
            .padding(.leading, 7)
            .opacity(min(distance / 72, 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func finish(_ shouldSave: Bool) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.76)) {
            distance = 0
        }
        if shouldSave { action() }
    }
}

private struct SaveSwipe: UIGestureRecognizerRepresentable {
    static let threshold: CGFloat = 85
    let onChange: (CGFloat) -> Void
    let onEnd: (Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let gesture = UIPanGestureRecognizer()
        gesture.maximumNumberOfTouches = 1
        gesture.delegate = context.coordinator
        return gesture
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = recognizer.translation(in: recognizer.view)
        switch recognizer.state {
        case .began, .changed:
            onChange(max(translation.x, 0))
        case .ended:
            let velocity = recognizer.velocity(in: recognizer.view)
            let farEnough = translation.x >= Self.threshold || (translation.x >= 42 && velocity.x >= 650)
            onEnd(farEnough && translation.x > abs(translation.y) * 1.4)
        case .cancelled, .failed:
            onEnd(false)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return velocity.x > abs(velocity.y) * 1.4
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // A horizontal save can be recognized without taking over vertical paging.
            otherGestureRecognizer.view is UIScrollView
        }
    }
}

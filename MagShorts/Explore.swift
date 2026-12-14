import Charts
import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case digest, discover, stats, sources, settings
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .digest: "Digest"
        case .discover: "Discover"
        case .stats: "Reading stats"
        case .sources: "Sources"
        case .settings: "Settings"
        }
    }

    var icon: String {
        switch self {
        case .digest: "newspaper"
        case .discover: "safari"
        case .stats: "chart.bar.xaxis"
        case .sources: "antenna.radiowaves.left.and.right"
        case .settings: "gearshape"
        }
    }
}

struct SectionScreen: View {
    @Environment(\.dismiss) private var dismiss
    let section: AppSection

    var body: some View {
        NavigationStack {
            Group {
                switch section {
                case .digest: DigestScreen()
                case .discover: DiscoverScreen()
                case .stats: ReadingStatsScreen()
                case .sources: SourcesScreen()
                case .settings: PreferencesScreen()
                }
            }
            .navigationTitle(section.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationSizing(.page)
        .tint(EditorialPalette.clay)
    }
}

struct EditorialPage<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18, content: content)
                .padding(18)
                .frame(maxWidth: 920)
                .frame(maxWidth: .infinity)
        }.background(EditorialPalette.paper)
    }
}

struct EditorialPanel<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(EditorialPalette.card, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(EditorialPalette.line) }
    }
}

private struct DigestEnvelope: Decodable {
    let digest: Edition?
}

private struct Edition: Decodable {
    let period_start: String
    let total_articles: Int
    let total_publications: Int
    let three_lines: [String]
    let items: [Item]

    struct Item: Decodable, Identifiable {
        let article_id: Int
        let section: String
        let title: String
        let link: String
        let summary: String?
        let image_url: String?
        let feed_title: String?
        let published_at: String?
        var id: Int { article_id }
        var story: Story {
            Story(id: article_id, link: link, title: title, summary: summary,
                  image_url: image_url, feed_title: feed_title, published_at: published_at)
        }
    }
}

private struct DigestScreen: View {
    @Environment(Server.self) private var server
    @State private var kind = "daily"
    @State private var edition: Edition?
    @State private var loaded = false
    @State private var error: String?
    @State private var selected: Story?
    @State private var showRest = false
    @State private var skipped = Set<String>()
    @State private var building = false

    var body: some View {
        EditorialPage {
            Picker("Edition", selection: $kind) {
                Text("Day").tag("daily")
                Text("Week").tag("weekly")
                Text("My city").tag("city")
            }.pickerStyle(.segmented).padding(5).glassEffect(.regular, in: .capsule)
            if let error { Failure(message: error) { Task { await load(kind) } } }
            else if !loaded { ProgressView().frame(maxWidth: .infinity) }
            else if let edition { editionContent(edition) }
            else { ContentUnavailableView("No edition yet", systemImage: "newspaper") }
        }
        .task(id: kind) { await load(kind) }
        .refreshable { await load(kind) }
        .sheet(item: $selected) { Reader(story: $0) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Build edition", systemImage: "arrow.clockwise") { Task { await build() } }
                    .disabled(building)
            }
        }
    }

    @ViewBuilder private func editionContent(_ edition: Edition) -> some View {
        Text("\(edition.period_start.prefix(10)) · \(edition.total_articles) articles · \(edition.total_publications) sources")
            .font(.subheadline).foregroundStyle(.secondary)
        if !edition.three_lines.isEmpty {
            EditorialPanel {
                Text("In three lines").font(.headline)
                ForEach(Array(edition.three_lines.enumerated()), id: \.offset) { _, line in Text(line) }
            }
        }
        let visible = edition.items.filter { !skipped.contains($0.link) }
        if let lead = visible.first(where: { $0.section == "lead" }) {
            EditorialPanel {
                if lead.image_url != nil {
                    Color.clear.aspectRatio(2.8, contentMode: .fit)
                        .overlay { Artwork(address: lead.image_url) }
                        .clipShape(.rect(cornerRadius: 10))
                }
                Button { selected = lead.story } label: {
                    Text(lead.title).font(.system(.title2, design: .serif).bold())
                        .multilineTextAlignment(.leading)
                }.buttonStyle(.plain)
                if let summary = lead.summary { Text(summary).foregroundStyle(.secondary) }
                HStack {
                    SaveButton(story: lead.story).buttonStyle(.glass)
                    Button("Skip") { skip(lead) }.buttonStyle(.glass)
                }
            }
        }
        section("Worth reading", visible.filter { $0.section == "also" })
        section("Quick reads", visible.filter { $0.section == "quick" })
        let rest = visible.filter { $0.section == "rest" }
        if !rest.isEmpty {
            Button { showRest.toggle() } label: {
                if showRest { Text("Show less") }
                else { Text("More articles (\(rest.count))") }
            }
                .buttonStyle(.glass)
            if showRest { section("More articles", rest) }
        }
    }

    @ViewBuilder private func section(_ title: LocalizedStringKey, _ items: [Edition.Item]) -> some View {
        if !items.isEmpty {
            Text(title).font(.headline)
            EditorialPanel {
                ForEach(items) { item in
                    HStack {
                        Button { selected = item.story } label: { StoryRow(story: item.story) }.buttonStyle(.plain)
                        SaveButton(story: item.story).labelStyle(.iconOnly).buttonStyle(.glass)
                        Button("Skip", systemImage: "xmark") { skip(item) }
                            .labelStyle(.iconOnly).buttonStyle(.glass)
                    }
                    if item.id != items.last?.id { Divider() }
                }
            }
        }
    }

    private func load(_ requestedKind: String) async {
        loaded = false
        error = nil
        showRest = false
        do {
            let response: DigestEnvelope = try await server.request("digest", query: ["kind": requestedKind])
            guard !Task.isCancelled, kind == requestedKind else { return }
            edition = response.digest
            loaded = true
        } catch { if !Task.isCancelled, kind == requestedKind { self.error = error.localizedDescription } }
    }

    private func skip(_ item: Edition.Item) {
        skipped.insert(item.link)
        Task { await server.event("skip", story: item.story) }
    }

    private func build() async {
        let requested = kind
        building = true
        defer { building = false }
        do {
            let _: Ack = try await server.request("digest/build", method: "POST",
                                                  data: JSONEncoder().encode(["kind": requested]))
            if requested == kind { await load(requested) }
        } catch { server.notice = error.localizedDescription }
    }
}

private struct CatalogStory: Decodable, Identifiable {
    let id: Int
    let feed_id: Int
    let feed_title: String
    let title: String
    let link: String
    let summary: String?
    let image_url: String?
    let published_at: String?

    var story: Story {
        Story(id: id, link: link, title: title, summary: summary,
              image_url: image_url, feed_title: feed_title, published_at: published_at)
    }
}

private struct CatalogPublication: Decodable, Identifiable {
    let id: Int
    let title: String
    let description: String?
    let articles: [CatalogStory]
}

private struct CatalogPage: Decodable {
    let publications: [CatalogPublication]?
    let articles: [CatalogStory]?
    let total: Int
}

private struct DiscoverScreen: View {
    @Environment(Server.self) private var server
    @State private var mode = "publications"
    @State private var search = ""
    @State private var publications: [CatalogPublication] = []
    @State private var stories: [CatalogStory] = []
    @State private var total = 0
    @State private var offset = 0
    @State private var busy = false
    @State private var problem: String?
    @State private var selected: Story?
    @State private var pending = Set<Int>()
    @State private var revision = UUID()
    @State private var discovering = false

    var body: some View {
        EditorialPage {
            Picker("Discover", selection: $mode) {
                Text("Publications").tag("publications")
                Text("Articles").tag("articles")
            }.pickerStyle(.segmented).padding(5).glassEffect(.regular, in: .capsule)
            if mode == "publications" {
                ForEach(publications) { publication in publicationPanel(publication) }
            } else {
                ForEach(stories) { item in
                    EditorialPanel {
                        article(item)
                        actions(id: item.feed_id)
                    }
                }
            }
            if let problem { Failure(message: problem) { Task { await load(reset: offset == 0) } } }
            else if busy { ProgressView().frame(maxWidth: .infinity) }
            else if offset == 0 { ContentUnavailableView("No results yet", systemImage: "safari") }
            else if offset < total {
                Button("Show more") { Task { await load(reset: false) } }.buttonStyle(.glass)
            }
        }
        .searchable(text: $search, prompt: "Publications and articles")
        .task(id: Filter(mode: mode, search: search)) { await load(reset: true, debounce: true) }
        .refreshable { await load(reset: true) }
        .sheet(item: $selected) { Reader(story: $0) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Find new publications", systemImage: "sparkles") { Task { await suggest() } }
                    .disabled(discovering)
            }
        }
    }

    private struct Filter: Equatable {
        let mode: String
        let search: String
    }

    private func publicationPanel(_ publication: CatalogPublication) -> some View {
        EditorialPanel {
            Text(publication.title).font(.system(.title2, design: .serif).bold())
            if let description = publication.description { Text(description).foregroundStyle(.secondary) }
            ForEach(publication.articles) { article($0) }
            actions(id: publication.id)
        }
    }

    private func article(_ item: CatalogStory) -> some View {
        Button { selected = item.story } label: { StoryRow(story: item.story) }.buttonStyle(.plain)
    }

    private func actions(id: Int) -> some View {
        HStack {
            Button("Subscribe", systemImage: "plus") { Task { await change(id, subscribe: true) } }
                .buttonStyle(.glassProminent)
            Button("Hide", systemImage: "xmark") { Task { await change(id, subscribe: false) } }
                .buttonStyle(.glass)
        }.disabled(pending.contains(id))
    }

    private func load(reset: Bool, debounce: Bool = false) async {
        guard reset || !busy else { return }
        let requestID = UUID()
        revision = requestID
        let requestedMode = mode
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let start = reset ? 0 : offset
        if reset { publications = []; stories = []; offset = 0 }
        busy = true
        problem = nil
        defer { if revision == requestID { busy = false } }
        do {
            if debounce { try await Task.sleep(for: .milliseconds(260)) }
            let response: CatalogPage = try await server.request("discover/\(requestedMode)",
                query: ["q": term, "offset": String(start)])
            try Task.checkCancellation()
            guard revision == requestID else { return }
            let entries = response.publications ?? []
            let articles = response.articles ?? []
            let knownPublications = Set(publications.map(\.id))
            let knownStories = Set(stories.map(\.id))
            publications += entries.filter { !knownPublications.contains($0.id) }
            stories += articles.filter { !knownStories.contains($0.id) }
            offset = start + entries.count + articles.count
            total = entries.isEmpty && articles.isEmpty ? start : response.total
        } catch { if !Task.isCancelled, revision == requestID { problem = error.localizedDescription } }
    }

    private func change(_ id: Int, subscribe: Bool) async {
        guard pending.insert(id).inserted else { return }
        defer { pending.remove(id) }
        do {
            if subscribe {
                let _: Ack = try await server.request("feeds/\(id)", method: "PATCH",
                                                     data: JSONEncoder().encode(["subscribed": true]))
            } else {
                let _: Ack = try await server.request("discover/publications/\(id)", method: "DELETE")
            }
            await load(reset: true)
        } catch { server.notice = error.localizedDescription }
    }

    private func suggest() async {
        struct Result: Decodable { let added: Int }
        discovering = true
        defer { discovering = false }
        do {
            let result: Result = try await server.request("discover/suggest", method: "POST")
            await load(reset: true)
            if result.added == 0 { server.notice = AppLanguage.text("No new publications yet.") }
        } catch { server.notice = error.localizedDescription }
    }
}

private struct ReadingStats: Decodable {
    let articles_read: Int
    let seconds_reading: Int
    let saved: Int
    let finished: Int
    let streak_days: Int
    let by_bucket: [Bucket]
    let by_feed: [Publication]
    let topics: [Topic]

    struct Bucket: Decodable, Identifiable {
        let key: String
        let label: String
        let count: Int
        var id: String { key }
    }

    struct Publication: Decodable, Identifiable {
        let feed_id: Int
        let title: String
        let count: Int
        var id: Int { feed_id }
    }

    struct Topic: Decodable {
        let term: String
        let direction: String
    }
}

private struct ReadingStatsScreen: View {
    @Environment(Server.self) private var server
    @State private var range = "month"
    @State private var stats: ReadingStats?
    @State private var issue: String?

    var body: some View {
        EditorialPage {
            Picker("Period", selection: $range) {
                Text("Week").tag("week")
                Text("Month").tag("month")
                Text("Year").tag("year")
            }.pickerStyle(.segmented).padding(5).glassEffect(.regular, in: .capsule)
            if let issue { Failure(message: issue) { Task { await load(range) } } }
            else if let stats { report(stats) }
            else { ProgressView().frame(maxWidth: .infinity) }
        }
        .task(id: range) { await load(range) }
        .refreshable { await load(range) }
    }

    @ViewBuilder private func report(_ stats: ReadingStats) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            metric("Articles opened", Text(stats.articles_read, format: .number))
            metric("Reading time", Text(Duration.seconds(stats.seconds_reading),
                                        format: .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
            metric("Saved", Text(stats.saved, format: .number))
            metric("Day streak", Text(stats.streak_days, format: .number))
        }
        EditorialPanel {
            Text("Activity").font(.headline)
            Chart(stats.by_bucket) { bucket in
                BarMark(x: .value("Period", bucket.key), y: .value("Articles", bucket.count))
                    .foregroundStyle(EditorialPalette.clay.gradient)
                    .accessibilityLabel(bucket.label)
                    .accessibilityValue(String(bucket.count))
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisValueLabel {
                        if let key = value.as(String.self), let day = stats.by_bucket.first(where: { $0.key == key }) {
                            Text(day.label)
                        }
                    }
                }
            }
            .frame(height: 180)
            Text("Finished: \(stats.finished)").font(.subheadline).foregroundStyle(.secondary)
        }
        if !stats.by_feed.isEmpty {
            EditorialPanel {
                Text("Sources").font(.headline)
                ForEach(stats.by_feed) { item in LabeledContent(item.title, value: String(item.count)) }
            }
        }
        if !stats.topics.isEmpty {
            EditorialPanel {
                Text("Topics").font(.headline)
                Text(stats.topics.map(\.term).joined(separator: " · ")).foregroundStyle(.secondary)
            }
        }
    }

    private func metric(_ title: LocalizedStringKey, _ value: Text) -> some View {
        EditorialPanel {
            value.font(.system(.title, design: .serif).bold()).monospacedDigit()
            Text(title).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func load(_ requestedRange: String) async {
        stats = nil
        issue = nil
        do {
            let report: ReadingStats = try await server.request("stats", query: ["range": requestedRange])
            if !Task.isCancelled, requestedRange == range { stats = report }
        } catch { if !Task.isCancelled, requestedRange == range { issue = error.localizedDescription } }
    }
}

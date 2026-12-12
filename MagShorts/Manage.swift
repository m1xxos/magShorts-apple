import SwiftUI

struct SourcesScreen: View {
    @Environment(Server.self) private var server
    @State private var folders: [Folder] = []
    @State private var feeds: [Feed] = []
    @State private var city = LocalSources(city: "", sources: [])
    @State private var loaded = false
    @State private var problem: String?
    @State private var editor: Editor?
    @State private var pending = false
    @State private var entryError: String?
    @State private var name = ""
    @State private var url = ""
    @State private var folderID: Int?
    @State private var includedInMain = true
    @State private var includedInDigest = true
    @State private var removing: Editor?
    @State private var queuedRemoval: Editor?
    @State private var query = ""

    private enum Editor: Identifiable {
        case addFeed, addFolder, addLocal, folder(Folder), feed(Feed), local(Feed)
        var id: String {
            switch self {
            case .addFeed: "addFeed"
            case .addFolder: "addFolder"
            case .addLocal: "addLocal"
            case .folder(let folder): "folder-\(folder.id)"
            case .feed(let feed): "feed-\(feed.id)"
            case .local(let feed): "local-\(feed.id)"
            }
        }

        var title: LocalizedStringKey {
            switch self {
            case .addFeed: "New source"
            case .addFolder: "New folder"
            case .addLocal: "Local source"
            case .folder: "Folder settings"
            case .feed, .local: "Source settings"
            }
        }
    }

    private struct LocalSources: Decodable {
        let city: String
        let sources: [Feed]
    }

    private var visibleFeeds: [Feed] {
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return phrase.isEmpty ? feeds : feeds.filter { $0.title.localizedStandardContains(phrase) }
    }

    var body: some View {
        EditorialPage {
            if let problem { Failure(message: problem) { Task { await load() } } }
            else if !loaded { ProgressView().frame(maxWidth: .infinity) }
            else { groups }
        }
        .searchable(text: $query, prompt: "Search sources")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Add", systemImage: "plus") {
                    Button("Source", systemImage: "link") { open(.addFeed) }
                    Button("Folder", systemImage: "folder.badge.plus") { open(.addFolder) }
                    if !city.city.isEmpty { Button("Local source", systemImage: "building.2") { open(.addLocal) } }
                }.disabled(pending)
            }
        }
        .sheet(item: $editor, onDismiss: {
            removing = queuedRemoval
            queuedRemoval = nil
        }) { editorForm($0) }
        .confirmationDialog("Remove from the library?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let item = removing { Task { await remove(item) } }
                removing = nil
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder private var groups: some View {
        ForEach(folders) { folder in
            let members = visibleFeeds.filter { $0.folder_id == folder.id }
            if query.isEmpty || !members.isEmpty {
                EditorialPanel {
                    HStack {
                        Label(folder.name, systemImage: "folder")
                            .font(.system(.title3, design: .serif).bold())
                        Spacer()
                        Button("Folder settings", systemImage: "ellipsis") { open(.folder(folder)) }
                            .labelStyle(.iconOnly).buttonStyle(.glass)
                    }
                    ForEach(members) { feedRow($0) }
                }
            }
        }
        let rest = visibleFeeds.filter { feed in !folders.contains { $0.id == feed.folder_id } }
        if !rest.isEmpty {
            EditorialPanel {
                Text("No folder").font(.headline)
                ForEach(rest) { feedRow($0) }
            }
        }
        if query.isEmpty, !city.city.isEmpty {
            EditorialPanel {
                Text(city.city).font(.system(.title3, design: .serif).bold())
                ForEach(city.sources) { feed in
                    HStack {
                        Text(feed.title)
                        Spacer()
                        Button("Remove", systemImage: "xmark", role: .destructive) {
                            removing = .local(feed)
                        }.labelStyle(.iconOnly)
                    }
                }
                Button("Add local source", systemImage: "plus") { open(.addLocal) }
                    .buttonStyle(.glass)
            }
        } else if visibleFeeds.isEmpty && !query.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    private func feedRow(_ feed: Feed) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                FeedLabel(feed: feed).font(.headline)
                if (feed.failures ?? 0) > 0 {
                    Text("Last refresh failed").foregroundStyle(EditorialPalette.clay)
                } else if feed.enabled == 0 {
                    Text("Paused").foregroundStyle(.secondary)
                }
            }.font(.caption)
            Spacer()
            Menu("Actions", systemImage: "ellipsis") {
                Button("Edit") { open(.feed(feed)) }
                Button("Refresh") { Task { await refreshFeed(feed.id) } }
                Button("Move to Discover") { Task { await retireFeed(feed.id) } }
                Button("Delete", role: .destructive) { removing = .feed(feed) }
            }.labelStyle(.iconOnly)
        }
        .padding(.vertical, 6)
        .disabled(pending)
    }

    private func open(_ item: Editor) {
        name = ""
        url = ""
        folderID = nil
        includedInMain = true
        includedInDigest = true
        entryError = nil
        switch item {
        case .feed(let feed):
            name = feed.title
            folderID = feed.folder_id
            includedInMain = feed.enabled != 0
        case .folder(let folder):
            name = folder.name
            includedInMain = folder.include_in_main != 0
            includedInDigest = folder.include_in_digest != 0
        default: break
        }
        editor = item
    }

    private func editorForm(_ item: Editor) -> some View {
        NavigationStack {
            Form {
                switch item {
                case .addFeed, .addLocal:
                    TextField("Website or RSS URL", text: $url).keyboardType(.URL)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    if item.id == "addFeed" { folderPicker }
                case .feed, .local:
                    TextField("Name", text: $name)
                    folderPicker
                    Toggle("Source enabled", isOn: $includedInMain)
                case .folder, .addFolder:
                    TextField("Name", text: $name)
                    Toggle("Show in For you", isOn: $includedInMain)
                    if case .folder = item { Toggle("Include in Digest", isOn: $includedInDigest) }
                    if case .folder = item {
                        Button("Delete folder", role: .destructive) { queuedRemoval = item; editor = nil }
                    }
                }
                if let entryError { Text(entryError).foregroundStyle(.red) }
            }
            .scrollContentBackground(.hidden).background(EditorialPalette.paper)
            .disabled(pending)
            .navigationTitle(item.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { editor = nil }.disabled(pending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save(item) } }
                        .disabled(pending || (name + url).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }.interactiveDismissDisabled(pending)
    }

    private var folderPicker: some View {
        Picker("Folder", selection: $folderID) {
            Text("No folder").tag(nil as Int?)
            ForEach(folders) { folder in Text(folder.name).tag(Optional(folder.id)) }
        }
    }

    private func load() async {
        do {
            async let groups: [Folder] = server.request("folders")
            async let subscriptions: [Feed] = server.request("feeds")
            async let local: LocalSources? = try? server.request("city/sources")
            let (newFolders, newFeeds, localFeeds) = try await (groups, subscriptions, local)
            try Task.checkCancellation()
            folders = newFolders
            feeds = newFeeds
            if let localFeeds { city = localFeeds }
            problem = nil
            loaded = true
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    private func save(_ item: Editor) async {
        guard !pending else { return }
        pending = true
        defer { pending = false }
        let encoder = JSONEncoder()
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch item {
            case .addFeed:
                let _: Ack = try await server.request("feeds", method: "POST",
                                                     data: encoder.encode(NewFeed(url: address, folder_id: folderID)))
            case .addLocal:
                let _: Ack = try await server.request("city/sources", method: "POST", data: encoder.encode(["url": address]))
            case .feed(let feed), .local(let feed):
                let update = FeedUpdate(title: title, folder_id: folderID, enabled: includedInMain)
                let _: Ack = try await server.request("feeds/\(feed.id)", method: "PATCH", data: encoder.encode(update))
            case .addFolder:
                let update = FolderUpdate(name: title, include_in_main: includedInMain, include_in_digest: nil)
                let _: Ack = try await server.request("folders", method: "POST", data: encoder.encode(update))
            case .folder(let folder):
                let update = FolderUpdate(name: title, include_in_main: includedInMain, include_in_digest: includedInDigest)
                let _: Ack = try await server.request("folders/\(folder.id)", method: "PATCH", data: encoder.encode(update))
            }
            editor = nil
            await load()
        } catch { entryError = error.localizedDescription }
    }

    private struct NewFeed: Encodable { let url: String; let folder_id: Int? }
    private struct FolderUpdate: Encodable { let name: String; let include_in_main: Bool; let include_in_digest: Bool? }
    private struct FeedUpdate: Encodable {
        let title: String
        let folder_id: Int?
        let enabled: Bool

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(title, forKey: .title)
            try values.encode(folder_id, forKey: .folder_id)
            try values.encode(enabled, forKey: .enabled)
        }
        private enum CodingKeys: String, CodingKey { case title, folder_id, enabled }
    }

    private func remove(_ item: Editor) async {
        switch item {
        case .feed(let feed): await update("feeds/\(feed.id)", method: "DELETE")
        case .local(let feed): await update("city/sources/\(feed.id)", method: "DELETE")
        case .folder(let folder): await update("folders/\(folder.id)", method: "DELETE")
        default: break
        }
    }

    private func refreshFeed(_ id: Int) async { await update("feeds/\(id)/refresh", method: "POST") }
    private func retireFeed(_ id: Int) async {
        let data = try? JSONEncoder().encode(["subscribed": false])
        await update("feeds/\(id)", method: "PATCH", data: data)
    }

    private func update(_ path: String, method: String, data: Data? = nil) async {
        guard !pending else { return }
        pending = true
        defer { pending = false }
        do {
            let _: Ack = try await server.request(path, method: method, data: data)
            await load()
        } catch { server.notice = error.localizedDescription }
    }
}

struct PreferencesScreen: View {
    @Environment(Server.self) private var server
    @State private var values: [String: String] = [:]
    @State private var original: [String: String] = [:]
    @State private var email = ""
    @State private var originalEmail = ""
    @State private var weekly = false
    @State private var originalWeekly = false
    @State private var loaded = false
    @State private var pending = false
    @State private var issue: String?
    @AppStorage("reader.serif") private var serif = true
    @AppStorage("reader.sizeStep") private var size = 0
    @AppStorage(AppLanguage.preferenceKey) private var language: AppLanguage = .english

    private struct Profile: Decodable { let email: String?; let email_weekly_digest: Int }
    private struct ProfileUpdate: Encodable { let email: String; let email_weekly_digest: Bool }

    var body: some View {
        form
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(EditorialPalette.paper)
        .task { await load() }
    }

    private var form: some View {
        Form {
            Section("Language") {
                Picker("Language", selection: $language) {
                    ForEach(AppLanguage.allCases, id: \.self) { option in Text(option.title).tag(option) }
                }
            }
            Section("Reading") {
                Toggle("Serif type", isOn: $serif)
                Stepper("Text size: \(100 + size * 10)%", value: $size, in: -1...4)
            }
            if loaded { serverPreferences }
            else if let issue { Failure(message: issue) { Task { await load() } } }
            else { ProgressView() }
        }
        .scrollContentBackground(.hidden)
        .disabled(pending)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(pending || !loaded || (values == original && email == originalEmail && weekly == originalWeekly))
            }
        }
    }

    @ViewBuilder private var serverPreferences: some View {
            Section("Digest") {
                TextField("Daily, e.g. 08:00", text: setting("digest_daily_at"))
                TextField("Weekly, e.g. Sun 19:00", text: setting("digest_weekly_at"))
                TextField("Time zone", text: setting("digest_tz")).autocorrectionDisabled()
                TextField("City", text: setting("city"))
            }
            Section("Account") {
                if let username = server.account?.username { LabeledContent("User", value: username) }
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("Email the weekly digest", isOn: $weekly)
            }
            Section("Connections") {
                NavigationLink { ConnectionsScreen() } label: {
                    Label("Obsidian and API tokens", systemImage: "key")
                }
            }
            if let issue { Text(issue).foregroundStyle(.red) }
    }

    private func setting(_ key: String) -> Binding<String> {
        Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
    }

    private func load() async {
        do {
            async let preferences: [String: String] = server.request("settings")
            async let profile: Profile = server.request("me")
            let (settings, user) = try await (preferences, profile)
            values = settings
            original = settings
            email = user.email ?? ""
            originalEmail = email
            weekly = user.email_weekly_digest != 0
            originalWeekly = weekly
            issue = nil
            loaded = true
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func save() async {
        pending = true
        issue = nil
        defer { pending = false }
        do {
            let changes = values.filter { original[$0.key] != $0.value }
            if !changes.isEmpty {
                let stored: [String: String] = try await server.request("settings", method: "PUT", data: JSONEncoder().encode(changes))
                values = stored
                original = stored
            }
            if email != originalEmail || weekly != originalWeekly {
                let data = try JSONEncoder().encode(ProfileUpdate(email: email, email_weekly_digest: weekly))
                let profile: Profile = try await server.request("me", method: "PATCH", data: data)
                email = profile.email ?? ""
                originalEmail = email
                weekly = profile.email_weekly_digest != 0
                originalWeekly = weekly
            }
        } catch { issue = error.localizedDescription }
    }
}

private struct ConnectionsScreen: View {
    @Environment(Server.self) private var server
    @State private var tokens: [Token] = []
    @State private var name = ""
    @State private var newToken: String?
    @State private var issue: String?
    @State private var pending = false
    @State private var revoking: Token?

    private struct Token: Decodable, Identifiable {
        let id: Int
        let name: String
        let prefix: String
        let last_used_at: String?
        let token: String?
    }

    var body: some View {
        Form {
            Section("New token") {
                TextField("Name", text: $name)
                Button("Create") { Task { await create() } }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let newToken {
                Section("Copy this token before closing") {
                    Text(newToken).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = newToken }
                    Button("Hide") { self.newToken = nil }
                }
            }
            Section("Active tokens") {
                ForEach(tokens) { token in
                    VStack(alignment: .leading) {
                        Text(token.name)
                        Text(token.prefix + "…").font(.caption.monospaced()).foregroundStyle(.secondary)
                        if let used = token.last_used_at { Text(used).font(.caption).foregroundStyle(.secondary) }
                    }
                    .swipeActions { Button("Revoke", role: .destructive) { revoking = token } }
                }
            }
            if let issue { Text(issue).foregroundStyle(.red) }
        }
        .disabled(pending)
        .scrollContentBackground(.hidden).background(EditorialPalette.paper)
        .navigationTitle("Connections")
        .confirmationDialog("Revoke token?", isPresented: Binding(
            get: { revoking != nil }, set: { if !$0 { revoking = nil } }
        )) {
            Button("Revoke", role: .destructive) {
                if let token = revoking { Task { await revoke(token) } }
                revoking = nil
            }
        }
        .task { await load() }
    }

    private func load() async {
        do { tokens = try await server.request("tokens"); issue = nil }
        catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func create() async {
        pending = true
        defer { pending = false }
        do {
            let result: Token = try await server.request("tokens", method: "POST",
                                                         data: JSONEncoder().encode(["name": name]))
            newToken = result.token
            name = ""
            await load()
        } catch { issue = error.localizedDescription }
    }

    private func revoke(_ token: Token) async {
        pending = true
        defer { pending = false }
        do {
            let _: Ack = try await server.request("tokens/\(token.id)", method: "DELETE")
            await load()
        } catch { issue = error.localizedDescription }
    }
}

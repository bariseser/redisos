import SwiftUI

@main
struct RedisOSApp: App {
    @StateObject private var desktop = Desktop.shared
    @StateObject private var profiles = Profiles()
    var body: some Scene {
        WindowGroup("redisos",id:"workspace") {
            Browser().environmentObject(profiles).frame(minWidth: 970, minHeight: 600)
                .appLock(desktop)
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.didHideNotification)) { _ in
                    if UserDefaults.standard.bool(forKey:"lockOnHide") { desktop.locked = true }
                }
                .task {
                    while !Task.isCancelled {
                        if UserDefaults.standard.bool(forKey:"autoUpdate") { await desktop.checkUpdate() }
                        try? await Task.sleep(for:.seconds(86400))
                    }
                }
        }
            .defaultSize(width: 1160, height: 730)
            .commands {
                CommandMenu("Workspace") {
                    Button("Lock redisos") { desktop.locked = true }.keyboardShortcut("l",modifiers:[.command,.shift])
                }
            }
        Settings { Preferences().environmentObject(profiles).appLock(desktop) }
        MenuBarExtra("redisos", systemImage:desktop.locked ? "lock.fill" : "square.stack.3d.up.fill") { StatusMenu() }
    }
}

enum Page: String, CaseIterable {
    case overview = "Overview", keys = "Keys", streams = "Streams", pubsub = "Pub/Sub"
    case cli = "CLI", monitoring = "Monitoring", analyzer = "Memory Analyzer", compare = "Compare"
    case advanced = "Advanced Search", locks = "Locks", diagnostics = "Diagnostics", lab = "Data Tools"
    static let sections:[(String,[Page])] = [
        ("Workspace",[.overview,.keys,.advanced,.cli]),
        ("Messaging",[.streams,.pubsub]),
        ("Observability",[.monitoring,.diagnostics,.analyzer]),
        ("Utilities",[.compare,.locks,.lab])
    ]
    var icon: String {
        switch self {
        case .advanced: "line.3.horizontal.decrease.circle"
        case .diagnostics: "heart.text.square"
        case .lab: "shippingbox"
        case .locks: "lock.shield"
        case .cli: "terminal"
        case .monitoring: "chart.xyaxis.line"
        case .analyzer: "memorychip"
        case .compare: "rectangle.split.2x1"
        case .overview: "square.grid.2x2"
        case .keys: "key"
        case .streams: "waveform.path.ecg"
        case .pubsub: "antenna.radiowaves.left.and.right"
        }
    }
}

struct Workspace: View {
    @EnvironmentObject var feedback: Feedback
    @EnvironmentObject var profiles: Profiles
    @LocalState var tunnel: SSHTunnel?
    func closeTunnel() {
        if let session = tunnel { Task { await session.shutdown() } }
        tunnel = nil
    }
    let profile: Profile
    let visible: Bool
    @Binding var pending: Set<UUID>
    @Binding var online: Set<UUID>
    @Binding var standalone: [UUID:Server]
    let refresh: Int
    @LocalState var nodes = [Server]()
    let page: Page
    @LocalState var scan = Scan([])
    @LocalState var selected: Entry?
    @LocalState var query = ""
    @LocalState var filter = ""
    @LocalState var busy = false
    @LocalState var problem = ""
    @LocalState var job: Task<Void,Never>?
    @LocalState var revision = 0
    @LocalState var addingKey = false
    @LocalState var visited = Set<Page>()

    func connect() {
        guard !busy else { return }

        busy = true
        problem = ""
        job = Task {
            defer { busy = false }
            do {
                let seed = try await profiles.protectedEndpoint(profile)
                tunnel = seed.tunnel
                let discovered = try await seed.discover()
                try Task.checkCancellation()
                guard !Desktop.shared.locked else { closeTunnel(); return }
                nodes = discovered
                standalone[profile.id] = discovered.first.flatMap { $0.database == nil ? nil : $0 }
                online.insert(profile.id)
                if page == .keys || page == .streams { load() }
            } catch is CancellationError { return }
            catch { closeTunnel(); problem = error.localizedDescription }
        }
    }
    func load(more: Bool = false) {
        job?.cancel()
        problem = ""
        busy = false
        if !more {
            filter = query
            selected = nil
            scan = Scan(nodes)
            revision += 1
        }
        guard !nodes.isEmpty, page == .keys || page == .streams else { return }
        busy = true
        let streams = page == .streams
        var next = scan
        job = Task {
            defer { if !Task.isCancelled { busy = false } }
            do {
                try await next.next(pattern: filter, streams: streams)
                if !Task.isCancelled { scan = next }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    var body: some View {
        ZStack {
            if !nodes.isEmpty {
                if visited.contains(.cli) || page == .cli {
                    ConsoleView(profile:profile,nodes:nodes,active:visible && page == .cli)
                        .id(nodes)
                        .sessionVisibility(visible && page == .cli)
                }
                if visited.contains(.pubsub) || page == .pubsub {
                    PubSubView(profile:profile,nodes:nodes,revision:page == .pubsub ? refresh : 0)
                        .id(nodes)
                        .sessionVisibility(visible && page == .pubsub)
                }
            }
            if visible {
                VStack(spacing: 0) {
                    if nodes.isEmpty {
                        Spacer()
                        if busy {
                            ProgressView("Connecting…")
                        } else {
                            VStack(spacing: 18) {
                                Image(systemName: problem.isEmpty ? "server.rack" : "network.slash")
                                    .font(.system(size: 38)).foregroundStyle(.secondary)
                                Text(problem.isEmpty ? "Ready to connect" : "Connection failed").font(.title2.bold())
                                if !problem.isEmpty { ErrorBanner(message: problem) }
                                Button(problem.isEmpty ? "Connect" : "Try Again", action: connect)
                                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                            }.frame(maxWidth: 460)
                        }
                        Spacer()
                    } else {
                        if !problem.isEmpty { ErrorBanner(message: problem).padding(.horizontal) }
                        if page != .cli && page != .pubsub { content }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(nodes.isEmpty || (page != .cli && page != .pubsub))
            }
        }
        .onChange(of: page,initial:true) { _,new in
            if new == .cli || new == .pubsub { visited.insert(new) }
            if !nodes.isEmpty { load() }
        }
        .onChange(of: refresh) { _,_ in if visible && !nodes.isEmpty { load() } }
        .onChange(of: standalone[profile.id]) { _,new in
            guard let new, online.contains(profile.id), nodes != [new] else { return }
            nodes = [new]
            query = ""
            load()
        }
        .onChange(of: online.contains(profile.id)) { _, connected in
            if !connected {
                closeTunnel()
                visited.removeAll()
                nodes = []
                query = ""
                load()
            }
        }
        .onChange(of: pending.contains(profile.id), initial: true) { _, start in
            if start {
                pending.remove(profile.id)
                if nodes.isEmpty { connect() }
            }
        }
        .task(id:online.contains(profile.id)) {
            guard online.contains(profile.id) else { return }
            var retrying = false
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for:.seconds(retrying ? 5 : 30))
                    guard let current = nodes.first else { return }
                    if retrying || !profile.config.sentinel.isEmpty {
                        var seed = profile.server
                        seed.tunnel = tunnel
                        seed.access = current.access
                        let discovered = try await seed.discover()
                        guard current == nodes.first else { continue }
                        let next = try discovered.map { try $0.selecting(current.database ?? 0) }
                        try Task.checkCancellation()
                        if next != nodes || retrying {
                            standalone[profile.id] = next.first.flatMap { $0.database == nil ? nil : $0 }
                            nodes = next
                            load()
                        }
                        retrying = false
                    } else {
                        _ = try await current.call("PING")
                    }
                } catch {
                    if Task.isCancelled { return }
                    retrying = true
                    problem = "Connection check failed. Retrying in 5 s. " + error.localizedDescription
                }
            }
        }
        .onDisappear { job?.cancel(); closeTunnel() }
    }

    @ViewBuilder var content: some View {
        if page == .advanced || page == .locks { AdvancedSearch(profile:profile,nodes:nodes,locks:page == .locks).id(page).id(nodes) }
        else if page == .diagnostics { Diagnostics(nodes:nodes).id(nodes).id(revision) }
        else if page == .lab { DataTools(profile:profile,nodes:nodes).id(nodes) }
        else if page == .monitoring { Monitor(nodes:nodes,revision:revision).id(nodes) }
        else if page == .analyzer { Analyzer(nodes:nodes).id(nodes) }
        else if page == .compare { CompareView(nodes:nodes,profile:profile).id(nodes) }
        else if page == .overview {

            OverviewPanel(nodes: nodes).id(nodes).id(revision)
        } else {
            GeometryReader { area in
                HSplitView {
                    VStack(spacing: 0) {
                        KeySearchBar(query: $query, streams: page == .streams, writable: !profile.config.readOnly,
                                     search: { load() }, create: { addingKey = true })
                        .sheet(isPresented: $addingKey) {
                            NewKey(profile: profile, nodes: nodes) { entry in
                                job?.cancel()
                                busy = false
                                problem = ""
                                if !filter.isEmpty {
                                    scan = Scan(nodes)
                                    filter = ""
                                }
                                query = ""
                                scan.rows.removeAll { $0.key == entry.key }
                                scan.rows.insert(entry, at: 0)
                                scan.seen.insert(entry)
                                selected = entry
                                feedback.show("Key created")
                            }
                        }
                        KeyList(profile:profile, rows:scan.rows, busy:busy, streams:page == .streams, selected:$selected) { load() }
                        Divider()
                        HStack {
                            Text("\(scan.rows.count) loaded").monospacedDigit().foregroundStyle(.secondary)
                            Spacer()
                            if busy {
                                ProgressView().controlSize(.small)
                                Button("Stop") { job?.cancel(); busy = false }
                            }
                            else if !scan.cursors.isEmpty { Button("Load More") { load(more:true) } }
                        }.font(.callout).controlSize(.small).padding(12).background(.bar)
                    }.frame(minWidth:260,idealWidth:320,maxWidth:440, maxHeight: .infinity, alignment: .top)
                    if let selected {
                        if page == .streams { StreamBrowser(profile: profile, row: selected, reload: { load() }).id(selected) }
                        else { Inspector(profile:profile, reload:{ load() }, row:selected).id(selected) }
                    }
                    else { ContentUnavailableView(page == .streams ? "Select a stream" : "Select a key", systemImage: page == .streams ? "waveform.path.ecg" : "key").frame(maxWidth: .infinity, maxHeight: .infinity) }
                }.frame(width: area.size.width, height: area.size.height, alignment: .top)
            }
        }
    }
}

struct Inspector: View {
    let profile: Profile
    let reload: () -> Void
    @LocalState var actions = false
    @LocalState var memory = ""
    @LocalState var streamSheet = false
    @LocalState var consumerSheet = false
    @LocalState var search = ""
    @LocalState var editing: Preview?
    let row: Entry
    @LocalState var preview = Preview()
    @LocalState var error = ""
    @LocalState var live = false
    @LocalState var refresh = 0
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(row.name).font(.title3.weight(.semibold).monospaced()).lineLimit(2).truncationMode(.middle).textSelection(.enabled).help(row.name)
                Spacer()
                if !profile.config.readOnly { Button("Actions…") { actions = true } }
                if !profile.config.readOnly && !preview.editable.isEmpty {
                    Button("Edit", systemImage: "pencil") { editing = preview }.buttonStyle(.borderedProminent)
                }
                Button("Refresh",systemImage:"arrow.clockwise") { refresh += 1 }.labelStyle(.iconOnly)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            if !preview.type.isEmpty {
                HStack {
                    KeySummary(preview: preview, memory: memory)
                    Spacer()
                    if preview.type == "stream" { Toggle("Live · 2 s",isOn:$live).toggleStyle(.switch) }
                }
                if preview.type == "stream" {
                    HStack {
                        TextField("Search latest 50 messages",text:$search)
                        Button("Consumers",systemImage:"person.2") { consumerSheet = true }
                        Button("Manage groups…") { streamSheet = true }
                    }
                }
                Divider()
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:12) {
                        KeyFacts(row:row,snapshot:preview).id(refresh)
                        if !preview.groups.isEmpty {
                            DisclosureGroup("Consumer groups (\(preview.groups.count))") {
                                blocks(preview.groups)
                            }
                        }
                        if preview.title == "JSON", let json = preview.lines.first {
                            JSONValue(pretty: json, raw: preview.raw)
                        } else {
                            Text(preview.title.isEmpty ? "Value" : preview.title).font(.headline)
                            blocks(preview.lines.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) })
                        }
                        if preview.type == "string",let raw = preview.editable.first?.original {
                            DisclosureGroup("Value tools") { ValuePanel(raw:raw).id(raw).padding(.top, 8) }
                                .panel(inset: 12)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            } else if error.isEmpty { ProgressView() }
            Spacer(minLength:0)
        }.padding(22).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .sheet(isPresented:$consumerSheet) { ConsumersView(row:row) }
        .sheet(isPresented:$streamSheet) { StreamTools(profile:profile,row:row) { refresh += 1 } }
        .sheet(isPresented:$actions) { KeyActions(profile:profile,rows:[row],reload:reload) }
        .task(id:refresh) {
            memory = ""
            if let size = try? await row.server.call("MEMORY",prefix:["USAGE"],key:row.key).text, let count = Int64(size) { memory = count.formatted() + " B" }
        }
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            if let editing {
                EditKey(profile: profile, row: row, preview: editing) { refresh += 1 }
            }
        }
        .task(id: "\(refresh)-\(live)") {
            repeat {
                do {
                    let p = try await Preview.read(row)
                    try Task.checkCancellation()
                    preview = p
                    error = ""
                    if live { try await Task.sleep(for:.seconds(2)) }
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription; preview = Preview() }
                    return
                }
            } while live && !Task.isCancelled
        }
    }
    func blocks(_ lines:[String]) -> some View {
        ForEach(Array(lines.enumerated()),id: \.offset) { _,line in
            Text(verbatim:line).font(.system(.body,design:.monospaced)).textSelection(.enabled)
                .padding(12).frame(maxWidth:.infinity,alignment:.leading)
                .background(.quaternary.opacity(0.5),in:RoundedRectangle(cornerRadius:9))
        }
    }
}

// Use the property wrapper with standalone Apple Command Line Tools.
typealias LocalState<Value> = SwiftUI.State<Value>

private extension View {
    func sessionVisibility(_ active:Bool) -> some View {
        self.opacity(active ? 1 : 0)
            .disabled(!active)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .frame(width:active ? nil : 0,height:active ? nil : 0)
            .clipped()
    }
}

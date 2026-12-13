import SwiftUI

enum Deployment: String, Codable, CaseIterable {
    case local = "Local", dev = "Dev", stage = "Stage", preprod = "Preprod", prod = "Prod"

    var color: Color {
        switch self {
        case .local: .blue
        case .dev: .green
        case .stage: .purple
        case .preprod: .orange
        case .prod: .red
        }
    }
}

struct ProfileColor: Codable, Hashable {
    let red, green, blue: Double
    init(_ color: Color) {
        let rgb = NSColor(color).usingColorSpace(.sRGB) ?? .gray
        red = rgb.redComponent
        green = rgb.greenComponent
        blue = rgb.blueComponent
    }
    var value: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

struct EnvironmentBadge: View {
    let environment: Deployment?
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 12)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(.secondary.opacity(0.4)))
            Text(environment?.rawValue ?? "Unset").font(.caption.bold()).fixedSize()
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(color.opacity(0.16), in: Capsule())
    }
}

struct Profile: Identifiable, Codable, Hashable {
    let id: UUID
    let name: String
    let host: String
    let port: UInt16
    let tls: Bool
    // Older profiles have no environment. Never label an unknown server as Local.
    let environment: Deployment?
    let customColor: ProfileColor?
    let sshID: UUID?
    var options: Options?
    var color: Color { customColor?.value ?? environment?.color ?? .gray }
    var badge: EnvironmentBadge { EnvironmentBadge(environment: environment, color: color) }
    var server: Server { Server(host: host, port: port, tls: tls) }

    init(id: UUID = UUID(), name: String, address: String, port: String, tls: Bool,
         environment: Deployment? = nil, customColor: ProfileColor? = nil, sshID: UUID? = nil) throws {
        let endpoint = try Server.seed(address, port: port, tls: tls)
        self.id = id
        self.sshID = sshID
        self.environment = environment
        self.customColor = customColor
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmed.isEmpty ? endpoint.name : trimmed
        self.host = endpoint.host
        self.port = endpoint.port
        self.tls = endpoint.tls
    }
}

@MainActor
final class Profiles: ObservableObject {
    @Published private(set) var saved: [Profile]
    var passwords = [UUID:String]()
    var sessionSecrets = [String:String]()
    @Published private(set) var jumps: [SSHProfile]
    func updateJumps(_ next: [SSHProfile]) throws {
        defaults.set(try JSONEncoder().encode(next), forKey: "redora.ssh.v1")
        jumps = next
    }
    func routed(_ endpoint: Server, via id: UUID?) throws -> Server {
        guard let id else { return endpoint }
        guard let jump = jumps.first(where: { $0.id == id }) else { throw Failure("SSH profile missing. Edit this connection.") }
        var server = endpoint
        server.tunnel = SSHTunnel(jump, secret: sessionSecrets[jump.account])
        return server
    }
    private let defaults: UserDefaults
    private let key = "redora.connections.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        jumps = defaults.data(forKey: "redora.ssh.v1").flatMap { try? JSONDecoder().decode([SSHProfile].self, from: $0) } ?? []
        saved = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Profile].self, from: $0) } ?? []
    }

    func save(_ profile: Profile) throws {
        var next = saved
        if let i = next.firstIndex(where: { $0.id == profile.id }) { next[i] = profile }
        else { next.append(profile) }
        let prior = saved.first { $0.id == profile.id }?.config.credential
        try commit(next)
        if let prior, prior != profile.config.credential { Vault.delete(prior); passwords[prior] = nil }
    }

    func remove(_ id: UUID) throws {
        let old = saved.first { $0.id == id }?.config.credential
        try commit(saved.filter { $0.id != id })
        if let old { Vault.delete(old); passwords[old] = nil }
    }

    private func commit(_ next: [Profile]) throws {
        defaults.set(try JSONEncoder().encode(next), forKey: key)
        saved = next
    }
}

struct Browser: View {
    @StateObject private var feedback = Feedback()
    @ObservedObject var desktop = Desktop.shared
    @LocalState var windowID = UUID()
    @LocalState var restored = false
    func syncSessions() {
        let current = all.filter { online.contains($0.id) }
        desktop.sessions[windowID] = Set(current.map { $0.name + " · " + $0.server.name })
        if !desktop.locked {
            UserDefaults.standard.set(current.filter { !temporary.contains($0) }.map { $0.id.uuidString },forKey:"lastSessions")
        }
    }
    @EnvironmentObject var profiles: Profiles
    @LocalState var temporary = [Profile]()
    @LocalState var active: UUID?
    @LocalState var palette = false
    @AppStorage("theme") var theme = "System"
    @StateObject var idle = IdleWatch()
    @LocalState var pages = [UUID: Page]()
    @LocalState var collapsed = Set<UUID>()
    @LocalState var refresh = 0
    var current: Profile? { all.first { $0.id == active } }
    @LocalState var editing: Profile?
    @LocalState var removing: Profile?
    @LocalState var pending = Set<UUID>()
    @LocalState var online = Set<UUID>()
    @LocalState var standalone = [UUID:Server]()
    @LocalState var failure = ""
    @LocalState var draft = UUID()
    var all: [Profile] { profiles.saved + temporary }

    func showEditor(_ profile: Profile? = nil) {
        editing = profile
        draft = UUID()
        active = nil
        failure = ""
    }

    func submit(_ profile: Profile, save: Bool, connect: Bool) {
        do {
            if save {
                try profiles.save(profile)
                feedback.show("Connection saved")
                temporary.removeAll { $0.id == profile.id }
            } else { temporary.append(profile) }
            if connect { pending.insert(profile.id) }
            failure = ""
            active = profile.id
        } catch { failure = error.localizedDescription }
    }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:36,height:36)
                    Text("redisos").font(.title2.bold())
                    Spacer()
                    Menu {
                        ForEach(desktop.recent,id:\.self) { id in
                            if let p = profiles.saved.first(where:{$0.id.uuidString == id}) {
                                Button(p.name) { active = p.id; if !online.contains(p.id) { pending.insert(p.id) } }
                            }
                        }
                    } label:{ Image(systemName:"clock.arrow.circlepath") }.menuStyle(.borderlessButton).fixedSize().help("Recent connections")
                }.padding(.horizontal)
                Button { showEditor() } label: {
                    Label("New Connection", systemImage: "plus").frame(maxWidth: .infinity)
                }.controlSize(.large).padding(.horizontal).keyboardShortcut("n", modifiers: [.command,.shift])
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        savedRows
                        if !temporary.isEmpty {
                            Text("Temporary").font(.caption.bold()).foregroundStyle(.secondary)
                                .padding(.leading, 10).padding(.top, 10)
                            rows(temporary, saved: false)
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 4)
                }
                Divider().padding(.horizontal, 12)
                utilities
                if let active, online.contains(active), let server = standalone[active] {
                    DatabasePicker(server:server,refresh:refresh) { next in
                        guard standalone[active] == server else { return }
                        standalone[active] = next
                    }.id(active)
                }
            }.padding(.vertical).navigationSplitViewColumnWidth(min: 260, ideal: 295)
        } detail: {
            VStack(spacing: 0) {
                if online.count > 1 { tabs }
                if !failure.isEmpty { ErrorBanner(message: failure) }
                if active == nil {
                    ConnectionEditor(profile: editing, submit: submit).id(draft)
                }
                ForEach(all) { profile in
                    Workspace(profile: profile, visible: profile.id == active,
                              pending: $pending, online: $online, standalone: $standalone,
                              refresh: refresh, page: pages[profile.id] ?? .overview)
                        .id(profile.config)
                        .id(profile.server)
                        .id(profile.sshID)
                        .id(profiles.jumps.first { $0.id == profile.sshID })
                        .frame(height: profile.id == active ? nil : 0)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environmentObject(feedback)
            .overlay(alignment: .bottom) { Notice(feedback: feedback) }
            .navigationTitle(current?.name ?? "redisos")
            .navigationSubtitle(current.map { $0.server.name + ($0.tls ? " · TLS" : "") } ?? "")
            .toolbar {
                ToolbarItemGroup {
                    if current?.config.readOnly == true { Label("Read only",systemImage:"lock.fill").help("Read only") }
                    Button("Quick Open",systemImage:"magnifyingglass") { palette = true }.keyboardShortcut("k")
                    Button("Open Connection",systemImage:"plus.square") { palette = true }.keyboardShortcut("t")
                }
                if let active, online.contains(active) {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Refresh", systemImage: "arrow.clockwise") { refresh += 1 }
                            .labelStyle(.iconOnly).help("Refresh").keyboardShortcut("r")
                    }
                }
            }
        }
        .environment(\.activeDatabases, standalone.compactMapValues(\.database))
        .preferredColorScheme(theme == "Dark" ? .dark : theme == "Light" ? .light : nil)
        .sheet(isPresented:$palette) {
            QuickOpen(profiles:all,current:current) { id,page in
                active = id
                if let page { pages[id] = page }
                if !online.contains(id) { pending.insert(id) }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for:.seconds(10))
                for profile in all where online.contains(profile.id) && idle.expired(profile.config.idle) {
                    online.remove(profile.id)
                }
            }
        }
        .onDisappear { desktop.sessions.removeValue(forKey:windowID) }
        .onChange(of:desktop.locked,initial:true) { _,locked in
            if locked { pending.removeAll(); online.removeAll(); NSApp.keyWindow?.endEditing(for:nil) }
            else if !restored {
                restored = true
                if UserDefaults.standard.bool(forKey:"restore") {
                    let ids = UserDefaults.standard.stringArray(forKey:"lastSessions") ?? []
                    let list = profiles.saved.filter { ids.contains($0.id.uuidString) }
                    active = list.first?.id
                    pending.formUnion(list.map(\.id))
                }
            }
        }
        .onChange(of: online) { previous, next in
            syncSessions()
            for id in next.subtracting(previous) { desktop.remember(id) }
            for id in previous.subtracting(next) {
                standalone.removeValue(forKey:id)
                pages.removeValue(forKey: id)
                collapsed.remove(id)
            }
        }
        .onChange(of: profiles.jumps) { old, new in
            let changed = old.filter { !new.contains($0) }.map(\.id)
            online.subtract(all.filter { p in changed.contains { $0 == p.sshID } }.map(\.id))
        }
        .onChange(of: all) { old, new in
            let changed = Set(old.filter { previous in
                !new.contains { $0.id == previous.id && $0.server == previous.server && $0.sshID == previous.sshID && $0.config == previous.config }
            }.map(\.id))
            online.subtract(changed)
            if let active, !new.contains(where: { $0.id == active }) { showEditor() }
            pending.formIntersection(new.map(\.id))
        }
        .alert("Remove connection?", isPresented: Binding(get: { removing != nil },
            set: { if !$0 { removing = nil } }), presenting: removing) { profile in
            Button("Remove", role: .destructive) {
                do { try profiles.remove(profile.id) } catch { failure = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: { profile in Text("Remove “\(profile.name)” from this Mac? Redis data will stay unchanged.") }
    }

    func rows(_ list: [Profile], saved: Bool) -> some View {
        ForEach(list) { profile in
            connectionLabel(profile, saved: saved)
            if online.contains(profile.id) && !collapsed.contains(profile.id) {
                VStack(spacing: 2) {
                    ForEach(Page.sections.indices,id:\.self) { index in
                        let section = Page.sections[index]
                        Text(section.0.uppercased()).tracking(1.1).font(.system(size:10,weight:.semibold))
                            .foregroundStyle(.secondary).padding(.leading,13).padding(.top,10).padding(.bottom,3)
                            .frame(maxWidth:.infinity,alignment:.leading)
                        ForEach(section.1, id: \.self) { page in
                        let selected = active == profile.id && (pages[profile.id] ?? .overview) == page
                        Button {
                            active = profile.id
                            pages[profile.id] = page
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: page.icon).foregroundStyle(.secondary).frame(width: 18)
                                Text(page.rawValue).fontWeight(selected ? .bold : .regular)
                            }
                            .padding(.leading, 13).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }.padding(.leading, 18).padding(.bottom, 4)
            }
        }
    }

    func connectionLabel(_ profile: Profile, saved: Bool) -> some View {
        let connected = online.contains(profile.id)
        let folded = collapsed.contains(profile.id)
        let selected = active == profile.id
        return HStack(spacing: 2) {
            Button {
                active = profile.id
                collapsed.remove(profile.id)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "cylinder.split.1x2.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(profile.color)
                        .frame(width: 32, height: 32)
                        .background(profile.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(alignment: .bottomTrailing) {
                            Circle().fill(connected ? Color.green : Color(nsColor: .systemGray))
                                .frame(width: 8, height: 8)
                                .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(-1.5))
                        }
                        .accessibilityLabel(connected ? "Connected" : "Disconnected")
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(profile.name).font(.body.weight(.semibold)).truncationMode(.middle)
                            Text(profile.environment?.rawValue ?? "Unset")
                                .font(.system(size: 10, weight: .medium)).fixedSize()
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(profile.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
                        }
                        HStack(spacing: 4) {
                            if profile.tls { Image(systemName: "lock.fill").font(.system(size: 9)) }
                            Text(profile.server.name).font(.caption.monospacedDigit()).truncationMode(.middle)
                        }.foregroundStyle(.secondary)
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.help("\(profile.name) · \(profile.server.name) · " + (connected ? "Connected" : "Disconnected"))
            if connected {
                Button {
                    if folded { collapsed.remove(profile.id) } else { collapsed.insert(profile.id) }
                } label: {
                    Image(systemName: folded ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 21, height: 30).contentShape(Rectangle())
                }.accessibilityLabel(folded ? "Expand connection" : "Collapse connection")
            }
            if saved {
                Button { showEditor(profile) } label: {
                    Image(systemName: "gearshape").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary).frame(width: 24, height: 30).contentShape(Rectangle())
                }.help("Edit Connection").accessibilityLabel("Edit \(profile.name)")
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 9).padding(.trailing, 7).padding(.vertical, 9)
        .modifier(ConnectionSurface(selected: selected))
        .contentShape(Rectangle())
        .contextMenu {
            if online.contains(profile.id) {
                Button("Disconnect") { online.remove(profile.id) }
            } else {
                Button("Connect") {
                    active = profile.id
                    pending.insert(profile.id)
                }
            }
            Button(saved ? "Edit Connection…" : "Edit & Save…") { showEditor(profile) }
            if saved {
                Button("Remove…", role: .destructive) { removing = profile }
            } else {
                Button("Close") { temporary.removeAll { $0.id == profile.id } }
            }
        }
    }
}

struct ConnectionEditor: View {
    @EnvironmentObject var profiles: Profiles
    @LocalState var sshID: UUID?
    let profile: Profile?
    let submit: (Profile, Bool, Bool) -> Void
    @LocalState var name = ""
    @LocalState var address = "127.0.0.1"
    @LocalState var port = "6379"
    @LocalState var tls = false
    @LocalState var deployment: Deployment? = .local
    @LocalState var customColor: ProfileColor?
    var color: Color { customColor?.value ?? deployment?.color ?? .gray }
    @LocalState var problem = ""

    @LocalState var testJob: Task<Void, Never>?
    @LocalState var testResult = ""

    func resetTest() {
        testJob?.cancel()
        testJob = nil
        testResult = ""
        problem = ""
    }

    @LocalState var options = Options()
    @LocalState var password = ""
    @LocalState var forget = false
    @LocalState var advanced = false

    func candidate() throws -> Profile {
        var p = try Profile(id:profile?.id ?? UUID(), name:name, address:address, port:port, tls:tls,
                            environment:deployment, customColor:customColor, sshID:sshID)
        p.options = options
        if forget { p.options?.credential = nil }
        if let profile, profile.config.credential != nil, password.isEmpty, !forget,
           profile.server != p.server || profile.sshID != p.sshID || profile.config.username != options.username {
            throw Failure("Re-enter the password or remove it before changing the destination.")
        }
        return p
    }

    func testConnection() {
        resetTest()
        testJob = Task {
            defer { if !Task.isCancelled { testJob = nil } }
            do {
                let seed = try await profiles.protectedEndpoint(candidate(), password: password.isEmpty ? nil : password)
                defer { if let session = seed.tunnel { Task { await session.shutdown() } } }
                let nodes = try await seed.discover()
                for node in nodes {
                    try Task.checkCancellation()
                    let pong = try await node.call("PING")
                    guard pong.text == "PONG" else { throw Failure("Unexpected response from " + node.name) }
                }
                guard !Task.isCancelled else { return }
                testResult = nodes.count == 1 ? "Connection successful" : "Connected to all \(nodes.count) primaries"
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    func apply(save: Bool, connect: Bool) {
        do {
            var p = try candidate()
            if !password.isEmpty {
                let id = UUID()
                if save { try Vault.add(password,id:id) } else { profiles.passwords[id] = password }
                p.options?.credential = id
            }
            submit(p, save, connect)
        } catch { problem = error.localizedDescription }
    }

    var body: some View {
        VStack(spacing: 0) {
        ScrollViewReader { proxy in
            ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionTitle(profile == nil ? "New Connection" : "Edit Connection", "Redis server or cluster", "server.rack")
                if !problem.isEmpty { ErrorBanner(message: problem) }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                    GridRow { Text("Name"); TextField("Optional", text: $name) }
                    GridRow {
                        Text("Environment")
                        Picker("Environment", selection: $deployment) {
                            if deployment == nil { Text("Unset").tag(nil as Deployment?) }
                            ForEach(Deployment.allCases, id: \.self) { env in
                                Text(env.rawValue).tag(Optional(env))
                            }
                        }.labelsHidden().pickerStyle(.segmented)
                    }
                    GridRow {
                        Text("Color")
                        HStack {
                            ColorPicker("Color", selection: Binding(
                                get: { color }, set: { customColor = ProfileColor($0) }
                            ), supportsOpacity: false).labelsHidden()
                            EnvironmentBadge(environment: deployment, color: color)
                            Button("Use Default") { customColor = nil }.disabled(customColor == nil)
                        }
                    }
                }.textFieldStyle(.roundedBorder).panel()
                Text("Endpoint").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                    GridRow { Text("Host or URL"); TextField("redis://localhost", text: $address) }
                    GridRow { Text("Port"); TextField("6379", text: $port).frame(width: 100) }
                    GridRow {
                        Text("SSH Tunnel")
                        HStack {
                            Picker("SSH Tunnel", selection: $sshID) {
                                Text("Direct connection").tag(nil as UUID?)
                                if let sshID, !profiles.jumps.contains(where: { $0.id == sshID }) {
                                    Text("Missing SSH profile").tag(Optional(sshID))
                                }
                                ForEach(profiles.jumps) { jump in Text(jump.name).tag(Optional(jump.id)) }
                            }.labelsHidden()
                            SettingsLink { Image(systemName: "gearshape") }.help("Manage SSH Profiles")
                        }
                    }
                    GridRow {
                        Text("Security")
                        HStack(spacing: 20) {
                            Toggle("Use TLS", isOn: $tls)
                            Toggle("Read only", isOn:$options.readOnly)
                        }
                    }
                }.textFieldStyle(.roundedBorder).panel()
                Text("A URL overrides the port field. Use rediss:// for TLS. Cluster nodes are discovered automatically.")
                    .foregroundStyle(.secondary).font(.callout)
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        advanced.toggle()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "slider.horizontal.3").foregroundStyle(Color.accentColor)
                            Text("ACL, TLS, Sentinel & session").font(.headline)
                            Spacer()
                            Image(systemName: advanced ? "chevron.up" : "chevron.down")
                                .font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        .padding(16).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(advanced ? "Expanded" : "Collapsed")
                    if advanced {
                        Divider().padding(.horizontal, 16)
                        Grid(alignment:.leading,verticalSpacing:10) {
                            GridRow { Text("Group"); TextField("Optional",text:$options.group) }
                            GridRow { Text("ACL user"); TextField("default",text:$options.username) }
                            GridRow { Text("Password"); SecureField(options.credential == nil ? "Saved in Keychain" : "Keep existing password",text:$password) }
                            if options.credential != nil { GridRow { Text(""); Toggle("Remove stored password",isOn:$forget) } }
                            GridRow { Text("mTLS identity"); TextField("Keychain identity label",text:$options.identity) }
                            GridRow { Text("Sentinel"); TextField("Master name · use Sentinel host above",text:$options.sentinel) }
                            if !options.sentinel.isEmpty {
                                GridRow { Text(""); Text("Sentinel and primary must use the same credentials.").font(.caption) }
                            }
                            GridRow { Text("Idle timeout"); Stepper(options.idle == 0 ? "Off" : "\(options.idle) min",value:$options.idle,in:0...120,step:5) }
                        }.textFieldStyle(.roundedBorder).padding(16)
                        .onAppear { proxy.scrollTo("connection-advanced", anchor: .top) }
                    }
                }.panel(inset: 0).id("connection-advanced")
            }.frame(maxWidth: 580).padding(24).frame(maxWidth: .infinity, alignment: .top)
            }
        }
        Divider()
        VStack(spacing: 10) {
            if testJob != nil || !testResult.isEmpty {
                if testJob != nil { ProgressView().controlSize(.small) }
                if !testResult.isEmpty {
                    Label(testResult, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            HStack {
                Button("Test Connection", action: testConnection).disabled(testJob != nil)
                Button("Save") { apply(save: true, connect: false) }
                Spacer()
                if profile == nil { Button("Connect Once") { apply(save: false, connect: true) } }
                Button("Save & Connect") { apply(save: true, connect: true) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.frame(maxWidth: 580).padding(.horizontal, 24).padding(.vertical, 14).frame(maxWidth: .infinity).background(.bar)
        }
        .onChange(of: deployment) { old,new in
            if new == .prod && (profile?.environment != .prod || old != .local) { options.readOnly = true }
        }
        .onChange(of: options) { _,_ in resetTest() }
        .onChange(of: password) { _,_ in resetTest() }
        .onChange(of: forget) { _,_ in resetTest() }
        .onChange(of: address) { _,_ in resetTest() }
        .onChange(of: port) { _,_ in resetTest() }
        .onChange(of: sshID) { _,_ in resetTest() }
        .onChange(of: profiles.jumps) { _,_ in resetTest() }
        .onChange(of: tls) { _,_ in resetTest() }
        .onDisappear { testJob?.cancel() }
        .onAppear {
            guard let profile else { return }
            options = profile.config
            sshID = profile.sshID
            deployment = profile.environment
            customColor = profile.customColor
            name = profile.name
            address = profile.host.contains(":") ? "[\(profile.host)]" : profile.host
            port = String(profile.port)
            tls = profile.tls
        }
    }
}

struct ErrorBanner: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
    }
}

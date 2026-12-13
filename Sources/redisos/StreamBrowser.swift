import SwiftUI

struct StreamMessage: Identifiable {
    let id: String
    let fields: [(String, String)]
    init?(_ record: Reply) {
        let parts = record.items
        guard parts.count == 2, case .list(let values) = parts[1], values.count.isMultiple(of: 2) else { return nil }
        id = parts[0].text
        fields = stride(from: 0, to: values.count, by: 2).map { (values[$0].text, values[$0 + 1].text) }
    }
    var stamp: String {
        guard let start = id.split(separator: "-").first, let ms = Double(start), ms >= 0, ms < 253402300800000 else { return "" }
        return Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .standard)
    }
    var text: String { ([id] + fields.map { $0.0 + "\t" + $0.1 }).joined(separator: "\n") }
    func matches(_ query: String) -> Bool {
        query.isEmpty || id.contains(query) || fields.contains {
            $0.0.localizedCaseInsensitiveContains(query) || $0.1.localizedCaseInsensitiveContains(query)
        }
    }
}

struct StreamPage {
    static let limit = 50
    var messages = [StreamMessage]()
    var older = false
    var length = "—"
    var groups = [[String:String]]()
    var groupError = ""
    static func range(_ before: String?) -> [String] {
        [before.map { "(" + $0 } ?? "+", "-", "COUNT", String(limit + 1)]
    }
    static func read(_ row: Entry, before: String?) async throws -> StreamPage {
        var page = StreamPage()
        page.length = try await row.server.call("XLEN", key: row.key).text
        let records = try await row.server.call("XREVRANGE", key: row.key, args: range(before)).items
        page.older = records.count > limit
        page.messages = records.prefix(limit).compactMap(StreamMessage.init)
        do {
            page.groups = try await row.server.call("XINFO", prefix: ["GROUPS"], key: row.key).items.map(ConsumerSnapshot.fields)
        } catch { page.groupError = error.localizedDescription }
        return page
    }
}

struct StreamBrowser: View {
    let profile: Profile
    let row: Entry
    let reload: () -> Void
    @LocalState private var page = StreamPage()
    @LocalState private var cursors = [String]()
    @LocalState private var query = ""
    @LocalState private var groups = false
    @LocalState private var live = false
    @LocalState private var revision = 0
    @LocalState private var updated: Date?
    @LocalState private var error = ""
    @LocalState private var busy = false
    @LocalState private var sheet: Panel?
    enum Panel: Identifiable {
        case consumers(String?), manage, details
        var id: String { String(describing: self) }
    }
    struct Request: Hashable {
        let before: String?
        let live: Bool
        let revision: Int
    }
    var request: Request { Request(before: cursors.last, live: live, revision: revision) }

    func refresh(_ target: Request) async {
        repeat {
            busy = true
            do {
                let data = try await StreamPage.read(row, before: target.before)
                try Task.checkCancellation()
                page = data
                updated = Date()
                error = ""
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            busy = false
            if !target.live { break }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        } while !Task.isCancelled
    }

    func navigate(_ next: [String]) {
        live = false
        cursors = next
        page.messages = []
        page.older = false
        updated = nil
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "waveform.path.ecg").foregroundStyle(.orange).font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(.title3.bold().monospaced()).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Text(row.server.name + row.server.databaseSuffix).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Live · 2 s", isOn: $live).toggleStyle(.switch).disabled(!cursors.isEmpty)
                    .help("Live updates are available on the latest page")
                Button("Refresh", systemImage: "arrow.clockwise") { revision += 1 }.labelStyle(.iconOnly).help("Refresh")
                Button("Key details") { sheet = .details }
            }
            HStack {
                Picker("Section", selection: $groups) {
                    Text("Messages · " + page.length).tag(false)
                    Text(page.groupError.isEmpty && updated != nil ? "Groups · \(page.groups.count)" : "Groups").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Button("Consumers") { sheet = .consumers(nil) }
                Button("Manage groups…") { sheet = .manage }
            }.controlSize(.small)
        }
    }

    var groupList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(page.groups.indices, id: \.self) { index in
                    let g = page.groups[index]
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(g["name"] ?? "—").font(.headline.monospaced()).textSelection(.enabled)
                            Spacer()
                            Button("Inspect consumers") { sheet = .consumers(g["name"]) }.controlSize(.small)
                        }
                        Divider()
                        HStack(spacing: 24) {
                            ForEach(["consumers", "pending", "lag"], id: \.self) { field in
                                VStack(alignment: .leading) {
                                    Text(field.capitalized).foregroundStyle(.secondary).font(.caption)
                                    Text(g[field] ?? "—").font(.title3.monospacedDigit())
                                }
                            }
                        }
                        Text("Last delivered · " + (g["last-delivered-id"] ?? "—")).font(.callout.monospaced()).textSelection(.enabled)
                    }.panel()
                }
            }
        }.overlay {
            if !page.groupError.isEmpty { ErrorBanner(message: page.groupError) }
            else if page.groups.isEmpty && updated != nil {
                ContentUnavailableView("No consumer groups", systemImage: "person.2", description: Text("Use Manage groups to create one."))
            }
        }
    }

    var messageList: some View {
        let shown = page.messages.filter { $0.matches(query) }
        return VStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter this page by ID, field or value", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { query = "" }.labelStyle(.iconOnly).buttonStyle(.plain)
                }
                Text("\(shown.count) of \(page.messages.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }.panel(inset: 9)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(shown) { message in StreamEntryCard(message: message) }
                }
            }.id(cursors.last).overlay {
                if shown.isEmpty && updated != nil {
                    if query.isEmpty { ContentUnavailableView("No messages on this page", systemImage: "tray") }
                    else { Button("No matches · Clear filter") { query = "" } }
                }
            }
            Divider()
            HStack {
                if let updated { Text(updated, style: .time).font(.caption).foregroundStyle(.secondary).help("Last refresh") }
                Spacer()
                Button("Latest") { navigate([]) }.disabled(cursors.isEmpty)
                Button("Newer") { navigate(Array(cursors.dropLast())) }.disabled(cursors.isEmpty)
                Text("Page \(cursors.count + 1)").monospacedDigit()
                Button("Older") {
                    if let last = page.messages.last { navigate(cursors + [last.id]) }
                }.disabled(!page.older || busy)
            }.controlSize(.small)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider()
            if !error.isEmpty { ErrorBanner(message: error) }
            if groups { groupList } else { messageList }
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay { if busy && updated == nil { ProgressView() } }
        .task(id: request) { await refresh(request) }
        .sheet(item: $sheet) { panel in
            switch panel {
            case .consumers(let name): ConsumersView(row: row, requested: name)
            case .manage: StreamTools(profile: profile, row: row) { revision += 1 }
            case .details:
                VStack {
                    HStack { Spacer(); Button("Done") { sheet = nil }.keyboardShortcut(.cancelAction) }.padding(.horizontal)
                    Inspector(profile: profile, reload: reload, row: row)
                }.padding(.top).frame(width: 680, height: 530)
            }
        }
    }
}

struct StreamEntryCard: View {
    let message: StreamMessage
    @EnvironmentObject var feedback: Feedback
    @LocalState private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Button { expanded.toggle() } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").frame(width: 12)
                    Text(message.id).font(.callout.monospaced().weight(.semibold))
                }.buttonStyle(.plain).help("Expand or collapse all fields")
                Spacer()
                Text(message.stamp).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Menu {
                    Button("Copy ID") { copyText(message.id); feedback.show("ID copied") }
                    Button("Copy message") { copyText(message.text); feedback.show("Message copied") }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Copy options")
            }
            Divider()
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(message.fields.indices.prefix(expanded ? message.fields.count : 4), id: \.self) { i in
                    GridRow {
                        Text(verbatim: message.fields[i].0).foregroundStyle(.secondary).frame(maxWidth: 126, alignment: .leading)
                        Text(verbatim: message.fields[i].1).frame(maxWidth: .infinity, alignment: .leading)
                    }.lineLimit(expanded ? nil : 1).truncationMode(.middle)
                }
            }.font(.callout.monospaced()).textSelection(.enabled)
            if !expanded && message.fields.count > 4 {
                Button("Show all \(message.fields.count) fields") { expanded = true }.buttonStyle(.link)
            }
        }.panel(inset: 12)
    }
}

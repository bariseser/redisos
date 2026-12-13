import SwiftUI
import Charts

struct ChannelMessage: Identifiable, Encodable {
    let id = UUID()
    var time = Date()
    let channel: String
    let text: String
    var replayable = true
    func matches(channel filter: String?, search: String, since: Date?) -> Bool {
        if let filter, filter != channel { return false }
        if let since, time < since { return false }
        return search.isEmpty || text.localizedCaseInsensitiveContains(search) || channel.localizedCaseInsensitiveContains(search)
    }
}

struct ChannelCounts {
    static func parse(_ reply: Reply) -> [String:Int] {
        let items = reply.items
        var counts = [String:Int]()
        for i in stride(from: 1, to: items.count, by: 2) {
            counts[items[i-1].text] = Int(items[i].text)
        }
        return counts
    }
}

struct TrafficPoint: Identifiable {
    let id = UUID()
    let time = Date()
    let count: Int
}

struct TrafficStrip: View {
    let points: [TrafficPoint]
    let received: Int
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(points.last?.count ?? 0) msg/s").font(.headline.monospacedDigit())
                Text("\(received) received").font(.caption).foregroundStyle(.secondary)
            }.fixedSize()
            Chart(points) { point in
                AreaMark(x: .value("Time", point.time), y: .value("Messages", point.count))
                    .foregroundStyle(LinearGradient(colors: [.teal.opacity(0.25),.clear], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", point.time), y: .value("Messages", point.count))
                    .foregroundStyle(.teal).lineStyle(StrokeStyle(lineWidth: 1.6))
            }
            .chartXScale(domain: (points.last?.time ?? Date()).addingTimeInterval(-60)...(points.last?.time ?? Date()))
            .chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 35)
            Text("60 s").font(.caption).foregroundStyle(.secondary)
        }.help("Messages received by this window across all subscriptions")
    }
}

struct SavedPayload: Codable, Identifiable {
    var id = UUID()
    let name: String
    let text: String
}

struct PayloadEditor: View {
    @Binding var destination: String
    @Binding var payload: String
    @Binding var json: Bool
    let sending: Bool
    let send: () -> Void
    @LocalState private var save = false
    @LocalState private var title = ""
    @AppStorage("pubsub.templates.v1") private var data = Data()
    var templates: [SavedPayload] { (try? JSONDecoder().decode([SavedPayload].self, from: data)) ?? [] }
    func store(_ list: [SavedPayload]) {
        if let encoded = try? JSONEncoder().encode(list) { data = encoded }
    }
    static func valid(_ value: String) -> Bool {
        (try? JSONSerialization.jsonObject(with: Data(value.utf8), options: .fragmentsAllowed)) != nil
    }
    var body: some View {
        let invalid = json && !Self.valid(payload)
        VStack(spacing: 8) {
            HStack {
                TextField("Destination channel", text: $destination)
                Button("Send", systemImage: "paperplane", action: send)
                    .buttonStyle(.borderedProminent).disabled(sending || destination.isEmpty || payload.isEmpty || invalid)
            }
            TextEditor(text: $payload).font(.body.monospaced()).frame(height: 76)
                .overlay(Rectangle().strokeBorder(.separator))
            HStack {
                Toggle("JSON", isOn: $json)
                if json {
                    if invalid { Text("Invalid JSON").foregroundStyle(.red) }
                    else {
                        Button("Format") {
                            if let value = try? ValueTools.query(payload, path: "$") { payload = value }
                        }
                    }
                }
                Spacer()
                Text("\(payload.utf8.count) B").foregroundStyle(.secondary)
                Menu("Templates") {
                    Button("Save payload…") { title = ""; save = true }.disabled(payload.isEmpty)
                    ForEach(templates) { item in
                        Menu(item.name) {
                            Button("Load into editor") { payload = item.text }
                            Button("Remove", role: .destructive) { store(templates.filter { $0.id != item.id }) }
                        }
                    }
                }.fixedSize()
            }.controlSize(.small)
        }
        .alert("Save payload", isPresented: $save) {
            TextField("Template name", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store([SavedPayload(name: title, text: payload)] + templates) }
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: { Text("Stored locally in plain text across connections. Avoid saving secrets.") }
    }
}

struct MessageInspector: View {
    let message: ChannelMessage
    let writable: Bool
    let close: () -> Void
    let replay: () -> Void
    @EnvironmentObject private var feedback: Feedback
    @LocalState private var pretty = true
    @LocalState private var path = "$"
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Message").font(.headline)
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") { copyText(message.text); feedback.show("Preview copied") }
                if writable {
                    Button("Replay", systemImage: "arrow.uturn.backward", action: replay)
                        .disabled(!message.replayable).help("Load into publisher without sending")
                }
                Button("Close", systemImage: "xmark", action: close).labelStyle(.iconOnly).buttonStyle(.plain)
            }.controlSize(.small)
            Text(message.channel).font(.callout.monospaced()).textSelection(.enabled).lineLimit(2)
            Text(message.time.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary)
            if !message.replayable { Text("Binary or truncated preview · Replay unavailable").font(.caption) }
            Divider()
            let valid = PayloadEditor.valid(message.text)
            if valid {
                HStack {
                    Picker("Format", selection: $pretty) {
                        Text("JSON").tag(true)
                        Text("Raw").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    if pretty { TextField("$.field", text: $path).help("Filter by field path, for example $.items[0].name") }
                }.controlSize(.small)
            }
            ScrollView {
                Group {
                    if valid && pretty {
                        if let output = try? ValueTools.query(message.text, path: path) {
                            JSONBranch(title: path, value: output, depth: 0)
                        } else { Text("Path not found").foregroundStyle(.secondary) }
                    } else { Text(verbatim: message.text) }
                }.font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct JSONBranch: View {
    let title: String
    let value: String
    let depth: Int
    @LocalState private var opened = true
    var body: some View {
        let object = try? JSONSerialization.jsonObject(with: Data(value.utf8))
        if depth < 10, let object {
            let dict = object as? [String:Any]
            let array = object as? [Any] ?? []
            let keys = dict?.keys.sorted() ?? array.indices.map(String.init)
            DisclosureGroup(isExpanded: $opened) {
                if opened {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(keys.indices, id: \.self) { index in
                            let key = keys[index]
                            let item: Any = dict.map { $0[key] ?? NSNull() } ?? array[index]
                            if let encoded = try? JSONSerialization.data(withJSONObject: item, options: [.fragmentsAllowed,.sortedKeys]) {
                                AnyView(JSONBranch(title: key, value: String(decoding: encoded, as: UTF8.self), depth: depth + 1))
                            }
                        }
                    }
                }
            } label: { Text(title + (dict == nil ? " [\(keys.count)]" : " {\(keys.count)}")).foregroundStyle(.teal) }
        } else {
            Text(title + ": ").foregroundColor(.teal) + Text(verbatim: value)
        }
    }
}

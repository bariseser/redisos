import SwiftUI

enum ConsoleCommand {
    static let commands = Policy.reads.union(Policy.subcommands.keys).union(Policy.writes.subtracting(["EVAL","RESTORE","XGROUP"])).sorted()
    static func parse(_ line:String) throws -> [String] {
        var parts = [String]()
        var token = ""
        var quote: Character?
        var escape = false
        var active = false
        for c in line {
            if escape { token.append(c); escape = false }
            else if c == "\\" { escape = true; active = true }
            else if let q = quote {
                if c == q { quote = nil } else { token.append(c) }
            } else if c == "\"" || c == "'" { quote = c; active = true }
            else if c.isWhitespace {
                if active { parts.append(token); token = ""; active = false }
            } else { token.append(c); active = true }
        }
        guard quote == nil, !escape else { throw Failure("Incomplete quote or escape.") }
        if active { parts.append(token) }
        guard let first = parts.first?.uppercased(), commands.contains(first) else { throw Failure("Unsupported command. Administrative and scripting commands are blocked.") }
        parts[0] = first
        return parts
    }
}

struct ConsoleView: View {
    let profile: Profile
    let nodes: [Server]
    let active: Bool
    @LocalState var tabs = [1]
    @LocalState var current = 1
    @LocalState var next = 2
    var body: some View {
        VStack {
            HStack {
                Picker("Console",selection:$current) {
                    ForEach(tabs,id:\.self) { Text("CLI \($0)").tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                Button("New",systemImage:"plus") { tabs.append(next); current = next; next += 1 }
                Button("Close",systemImage:"xmark") {
                    tabs.removeAll { $0 == current }; current = tabs.last ?? 1
                }.disabled(tabs.count < 2)
            }
            ZStack {
                ForEach(tabs,id:\.self) { id in
                    TerminalView(profile:profile,nodes:nodes,active:active && current == id).opacity(id == current ? 1 : 0)
                        .accessibilityHidden(id != current).disabled(id != current).allowsHitTesting(id == current)
                }
            }
        }.padding()
    }
}

struct TerminalView: View {
    let profile: Profile
    let nodes: [Server]
    let active: Bool
    @EnvironmentObject var feedback: Feedback
    @LocalState var input = ""
    @LocalState var collections = false
    @LocalState var history = ConsoleHistory()
    @LocalState var output = [ConsoleResult]()
    @LocalState var pending = [String]()
    @LocalState var confirm = false
    @LocalState var busy = false
    @LocalState var node = 0
    @LocalState var focus = 0
    @LocalState var search = ""
    @AppStorage("snippets") var snippets = Data()
    var saved: [String] { (try? JSONDecoder().decode([String].self, from: snippets)) ?? [] }
    var matches: [String] { ConsoleCommand.suggestions(input, readOnly: profile.config.readOnly) }
    var empty: Bool { input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var endpoint: String { nodes.indices.contains(node) ? nodes[node].name + nodes[node].databaseSuffix : "" }

    func fill(_ line: String) {
        input = line
        history.position = -1
        focus += 1
    }
    func record(_ entry: ConsoleResult) {
        search = ""
        output.insert(entry, at: 0)
        if output.count > 100 { output.removeLast() }
    }
    func submit() {
        guard active, !busy, !empty, !confirm, nodes.indices.contains(node) else { return }
        do {
            let args = try ConsoleCommand.parse(input)
            let writing = try Policy.writing(args[0], args.dropFirst().first, readOnly: profile.config.readOnly)
            if writing { pending = args; confirm = true } else { run(args) }
        } catch { record(ConsoleResult(input, endpoint, 0, error: error.localizedDescription)) }
    }
    func run(_ args: [String]) {
        let line = input
        let server = nodes[node]
        let target = endpoint
        input = ""
        history.add(line)
        busy = true
        focus += 1
        Task {
            defer { busy = false }
            let start = Date()
            func elapsed() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
            do {
                let reply = try await server.routedCommand(args.map(bytes), nodes: nodes)
                record(ConsoleResult(line, target, elapsed(), reply: reply))
            } catch { record(ConsoleResult(line, target, elapsed(), error: error.localizedDescription)) }
        }
    }

    var tools: some View {
        HStack {
            Picker("Node", selection: $node) {
                ForEach(nodes.indices, id: \.self) { Text(nodes[$0].name + nodes[$0].databaseSuffix).tag($0) }
            }.disabled(busy)
            Spacer()
            Button("Collections") { collections = true }
            Menu("History") {
                ForEach(history.lines.indices, id: \.self) { i in
                    Button(history.lines[i]) { fill(history.lines[i]) }
                }
                Divider()
                Button("Clear History") { history = ConsoleHistory() }
            }.disabled(history.lines.isEmpty).fixedSize()
            Menu("Snippets") {
                Button("Save locally as plain text") {
                    snippets = (try? JSONEncoder().encode([input] + saved.filter { $0 != input })) ?? snippets
                }.disabled(empty)
                ForEach(saved, id: \.self) { line in Button(line) { fill(line) } }
                Button("Clear snippets") { snippets = Data() }
            }.fixedSize()
        }
    }

    var results: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Results").font(.headline)
                Text(output.count.formatted()).foregroundStyle(.secondary)
                Spacer()
                TextField("Filter commands and results", text: $search).frame(maxWidth: 225)
                Button("Clear Output") { output = []; search = "" }.disabled(output.isEmpty)
            }.padding(12).controlSize(.small)
            Divider()
            let shown = output.filter { search.isEmpty || $0.command.localizedCaseInsensitiveContains(search) ||
                $0.display.localizedCaseInsensitiveContains(search) || $0.raw.localizedCaseInsensitiveContains(search) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(shown) { result in
                            ConsoleCard(result: result, reuse: { fill(result.command) }).id(result.id)
                        }
                    }.padding(12)
                }.onChange(of: output.first?.id) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .top) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if output.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "terminal").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Redis CLI").font(.title2.bold())
                        Text("Choose a command, then press Return.").foregroundStyle(.secondary)
                        HStack {
                            ForEach(["PING","INFO memory","SCAN 0 COUNT 20"], id: \.self) { cmd in
                                Button(cmd) { fill(cmd) }.font(.body.monospaced())
                            }
                        }
                    }
                } else if shown.isEmpty { Button("No matches · Clear filter") { search = "" } }
            }
        }.background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
    }

    var prompt: some View {
        VStack(alignment: .leading, spacing: 9) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(matches, id: \.self) { cmd in
                        Button(cmd) { fill(cmd + " ") }.controlSize(.small)
                    }
                    if matches.isEmpty, let verb = input.split(separator: " ").first?.uppercased(),
                       let usage = ConsoleCommand.usage[verb] {
                        Text(verb + " " + usage).font(.callout.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }.frame(height: 23)
            HStack {
                Image(systemName: "chevron.right").foregroundStyle(Color.accentColor).font(.headline)
                CommandField(text: $input, active: active && !confirm && !collections, focus: focus,
                             submit: submit, navigate: { input = history.move($0, current: input) },
                             complete: {
                    guard !empty, let first = matches.first else { return false }
                    fill(first + " ")
                    return true
                }).frame(height: 20)
                if busy { ProgressView().controlSize(.small) }
                Button("Run", systemImage: "return", action: submit)
                    .buttonStyle(.borderedProminent).disabled(busy || empty)
            }.panel(inset: 10)
            HStack {
                Text("↑ ↓ History     Tab Complete     Return Run")
                Spacer()
                Text(profile.config.readOnly ? "Read only" : "Writes require confirmation")
            }.foregroundStyle(.secondary).font(.caption)
        }
    }

    var body: some View {
        VStack(spacing: 12) { tools; results; prompt }
            .sheet(isPresented: $collections) { CollectionsView(input: $input) }
            .sheet(isPresented: $confirm) { ConfirmWrite(profile: profile, summary: input) { run(pending) } }
    }
}

struct ConsoleCard: View {
    let result: ConsoleResult
    let reuse: () -> Void
    @EnvironmentObject var feedback: Feedback
    @LocalState private var raw = false
    @LocalState private var expanded = true
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { expanded.toggle() } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                }.buttonStyle(.plain).accessibilityLabel(expanded ? "Collapse" : "Expand")
                Text(result.command).font(.body.monospaced().bold()).lineLimit(2).textSelection(.enabled)
                Spacer()
                Button("Reuse", systemImage: "arrow.uturn.left", action: reuse).help("Load command without running")
                Button("Copy", systemImage: "doc.on.doc") {
                    copyText(raw ? result.raw : result.display)
                    feedback.show("Output copied")
                }
            }.controlSize(.small)
            HStack {
                Image(systemName: result.failed ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(result.failed ? Color.red : Color.green)
                Text(result.endpoint).help("Requested node")
                Text("·  \(result.duration) ms")
                if result.truncated { Text("Preview truncated").foregroundStyle(.orange) }
                Spacer()
                if result.display != result.raw {
                    Picker("Format", selection: $raw) {
                        Text("Formatted").tag(false)
                        Text("Raw").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize().controlSize(.mini)
                }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if expanded {
                Divider()
                let value = raw ? result.raw : result.display
                Group {
                    if result.json && !raw { Text(ValueTools.highlight(value)) }
                    else { Text(verbatim: value.isEmpty ? "(empty output)" : value) }
                }
                    .font(.body.monospaced()).foregroundStyle(result.failed ? Color.red : Color.primary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }.panel(inset: 12)
    }
}

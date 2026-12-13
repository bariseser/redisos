import SwiftUI

struct Branch: Identifiable {
    let id: String
    let label: String
    let row: Entry?
    let children: [Branch]?
    static func make(_ rows:[Entry], prefix:String = "", level:Int = 0) -> [Branch] {
        var groups = [String:[Entry]]()
        var leaves = [Branch]()
        for row in rows {
            let tail = row.name.dropFirst(prefix.count)
            if level < 20, let colon = tail.firstIndex(of:":") {
                groups[String(tail[...colon]),default:[]].append(row)
            } else {
                leaves.append(Branch(id:"key/"+row.server.name+row.key.base64EncodedString(),
                    label:tail.isEmpty ? row.name : String(tail),row:row,children:nil))
            }
        }
        return groups.keys.sorted().map { part in
            let items = groups[part] ?? []
            return Branch(id:"dir/"+prefix+part,label:"\(part) (\(items.count))",row:nil,
                          children:make(items,prefix:prefix+part,level:level+1))
        } + leaves
    }
}

struct KeyList: View {
    @EnvironmentObject var feedback: Feedback
    let profile: Profile
    let rows: [Entry]
    let busy: Bool
    let streams: Bool
    @Binding var selected: Entry?
    let reload: () -> Void
    @LocalState var tree = false
    @LocalState var starsOnly = false
    @LocalState var checked = Set<Entry>()
    @LocalState var multi = false
    @LocalState var exporting = false
    @LocalState private var deleting = [Entry]()
    @LocalState private var working = false
    @LocalState private var deleteError = ""
    @LocalState var actions = false
    @AppStorage("favorites.v1") var favorites = Data()
    var stars: Set<String> { (try? JSONDecoder().decode(Set<String>.self,from:favorites)) ?? [] }
    func identifier(_ item:Entry) -> String {
        let db = item.server.database ?? 0
        return profile.id.uuidString + (db == 0 ? "" : "/db\(db)/") + item.key.base64EncodedString()
    }
    func leaf(_ row:Entry,_ label:String,_ starred:Bool) -> some View {
        HStack {
            if multi {
                Toggle("",isOn:Binding(get:{ checked.contains(row) },set:{ flag in
                    if flag { checked.insert(row) } else { checked.remove(row) }
                })).labelsHidden().toggleStyle(.checkbox)
            }
            if !tree && !multi {
                Image(systemName: streams ? "waveform.path.ecg" : "key")
                    .font(.callout).foregroundStyle(.secondary).frame(width: 16)
            }
            VStack(alignment:.leading, spacing: 3) {
                Text(label).font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
                Text(row.server.name).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                var saved = stars
                if starred { saved.remove(identifier(row)) } else { saved.insert(identifier(row)) }
                favorites = (try? JSONEncoder().encode(saved)) ?? favorites
            } label: { Image(systemName:starred ? "star.fill" : "star") }.buttonStyle(.borderless)
        }.padding(.vertical,5).contentShape(Rectangle()).tag(row).help(row.name)
        .contextMenu {
            Button("Copy Key", systemImage:"doc.on.doc") { copyText(row.name); feedback.show("Key copied") }
            if !profile.config.readOnly {
                Button("Delete…", systemImage:"trash", role:.destructive) { deleting = [row] }
            }
        }
    }
    private func remove(_ targets:[Entry]) {
        guard !working, !profile.config.readOnly, !targets.isEmpty else { return }
        working = true
        deleteError = ""
        Task {
            defer { working = false; reload() }
            var removed = 0
            do {
                for row in targets {
                    try Task.checkCancellation()
                    let reply = try await row.server.call("UNLINK",key:row.key)
                    if reply.text == "1" { removed += 1 }
                }
                checked.subtract(targets)
                feedback.show(removed == 1 ? "1 key deleted" : "\(removed) keys deleted")
            } catch {
                deleteError = "\(removed) of \(targets.count) deleted. " + error.localizedDescription
            }
        }
    }
    var body: some View {
        let saved = stars
        let shown = starsOnly ? rows.filter { saved.contains(identifier($0)) } : rows
        HStack {
            Picker("View", selection: $tree) {
                Text("List").tag(false)
                Text("Tree").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 90)
            Toggle("Favorites",systemImage:"star",isOn:$starsOnly).labelStyle(.iconOnly).help("Favorites in loaded results")
            Spacer()
            Toggle("Select",isOn:$multi)
            if !profile.config.readOnly {
                let targets = multi ? rows.filter { checked.contains($0) } : shown.filter { $0 == selected }
                Button("Delete…",systemImage:"trash",role:.destructive) { deleting = targets }
                    .labelStyle(.iconOnly).help("Delete selected keys")
                    .disabled(targets.isEmpty)
            }
        }.toggleStyle(.button).controlSize(.small).padding(.horizontal,10).padding(.bottom,10)
        Divider()
        if multi {
            HStack {
                Text("\(checked.count) selected")
                Button("Export…") { exporting = true }
                if !profile.config.readOnly { Button("Actions…") { actions = true } }
            }.disabled(checked.isEmpty).controlSize(.small)
        }
        if working { ProgressView("Deleting…").controlSize(.small) }
        if !deleteError.isEmpty { ErrorBanner(message:deleteError) }
        List(selection:$selected) {
            if tree {
                OutlineGroup(Branch.make(shown),children:\.children) { branch in
                    if let item = branch.row { leaf(item,branch.label,saved.contains(identifier(item))) }
                    else { Label(branch.label,systemImage:"folder").selectionDisabled() }
                }
            } else {
                ForEach(shown,id:\.self) { item in leaf(item,item.name,saved.contains(identifier(item))) }
            }
        }
        .listStyle(.inset)
        .overlay {
            if shown.isEmpty {
                if busy {
                    VStack(spacing: 24) {
                        ForEach(0..<4) { _ in LoadingLines() }
                    }.padding(18).frame(maxHeight: .infinity, alignment: .top).clipped()
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: starsOnly ? "star" : "magnifyingglass").font(.title2)
                        Text(starsOnly ? "No favorites loaded" : (streams ? "No streams loaded" : "No keys loaded")).font(.headline)
                        if starsOnly { Button("Show All") { starsOnly = false } }
                        else { Text("Try another pattern or refresh.").font(.callout) }
                    }.foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
        }
        .disabled(working)
        .sheet(isPresented:Binding(get:{ !deleting.isEmpty },set:{ if !$0 { deleting = [] } })) {
            let targets = deleting
            let names = targets.prefix(4).map(\.name).joined(separator:", ")
            let suffix = targets.first?.server.databaseSuffix ?? ""
            ConfirmWrite(profile:profile,summary:"Delete \(targets.count) key(s)\(suffix) · \(names)\(targets.count > 4 ? "…" : "")") {
                remove(targets)
            }
        }
        .onChange(of:multi) { _,_ in checked.removeAll() }
        .onChange(of:starsOnly) { _,_ in checked.removeAll() }
        .onChange(of:rows) { _,new in checked.formIntersection(new) }
        .sheet(isPresented:$exporting) {
            DataTools(profile:profile,nodes:Array(Set(checked.map(\.server))),selection:Array(checked)).frame(width:590,height:460)
        }
        .sheet(isPresented:$actions) {
            KeyActions(profile:profile,rows:Array(checked)) { checked.removeAll(); multi = false; reload() }
        }
    }
}

extension Server {
    func routedCommand(_ parts:[Data], nodes:[Server]) async throws -> Reply {
        do { return try await execute(parts) }
        catch let e as Failure {
            let words = e.localizedDescription.split(separator:" ")
            guard words.count == 3, words[0] == "MOVED",let node = nodes.first(where:{$0.name == words[2]}) else { throw e }
            return try await node.execute(parts)
        }
    }
}
func bytes(_ s:String) -> Data { Data(s.utf8) }

struct KeyActions: View {
    @Environment(\.activeDatabases) var databases
    @EnvironmentObject var profiles: Profiles
    @Environment(\.dismiss) var dismiss
    let profile: Profile
    let rows: [Entry]
    let reload: () -> Void
    @LocalState var mode = "TTL"
    @LocalState var input = ""
    @LocalState var target: UUID?
    @LocalState var error = ""
    @LocalState var busy = false
    @LocalState var confirm = false
    @LocalState var count = 0
    var destination: Profile { profiles.saved.first { $0.id == target } ?? profile }
    var modes: [String] {
        var list = ["TTL","Persist","Delete"]
        if rows.count == 1 { list += ["Rename","Copy"] }
        return list
    }
    func apply() {
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                for row in rows.dropFirst(count) {
                    let node = row.server
                    let result: Reply
                    switch mode {
                    case "TTL":
                        guard let n = Int32(input), n > 0 else { throw Failure("Enter positive seconds.") }
                        result = try await node.call("EXPIRE",key:row.key,args:[String(n)])
                    case "Persist": result = try await node.call("PERSIST",key:row.key)
                    case "Delete": result = try await node.call("UNLINK",key:row.key)
                    case "Rename":
                        guard !input.isEmpty else { throw Failure("Enter a new name.") }
                        result = try await node.call("RENAMENX",key:row.key,args:[input])
                    case "Copy":
                        guard !input.isEmpty, !destination.config.readOnly, target == nil || target == destination.id else {
                            throw Failure("Select a writable destination and enter a key name.")
                        }
                        let dest = try await profiles.protectedEndpoint(destination)
                        defer { if let tunnel = dest.tunnel { Task { await tunnel.shutdown() } } }
                        let nodes = try await dest.discover().map { try $0.selecting(databases[destination.id] ?? 0) }
                        guard let first = nodes.first else { throw Failure("Destination unavailable.") }
                        let dump = try await node.call("DUMP",key:row.key)
                        let ttl = try await node.call("PTTL",key:row.key).text
                        guard let data = dump.data, let ms = Int64(ttl), ms == -1 || ms > 0 else { throw Failure("Source expired.") }
                        result = try await first.routedCommand([bytes("RESTORE"),bytes(input),bytes(String(max(0,ms))),data],nodes:nodes)
                    default: return
                    }
                    if result.text == "0" && mode != "Persist" { throw Failure("No change. Check key existence and destination name.") }
                    count += 1
                }
                dismiss()
                reload()
            } catch { self.error = "\(count) completed. " + error.localizedDescription }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Key actions · \(rows.count)").font(.title2.bold())
            Text(rows.prefix(4).map(\.name).joined(separator:", ")).lineLimit(3)
            Picker("Action",selection:$mode) { ForEach(modes,id:\.self) { Text($0) } }.pickerStyle(.segmented)
            if mode == "Copy" {
                Picker("Destination",selection:$target) {
                    Text(profile.name).tag(nil as UUID?)
                    ForEach(profiles.saved.filter { $0.id != profile.id && !$0.config.readOnly }) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            if mode == "TTL" || mode == "Copy" || mode == "Rename" {
                TextField(mode == "TTL" ? "Seconds" : "Destination key",text:$input)
            }
            Text("Copy and rename never overwrite. Cluster renames require the same hash slot. Bulk actions run one key at a time.")
                .font(.caption).foregroundStyle(.secondary)
            if !error.isEmpty { ErrorBanner(message:error) }
            HStack {
                Button("Close") { if count > 0 { reload() }; dismiss() }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Review…") { confirm = true }.disabled(count > 0)
            }
        }.padding(24).frame(width:490).disabled(busy).interactiveDismissDisabled(busy || count > 0)
        .sheet(isPresented:$confirm) {
            ConfirmWrite(profile:mode == "Copy" ? destination : profile,summary:"\(mode) · \(rows.count) key(s) · \(input)" + (mode == "Copy" ? " · Destination DB \(databases[destination.id] ?? 0)" : rows.first?.server.databaseSuffix ?? ""),action:apply)
        }
    }
}

enum ValueTools {
    static func query(_ raw:String, path:String) throws -> String {
        var current = try JSONSerialization.jsonObject(with:bytes(raw),options:.fragmentsAllowed)
        let parts = path.replacingOccurrences(of:"[",with:".").replacingOccurrences(of:"]",with:"").split(separator:".")
        for part in parts where part != "$" {
            if let obj = current as? [String:Any], let next = obj[String(part)] { current = next }
            else if let arr = current as? [Any], let i = Int(part), arr.indices.contains(i) { current = arr[i] }
            else { throw Failure("Path not found.") }
        }
        return String(decoding:try JSONSerialization.data(withJSONObject:current,options:[.prettyPrinted,.sortedKeys,.fragmentsAllowed]),as:UTF8.self)
    }
    static func highlight(_ raw:String) -> AttributedString {
        var styled = AttributedString(raw)
        guard raw.utf8.count < 100_000 else { return styled }
        for match in raw.matches(of: #/"(?:[^"\\]|\\.)*"(?=\s*:)|\b(?:true|false|null|[0-9]+)\b/#) {
            if let range = Range(match.range,in:styled) { styled[range].foregroundColor = .teal }
        }
        return styled
    }
}

struct ValuePanel: View {
    let raw:String
    @LocalState var path = "$"
    @LocalState var output = ""
    var body: some View {
        VStack(alignment:.leading) {
            HStack {
                TextField("$.items[0].name",text:$path)
                Button("JSONPath") {
                    do { output = try ValueTools.query(raw,path:path) } catch { output = error.localizedDescription }
                }
                Button("Encode") { output = bytes(raw).base64EncodedString() }
                Button("Decode") { output = Data(base64Encoded:raw).flatMap { String(data:$0,encoding:.utf8) } ?? "Invalid UTF-8 Base64" }
            }.controlSize(.small)
            if !output.isEmpty { Text(output).textSelection(.enabled).font(.body.monospaced()) }
        }
    }
}

import SwiftUI
import UserNotifications

struct SectionTitle: View {
    let title:String
    let detail:String
    let icon:String
    init(_ title:String,_ detail:String,_ icon:String) { self.title=title; self.detail=detail; self.icon=icon }
    var body:some View {
        HStack(spacing:13) {
            Image(systemName:icon).font(.title2.weight(.medium)).foregroundStyle(.pink)
                .frame(width:40,height:40).background(.pink.opacity(0.10),in:RoundedRectangle(cornerRadius:11))
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.title2.bold())
                Text(detail).foregroundStyle(.secondary).font(.callout)
            }
            Spacer()
        }
    }
}

func copyText(_ value:String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value,forType:.string)
}

struct KeyFacts: View {
    let row:Entry
    let snapshot:Preview
    @LocalState var encoding = "—"
    @LocalState var idle = "—"
    @LocalState var slot = "—"
    @LocalState var expires:Date?
    @LocalState var decode = false
    @LocalState var watch = false
    @LocalState var expanded = false
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Button("Copy Key",systemImage:"doc.on.doc") { copyText(row.name) }
                Button("Copy Value",systemImage:"clipboard") {
                    copyText(snapshot.raw.map { String(data:$0,encoding:.utf8) ?? $0.base64EncodedString() } ?? snapshot.lines.joined(separator:"\n"))
                }.help("Copy string value, binary as Base64, or visible collection preview")
                if snapshot.raw != nil { Button("Decode") { decode = true } }
                Spacer()
                Button("Watch",systemImage:"waveform.path.ecg") { watch = true }
            }.controlSize(.small)
            DisclosureGroup("Key details · " + row.server.name,isExpanded:$expanded) {
                Grid(alignment:.leading,horizontalSpacing:14,verticalSpacing:6) {
                    GridRow { Text("Node"); Text(row.server.name+row.server.databaseSuffix).textSelection(.enabled) }
                    GridRow { Text("Encoding"); Text(encoding) }
                    GridRow { Text("Idle at inspection"); Text(idle) }
                    if row.server.database == nil { GridRow { Text("Hash slot"); Text(slot) } }
                    if let expires {
                        GridRow {
                            Text("Expires")
                            TimelineView(.periodic(from:.now,by:1)) { context in
                                let seconds = max(0,Int(ceil(expires.timeIntervalSince(context.date))))
                                Text(expires.formatted(date:.numeric,time:.standard) + " · " + (seconds == 0 ? "Expired" : String(format:"%02d:%02d:%02d",seconds/3600,seconds/60%60,seconds%60))).monospacedDigit()
                            }
                        }
                    }
                }.font(.callout).frame(maxWidth:.infinity,alignment:.leading).padding(10)
                 .background(.quaternary.opacity(0.4),in:RoundedRectangle(cornerRadius:9))
            }
        }
        .task {
            encoding = (try? await row.server.call("OBJECT",prefix:["ENCODING"],key:row.key).text) ?? "Unavailable"
            idle = snapshot.idle
            if let ms = try? await row.server.call("PTTL",key:row.key).text, let n = Double(ms), n >= 0 {
                expires = Date().addingTimeInterval(n/1000)
            }
            if row.server.database == nil {
                slot = (try? await row.server.call("CLUSTER",prefix:["KEYSLOT"],key:row.key).text) ?? "Unavailable"
            }
        }
        .sheet(isPresented:$decode) { DecoderView(data:snapshot.raw ?? Data()) }
        .sheet(isPresented:$watch) { WatchView(row:row) }
    }
}

enum Alerts {
    static func notify(_ message:String) async {
        guard UserDefaults.standard.bool(forKey:"notifications"), Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "redisos"
        content.body = message
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:UUID().uuidString,content:content,trigger:nil))
    }
}

struct Change: Identifiable {
    let id = UUID()
    let date = Date()
    let before:String
    let after:String
    var diff:String {
        let a = before.components(separatedBy:"\n")
        let b = after.components(separatedBy:"\n")
        return (0..<max(a.count,b.count)).compactMap { i -> String? in
            let old = a.indices.contains(i) ? a[i] : nil
            let new = b.indices.contains(i) ? b[i] : nil
            if old == new { return nil }
            return [old.map{"− "+$0},new.map{"+ "+$0}].compactMap{$0}.joined(separator:"\n")
        }.joined(separator:"\n")
    }
}

struct WatchView:View {
    let row:Entry
    @Environment(\.dismiss) var dismiss
    @LocalState var interval = 2
    @LocalState var changes = [Change]()
    @LocalState var last:String?
    @LocalState var error = ""
    @LocalState var paused = false
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            SectionTitle("Live Key Watch",row.name,"waveform.path.ecg")
            HStack {
                Picker("Interval",selection:$interval) { ForEach([1,2,5,15,30],id:\.self) { Text("\($0) s") } }
                Button(paused ? "Resume" : "Pause") { paused.toggle() }
                Button("Done") { dismiss() }
            }
            Text("Polling visible values · latest 100 changes · collections use the preview page.").foregroundStyle(.secondary)
            if !error.isEmpty { ErrorBanner(message:error) }
            Text(last ?? "Reading…").lineLimit(4).font(.body.monospaced()).textSelection(.enabled)
            List(changes) { change in
                VStack(alignment:.leading) {
                    Text(change.date.formatted(date:.omitted,time:.standard)).bold()
                    Text(change.diff).font(.body.monospaced()).textSelection(.enabled)
                }.padding(.vertical,4)
            }.overlay { if changes.isEmpty { Text("Waiting for a change…").foregroundStyle(.secondary) } }
        }.padding(20).frame(width:620,height:500)
        .task(id:"\(interval)-\(paused)") {
            while !paused && !Task.isCancelled {
                do {
                    let value:String
                    do {
                        let snapshot = try await Preview.read(row)
                        value = snapshot.type + " · " + String(snapshot.lines.joined(separator:"\n").prefix(16384))
                    } catch let failure as Failure where failure.localizedDescription == "This key no longer exists." {
                        value = "DELETED"
                    }
                    try Task.checkCancellation()
                    if let last, last != value {
                        changes.insert(Change(before:last,after:value),at:0)
                        if changes.count > 100 { changes.removeLast() }
                        await Alerts.notify("A watched key changed.")
                    }
                    last = value
                    error = ""
                } catch { if Task.isCancelled { return }; self.error = error.localizedDescription }
                try? await Task.sleep(for:.seconds(interval))
            }
        }
    }
}

struct SearchHit:Identifiable {
    let id = UUID()
    let row:Entry
    let type:String
    let size:Int
    let ttl:Int
    let token:Data?
}

struct AdvancedSearch:View {
    let profile:Profile
    let nodes:[Server]
    let locks:Bool
    @LocalState var pattern = ""
    @LocalState var type = "Any"
    @LocalState var expiration = "Any"
    @LocalState var minimum = "0"
    @LocalState var contains = ""
    @LocalState var node = -1
    @LocalState var limit = 1000
    @LocalState var results = [SearchHit]()
    @LocalState var task:Task<Void,Never>?
    @LocalState var status = ""
    @LocalState var inspect:SearchHit?
    @LocalState var release:SearchHit?
    @LocalState var ages = [Data:Date]()
    @LocalState var threshold = 60
    static let unlock = "if redis.call('GET',KEYS[1]) == ARGV[1] then return redis.call('DEL',KEYS[1]) end return 0"
    func search() {
        let selected = node < 0 ? nodes : [nodes[node]]
        guard let minimum = Int(minimum), minimum >= 0 else { status = "Enter a nonnegative byte count."; return }
        let match = locks ? pattern+"*" : pattern
        let value = contains
        let previous = results
        results = []
        status = "Scanning…"
        task = Task {
            defer { task = nil }
            var scan = Scan(selected)
            var total = 0
            var clipped = false
            do {
                repeat {
                    let before = scan.rows.count
                    try await scan.next(pattern:match,streams:false)
                    let page = scan.rows.dropFirst(before).prefix(limit-total)
                    for (server,rows) in Dictionary(grouping:page,by:\.server) {
                        for offset in stride(from:0,to:rows.count,by:50) {
                            let batch = Array(rows.dropFirst(offset).prefix(50))
                            let metadata = try await server.measurements(batch)
                            for (i,row) in batch.enumerated() {
                                try Task.checkCancellation()
                                total += 1
                                let kind = metadata[i*3+1].text
                                guard let size = Int(metadata[i*3].text), let ttl = Int(metadata[i*3+2].text),
                                      ttl >= -1, size >= minimum, type == "Any" || type == kind,
                                      expiration == "Any" || (expiration == "No TTL" ? ttl == -1 : ttl >= 0) else { continue }
                                var token:Data?
                                if locks && kind == "string" && size < 65536 {
                                    token = try await server.call("GET",key:row.key).data
                                    if let token, !previous.contains(where: { $0.row == row && $0.token == token }) { ages[row.key] = Date() }
                                }
                                if !value.isEmpty {
                                    if size > 4_000_000 { clipped = true; continue }
                                    let preview = try await Preview.read(row)
                                    guard preview.lines.contains(where:{$0.localizedCaseInsensitiveContains(value)}) else { continue }
                                }
                                results.append(SearchHit(row:row,type:kind,size:size,ttl:ttl,token:token))
                            }
                            status = "\(total) examined · \(results.count) matches"
                        }
                    }
                } while total < limit && !scan.cursors.isEmpty
                status = "\(total) examined · \(results.count) matches" + (total == limit ? " · Limit reached" : "") + (clipped ? " · Large values skipped" : "")
            } catch { status = Task.isCancelled ? "Stopped" : error.localizedDescription }
        }
    }
    func unlock(_ hit:SearchHit) {
        guard let token = hit.token else { return }
        task = Task {
            defer { task = nil }
            do {
                let res = try await hit.row.server.execute([bytes("EVAL"),bytes(Self.unlock),bytes("1"),hit.row.key,token])
                if res.text == "1" { results.removeAll { $0.id == hit.id }; status = "Lock released." }
                else { status = "Owner changed or lock expired. Nothing released." }
            } catch { status = error.localizedDescription }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            SectionTitle(locks ? "Lock Inspector" : "Advanced Search",locks ? "String locks · age is measured from first observation, not creation." : "Scan by node, type, expiration and size. Value matching reads previews up to 4 MB.",locks ? "lock.shield" : "line.3.horizontal.decrease.circle")
            VStack {
                HStack {
                    TextField(locks ? "Lock prefix" : "Name or Redis pattern",text:$pattern)
                    Picker("Node",selection:$node) {
                        Text("All primaries").tag(-1)
                        ForEach(nodes.indices,id:\.self) { Text(nodes[$0].name).tag($0) }
                    }
                    Picker("Limit",selection:$limit) { ForEach([100,1000,5000,10000],id:\.self) { Text(String($0)) } }
                }
                HStack {
                    Picker("TTL",selection:$expiration) { ForEach(["Any","No TTL","Expiring"],id:\.self) { Text($0) } }
                    if locks { Stepper("Flag after \(threshold)s",value:$threshold,in:10...3600,step:10) }
                    else {
                        Picker("Type",selection:$type) { ForEach(["Any","string","hash","list","set","zset","stream"],id:\.self) { Text($0) } }
                        TextField("Min bytes",text:$minimum).help("Minimum size in bytes")
                        TextField("Value contains",text:$contains)
                    }
                }
            }.disabled(task != nil)
            HStack {
                Text(status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let task { ProgressView().controlSize(.small); Button("Stop") { task.cancel() } }
                else { Button("Search",action:search).buttonStyle(.borderedProminent).disabled(locks && pattern.isEmpty) }
            }
            List(results) { item in
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.row.name).lineLimit(1).truncationMode(.middle).font(.body.monospaced())
                        Text("\(item.type) · \(item.size) B · \(item.row.server.name)").foregroundStyle(.secondary).font(.caption)
                        if locks,let token = item.token {
                            Text("Owner / token · " + String(Reply.value(token).text.prefix(120))).lineLimit(2).textSelection(.enabled)
                            if let date = ages[item.row.key] {
                                let age = Int(Date().timeIntervalSince(date))
                                Text("Observed \(age)s").foregroundStyle(age >= threshold ? Color.orange : Color.secondary)
                            }
                        }
                    }
                    Spacer()
                    Text(item.ttl == -1 ? "No TTL" : "\(item.ttl)s").foregroundStyle(item.ttl == -1 ? Color.orange : Color.secondary)
                    Button("Inspect") { inspect = item }
                    if locks && !profile.config.readOnly && item.token != nil {
                        Button("Release") { release = item }.disabled(task != nil)
                    }
                }.padding(.vertical,5)
            }.listStyle(.inset)
        }.padding(20).onAppear { if locks { pattern = "lock:" } }.onDisappear { task?.cancel() }
        .sheet(item:$inspect) { item in
            VStack {
                Inspector(profile:profile,reload:{ inspect = nil },row:item.row)
                Button("Close") { inspect = nil }.padding()
            }.frame(width:650,height:550)
        }
        .sheet(item:$release) { hit in
            ConfirmWrite(profile:profile,summary:"Release lock only if the owner token still matches · " + hit.row.name) { unlock(hit) }
        }
    }
}

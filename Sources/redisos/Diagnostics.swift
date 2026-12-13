import SwiftUI
import Charts

struct SlowEvent:Identifiable {
    let id = UUID()
    let node:String
    let command:String
    let client:String
    let time:Date
    let ms:Double
    init?(_ reply:Reply,node:String) {
        let a = reply.items
        guard a.count >= 4, let t = Double(a[1].text),let n = Double(a[2].text),let cmd = a[3].items.first else { return nil }
        self.node = node
        command = cmd.text.uppercased()
        time = Date(timeIntervalSince1970:t)
        ms = n/1000
        let address = a.count > 4 ? a[4].text : ""
        client = address.lastIndex(of:":").map { String(address[..<$0]) } ?? "Unknown"
    }
}
struct RedisReport:Identifiable {
    var id:String { node.name }
    let node:Server
    let sample:Sample
    let count:Int
    let slots:String
    let replicas:[String]
    let cluster:[String:String]
    let logs:[SlowEvent]
    let warning:String
    var findings:[String] {
        var result = [String]()
        let n = sample.n
        if sample.fields["role"] == "master" && n("connected_slaves") == 0 { result.append("No connected replicas. Add a replica for failover.") }
        if n("maxmemory") == 0 { result.append("No memory cap. Review maxmemory and the eviction policy.") }
        else if n("used_memory")/n("maxmemory") > 0.8 { result.append("Over 80% of the memory limit. Review large keys.") }
        if n("mem_fragmentation_ratio") > 1.5 && n("used_memory") > 10_000_000 { result.append("High fragmentation. Inspect allocator statistics.") }
        if sample.fields["aof_enabled"] == "0" { result.append("AOF is off. Check snapshot and recovery requirements.") }
        if sample.fields["aof_last_write_status"] == "err" || sample.fields["rdb_last_bgsave_status"] == "err" { result.append("Persistence failure. Check disk space and logs.") }
        if let db = sample.fields["db\(node.database ?? 0)"], count > 0 {
            let expires = db.split(separator:",").first(where:{$0.hasPrefix("expires=")}).flatMap { Int($0.dropFirst(8)) } ?? 0
            let percent = 100 - Int(100*Double(expires)/Double(count))
            if percent > 70 { result.append("\(percent)% of keys have no TTL. Check whether this data should expire.") }
        }
        if node.database == nil && (cluster["cluster_state"] != "ok" || cluster["cluster_slots_ok"] != "16384") {
            result.append("Cluster coverage incomplete. Review node state and slot ownership.")
        }
        if !logs.isEmpty { result.append("\(logs.count) retained slow log entries. Inspect commands and clients.") }
        if !warning.isEmpty { result.append(warning) }
        return result
    }
    static func fetch(_ node:Server,previous:Sample?) async throws -> RedisReport {
        let info = try await node.call("INFO").text
        let sample = Sample(info,previous:previous)
        let count = Keyspace.counts(info)[node.database ?? 0] ?? 0
        var errors = [String]()
        var slots = ""
        var cluster = [String:String]()
        var replicas = [String]()
        for (key,line) in sample.fields where key.hasPrefix("slave") && Int(key.dropFirst(5)) != nil {
            var fields = [String:String]()
            for pair in line.split(separator:",") {
                let parts = pair.split(separator:"=",maxSplits:1)
                if parts.count == 2 { fields[String(parts[0])] = String(parts[1]) }
            }
            let offset = Int64(sample.fields["master_repl_offset"] ?? "") ?? 0
            let lag = max(0,offset-(Int64(fields["offset"] ?? "") ?? 0))
            replicas.append("\(fields["ip"] ?? "?"):\(fields["port"] ?? "?") · \(fields["state"] ?? "?") · \(lag) B behind · ACK \(fields["lag"] ?? "?") s ago")
        }
        if node.database == nil {
            do {
                cluster = Sample(try await node.call("CLUSTER",args:["INFO"]).text,previous:nil).fields
                let list = try await node.call("CLUSTER",args:["NODES"]).text
                for line in list.split(whereSeparator:\.isNewline) {
                    let a = line.split(separator:" ")
                    guard a.count >= 8 else { continue }
                    if a[2].contains("myself") { slots = a.dropFirst(8).joined(separator:", ") }
                    if a[2].contains("fail") || a[7] == "disconnected" { errors.append("Unavailable node · " + a[1]) }
                }
            } catch { errors.append(error.localizedDescription) }
        }
        var logs = [SlowEvent]()
        do { logs = try await node.call("SLOWLOG",args:["GET","128"]).items.compactMap { SlowEvent($0,node:node.name) } }
        catch { errors.append("Slow log unavailable · "+error.localizedDescription) }
        return RedisReport(node:node,sample:sample,count:count,slots:slots,replicas:replicas,cluster:cluster,logs:logs,warning:errors.joined(separator:"\n"))
    }
}

struct Diagnostics:View {
    let nodes:[Server]
    @LocalState var mode = "Topology"
    @LocalState var reports = [RedisReport]()
    @LocalState var failures = [String]()
    @LocalState var history = [String]()
    @LocalState var client = false
    @LocalState var filter = ""
    @LocalState var minMS = "0"
    @LocalState var previous = ""
    @LocalState var active = [Server]()
    @LocalState var last:Date?
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            SectionTitle("Diagnostics",last.map { "Updated " + $0.formatted(date:.omitted,time:.standard) + " · 10 s interval" } ?? "Reading server metrics…","heart.text.square")
            Picker("",selection:$mode) {
                ForEach(["Topology","Health Check","Slow Log"],id:\.self) { Text($0) }
            }.pickerStyle(.segmented)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    ForEach(failures.indices,id:\.self) { ErrorBanner(message:failures[$0]) }
                    if mode == "Slow Log" { SlowSummary(events:reports.flatMap(\.logs)) }
                    else {
                        if let first = reports.first, let coverage = first.cluster["cluster_slots_ok"] {
                            GroupBox {
                                LabeledContent("Healthy slots",value:coverage+" / 16384")
                                ProgressView(value:Double(coverage) ?? 0,total:16384).tint(.green)
                            }
                        }
                        if let maxCount = reports.map(\.count).max(), let minCount = reports.map(\.count).min(), maxCount > max(100,minCount*2) {
                            Label("Key counts are uneven. Review slot and prefix distribution.",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        ForEach(reports) { report in
                            GroupBox {
                                VStack(alignment:.leading,spacing:9) {
                                    Label(report.node.name+" · "+(report.sample.fields["role"] ?? ""),systemImage:"server.rack").font(.headline)
                                    if mode == "Topology" {
                                        HStack {
                                            Text("\(report.count) keys")
                                            Spacer()
                                            Text(report.sample.fields["used_memory_human"] ?? "—")
                                            Spacer()
                                            Text(String(format:"CPU %.1f%%",report.sample.cpu))
                                        }.monospacedDigit()
                                        if !report.slots.isEmpty { Text("Slots · "+report.slots).font(.caption.monospaced()) }
                                        if report.replicas.isEmpty { Text("No replicas connected").foregroundStyle(.secondary) }
                                        ForEach(report.replicas,id:\.self) { replica in Label(replica,systemImage:"arrow.turn.down.right").padding(.leading) }
                                    } else {
                                        if report.findings.isEmpty { Label("No issues found in sampled metrics",systemImage:"checkmark.circle").foregroundStyle(.green) }
                                        ForEach(report.findings,id:\.self) { text in Label(text,systemImage:"exclamationmark.triangle").foregroundStyle(.orange) }
                                    }
                                }.frame(maxWidth:.infinity,alignment:.leading).padding(9)
                            }
                        }
                        ForEach(history,id:\.self) { Text($0).font(.caption) }
                    }
                }
            }
        }.padding(22)
        .task {
            active = nodes
            while !Task.isCancelled {
                var collected = [RedisReport]()
                var errors = [String]()
                if let first = active.first, first.database == nil {
                    for node in active {
                        if let fresh = try? await node.discover(), !fresh.isEmpty { active = fresh; break }
                    }
                }
                for node in active {
                    do { collected.append(try await RedisReport.fetch(node,previous:reports.first{$0.node == node}?.sample)) }
                    catch { errors.append(node.name+" · "+error.localizedDescription) }
                }
                guard !Task.isCancelled else { return }
                let fingerprint = collected.map { $0.id+"="+($0.sample.fields["role"] ?? "")+"/"+$0.slots }.sorted().joined(separator:" ")
                if !previous.isEmpty && fingerprint != previous {
                    history = Array((["\(Date().formatted()) · Topology changed · "+fingerprint]+history).prefix(20))
                    await Alerts.notify("Redis topology changed.")
                }
                previous = fingerprint
                reports = collected
                failures = errors
                last = .now
                try? await Task.sleep(for:.seconds(10))
            }
        }
    }
}

struct SlowSummary:View {
    let events:[SlowEvent]
    @LocalState var client = false
    @LocalState var filter = ""
    @LocalState var minMS = "0"
    var body:some View {
        let filtered = events.filter { event in
            event.ms >= (Double(minMS) ?? 0) && (filter.isEmpty || (event.command+" "+event.client+" "+event.node).localizedCaseInsensitiveContains(filter))
        }
        let groups = Dictionary(grouping:filtered) { client ? $0.client : $0.command }
        VStack(alignment:.leading,spacing:12) {
            HStack {
                TextField("Filter command, node or IP",text:$filter)
                Text("Min ms")
                TextField("0",text:$minMS).frame(width:65)
                Toggle("By client",isOn:$client)
            }
            if filtered.isEmpty { ContentUnavailableView("No matching entries",systemImage:"clock") }
            else {
                Chart(filtered) { item in PointMark(x:.value("Time",item.time),y:.value("ms",item.ms)).foregroundStyle(by:.value("Node",item.node)) }.frame(height:160)
                Grid(alignment:.leading,horizontalSpacing:30,verticalSpacing:9) {
                    GridRow { Text(client ? "Client" : "Command"); Text("Count"); Text("Avg ms"); Text("Max ms") }.bold()
                    ForEach(groups.keys.sorted { (groups[$0]?.count ?? 0) > (groups[$1]?.count ?? 0) },id:\.self) { key in
                        let values = groups[key]?.map(\.ms) ?? []
                        GridRow {
                            Text(key); Text(String(values.count))
                            Text(String(format:"%.2f",values.reduce(0,+)/Double(max(1,values.count))))
                            Text(String(format:"%.2f",values.max() ?? 0))
                        }
                    }
                }.monospacedDigit()
                Divider()
                ForEach(filtered.sorted { $0.ms > $1.ms }) { event in
                    LabeledContent(event.command+" · "+event.client,value:String(format:"%.2f ms",event.ms))
                }
            }
        }
    }
}

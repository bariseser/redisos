import SwiftUI
import Charts

struct Measurement: Identifiable {
    let id = UUID()
    let name:String
    let type:String
    let size:Int
    let persistent:Bool
}

struct Analyzer: View {
    let nodes:[Server]
    @LocalState var records = [Measurement]()
    @LocalState var limit = 1000
    @LocalState var pattern = ""
    @LocalState var mode = "Largest"
    @LocalState var job:Task<Void,Never>?
    @LocalState var status = "Choose a sample limit and start a scan."
    func run() {
        records = []
        status = "Scanning…"
        job = Task {
            defer { job = nil }
            var scan = Scan(nodes)
            do {
                repeat {
                    let before = scan.rows.count
                    try await scan.next(pattern:pattern,streams:false)
                    let added = scan.rows.dropFirst(before).prefix(limit-records.count)
                    for (node,entries) in Dictionary(grouping:added,by: \.server) {
                        for start in stride(from:0,to:entries.count,by:50) {
                            try Task.checkCancellation()
                            let batch = Array(entries.dropFirst(start).prefix(50))
                            let response = try await node.measurements(batch)
                            for (i,row) in batch.enumerated() {
                                guard let size = Int(response[3*i].text) else { continue }
                                records.append(Measurement(name:row.name,type:response[3*i+1].text,
                                    size:size,persistent:response[3*i+2].text == "-1"))
                            }
                        }
                    }
                } while !scan.cursors.isEmpty && records.count < limit
                status = records.count >= limit ? "Sample limit reached" : "Scan complete"
            } catch { status = Task.isCancelled ? "Stopped" : error.localizedDescription }
        }
    }
    var summary:[Measurement] {
        if mode == "Prefix" || mode == "Type" {
            return Dictionary(grouping:records) { item in
                mode == "Type" ? item.type : String(item.name.prefix { $0 != ":" })
            }.map { label,items in
                Measurement(name:label,type:"\(items.count) keys",size:items.reduce(0){$0+$1.size},persistent:false)
            }.sorted { $0.size > $1.size }
        }
        return records.filter { mode == "Largest" || (mode == "No TTL" ? $0.persistent : ["list","hash"].contains($0.type)) }.sorted { $0.size > $1.size }
    }
    var body: some View {
        VStack(alignment:.leading) {
            Text("Memory Analyzer").font(.title.bold())
            HStack {
                TextField("All keys or pattern",text:$pattern).disabled(job != nil)
                Picker("Limit",selection:$limit) { ForEach([100,1000,5000,10000],id:\.self) { Text(String($0)) } }.disabled(job != nil)
                if let job { Button("Stop") { job.cancel() } } else { Button("Analyze",action:run) }
            }
            Text("\(status) · \(records.count) keys · \(records.reduce(0){$0+$1.size}) bytes sampled").foregroundStyle(.secondary)
            Picker("",selection:$mode) {
                ForEach(["Largest","No TTL","Prefix","Type","Hashes & lists"],id:\.self) { Text($0) }
            }.pickerStyle(.segmented)
            Table(summary) {
                TableColumn("Name") { row in Text(row.name).textSelection(.enabled) }
                TableColumn("Type / count",value:\.type).width(110)
                TableColumn("Bytes") { row in Text(String(row.size)).monospacedDigit() }.width(110)
            }
        }.padding().onDisappear { job?.cancel() }
    }
}

struct CompareView: View {
    @Environment(\.activeDatabases) var databases
    @EnvironmentObject var profiles:Profiles
    let nodes:[Server]
    let profile:Profile
    @LocalState var other:UUID?
    @LocalState var left = ""
    @LocalState var right = ""
    @LocalState var values = ["",""]
    @LocalState var message = ""
    @LocalState var busy = false
    func read(_ key:String,_ servers:[Server]) async throws -> String {
        guard let first = servers.first else { throw Failure("Server unavailable.") }
        for node in servers {
            do {
                let preview = try await Preview.read(Entry(server:node,key:bytes(key)))
                return ([preview.type,preview.title] + preview.lines).joined(separator:"\n")
            } catch let error as Failure where error.localizedDescription.hasPrefix("MOVED ") { continue }
        }
        throw Failure("Refresh topology for " + first.name)
    }
    func compare() {
        busy = true
        message = ""
        values = ["",""]
        Task {
            defer { busy = false }
            do {
                var destination:Server?
                if let other {
                    guard let saved = profiles.saved.first(where: { $0.id == other }) else { throw Failure("Destination no longer exists.") }
                    destination = try await profiles.protectedEndpoint(saved)
                }
                defer { if let t = destination?.tunnel { Task { await t.shutdown() } } }
                let remote = try await destination?.discover().map { try $0.selecting(other.flatMap { databases[$0] } ?? 0) } ?? nodes
                let a = try await read(left,nodes)
                let b = try await read(right.isEmpty ? left : right,remote)
                values = [a,b]
                message = a == b ? "Previews match" : "Previews differ"
            } catch { message = error.localizedDescription }
        }
    }
    func column(_ i:Int) -> some View {
        let lines = values[i].components(separatedBy:"\n")
        let second = values[1-i].components(separatedBy:"\n")
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:1) {
                ForEach(lines.indices,id:\.self) { j in
                    Text(verbatim:lines[j]).font(.body.monospaced()).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .background(second.indices.contains(j) && second[j] == lines[j] ? Color.clear : (i == 0 ? Color.red : Color.green).opacity(0.18))
                }
            }
        }.frame(minWidth:200,maxWidth:.infinity,maxHeight:.infinity)
    }
    var body: some View {
        VStack(alignment:.leading) {
            HStack {
                Text(profile.name).font(.headline)
                Picker("Compare with",selection:$other) {
                    Text("Same connection").tag(nil as UUID?)
                    ForEach(profiles.saved) { Text($0.name).tag(Optional($0.id)) }
                }
                Button("Compare",action:compare).disabled(left.isEmpty)
            }.disabled(busy)
            HStack {
                TextField("Source key",text:$left)
                TextField("Same key or another name",text:$right)
            }.disabled(busy)
            Text(message).bold()
            Text("Preview only · Collections use the first page. Streams show the latest 50 entries.").foregroundStyle(.secondary)
            HSplitView { column(0); column(1) }.frame(maxHeight:.infinity)
        }.padding()
    }
}

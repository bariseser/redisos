import SwiftUI
import Charts

struct StreamTools: View {
    let profile:Profile
    let row:Entry
    let reload:()->Void
    @Environment(\.dismiss) var dismiss
    @LocalState var group = ""
    @LocalState var groups = [String]()
    @LocalState var consumer = ""
    @LocalState var id = ""
    @LocalState var idle = "30000"
    @LocalState var byAge = false
    @LocalState var length = "10000"
    @LocalState var action = "Create group"
    @LocalState var pending = [[String]]()
    @LocalState var consumers = [String]()
    @LocalState var lag = [Int]()
    @LocalState var status = ""
    @LocalState var error = ""
    @LocalState var confirm = false
    @LocalState var busy = false
    @LocalState var revision = 0
    func fields(_ reply:Reply) -> [String:String] {
        let a = reply.items
        var result = [String:String]()
        for i in stride(from:1,to:a.count,by:2) { result[a[i-1].text] = a[i].text }
        return result
    }
    func poll() async {
        let name = group
        lag = []; pending = []; consumers = []
        while !Task.isCancelled {
            do {
                let found = try await row.server.call("XINFO",prefix:["GROUPS"],key:row.key).items.map(fields)
                try Task.checkCancellation()
                groups = found.compactMap { $0["name"] }
                if let match = found.first(where:{$0["name"] == name}) {
                    let list = try await row.server.call("XINFO",prefix:["CONSUMERS"],key:row.key,args:[name]).items.map(fields)
                    let entries = try await row.server.call("XPENDING",key:row.key,args:[name,"-","+","100"]).items
                    try Task.checkCancellation()
                    consumers = list.map { "\($0["name"] ?? "") · idle \($0["idle"] ?? "—") ms · pending \($0["pending"] ?? "—")" }
                    pending = entries.map { $0.items.map(\.text) }
                    if let n = Int(match["lag"] ?? "") { lag = Array((lag+[n]).suffix(60)) }
                }
                error = ""
            } catch { if Task.isCancelled { return }; self.error = error.localizedDescription }
            try? await Task.sleep(for:.seconds(3))
        }
    }
    func execute() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let reply:Reply
                switch action {
                case "Create group":
                    guard !group.isEmpty else { throw Failure("Enter a group name.") }
                    reply = try await row.server.call("XGROUP",prefix:["CREATE"],key:row.key,args:[group,"$"])
                case "ACK":
                    reply = try await row.server.call("XACK",key:row.key,args:[group,id])
                case "Claim":
                    guard let n = Int(idle), n >= 0, !consumer.isEmpty else { throw Failure("Enter consumer and minimum idle time.") }
                    reply = try await row.server.call("XCLAIM",key:row.key,args:[group,consumer,String(n),id,"JUSTID"])
                case "Replay":
                    let event = try await row.server.call("XRANGE",key:row.key,args:[id,id,"COUNT","1"]).items.first
                    guard let event, event.items.count == 2, event.items[0].text == id else { throw Failure("Entry unavailable.") }
                    let data = event.items[1].items.compactMap(\.data)
                    reply = try await row.server.execute([bytes("XADD"),row.key,bytes("*")]+data)
                default:
                    guard let n = Int(length), n > 0 else { throw Failure("Enter a positive length.") }
                    var threshold = String(n)
                    if byAge {
                        guard n <= 52560000 else { throw Failure("Enter up to 100 years in minutes.") }
                        let time = try await row.server.call("TIME").items
                        guard let seconds = time.first.flatMap({ Int($0.text) }) else { throw Failure("Server time unavailable.") }
                        threshold = String(max(0,seconds-n*60)*1000) + "-0"
                    }
                    reply = try await row.server.call("XTRIM",key:row.key,args:[byAge ? "MINID" : "MAXLEN","=",threshold,"ACKED"])
                }
                status = action + " · " + (reply.text.isEmpty ? "No matching entries" : reply.text)
                revision += 1
                reload()
            } catch { status = error.localizedDescription }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack { Text("Consumer groups").font(.title2.bold()); Spacer(); Button("Done") { dismiss() } }
            Text(row.name).lineLimit(1)
            HStack {
                TextField("Group",text:$group)
                Menu("Groups") { ForEach(groups,id:\.self) { name in Button(name) { group = name } } }
            }
            if !error.isEmpty { ErrorBanner(message:error) }
            if let last = lag.last {
                Text("Lag · \(last) messages · 3 s samples")
                Chart(lag.indices,id:\.self) { i in LineMark(x:.value("Sample",i),y:.value("Lag",lag[i])) }.frame(height:70)
            }
            ScrollView { ForEach(consumers,id:\.self) { Text($0) } }.frame(maxHeight:65)
            Text("Pending · first 100 · ID / consumer / idle / deliveries").font(.headline)
            List(pending.indices,id:\.self) { i in
                let a = pending[i]
                if a.count >= 4 {
                    Button("\(a[0])    \(a[1])    \(a[2]) ms    ×\(a[3])") { id = a[0] }.buttonStyle(.plain)
                }
            }
            if !profile.config.readOnly {
                Picker("",selection:$action) {
                    ForEach(["Create group","ACK","Claim","Replay","Trim"],id:\.self) { Text($0) }
                }.pickerStyle(.segmented)
                if action == "Trim" {
                    Text("One-time trim of acknowledged entries · Redis 8.2+")
                    Picker("Retain",selection:$byAge) {
                        Text("Latest entries").tag(false)
                        Text("Minutes by entry ID").tag(true)
                    }
                    TextField(byAge ? "Minutes" : "Max length",text:$length)
                } else if action == "Create group" {
                    Text("New group starts at the end of the stream.")
                } else {
                    TextField("Entry ID",text:$id)
                    if action == "Claim" { HStack { TextField("Consumer",text:$consumer); Text("Min idle ms"); TextField("ms",text:$idle) } }
                }
                Button("Review "+action) { confirm = true }
            }
            Text(status).textSelection(.enabled)
        }.padding().frame(width:610,height:570).disabled(busy)
        .task(id:"\(group)-\(revision)") { await poll() }
        .sheet(isPresented:$confirm) {
            ConfirmWrite(profile:profile,summary:[action,row.name,group,id,action == "Trim" ? length + (byAge ? " min" : " entries") : consumer].joined(separator:" · "),action:execute)
        }
    }
}

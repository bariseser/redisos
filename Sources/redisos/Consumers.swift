import SwiftUI

struct ConsumerSnapshot {
    struct Consumer: Identifiable {
        let id: String
        let pending: Int
        let idle: Int?
        let inactive: Int?
    }

    struct Pending: Identifiable {
        let id: String
        let idle: Int?
        let deliveries: String
    }

    var groups = [String]()
    var group = ""
    var lag = "—"
    var pending = "—"
    var lastID = "—"
    var consumers = [Consumer]()

    static func fields(_ record: Reply) -> [String:String] {
        let items = record.items
        var result = [String:String]()
        for i in stride(from:1,to:items.count,by:2) {
            result[items[i-1].text] = items[i].text
        }
        return result
    }

    static func consumer(_ record: Reply) -> Consumer? {
        let values = fields(record)
        guard let name = values["name"] else { return nil }
        return Consumer(id:name, pending:Int(values["pending"] ?? "") ?? 0,
                        idle:values["idle"].flatMap(Int.init), inactive:values["inactive"].flatMap(Int.init))
    }

    static func read(_ row:Entry, group requested:String?) async throws -> ConsumerSnapshot {
        let groups = try await row.server.call("XINFO",prefix:["GROUPS"],key:row.key).items.map(fields)
        var snapshot = ConsumerSnapshot()
        snapshot.groups = groups.compactMap { $0["name"] }.sorted()
        guard let group = snapshot.groups.first(where: { $0 == requested }) ?? snapshot.groups.first,
              let info = groups.first(where: { $0["name"] == group }) else { return snapshot }
        snapshot.group = group
        snapshot.lag = info["lag"] ?? "—"
        snapshot.pending = info["pending"] ?? "—"
        snapshot.lastID = info["last-delivered-id"] ?? "—"
        let workers = try await row.server.call("XINFO",prefix:["CONSUMERS"],key:row.key,args:[group])
        snapshot.consumers = workers.items.compactMap(consumer).sorted { $0.id < $1.id }
        return snapshot
    }

    func messages(_ row:Entry, name:String, after:String? = nil) async throws -> [Pending] {
        let start = after.map { "(" + $0 } ?? "-"
        let result = try await row.server.call("XPENDING",key:row.key,args:[group,start,"+","51",name])
        return result.items.compactMap { item in
            let a = item.items
            guard a.count == 4 else { return nil }
            return Pending(id:a[0].text,idle:Int(a[2].text),deliveries:a[3].text)
        }
    }

    static func duration(_ ms:Int?) -> String {
        guard let ms, ms >= 0 else { return "—" }
        if ms < 1000 { return "\(ms) ms" }
        let s = ms/1000
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s/60)m \(s%60)s" }
        if s < 86400 { return "\(s/3600)h \(s/60%60)m" }
        return "\(s/86400)d \(s/3600%24)h"
    }
}

struct ConsumersView: View {
    let row: Entry
    @Environment(\.dismiss) var dismiss
    @LocalState var snapshot = ConsumerSnapshot()
    @LocalState var selected:String?
    @LocalState var requested:String?
    @LocalState var messages = [ConsumerSnapshot.Pending]()
    @LocalState var cursors = [String]()
    @LocalState var live = true
    @LocalState var revision = 0
    @LocalState var error = ""
    @LocalState var pendingError = ""
    @LocalState var last: Date?
    @LocalState var busy = false

    struct Refresh:Hashable {
        let group:String?
        let name:String?
        let page:String?
        let revision:Int
        let live:Bool
    }
    var target: Refresh { Refresh(group:requested,name:selected,page:cursors.last,revision:revision,live:live) }

    func poll() async {
        let current = target
        repeat {
            busy = true
            do {
                let next = try await ConsumerSnapshot.read(row,group:requested)
                try Task.checkCancellation()
                guard current == target else { return }
                let switched = next.group != snapshot.group
                snapshot = next
                last = .now
                error = ""
                if switched || (selected != nil && !next.consumers.contains(where: { $0.id == selected })) || (selected == nil && !next.consumers.isEmpty) {
                    let first = next.consumers.first(where: { $0.pending > 0 }) ?? next.consumers.first
                    selected = first?.id
                    cursors = []
                    messages = []
                    pendingError = ""
                }
                guard current == target else { return }
                if let selected, next.consumers.contains(where: { $0.id == selected }) {
                    do {
                        let items = try await next.messages(row,name:selected,after:cursors.last)
                        try Task.checkCancellation()
                        guard current == target else { return }
                        messages = items
                        pendingError = ""
                    } catch {
                        if Task.isCancelled { return }
                        messages = []
                        pendingError = error.localizedDescription
                    }
                } else { messages = [] }
            } catch {
                if Task.isCancelled { return }
                self.error = error.localizedDescription
            }
            busy = false
            if live { try? await Task.sleep(for:.seconds(3)) }
        } while live && !Task.isCancelled
    }

    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                SectionTitle("Consumers",row.name+" · "+row.server.name,"person.2.fill")
                Toggle("Live · 3 s",isOn:$live).toggleStyle(.switch)
                Button("Refresh",systemImage:"arrow.clockwise") { revision += 1 }.labelStyle(.iconOnly)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if !error.isEmpty { ErrorBanner(message:error) }
            if snapshot.groups.isEmpty {
                if last == nil && error.isEmpty { ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity) }
                else { ContentUnavailableView("No consumer groups",systemImage:"person.2",description:Text("Create a group in Manage groups to get started.")) }
            } else {
                HStack {
                    Picker("Group",selection:Binding(get:{requested.flatMap { snapshot.groups.contains($0) ? $0 : nil } ?? snapshot.group},set:{ name in
                        requested = name
                        selected = nil
                        messages = []
                        cursors = []
                    })) {
                        ForEach(snapshot.groups,id:\.self) { Text($0) }
                    }.frame(maxWidth:370)
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    if let last { Text("Updated "+last.formatted(date:.omitted,time:.standard)).font(.caption).foregroundStyle(.secondary) }
                }
                HStack(spacing:8) {
                    stat("Consumers",String(snapshot.consumers.count))
                    stat("Pending",snapshot.pending)
                    stat("Lag",snapshot.lag)
                    stat("Last delivered ID",snapshot.lastID)
                }
                Table(snapshot.consumers,selection:$selected) {
                    TableColumn("Consumer") { item in Label(item.id,systemImage:"person").lineLimit(1) }
                    TableColumn("Pending") { item in Text(String(item.pending)).monospacedDigit() }.width(85)
                    TableColumn("Idle") { item in Text(ConsumerSnapshot.duration(item.idle)) }.width(110)
                    TableColumn("Inactive") { item in Text(ConsumerSnapshot.duration(item.inactive)) }.width(110)
                }.overlay { if snapshot.consumers.isEmpty { Text("No registered consumers").foregroundStyle(.secondary) } }
                Text("Idle measures time since the last interaction. Inactive measures time since successful delivery on Redis 7.2+. Neither proves liveness.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                HStack {
                    Text("Pending · "+(selected ?? "Select a consumer")).font(.headline).lineLimit(1)
                    Spacer()
                    Button("Previous") { cursors.removeLast(); messages = [] }.disabled(cursors.isEmpty || busy)
                    Text("Page \(cursors.count+1)").font(.caption)
                    Button("Next") {
                        if messages.count > 50 { cursors.append(messages[49].id); messages = [] }
                    }.disabled(messages.count <= 50 || busy)
                }
                if !pendingError.isEmpty { ErrorBanner(message:pendingError) }
                Table(Array(messages.prefix(50))) {
                    TableColumn("Message ID") { item in Text(item.id).font(.body.monospaced()).textSelection(.enabled) }
                    TableColumn("Idle") { item in Text(ConsumerSnapshot.duration(item.idle)) }
                    TableColumn("Deliveries",value:\.deliveries)
                }.overlay {
                    if messages.isEmpty && !busy && pendingError.isEmpty { Text("No pending entries").foregroundStyle(.secondary) }
                }
            }
        }.padding(20).frame(width:780,height:590)
        .onChange(of:selected) { _,_ in messages = []; cursors = []; pendingError = "" }
        .task(id:target) { await poll() }
    }

    func stat(_ title:String,_ value:String) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75).textSelection(.enabled)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            .background(.quaternary.opacity(0.45),in:RoundedRectangle(cornerRadius:10))
    }
}

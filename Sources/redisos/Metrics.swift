import SwiftUI
import Charts

struct Sample: Identifiable {
    let id = UUID()
    let time = Date()
    var fields = [String:String]()
    var cpu = 0.0
    func n(_ name:String) -> Double { Double(fields[name] ?? "") ?? 0 }
    init(_ info:String,previous:Sample?) {
        for line in info.split(whereSeparator:\.isNewline) {
            let parts = line.split(separator:":",maxSplits:1)
            if parts.count == 2 { fields[String(parts[0])] = String(parts[1]) }
        }
        if let p = previous {
            let delta = n("used_cpu_sys")+n("used_cpu_user")-p.n("used_cpu_sys")-p.n("used_cpu_user")
            cpu = max(0,delta*100/max(0.01,time.timeIntervalSince(p.time)))
        }
    }
    func metric(_ name:String) -> Double {
        switch name {
        case "CPU %": return cpu
        case "Memory MiB": return n("used_memory")/1048576
        case "Hit ratio %": return 100*n("keyspace_hits")/max(1,n("keyspace_hits")+n("keyspace_misses"))
        case "In KB/s": return n("instantaneous_input_kbps")
        case "Out KB/s": return n("instantaneous_output_kbps")
        default: return n("instantaneous_ops_per_sec")
        }
    }
}

enum MonitorSignal: String, CaseIterable {
    case operations = "Throughput", memory = "Memory", cpu = "CPU", network = "Network", hits = "Hit ratio"

    var unit: String {
        switch self {
        case .operations: return "ops/s"
        case .memory: return "MiB"
        case .network: return "KB/s"
        default: return "%"
        }
    }
    var tint: Color {
        switch self {
        case .operations: return .blue
        case .memory: return .purple
        case .cpu: return .orange
        case .network: return .teal
        case .hits: return .indigo
        }
    }
    func value(_ sample: Sample, previous: Sample?, outbound: Bool = false) -> Double? {
        func number(_ name: String) -> Double? {
            guard let n = Double(sample.fields[name] ?? ""), n.isFinite else { return nil }
            return n
        }
        switch self {
        case .operations: return number("instantaneous_ops_per_sec")
        case .memory: return number("used_memory").map { $0 / 1048576 }
        case .network: return number(outbound ? "instantaneous_output_kbps" : "instantaneous_input_kbps")
        case .hits:
            guard let hit = number("keyspace_hits"), let miss = number("keyspace_misses"), hit + miss > 0 else { return nil }
            return 100 * hit / (hit + miss)
        case .cpu:
            guard let previous, sample.fields["run_id"] == previous.fields["run_id"],
                  let sys = number("used_cpu_sys"), let user = number("used_cpu_user"),
                  let oldSys = Double(previous.fields["used_cpu_sys"] ?? ""),
                  let oldUser = Double(previous.fields["used_cpu_user"] ?? ""),
                  sys >= oldSys, user >= oldUser else { return nil }
            return sample.cpu.isFinite ? sample.cpu : nil
        }
    }
}

struct MonitorRecord: Identifiable {
    let id: String
    let columns: [String]
    let detail: String
    static func client(_ line: String) -> MonitorRecord {
        var fields = [String:String]()
        for token in line.split(separator: " ") {
            let pair = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if pair.count == 2 && !pair[1].isEmpty { fields[String(pair[0])] = String(pair[1]) }
        }
        return MonitorRecord(id: fields["id"] ?? line, columns: [
            fields["addr"] ?? "—", fields["name"] ?? "—", fields["db"] ?? "—",
            fields["idle"].map { $0 + " s" } ?? "—", fields["cmd"] ?? "—"
        ], detail: line)
    }
    static func slow(_ record: Reply) -> MonitorRecord? {
        let a = record.items
        guard a.count >= 4, let time = Double(a[1].text), time.isFinite else { return nil }
        let command = a[3].items.map(\.text).joined(separator: " ")
        let duration = Double(a[2].text).map { String(format: "%.3f ms", $0 / 1000) } ?? "—"
        let stamp = Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .standard)
        return MonitorRecord(id: a[0].text, columns: [stamp, duration, command, a.count > 4 ? a[4].text : "—",""],
                             detail: "#" + a[0].text + " · " + command)
    }
}

struct Monitor: View {
    let nodes: [Server]
    let revision: Int
    @LocalState private var lastRequest = ""
    @LocalState private var index = 0
    @LocalState private var samples = [Sample]()
    @LocalState private var tab = "Live"
    @LocalState private var rows = [MonitorRecord]()
    @LocalState private var error = ""
    @LocalState private var search = ""
    @LocalState private var paused = false
    @LocalState private var refresh = 0
    @LocalState private var updated: Date?
    @LocalState private var interval = 60
    @LocalState private var selected: String?
    @LocalState private var loading = false
    var live: Bool { tab == "Live" }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Monitoring").font(.title2.bold())
                Spacer()
                if tab != "Activity" {
                    Picker("Node", selection: $index) {
                        ForEach(nodes.indices, id: \.self) { Text(nodes[$0].name).tag($0) }
                    }.labelsHidden().fixedSize()
                }
                Button(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") { paused.toggle() }
                Button("Refresh", systemImage: "arrow.clockwise") { refresh += 1 }.labelStyle(.iconOnly).help("Refresh now")
            }.padding(.bottom, 14)
            HStack {
                Picker("View", selection: $tab) {
                    ForEach(["Live","Clients","Slow log","Activity"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if live {
                    Picker("Window", selection: $interval) {
                        Text("1 min").tag(60)
                        Text("5 min").tag(300)
                        Text("15 min").tag(900)
                    }.fixedSize().controlSize(.small)
                }
            }.padding(.bottom, 12)
            Divider()
            if !error.isEmpty { ErrorBanner(message: error).padding(.vertical, 6) }
            if live {
                MonitorTrends(samples: samples, interval: interval)
            } else {
                records
            }
            Divider()
            HStack {
                Circle().fill(paused ? Color.secondary : !error.isEmpty ? .orange : updated == nil ? .secondary : .green)
                    .frame(width: 7, height: 7)
                Text(paused ? "Paused" : !error.isEmpty ? "Retrying" : live ? "Every 2 seconds" : "Every 5 seconds")
                Spacer()
                if let updated { Text("Last update  " + updated.formatted(date: .omitted, time: .standard)) }
                else if loading { ProgressView().controlSize(.mini) }
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary).padding(.top, 10)
        }.padding(18)
        .onChange(of: index) { _,_ in samples = []; resetRows() }
        .onChange(of: tab) { _,_ in resetRows() }
        .task(id: "\(index)-\(tab)-\(paused)-\(refresh)-\(revision)") {
            let request = "\(index)-\(tab)-\(refresh)-\(revision)"
            if paused && lastRequest == request { loading = false; return }
            lastRequest = request
            guard nodes.indices.contains(index) else { return }
            let node = nodes[index]
            repeat {
                loading = true
                do {
                    let next: [MonitorRecord]
                    switch tab {
                    case "Live":
                        let info = try await node.call("INFO").text
                        try Task.checkCancellation()
                        let sample = Sample(info, previous: samples.last)
                        samples.append(sample)
                        samples.removeAll { sample.time.timeIntervalSince($0.time) > 905 }
                        next = []
                    case "Clients":
                        next = try await node.call("CLIENT", args: ["LIST"]).text.components(separatedBy: .newlines)
                            .filter { !$0.isEmpty }.map(MonitorRecord.client)
                    case "Slow log":
                        next = try await node.call("SLOWLOG", args: ["GET","50"]).items.compactMap(MonitorRecord.slow)
                    default:
                        next = (UserDefaults.standard.stringArray(forKey: "writeLog") ?? []).enumerated().map {
                            MonitorRecord(id: "\($0.offset)-\($0.element)", columns: [$0.element,"","","",""], detail: $0.element)
                        }
                    }
                    try Task.checkCancellation()
                    rows = next
                    updated = Date()
                    error = ""
                } catch {
                    if Task.isCancelled { return }
                    self.error = error.localizedDescription
                }
                loading = false
                if paused { break }
                try? await Task.sleep(for: .seconds(live ? 2 : 5))
            } while !Task.isCancelled
        }
    }

    func resetRows() {
        rows = []
        updated = nil
        selected = nil
        search = ""
        error = ""
    }

    var records: some View {
        let shown = rows.filter { search.isEmpty || $0.detail.localizedCaseInsensitiveContains(search) ||
            $0.columns.contains { $0.localizedCaseInsensitiveContains(search) } }
        let clients = tab == "Clients"
        return VStack(spacing: 10) {
            HStack {
                Text(tab == "Activity" ? "Local writes · All connections" : clients ? "Connected clients" : "Latest 50 slow commands")
                    .font(.headline)
                Text(shown.count.formatted()).foregroundStyle(.secondary)
                Spacer()
                TextField("Filter results", text: $search).frame(maxWidth: 190)
            }
            if tab == "Activity" {
                List(shown) { row in Text(row.detail).textSelection(.enabled).font(.callout.monospaced()) }
            } else {
                if clients {
                    Table(shown, selection: $selected) {
                        TableColumn("Address") { Text($0.columns[0]) }
                        TableColumn("Name") { Text($0.columns[1]) }
                        TableColumn("DB") { Text($0.columns[2]) }.width(36)
                        TableColumn("Idle") { Text($0.columns[3]) }
                        TableColumn("Command") { Text($0.columns[4]) }
                    }
                } else {
                    Table(shown, selection: $selected) {
                        TableColumn("Time") { Text($0.columns[0]) }
                        TableColumn("Duration") { Text($0.columns[1]) }
                        TableColumn("Command") { Text($0.columns[2]) }
                        TableColumn("Client") { Text($0.columns[3]) }
                    }
                }
                if let row = shown.first(where: { $0.id == selected }) {
                    ScrollView { Text(row.detail).font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(height: 80)
                }
            }
        }.padding(.vertical, 12)
        .overlay {
            if shown.isEmpty && !loading && error.isEmpty {
                Text(search.isEmpty ? "No entries" : "No matching entries").foregroundStyle(.secondary)
            }
        }
    }
}

struct MonitorTrends: View {
    let samples: [Sample]
    let interval: Int
    @LocalState private var cursor: Date?
    var end: Date { samples.last?.time ?? Date() }
    var start: Date { end.addingTimeInterval(-Double(interval)) }
    var segments: [Int] {
        var segment = 0
        return samples.indices.map { i in
            if i > 0 && samples[i].time.timeIntervalSince(samples[i-1].time) > 5 { segment += 1 }
            return segment
        }
    }
    var visible: [Int] { samples.indices.filter { samples[$0].time >= start } }
    var inspected: Int? {
        guard let cursor else { return samples.indices.last }
        return visible.min { abs(samples[$0].time.timeIntervalSince(cursor)) < abs(samples[$1].time.timeIntervalSince(cursor)) }
    }

    func stat(_ label: String, _ field: String) -> some View {
        let raw = samples.last?.fields[field]
        return VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(raw.flatMap(Int.init)?.formatted() ?? raw ?? "—").font(.headline.monospacedDigit()).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                stat("Clients", "connected_clients")
                stat("Blocked", "blocked_clients")
                stat("Peak memory", "used_memory_peak_human")
                stat("Evicted", "evicted_keys")
                stat("Expired", "expired_keys")
            }.padding(.vertical, 13)
            Divider()
            if samples.isEmpty {
                Text("Waiting for Redis metrics…").foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(MonitorSignal.allCases, id: \.self) { signal in
                            trend(signal)
                            Divider()
                        }
                        HStack {
                            Text("Memory fragmentation")
                            Spacer()
                            Text(samples.last?.fields["mem_fragmentation_ratio"] ?? "—")
                        }.padding(.vertical, 12).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    func reading(_ signal: MonitorSignal, _ i: Int, _ out: Bool = false) -> Double? {
        signal.value(samples[i], previous: i == 0 ? nil : samples[i - 1], outbound: out)
    }

    func formatted(_ signal: MonitorSignal, outbound: Bool = false) -> String {
        guard let i = inspected, let value = reading(signal, i, outbound) else { return "—" }
        return value.formatted(.number.precision(.fractionLength(0...2)))
    }

    func trend(_ signal: MonitorSignal) -> some View {
        let indices = visible
        let series = segments
        let selected = inspected
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(signal.rawValue).font(.headline)
                if signal == .network { Text("In").foregroundStyle(signal.tint) }
                Text(formatted(signal)).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(signal.tint)
                if signal == .network {
                    Text("Out").foregroundStyle(.pink)
                    Text(formatted(signal, outbound: true)).font(.headline.monospacedDigit()).foregroundStyle(.pink)
                }
                Text(signal.unit).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if cursor != nil, let selected {
                    Text(samples[selected].time.formatted(date: .omitted, time: .standard)).font(.caption.monospacedDigit())
                } else if signal == .hits { Text("Since stats reset").font(.caption).foregroundStyle(.secondary) }
            }
            Chart {
                ForEach(indices, id: \.self) { i in
                    let time = samples[i].time
                    if let value = reading(signal, i) {
                        LineMark(x: .value("Time", time), y: .value("Value", value), series: .value("Series", "Main-\(series[i])"))
                            .foregroundStyle(signal.tint)
                        if i == selected {
                            PointMark(x: .value("Time", time), y: .value("Value", value)).foregroundStyle(signal.tint)
                        }
                    }
                    if signal == .network, let value = reading(signal, i, true) {
                        LineMark(x: .value("Time", time), y: .value("Value", value), series: .value("Series", "Out-\(series[i])"))
                            .foregroundStyle(.pink)
                    }
                }
                if cursor != nil, let selected {
                    RuleMark(x: .value("Time", samples[selected].time)).foregroundStyle(.secondary.opacity(0.6))
                }
            }
            .chartXScale(domain: start...end)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour().minute().second())
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                    AxisGridLine()
                    AxisValueLabel().font(.caption2)
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        if case .active(let point) = phase, let frame = proxy.plotFrame, geo[frame].contains(point) {
                            cursor = proxy.value(atX: point.x - geo[frame].minX, as: Date.self)
                        } else { cursor = nil }
                    }
                }
            }.frame(height: 102)
        }.padding(.vertical, 12)
    }
}

import SwiftUI

extension View {
    func panel(inset: CGFloat = 16) -> some View {
        padding(inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.55)) }
    }
}

struct ConnectionSurface: ViewModifier {
    let selected: Bool
    @LocalState private var hovering = false
    func body(content: Content) -> some View {
        content.background(selected ? Color.primary.opacity(0.075) : Color.primary.opacity(hovering ? 0.055 : 0),
                           in: RoundedRectangle(cornerRadius: 10))
            .onHover { hovering = $0 }
    }
}

struct LoadingLines: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Capsule().fill(.quaternary).frame(height: 10)
            Capsule().fill(.quaternary).frame(width: 84, height: 7)
        }.accessibilityElement().accessibilityLabel("Loading")
    }
}

enum OverviewData {
    static func sample(_ info: String, database: Int) -> Sample {
        var sample = Sample(info, previous: nil)
        let counts = Keyspace.counts(info)
        if let count = counts[database] {
            sample.fields["keyCount"] = String(count)
        } else if info.contains("# Keyspace") && sample.fields["db\(database)"] == nil {
            sample.fields["keyCount"] = "0"
        }
        return sample
    }

    static func sum(_ values: [Int?]) -> Int? {
        guard !values.isEmpty else { return nil }
        var total = 0
        for value in values {
            guard let value, value >= 0, value <= Int.max - total else { return nil }
            total += value
        }
        return total
    }
}

struct OverviewPanel: View {
    let nodes: [Server]
    @LocalState private var samples = [Server: Sample]()
    @LocalState private var errors = [Server: String]()

    func value(_ field: String, for node: Server) -> Int? {
        samples[node]?.fields[field].flatMap(Int.init)
    }

    func total(_ field: String) -> String {
        guard let sum = OverviewData.sum(nodes.map { value(field, for: $0) }) else { return "—" }
        return field == "used_memory" ? ByteCountFormatter.string(fromByteCount: Int64(sum), countStyle: .memory) : sum.formatted()
    }

    func metric(_ title: String, _ icon: String, _ field: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label { Text(title).foregroundStyle(.secondary) } icon: { Image(systemName: icon).foregroundStyle(tint) }
            Text(total(field)).font(.title2.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }.panel(inset: 14)
    }

    func fact(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "—").font(.body.weight(.medium).monospacedDigit()).textSelection(.enabled)
        }
    }

    func endpoint(_ node: Server) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "server.rack").foregroundStyle(.secondary)
                Text(node.name).font(.headline.monospaced()).textSelection(.enabled)
                Spacer()
                if let role = samples[node]?.fields["role"] {
                    Text(role.capitalized).font(.caption.bold()).foregroundStyle(.green)
                        .padding(.horizontal, 9).padding(.vertical, 4).background(.green.opacity(0.11), in: Capsule())
                }
            }
            if let error = errors[node] { ErrorBanner(message: error) }
            else if let fields = samples[node]?.fields {
                Divider()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), alignment: .leading)], spacing: 12) {
                    fact("Redis", fields["redis_version"])
                    fact("Keys" + node.databaseSuffix, value("keyCount", for: node)?.formatted())
                    fact("Memory", fields["used_memory_human"])
                    fact("Clients", value("connected_clients", for: node)?.formatted())
                    fact("Ops/sec", value("instantaneous_ops_per_sec", for: node)?.formatted())
                }
                if let raw = fields["db\(node.database ?? 0)"] {
                    Text(raw).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            } else { LoadingLines() }
        }.panel().task {
            do {
                let info = try await node.call("INFO").text
                try Task.checkCancellation()
                samples[node] = OverviewData.sample(info, database: node.database ?? 0)
            } catch { if !Task.isCancelled { errors[node] = error.localizedDescription } }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionTitle("Overview", nodes.count == 1 ? "1 connected endpoint" : "\(nodes.count) connected endpoints", "square.grid.2x2")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    metric("Keys" + (nodes.first?.databaseSuffix ?? ""), "key", "keyCount", .blue)
                    metric("Memory", "memorychip", "used_memory", .purple)
                    metric("Clients", "person.2", "connected_clients", .teal)
                    metric("Ops/sec", "waveform.path.ecg", "instantaneous_ops_per_sec", .orange)
                }
                if !errors.isEmpty { Text("Totals unavailable. Check the endpoint errors below.").foregroundStyle(.secondary) }
                Text("Endpoints").font(.headline).padding(.top, 6)
                ForEach(nodes, id: \.self) { node in endpoint(node) }
            }.padding(24)
        }.background(Color(nsColor: .windowBackgroundColor))
    }
}

final class Feedback: ObservableObject {
    @Published var message = ""
    private var timer: Task<Void, Never>?
    @MainActor func show(_ text: String) {
        timer?.cancel()
        message = text
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.message = "" }
        }
    }
}

struct Notice: View {
    @ObservedObject var feedback: Feedback
    var body: some View {
        if !feedback.message.isEmpty {
            Label(feedback.message, systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                .padding().allowsHitTesting(false)
        }
    }
}

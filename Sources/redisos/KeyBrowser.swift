import SwiftUI

struct KeySearchBar: View {
    @Binding var query: String
    let streams: Bool
    let writable: Bool
    let search: () -> Void
    let create: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(streams ? "Streams" : "Keys").font(.title2.bold())
                Spacer()
                if !streams && writable {
                    Button("New Key", systemImage: "plus", action: create)
                        .buttonStyle(.borderedProminent).controlSize(.small)
                }
            }
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(streams ? "Find a stream" : "Find a key or pattern", text: $query)
                    .textFieldStyle(.plain).onSubmit(search)
                    .help("Press Return to search. Use * or ? for Redis patterns.")
                if !query.isEmpty {
                    Button {
                        query = ""
                        search()
                    } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("Clear search").accessibilityLabel("Clear search")
                }
            }
            .padding(8).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        }.padding(12)
    }
}

struct KeySummary: View {
    let preview: Preview
    let memory: String
    var tint: Color {
        switch preview.type {
        case "string": return .blue
        case "hash": return .purple
        case "stream": return .orange
        case "list": return .teal
        default: return .indigo
        }
    }
    var body: some View {
        HStack(spacing: 12) {
            Text(preview.type.uppercased()).font(.caption.bold())
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
            Label(preview.ttl, systemImage: "clock").help("Time to live")
            if !memory.isEmpty {
                Label(memory, systemImage: "memorychip").help("Memory usage")
            }
        }.font(.callout.monospacedDigit())
    }
}

struct JSONValue: View {
    let pretty: String
    let raw: Data?
    @LocalState private var formatted = true
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("JSON").font(.headline)
                Spacer()
                Picker("Display", selection: $formatted) {
                    Text("Formatted").tag(true)
                    Text("Raw").tag(false)
                }.pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
            }
            Group {
                if formatted { Text(ValueTools.highlight(pretty)) }
                else { Text(verbatim: raw.flatMap { String(data: $0, encoding: .utf8) ?? $0.base64EncodedString() } ?? pretty) }
            }.font(.body.monospaced()).textSelection(.enabled).panel(inset: 12)
        }
    }
}

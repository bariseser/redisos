import SwiftUI

extension ConsoleCommand {
    static func suggestions(_ line: String, readOnly: Bool) -> [String] {
        let prefix = line.drop(while: { $0.isWhitespace }).uppercased()
        if prefix.isEmpty { return ["PING", "DBSIZE", "INFO", "SCAN", "GET", "XINFO"] }
        if let space = prefix.firstIndex(of: " ") {
            let verb = String(prefix[..<space])
            let sub = Policy.subcommands[verb] ?? (verb == "XINFO" ? ["STREAM","GROUPS","CONSUMERS"] : [])
            return sub.map { verb + " " + $0 }.filter { $0.hasPrefix(prefix) }
        }
        return commands.filter { $0.hasPrefix(prefix) && !(readOnly && Policy.writes.contains($0)) }
    }

    static let usage = [
        "GET":"key", "MGET":"key [key …]", "SET":"key value [EX seconds] [NX | XX]",
        "SCAN":"cursor [MATCH pattern] [COUNT count]", "INFO":"[section]",
        "HGETALL":"key", "HGET":"key field", "HSET":"key field value [field value …]",
        "TTL":"key", "EXPIRE":"key seconds", "DEL":"key [key …]", "TYPE":"key",
        "LRANGE":"key start stop", "ZRANGE":"key start stop [WITHSCORES]",
        "XRANGE":"key start end [COUNT count]", "XREVRANGE":"key end start [COUNT count]",
        "XPENDING":"key group [start end count]", "XINFO":"STREAM key | GROUPS key | CONSUMERS key group",
        "PUBLISH":"channel message", "XADD":"key * field value", "XLEN":"key"
    ]
}

struct ConsoleHistory {
    var lines = [String]()
    var position = -1
    var draft = ""
    mutating func add(_ line: String) {
        if lines.first != line { lines.insert(line, at: 0) }
        if lines.count > 100 { lines.removeLast() }
        position = -1
        draft = ""
    }
    mutating func move(_ delta: Int, current: String) -> String {
        guard !lines.isEmpty else { return current }
        if position == -1 { draft = current }
        position = min(lines.count - 1, max(-1, position + delta))
        return position == -1 ? draft : lines[position]
    }
}

struct ConsoleResult: Identifiable {
    let id = UUID()
    let command: String
    let endpoint: String
    let duration: Int
    let failed: Bool
    let raw: String
    let display: String
    let truncated: Bool
    let json: Bool

    init(_ line: String, _ node: String, _ ms: Int, reply: Reply? = nil, error: String? = nil) {
        command = line
        endpoint = node
        duration = ms
        failed = error != nil
        let text = error ?? reply?.text ?? ""
        raw = String(text.prefix(64000))
        var rendered = raw
        var prettyJSON = false
        if let reply {
            switch reply {
            case .list, .missing: rendered = Self.numbered(reply)
            case .value(let data):
                if data.isEmpty { rendered = "\"\"" }
                else if data.count <= 64000, let object = try? JSONSerialization.jsonObject(with: data),
                        let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted,.sortedKeys]) {
                    prettyJSON = true
                    rendered = String(decoding: pretty, as: UTF8.self)
                }
            }
        }
        json = prettyJSON
        display = String(rendered.prefix(64000))
        truncated = raw != text || display != rendered
    }

    private static func numbered(_ reply: Reply, indent: String = "") -> String {
        switch reply {
        case .missing: return "(nil)"
        case .value(let data): return data.isEmpty ? "\"\"" : String(reply.text.prefix(64001))
        case .list(let items):
            if items.isEmpty { return "(empty array)" }
            var output = ""
            for (index, item) in items.enumerated() {
                let marker = "\(index + 1)) "
                if index > 0 { output += "\n" + indent }
                output += marker + numbered(item, indent: indent + String(repeating: " ", count: marker.count))
                if output.utf8.count > 256000 && index + 1 < items.count { output += "\n…"; break }
            }
            return output
        }
    }
}

struct CommandField: NSViewRepresentable {
    @Binding var text: String
    let active: Bool
    let focus: Int
    let submit: () -> Void
    let navigate: (Int) -> Void
    let complete: () -> Bool

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var owner: CommandField
        var lastFocus = -1
        init(_ owner: CommandField) { self.owner = owner }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { owner.text = field.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): owner.submit()
            case #selector(NSResponder.moveUp(_:)): owner.navigate(1)
            case #selector(NSResponder.moveDown(_:)): owner.navigate(-1)
            case #selector(NSResponder.insertTab(_:)): return owner.complete()
            default: return false
            }
            return true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        field.isBordered = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.placeholderString = "Enter a Redis command"
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        let delegate = context.coordinator
        delegate.owner = self
        field.isEnabled = active
        if field.stringValue != text {
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location: text.utf16.count, length: 0)
        }
        guard active else { delegate.lastFocus = -1; return }
        if delegate.lastFocus != focus {
            delegate.lastFocus = focus
            DispatchQueue.main.async {
                guard field.isEnabled else { return }
                field.window?.makeFirstResponder(field)
                field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
            }
        }
    }
}

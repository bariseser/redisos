import Foundation

struct Entry: Hashable {
    let server: Server
    let key: Data
    var name: String { key.isEmpty ? "(empty key)" : Reply.value(key).text }
}

struct Scan {
    var cursors: [Server:String]
    var rows = [Entry]()
    var seen = Set<Entry>()
    init(_ nodes: [Server]) {
        cursors = Dictionary(uniqueKeysWithValues: nodes.map { ($0,"0") })
    }
    static func matchPattern(_ query: String) -> String {
        guard !query.isEmpty else { return "*" }
        if query.contains(where: { "*?[\\".contains($0) }) { return query }
        return "*" + query + "*"
    }

    mutating func next(pattern: String, streams: Bool) async throws {
        let match = Self.matchPattern(pattern)
        let count = rows.count
        var rounds = 0
        repeat {
            rounds += 1
            for (node,cursor) in cursors {
                try Task.checkCancellation()
                var args = [cursor,"MATCH",match,"COUNT","200"]
                if streams { args += ["TYPE","stream"] }
                let page = try await node.call("SCAN", args: args).items
                guard page.count == 2 else { throw Failure("Invalid SCAN response") }
                cursors[node] = page[0].text == "0" ? nil : page[0].text
                for key in page[1].items.compactMap(\.data) {
                    let row = Entry(server: node, key: key)
                    if seen.insert(row).inserted { rows.append(row) }
                }
            }
            if pattern.isEmpty && rounds >= 5 { break }
        } while rows.count == count && !cursors.isEmpty
        rows[count...].sort { $0.key.lexicographicallyPrecedes($1.key) }
    }
}

struct Preview {
    var raw:Data?
    var idle = "Unavailable"
    var type = ""
    var ttl = ""
    var title = ""
    var lines = [String]()
    var groups = [String]()
    var editable = [EditableValue]()
    static func pairs(_ a: [Reply]) -> String {
        stride(from: 1, to: a.count, by: 2).map { "\(a[$0-1].text)   \(a[$0].text)" }.joined(separator: "\n")
    }
    static func read(_ row: Entry) async throws -> Preview {
        func get(_ cmd: String, _ args: String...) async throws -> Reply {
            try await row.server.call(cmd, key: row.key, args: args)
        }
        let idle = try? await row.server.call("OBJECT",prefix:["IDLETIME"],key:row.key).text
        let type = try await get("TYPE").text
        let ttl = try await get("TTL").text
        var p = Preview(type: type, ttl: ttl == "-1" ? "Persistent" : ttl == "-2" ? "Deleted" : ttl+" s")
        if let idle { p.idle = idle + " s" }
        switch type {
        case "string":
            let v = try await get("GET")
            p.raw = v.data
            p.editable = EditableValue.fields(type, [v])
            if let d = v.data, let obj = try? JSONSerialization.jsonObject(with: d),
               let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted,.sortedKeys]) {
                p.title = "JSON"
                p.lines = [String(decoding: pretty, as: UTF8.self)]
            } else { p.lines = [v.text] }
        case "hash","set":
            let a = try await get(type == "hash" ? "HSCAN" : "SSCAN","0","COUNT","100").items
            guard a.count == 2 else { throw Failure("Incomplete response") }
            p.title = a[0].text == "0" ? "All fields" : "First scan page"
            p.editable = EditableValue.fields(type, a[1].items)
            p.lines = type == "hash" ? [pairs(a[1].items)] : a[1].items.map(\.text)
        case "list":
            p.title = "First 100 items"
            let items = try await get("LRANGE","0","99").items
            p.editable = EditableValue.fields(type, items)
            p.lines = items.map(\.text)
        case "zset":
            p.title = "First 100 items with scores"
            let items = try await get("ZRANGE","0","99","WITHSCORES").items
            p.editable = EditableValue.fields(type, items)
            p.lines = [pairs(items)]
        case "stream":
            let length = try await get("XLEN").text
            p.title = "\(length) messages · Latest 50"
            p.lines = try await get("XREVRANGE","+","-","COUNT","50").items.filter { $0.items.count == 2 }.map {
                let id = $0.items[0].text
                let stamp = id.split(separator:"-").first.flatMap { Double($0) }.map { Date(timeIntervalSince1970:$0/1000).formatted(date:.numeric,time:.standard) } ?? ""
                return id + " · " + stamp + "\n" + pairs($0.items[1].items)
            }
            do {
                p.groups = try await row.server.call("XINFO",prefix: ["GROUPS"], key: row.key).items.map { pairs($0.items) }
            } catch { p.groups = [error.localizedDescription] }
        case "none": throw Failure("This key no longer exists.")
        default: p.lines = ["No preview available for this data type."]
        }
        return p
    }
}

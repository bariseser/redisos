import SwiftUI

struct PortableKey:Codable {
    let key:Data
    let value:Data
    let expires:Int64?
    static func masked(_ value:Data, fields:Set<String>) throws -> Data {
        guard !fields.isEmpty else { return value }
        func hide(_ obj:Any) -> Any {
            if let array = obj as? [Any] { return array.map(hide) }
            if let map = obj as? [String:Any] {
                var copy = [String:Any]()
                for (key,v) in map { copy[key] = fields.contains(key.lowercased()) ? "***" : hide(v) }
                return copy
            }
            return obj
        }
        let json = try JSONSerialization.jsonObject(with:value)
        return try JSONSerialization.data(withJSONObject:hide(json),options:.sortedKeys)
    }
    static func encode(_ rows:[PortableKey],format:String) throws -> Data {
        switch format {
        case "CSV":
            let lines = rows.map { [$0.key.base64EncodedString(),$0.value.base64EncodedString(),String($0.expires ?? 0)].joined(separator:",") }
            return bytes((["key_base64,value_base64,expire_at_ms"]+lines).joined(separator:"\n"))
        case "Redis":
            func quote(_ data:Data) -> String { "\"" + data.map { String(format:"\\x%02x",$0) }.joined() + "\"" }
            return bytes(rows.map { item in
                "SET "+quote(item.key)+" "+quote(item.value)+" NX"+(item.expires.map { " PXAT "+String($0) } ?? "")
            }.joined(separator:"\n"))
        default: return try JSONEncoder().encode(rows)
        }
    }
    static func decode(_ data:Data,format:String) throws -> [PortableKey] {
        guard data.count <= 32_000_000 else { throw Failure("File exceeds 32 MB.") }
        if format == "JSON" { return try JSONDecoder().decode([PortableKey].self,from:data) }
        let lines = String(decoding:data,as:UTF8.self).split(whereSeparator:\.isNewline)
        if format == "Redis" {
            func unquote(_ token:Substring) throws -> Data {
                guard token.first == "\"",token.last == "\"",token.count >= 2 else { throw Failure("Invalid token.") }
                var data = Data()
                var rest = token.dropFirst().dropLast()
                while !rest.isEmpty {
                    guard rest.hasPrefix("\\x"),let byte = UInt8(rest.dropFirst(2).prefix(2),radix:16),rest.count >= 4 else { throw Failure("Invalid hex data.") }
                    data.append(byte)
                    rest = rest.dropFirst(4)
                }
                return data
            }
            return try lines.map { line in
                let a = line.split(separator:" ")
                guard (a.count == 4 || a.count == 6), a[0] == "SET",a[3] == "NX",
                    a.count == 4 || (a[4] == "PXAT" && Int64(a[5]) != nil) else { throw Failure("Only redisos SET NX exports are supported.") }
                return try PortableKey(key:unquote(a[1]),value:unquote(a[2]),expires:a.count == 6 ? Int64(a[5]) : nil)
            }
        }
        guard lines.first == "key_base64,value_base64,expire_at_ms" else { throw Failure("Expected a redisos CSV file.") }
        return try lines.dropFirst().map { line in
            let a = line.split(separator:",",omittingEmptySubsequences:false)
            guard a.count == 3, let k = Data(base64Encoded:String(a[0])),let v = Data(base64Encoded:String(a[1])),let t = Int64(a[2]) else { throw Failure("Invalid CSV row.") }
            return PortableKey(key:k,value:v,expires:t == 0 ? nil : t)
        }
    }
}

struct DataTools:View {
    let profile:Profile
    let nodes:[Server]
    var selection:[Entry] = []
    @Environment(\.dismiss) var dismiss
    @LocalState var tab = "Generate"
    @LocalState var mode = "String"
    @LocalState var key = "sample:{{uuid}}"
    @LocalState var count = "100"
    @LocalState var rate = "25"
    @LocalState var ttl = "600"
    @LocalState var template = #"{"id":"{{uuid}}","name":"{{name}}","amount":{{randomInt}},"time":{{timestamp}}}"#
    @LocalState var format = "JSON"
    @LocalState var pattern = "sample:*"
    @LocalState var mask = ""
    @LocalState var remove = ""
    @LocalState var prefix = ""
    @LocalState var status = ""
    @LocalState var imported = [PortableKey]()
    @LocalState var review = false
    @LocalState var job:Task<Void,Never>?
    @LocalState var progress = 0
    var generating:Bool { tab == "Generate" }
    var blocked:Bool { profile.config.readOnly || (generating && (profile.environment == .prod || profile.environment == nil)) }
    func generate(_ i:Int) throws -> [Data] {
        let uuid = UUID().uuidString.lowercased()
        let variables = ["uuid":uuid,"index":String(i),"timestamp":String(Int(Date().timeIntervalSince1970)),"randomInt":String(Int.random(in:0...999999)),"name":["Alex","Robin","Sam","Taylor"].randomElement() ?? "Sam"]
        func render(_ string:String) -> String {
            variables.reduce(string) { $0.replacingOccurrences(of:"{{"+$1.key+"}}",with:$1.value) }
        }
        let channel = render(key)
        let value = render(template)
        guard !channel.isEmpty else { throw Failure("Enter a key or channel.") }
        switch mode {
        case "Stream": return ["XADD",channel,"*","payload",value].map(bytes)
        case "Pub/Sub": return ["PUBLISH",channel,value].map(bytes)
        default:
            guard let seconds = Int32(ttl),seconds >= 0 else { throw Failure("Invalid TTL.") }
            return (["SET",channel,value,"NX"]+(seconds > 0 ? ["EX",ttl] : [])).map(bytes)
        }
    }
    func write() {
        guard !blocked,let first = nodes.first,let speed = Int(rate),(1...1000).contains(speed) else { status = "Check permissions and rate (1–1000/s)."; return }
        let n = generating ? Int(count) ?? 0 : imported.count
        guard (1...100000).contains(n) else { status = "Choose 1–100,000 items."; return }
        progress = 0
        var skipped = 0
        job = Task {
            defer { job = nil }
            do {
                for i in 0..<n {
                    try Task.checkCancellation()
                    let parts:[Data]
                    if generating { parts = try generate(i+1) }
                    else {
                        let item = imported[i]
                        if let deadline = item.expires,deadline <= Int64(Date().timeIntervalSince1970*1000) { skipped += 1; continue }
                        guard item.key.starts(with:bytes(remove)) else { skipped += 1; continue }
                        let newKey = bytes(prefix) + item.key.dropFirst(remove.utf8.count)
                        parts = [bytes("SET"),newKey,item.value,bytes("NX")] + (item.expires.map { [bytes("PXAT"),bytes(String($0))] } ?? [])
                    }
                    let response = try await first.routedCommand(parts,nodes:nodes)
                    if case .missing = response { skipped += 1 } else { progress += 1 }
                    status = "Written \(progress) · skipped \(skipped)"
                    try await Task.sleep(for:.microseconds(1_000_000/speed))
                }
                status = "Complete · \(progress) written · \(skipped) skipped"
            } catch { status = "Stopped at \(progress) · "+error.localizedDescription }
        }
    }
    func readFile() {
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK,let url = panel.url else { return }
        do {
            imported = try PortableKey.decode(Data(contentsOf:url,options:.mappedIfSafe),format:format)
            status = "\(imported.count) string keys · "+url.lastPathComponent
        } catch { imported = []; status = error.localizedDescription }
    }
    func export() {
        let save = NSSavePanel()
        save.nameFieldStringValue = "redisos."+format.lowercased()
        guard save.runModal() == .OK,let url = save.url else { return }
        let fields = Set(mask.lowercased().split(separator:",").map { $0.trimmingCharacters(in:.whitespaces) })
        job = Task {
            defer { job = nil }
            do {
                var scan = Scan(nodes)
                if selection.isEmpty {
                    repeat { try await scan.next(pattern:pattern,streams:false) } while !scan.cursors.isEmpty && scan.rows.count < 5000
                    guard scan.cursors.isEmpty && scan.rows.count <= 5000 else { throw Failure("Narrow the pattern to 5,000 keys or fewer.") }
                }
                let rows = selection.isEmpty ? scan.rows : selection
                var records = [PortableKey]()
                var size = 0
                for item in rows {
                    try Task.checkCancellation()
                    guard try await item.server.call("TYPE",key:item.key).text == "string" else { continue }
                    guard let value = try await item.server.call("GET",key:item.key).data else { continue }
                    let ms = try await item.server.call("PTTL",key:item.key).text
                    guard let ttl = Int64(ms),ttl >= -1 else { continue }
                    let safe = try PortableKey.masked(value,fields:fields)
                    size += item.key.count + safe.count
                    guard size <= 24_000_000 else { throw Failure("Export too large. Select fewer rows.") }
                    records.append(PortableKey(key:item.key,value:safe,expires:ttl == -1 ? nil : Int64(Date().timeIntervalSince1970*1000)+ttl))
                    status = "Preparing \(records.count) strings…"
                }
                let file = try PortableKey.encode(records,format:format)
                guard file.count <= 32_000_000 else { throw Failure("Encoded file exceeds 32 MB.") }
                try file.write(to:url,options:.atomic)
                status = "Exported \(records.count) strings · skipped \(rows.count-records.count)"
            } catch { status = error.localizedDescription }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            SectionTitle("Data Tools",profile.name+(nodes.first?.databaseSuffix ?? ""),"shippingbox")
            if selection.isEmpty {
                Picker("",selection:$tab) { ForEach(["Generate","Import","Export"],id:\.self) { Text($0) } }.pickerStyle(.segmented).disabled(job != nil)
            }
            Form {
                if generating {
                    Picker("Destination",selection:$mode) { ForEach(["String","Stream","Pub/Sub"],id:\.self) { Text($0) } }
                    TextField("Key or channel",text:$key)
                    TextField("Count",text:$count)
                    if mode == "String" { TextField("TTL seconds · 0 persists",text:$ttl) }
                    Text("Template · {{uuid}} {{index}} {{timestamp}} {{name}} {{randomInt}}")
                    TextEditor(text:$template).font(.body.monospaced()).frame(height:90)
                } else {
                    Picker("String key format",selection:$format) { ForEach(["JSON","CSV","Redis"],id:\.self) { Text($0) } }
                    Text("redisos JSON and CSV encode bytes as Base64. Redis files contain SET NX. Expiration uses absolute timestamps.")
                    if tab == "Import" {
                        Button("Choose file…",action:readFile)
                        TextField("Strip prefix",text:$remove)
                        TextField("Add prefix",text:$prefix)
                    } else {
                        if selection.isEmpty { TextField("Match",text:$pattern) } else { Text("\(selection.count) selected keys") }
                        TextField("Mask JSON fields",text:$mask,prompt:Text("password,token"))
                        Text("Only string keys are exported. Masking requires JSON. Files contain unencrypted data.")
                    }
                }
                if tab != "Export" {
                    TextField("Maximum writes / second",text:$rate)
                    Text(blocked ? "Writes disabled for this connection." : "Existing string keys are skipped. Stream and Pub/Sub operations emit live events.")
                }
            }.formStyle(.grouped).disabled(job != nil)
            Text(status).textSelection(.enabled)
            HStack {
                if !selection.isEmpty { Button("Close") { dismiss() }.disabled(job != nil) }
                Spacer()
                if let job { ProgressView().controlSize(.small); Button("Stop") { job.cancel() } }
                else if tab == "Export" { Button("Export…",action:export) }
                else { Button("Review…") { review = true }.buttonStyle(.borderedProminent).disabled(blocked || (!generating && imported.isEmpty)) }
            }
        }.padding(20).onAppear { if !selection.isEmpty { tab = "Export" } }
        .onChange(of:format) { _,_ in imported = []; status = "" }
        .onDisappear { job?.cancel() }
        .sheet(isPresented:$review) {
            ConfirmWrite(profile:profile,summary:generating ? "Generate \(count) · \(mode) · \(key)" : "Import \(imported.count) keys with prefix \(prefix)",action:write)
        }
    }
}

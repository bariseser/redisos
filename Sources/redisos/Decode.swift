import SwiftUI

enum BinaryViewer {
    static func decode(_ data:Data,_ mode:String,_ path:String,_ name:String) throws -> String {
        switch mode {
        case "Text": return String(decoding:data,as:UTF8.self)
        case "Base64": return data.base64EncodedString()
        case "Hex":
            return stride(from:0,to:min(65536,data.count),by:16).map { i in
                String(format:"%08x  ",i)+data.dropFirst(i).prefix(16).map {String(format:"%02X",$0)}.joined(separator:" ")
            }.joined(separator:"\n")
        case "JSON":
            return try ValueTools.query(String(decoding:data,as:UTF8.self),path:"$")
        default:
            guard let file = Bundle.main.url(forAuxiliaryExecutable:"redisos-decode") else { throw Failure("Use the packaged redisos app for binary decoders.") }
            let command = Process()
            let input = Pipe(), output = Pipe()
            command.executableURL = file
            command.standardInput = input
            command.standardOutput = output
            command.arguments = [mode,path,name]
            try command.run()
            try input.fileHandleForWriting.write(contentsOf:data)
            try input.fileHandleForWriting.close()
            let result = output.fileHandleForReading.readDataToEndOfFile()
            command.waitUntilExit()
            let text = String(data:result,encoding:.utf8) ?? result.base64EncodedString()
            guard command.terminationStatus == 0 else { throw Failure(text.isEmpty ? "Decoder failed." : text) }
            return text
        }
    }
}

struct DecoderView:View {
    let data:Data
    @Environment(\.dismiss) var dismiss
    @LocalState var mode = "Text"
    @LocalState var result = ""
    @LocalState var path = ""
    @LocalState var name = ""
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            SectionTitle("Value decoder","\(data.count) bytes · read only · hex preview limited to 64 KiB","doc.text.magnifyingglass")
            HStack {
                Picker("Format",selection:$mode) {
                    ForEach(["Text","JSON","Hex","Base64","MessagePack","Gzip","Protobuf","Go Gob"],id:\.self) { Text($0) }
                }
                Button("Copy") { copyText(result) }
                Button("Done") { dismiss() }
            }
            if mode == "Protobuf" {
                HStack {
                    Button("Open descriptor set…") {
                        let panel = NSOpenPanel()
                        if panel.runModal() == .OK { path = panel.url?.path ?? "" }
                    }
                    TextField("package.Message",text:$name)
                }
                Text(path).font(.caption).lineLimit(1)
            }
            ScrollView {
                Text(verbatim:String(result.prefix(200000))).font(.body.monospaced()).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
            if result.count > 200000 { Text("Showing the first 200,000 characters. Copy includes the full decoded result.") }
        }.padding(22).frame(width:640,height:500)
        .task(id:[mode,path,name]) {
            result = ""
            let args = (mode,path,name)
            do {
                if mode == "Protobuf" { try await Task.sleep(for:.milliseconds(400)) }
                let value = try await Task.detached { try BinaryViewer.decode(data,args.0,args.1,args.2) }.value
                if !Task.isCancelled { result = value }
            } catch { if !Task.isCancelled { result = error.localizedDescription } }
        }
    }
}

struct SavedCommand:Identifiable,Codable {
    var id = UUID()
    var folder = "My commands"
    var title = ""
    var statement = ""
    func resolve(_ values:String) throws -> String {
        var line = statement
        for pair in values.split(separator:"\n") {
            let a = pair.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
            guard a.count == 2 else { throw Failure("Use one variable=value per line.") }
            line = line.replacingOccurrences(of:"{{"+a[0]+"}}",with:String(a[1]))
        }
        if line.contains("{{") { throw Failure("Fill in the remaining variables.") }
        return line
    }
}

struct CollectionsView:View {
    @Binding var input:String
    @AppStorage("collections") var data = Data()
    @LocalState var draft = SavedCommand()
    @LocalState var variables = ""
    @LocalState var error = ""
    @Environment(\.dismiss) var dismiss
    var items:[SavedCommand] { (try? JSONDecoder().decode([SavedCommand].self,from:data)) ?? [] }
    func update(_ remove:Bool) {
        var next = items.filter { $0.id != draft.id }
        if !remove { next.append(draft) } else { draft = SavedCommand() }
        if let encoded = try? JSONEncoder().encode(next) { data = encoded }
    }
    var body:some View {
        let grouped = Dictionary(grouping:items,by:\.folder)
        HStack {
            List {
                Button("New command",systemImage:"plus") { draft = SavedCommand() }
                ForEach(grouped.keys.sorted(),id:\.self) { folder in
                    Section(folder) {
                        ForEach(grouped[folder] ?? []) { command in
                            Button(command.title) { draft = command; error = "" }.buttonStyle(.plain)
                        }
                    }
                }
            }.frame(width:195)
            VStack(alignment:.leading,spacing:14) {
                SectionTitle("Collections","Templates are saved locally as plain text.","folder")
                TextField("Collection",text:$draft.folder)
                TextField("Name",text:$draft.title)
                TextField("GET user:{{userId}}",text:$draft.statement)
                Text("Session variables · one name=value per line")
                TextEditor(text:$variables).font(.body.monospaced())
                if !error.isEmpty { ErrorBanner(message:error) }
                HStack {
                    Button("Close") { dismiss() }
                    Button("Delete") { update(true) }.disabled(!items.contains{$0.id == draft.id})
                    Spacer()
                    Button("Save") { update(false) }.disabled(draft.title.isEmpty || draft.statement.isEmpty)
                    Button("Load in CLI") {
                        do { input = try draft.resolve(variables); dismiss() } catch { self.error = error.localizedDescription }
                    }.buttonStyle(.borderedProminent)
                }
            }.padding()
        }.frame(width:670,height:425).onAppear { draft.statement = input }
    }
}

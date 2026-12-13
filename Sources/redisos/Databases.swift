import SwiftUI

struct Keyspace {
    static func counts(_ info: String) -> [Int:Int] {
        var values = [Int:Int]()
        for line in info.split(whereSeparator: \.isNewline) where line.hasPrefix("db") {
            let pair = line.dropFirst(2).split(separator: ":", maxSplits: 1)
            guard pair.count == 2, let number = Int(pair[0]), number >= 0 else { continue }
            for field in pair[1].split(separator: ",") where field.hasPrefix("keys=") {
                if let count = Int(field.dropFirst(5)), count >= 0 { values[number] = count }
            }
        }
        return values
    }
}

extension Server {
    var databaseSuffix: String { database.map { " · DB \($0)" } ?? "" }
    func selecting(_ index: Int) throws -> Server {
        guard database != nil || index == 0, index >= 0 else {
            throw Failure("The selected database is unavailable on this server.")
        }
        var next = self
        if database != nil { next.database = index }
        return next
    }
    var setupCommands: [Data] {
        var steps = [Data]()
        if let auth = access?.auth { steps.append(auth) }
        if let database, database > 0 { steps.append(RESP.command(["SELECT", String(database)].map(bytes))) }
        return steps
    }
}

private struct ActiveDatabases: EnvironmentKey {
    static let defaultValue = [UUID:Int]()
}
extension EnvironmentValues {
    var activeDatabases: [UUID:Int] {
        get { self[ActiveDatabases.self] }
        set { self[ActiveDatabases.self] = newValue }
    }
}

struct DatabasePicker: View {
    let server: Server
    let refresh: Int
    let change: (Server) -> Void
    @LocalState private var counts = [Int:Int]()
    @LocalState private var error = ""
    @LocalState private var countError = ""
    @LocalState private var polling = 0
    @LocalState private var selecting: Int?

    private var current: Int { server.database ?? 0 }
    private var choices: [Int] { Set(counts.keys).union([0,current]).sorted() }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "cylinder")
                Picker("Database", selection: Binding(get: { current }, set: { selecting = $0 })) {
                    ForEach(choices,id: \.self) { number in
                        let n = counts[number] ?? 0
                        Text("DB \(number) · \(n) \(n == 1 ? "key" : "keys")").tag(number)
                    }
                }.labelsHidden().disabled(selecting != nil)
                if selecting != nil { ProgressView().controlSize(.small) }
                else {
                    Button { polling += 1 } label: { Image(systemName:"arrow.clockwise") }
                        .buttonStyle(.borderless).help("Refresh database counts")
                }
            }
            if !countError.isEmpty { Text(countError).font(.caption).foregroundStyle(.red) }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
        }.padding(.horizontal)
        .task(id: "\(refresh)-\(polling)") {
            while !Task.isCancelled {
                do {
                    let info = try await server.call("INFO", args:["keyspace"]).text
                    try Task.checkCancellation()
                    countError = ""
                    counts = Keyspace.counts(info)
                } catch {
                    if Task.isCancelled { return }
                    countError = error.localizedDescription
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .task(id: selecting) {
            guard let selecting else { return }
            defer { self.selecting = nil }
            do {
                let next = try server.selecting(selecting)
                _ = try await next.call("INFO", args:["keyspace"])
                try Task.checkCancellation()
                error = ""
                change(next)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

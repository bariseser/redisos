import SwiftUI

struct EditableValue {
    let target: String
    let original: String

    static func fields(_ type: String, _ parts: [Reply]) -> [EditableValue] {
        let paired = type == "hash" || type == "zset"
        func text(_ i: Int) -> String? {
            guard i < parts.count, let data = parts[i].data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        return stride(from: 0, to: parts.count, by: paired ? 2 : 1).compactMap { i in
            guard let value = text(i) else { return nil }
            if paired {
                guard let second = text(i+1) else { return nil }
                return EditableValue(target: value, original: second)
            }
            return EditableValue(target: type == "list" ? String(i) : value, original: value)
        }
    }

    func command(type: String, value: String) throws -> (String,[String]) {
        let check: String
        let update: String
        var replacement = value
        switch type {
        case "string":
            check = "redis.call('GET',KEYS[1])"
            update = "redis.call('SET',KEYS[1],ARGV[3],'KEEPTTL')"
        case "hash":
            check = "redis.call('HGET',KEYS[1],ARGV[1])"
            update = "redis.call('HSET',KEYS[1],ARGV[1],ARGV[3])"
        case "list":
            check = "redis.call('LINDEX',KEYS[1],ARGV[1])"
            update = "redis.call('LSET',KEYS[1],ARGV[1],ARGV[3])"
        case "zset":
            guard let number = Double(value), number.isFinite else { throw Failure("Enter a finite score.") }
            replacement = String(number)
            check = "redis.call('ZSCORE',KEYS[1],ARGV[1])"
            update = "redis.call('ZADD',KEYS[1],ARGV[3],ARGV[1])"
        case "set":
            check = "(redis.call('SISMEMBER',KEYS[1],ARGV[2]) == 1 and ARGV[2])"
            update = """
            if redis.call('SISMEMBER',KEYS[1],ARGV[3]) == 1 then return -1 end
            redis.call('SADD',KEYS[1],ARGV[3])
            redis.call('SREM',KEYS[1],ARGV[2])
            """
        default: throw Failure("This type cannot be edited.")
        }
        let script = """
        if \(check) ~= ARGV[2] then return 0 end
        \(update)
        return 1
        """
        return (script, [type == "string" || type == "set" ? "" : target, original, replacement])
    }
}

struct EditKey: View {
    let profile: Profile
    let row: Entry
    let preview: Preview
    let saved: () -> Void
    @Environment(\.dismiss) var dismiss
    @LocalState var index = 0
    @LocalState var value = ""
    @LocalState var error = ""
    @LocalState var busy = false
    @LocalState var confirm = false
    var item: EditableValue { preview.editable[index] }

    func save() {
        guard !busy else { return }
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                let (script,args) = try item.command(type: preview.type, value: value)
                let result = try await row.server.call("EVAL", prefix: [script,"1"], key: row.key, args: args)
                switch result.text {
                case "1": saved(); dismiss()
                case "0": throw Failure("Value changed or expired. Cancel and refresh before editing again.")
                case "-1": throw Failure("This member already exists.")
                default: throw Failure("Unexpected reply. Refresh to check the value.")
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Edit Key").font(.title2.bold())
                Spacer()
                profile.badge
            }
            Text("\(profile.name) · \(row.server.name)\(row.server.databaseSuffix)").foregroundStyle(.secondary)
            Text(row.name).font(.body.monospaced()).lineLimit(2).textSelection(.enabled)
            if preview.type != "string" {
                Picker(preview.type == "hash" ? "Field" : preview.type == "list" ? "Index" : "Member", selection: $index) {
                    ForEach(preview.editable.indices, id: \.self) { i in
                        Text("\(i+1) · \(preview.editable[i].target.prefix(70))").tag(i)
                    }
                }
            }
            Text(preview.type == "zset" ? "Score" : "Value").font(.headline)
            TextEditor(text: $value).font(.body.monospaced()).frame(height: 175)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.secondary.opacity(0.4)))
            if !error.isEmpty { ErrorBanner(message: error) }
            HStack {
                Text("Expiration stays unchanged.").foregroundStyle(.secondary)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Changes") {
                    if profile.environment == .prod || profile.environment == nil { confirm = true }
                    else { save() }
                }.buttonStyle(.borderedProminent).disabled(value.utf8.elementsEqual(item.original.utf8))
            }
        }.padding(24).frame(width: 540).disabled(busy).interactiveDismissDisabled(busy)
        .onChange(of: index, initial: true) { _,_ in value = item.original; error = "" }
        .sheet(isPresented:$confirm) {
            ConfirmWrite(profile:profile,summary:"Update key · \(row.name)",action:save)
        }
    }
}

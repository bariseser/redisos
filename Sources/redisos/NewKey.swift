import SwiftUI

enum KeyKind: String, CaseIterable {
    case string = "String", hash = "Hash", list = "List", set = "Set", sorted = "Sorted Set", stream = "Stream"
}

struct KeyDraft {
    var name = ""
    var kind = KeyKind.string
    var field = ""
    var score = "0"
    var value = ""
    var ttl = ""

    func command() throws -> [String] {
        guard !name.isEmpty else { throw Failure("Enter a key name.") }
        if !ttl.isEmpty {
            guard let seconds = Int32(ttl), seconds > 0, String(seconds) == ttl else {
                throw Failure("TTL must be a whole number between 1 and 2147483647 seconds.")
            }
        }
        let operation: String
        let args: [String]
        switch kind {
        case .string:
            return ["SET", name, value, "NX"] + (ttl.isEmpty ? [] : ["EX", ttl])
        case .hash, .stream:
            guard !field.isEmpty else { throw Failure("Enter a field name.") }
            operation = kind == .hash ? "HSET" : "XADD"
            args = (kind == .stream ? ["*"] : []) + [field, value]
        case .list: operation = "RPUSH"; args = [value]
        case .set: operation = "SADD"; args = [value]
        case .sorted:
            guard let n = Double(score), n.isFinite else { throw Failure("Enter a finite numeric score.") }
            operation = "ZADD"; args = [String(n), value]
        }
        // Check existence and create the first member in the same Redis operation.
        let script = """
        if redis.call('EXISTS', KEYS[1]) == 1 then return false end
        redis.call('\(operation)', KEYS[1], unpack(ARGV, 2))
        if ARGV[1] ~= '' then redis.call('EXPIRE', KEYS[1], ARGV[1]) end
        return 1
        """
        return ["EVAL", script, "1", name, ttl] + args
    }

    func create(on nodes: [Server]) async throws -> Entry {
        let parts = try command()
        guard var target = nodes.first else { throw Failure("No connected server.") }
        let args = Array(parts.dropFirst())
        let response: Reply
        do {
            response = try await target.call(parts[0], args: args)
        } catch let error as Failure {
            let tokens = error.localizedDescription.split(separator: " ")
            guard tokens.count == 3, tokens[0] == "MOVED",
                  let owner = nodes.first(where: { $0.name == tokens[2] }) else { throw error }
            target = owner
            response = try await owner.call(parts[0], args: args)
        }
        if case .missing = response { throw Failure("This key already exists. Choose a different name.") }
        guard response.text == (kind == .string ? "OK" : "1") else { throw Failure("Unexpected Redis response. Refresh to verify the key.") }
        return Entry(server: target, key: Data(name.utf8))
    }
}

struct NewKey: View {
    let profile: Profile
    let nodes: [Server]
    let created: (Entry) -> Void
    @Environment(\.dismiss) var dismiss
    @LocalState var draft = KeyDraft()
    @LocalState var busy = false
    @LocalState var error = ""
    @LocalState var confirm = false

    func save() {
        guard !busy else { return }
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                let entry = try await draft.create(on: nodes)
                created(entry)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("New Key").font(.title2.bold())
                Spacer()
                profile.badge
            }
            Text("\(profile.name) · \(profile.server.name)\(nodes.first?.databaseSuffix ?? "")").foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow { Text("Key"); TextField("user:123", text: $draft.name) }
                GridRow {
                    Text("Type")
                    Picker("Type", selection: $draft.kind) {
                        ForEach(KeyKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
                if draft.kind == .hash || draft.kind == .stream {
                    GridRow { Text("Field"); TextField("Field name", text: $draft.field) }
                }
                if draft.kind == .sorted {
                    GridRow { Text("Score"); TextField("Score", text: $draft.score) }
                }
                GridRow { Text("TTL"); TextField("Seconds · leave empty for no expiration", text: $draft.ttl) }
            }.textFieldStyle(.roundedBorder)
            Text(draft.kind == .string ? "Value" : "Initial value").font(.headline)
            TextEditor(text: $draft.value).font(.body.monospaced()).frame(height: 110)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.secondary.opacity(0.4)))
            if !error.isEmpty { ErrorBanner(message: error) }
            HStack {
                Text("Existing keys are never overwritten.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create Key") {
                    do { _ = try draft.command() }
                    catch { self.error = error.localizedDescription; return }
                    if profile.environment == nil || profile.environment == .prod { confirm = true }
                    else { save() }
                }.buttonStyle(.borderedProminent).disabled(draft.name.isEmpty)
            }
        }.padding(24).frame(width: 510).disabled(busy).interactiveDismissDisabled(busy)
        .sheet(isPresented:$confirm) {
            ConfirmWrite(profile:profile,summary:"Create key · \(draft.name)",action:save)
        }
    }
}

import SwiftUI

struct SSHSettings: View {
    @EnvironmentObject var profiles: Profiles
    @LocalState var selection: UUID?
    @LocalState var draft = SSHProfile()
    @LocalState var secret = ""
    @LocalState var remember = false
    @LocalState var error = ""
    @LocalState var result = ""
    @LocalState var testing: Task<Void, Never>?
    @LocalState var confirm = false

    func reset() {
        testing?.cancel()
        testing = nil
        error = ""
        result = ""
    }

    func load(_ id: UUID?) {
        reset()
        draft = profiles.jumps.first { $0.id == id } ?? SSHProfile()
        secret = ""
        remember = false
    }

    func save() {
        reset()
        do {
            _ = try draft.arguments()
            guard !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Failure("Enter a profile name.")
            }
            var next = profiles.jumps
            let old = next.first { $0.id == draft.id }
            if draft.auth != .config && !secret.isEmpty {
                try draft.store(remember ? secret : nil)
                profiles.sessionSecrets[draft.account] = remember ? nil : secret
            }
            if let old, old.account != draft.account {
                if old.auth != .config { try old.store(nil) }
                profiles.sessionSecrets[old.account] = nil
            }
            if let index = next.firstIndex(where: { $0.id == draft.id }) { next[index] = draft }
            else { next.append(draft) }
            try profiles.updateJumps(next)
            selection = draft.id
            secret = ""
            result = "Profile saved"
        } catch { self.error = error.localizedDescription }
    }

    func remove() {
        guard let old = profiles.jumps.first(where: { $0.id == selection }) else { return }
        do {
            guard !profiles.saved.contains(where: { $0.sshID == old.id }) else {
                throw Failure("This profile is in use. Change the SSH tunnel on saved connections first.")
            }
            if old.auth != .config { try old.store(nil) }
            profiles.sessionSecrets[old.account] = nil
            try profiles.updateJumps(profiles.jumps.filter { $0.id != old.id })
            selection = nil
        } catch { self.error = error.localizedDescription }
    }

    func test() {
        reset()
        let session = SSHTunnel(draft, secret: secret.isEmpty ? profiles.sessionSecrets[draft.account] : secret)
        testing = Task {
            defer {
                Task { await session.shutdown() }
                if !Task.isCancelled { testing = nil }
            }
            do {
                try await session.connect()
                if !Task.isCancelled { result = "SSH connection successful" }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack {
                List(profiles.jumps, selection: $selection) { jump in
                    Label(jump.name, systemImage: "server.rack").tag(jump.id)
                }
                HStack {
                    Button("New", systemImage: "plus") { selection = nil; load(nil) }
                    Spacer()
                    Button("Delete", systemImage: "minus") { confirm = true }.disabled(selection == nil)
                }.padding(10)
            }.frame(width: 195)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Text("SSH Profiles").font(.title2.bold())
                Form {
                    TextField("Profile name", text: $draft.name)
                    TextField("Host or SSH alias", text: $draft.host)
                    TextField("Username", text: $draft.user, prompt: Text("SSH config default"))
                    TextField("Port", text: $draft.port, prompt: Text("SSH config or 22"))
                    Picker("Authentication", selection: $draft.auth) {
                        ForEach(SSHAuth.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if draft.auth == .key {
                        HStack {
                            TextField("Private key", text: $draft.key)
                            Button("Browse…") {
                                let panel = NSOpenPanel()
                                panel.showsHiddenFiles = true
                                panel.canChooseDirectories = false
                                if panel.runModal() == .OK, let url = panel.url { draft.key = url.path }
                            }
                        }
                    }
                    if draft.auth != .config {
                        SecureField(draft.auth == .key ? "Passphrase" : "Password", text: $secret,
                                    prompt: Text("Leave blank to reuse saved credential"))
                        Toggle("Save new credential in Keychain", isOn: $remember)
                        Text("Otherwise, new credentials are kept only until redisos quits.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Use a verified host from known_hosts. SSH aliases and ProxyJump follow ~/.ssh/config.")
                    .font(.callout).foregroundStyle(.secondary)
                if !error.isEmpty { ScrollView { ErrorBanner(message: error) }.frame(maxHeight: 100) }
                if !result.isEmpty { Label(result, systemImage: "checkmark.circle").foregroundStyle(.green) }
                Spacer()
                HStack {
                    Button("Test SSH Connection", action: test).disabled(testing != nil)
                    if testing != nil { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Save Profile", action: save).buttonStyle(.borderedProminent)
                }
            }.padding(20)
        }.frame(width: 710, height: 510)
        .onChange(of: selection) { _,id in load(id) }
        .onChange(of: draft) { _,_ in reset() }
        .onChange(of: secret) { _,_ in reset() }
        .onChange(of: draft.account) { _,_ in secret = "" }
        .onDisappear { reset(); secret = "" }
        .alert("Delete SSH profile?", isPresented: $confirm) {
            Button("Delete", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        }
    }
}

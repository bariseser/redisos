import Foundation
import Security
import AppKit

enum SSHAuth: String, Codable, CaseIterable {
    case config = "SSH Config / Agent", key = "Private Key", password = "Password"
}

struct SSHProfile: Identifiable, Codable, Hashable {
    var id = UUID()
    var name = ""
    var host = ""
    var user = ""
    var port = ""
    var auth = SSHAuth.config
    var key = ""

    static func validHost(_ value: String) -> Bool {
        !value.isEmpty && !value.hasPrefix("-") && value.utf8.count <= 255 &&
        value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_:".contains($0)) }
    }

    func arguments() throws -> [String] {
        guard Self.validHost(host), !user.hasPrefix("-"),
              user.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) else {
            throw Failure("Enter a valid SSH hostname or config alias and optional username.")
        }
        var args = ["-N", "-M", "-o", "ControlPersist=no", "-o", "ForkAfterAuthentication=no",
                    "-o", "StrictHostKeyChecking=yes", "-o", "ClearAllForwardings=yes",
                    "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15",
                    "-o", "ServerAliveCountMax=2", "-o", "NumberOfPasswordPrompts=1",
                    "-o", "ForwardAgent=no", "-o", "PermitLocalCommand=no"]
        if !port.isEmpty {
            guard let p = UInt16(port), p > 0 else { throw Failure("Invalid SSH port.") }
            args += ["-p", String(p)]
        }
        if !user.isEmpty { args += ["-l", user] }
        switch auth {
        case .config: args += ["-o", "BatchMode=yes", "-o", "UseKeychain=yes"]
        case .key:
            let path = (key as NSString).expandingTildeInPath
            guard path.hasPrefix("/"), !path.contains("%"), !path.contains("\n"),
                  FileManager.default.isReadableFile(atPath: path) else {
                throw Failure("Choose a readable private key.")
            }
            args += ["-i", path, "-o", "IdentitiesOnly=yes", "-o", "PreferredAuthentications=publickey",
                     "-o", "UseKeychain=yes"]
        case .password: args += ["-o", "PreferredAuthentications=password", "-o", "PubkeyAuthentication=no"]
        }
        return args
    }

    // Bind credentials to both the profile and its destination.
    var account: String { [id.uuidString,host,user,port,auth.rawValue,key].joined(separator: "|") }
    var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"local.redora.mac.ssh",
         kSecAttrAccount as String:account]
    }

    func store(_ secret: String?) throws {
        var status: OSStatus
        if let secret {
            let value = [kSecValueData as String:Data(secret.utf8)]
            status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(value) { _,new in new } as CFDictionary, nil)
            }
        } else {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        }
        guard status == errSecSuccess else { throw Failure("Could not update Keychain (\(status)).") }
    }

    func secret() throws -> String? {
        if auth == .config { return nil }
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure("Keychain access failed.") }
        return String(data: data, encoding: .utf8)
    }
}

private final class SSHMaster {
    let process = Process()
    let directory = "/tmp/redisos-" + UUID().uuidString
    var socket: String { directory + "/control" }
    private let lock = NSLock()
    var fifo: Int32 = -1
    var observer: NSObjectProtocol?
    let errors = Pipe()

    func start(_ profile: SSHProfile, credential: String?) throws {
        var args = try profile.arguments()
        guard mkdir(directory, 0o700) == 0 else { throw Failure("Cannot create private SSH directory.") }
        var env = ProcessInfo.processInfo.environment
        env["SSH_ASKPASS_REQUIRE"] = "never"
        if let credential, !credential.isEmpty {
            guard credential.utf8.count < 1024, !credential.contains("\n") else { throw Failure("Invalid SSH credential.") }
            // Only the prompt filter is a file. The secret stays in a private kernel pipe.
            let path = directory + "/prompt"
            let channel = directory + "/input"
            let prompt = profile.auth == .password ? "assword" : "assphrase"
            let script = """
            #!/bin/sh
            case "$1" in
              *\(prompt)*) IFS= read -r answer < '\(channel)' && printf '%s\\n' "$answer" ;;
              *) exit 1 ;;
            esac
            """
            try script.write(toFile: path, atomically: false, encoding: .utf8)
            guard chmod(path, 0o700) == 0, mkfifo(channel, 0o600) == 0 else { throw Failure("SSH prompt setup failed.") }
            fifo = open(channel, O_RDWR | O_NONBLOCK | O_CLOEXEC)
            let bytes = Array((credential + "\n").utf8)
            guard fifo >= 0, write(fifo, bytes, bytes.count) == bytes.count else { throw Failure("SSH prompt unavailable.") }
            env["SSH_ASKPASS"] = path
            env["SSH_ASKPASS_REQUIRE"] = "force"
            args += ["-o", "BatchMode=no"]
        } else { args += ["-o", "BatchMode=yes"] }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.environment = env
        process.arguments = args + ["-S", socket, "--", profile.host]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        observer = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
            object: nil, queue: nil) { [weak self] _ in self?.stop() }
    }

    func clearPrompt() {
        lock.lock()
        defer { lock.unlock() }
        guard fifo >= 0 else { return }
        close(fifo)
        fifo = -1
        unlink(directory + "/input")
        unlink(directory + "/prompt")
    }

    func stop() {
        clearPrompt()
        lock.lock()
        defer { lock.unlock() }
        if process.isRunning { process.terminate() }
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        if FileManager.default.fileExists(atPath: directory) {
            for file in ["control","prompt","input"] { unlink(directory + "/" + file) }
            rmdir(directory)
        }
    }
    deinit { stop() }
}

actor SSHTunnel: Hashable {
    nonisolated static func == (a: SSHTunnel, b: SSHTunnel) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    let profile: SSHProfile
    private var master: SSHMaster?
    private var ports = [String:UInt16]()
    private var closed = false

    private let memorySecret: String?
    init(_ profile: SSHProfile, secret: String? = nil) { self.profile = profile; memorySecret = secret }

    func connect() async throws {
        if closed { throw Failure("SSH session closed.") }
        if master?.process.isRunning != true {
            ports.removeAll()
            let session = SSHMaster()
            try session.start(profile, credential: memorySecret ?? profile.secret())
            master = session
        }
        guard let session = master else { throw Failure("SSH session unavailable.") }
        for _ in 0..<300 {
            try Task.checkCancellation()
            guard !closed, session === master else { throw Failure("SSH session closed.") }
            if !session.process.isRunning {
                let data = session.errors.fileHandleForReading.readDataToEndOfFile()
                let detail = String(decoding: data.suffix(600), as: UTF8.self)
                throw Failure(detail.isEmpty ? "SSH connection failed." : detail)
            }
            if FileManager.default.fileExists(atPath: session.socket) {
                session.clearPrompt()
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        session.stop()
        throw Failure("SSH connection timed out.")
    }

    func forward(host: String, port: UInt16) async throws -> UInt16 {
        guard SSHProfile.validHost(host), port > 0 else { throw Failure("Invalid SSH forwarding target.") }
        try await connect()
        guard let master, master.process.isRunning else { throw Failure("SSH disconnected.") }
        let target = (host.contains(":") ? "[\(host)]" : host) + ":\(port)"
        if let existing = ports[target] { return existing }
        for _ in 0..<6 {
            let local = UInt16.random(in: 49152...65535)
            let command = Process()
            command.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            command.arguments = ["-F","/dev/null","-S",master.socket,"-O","forward",
                                 "-L","127.0.0.1:\(local):\(target)","--","localhost"]
            command.standardInput = FileHandle.nullDevice
            command.standardError = FileHandle.nullDevice
            command.standardOutput = FileHandle.nullDevice
            try command.run()
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [weak command] in
                if let command, command.isRunning { command.terminate() }
            }
            command.waitUntilExit()
            if command.terminationStatus == 0 {
                ports[target] = local
                return local
            }
        }
        throw Failure("SSH could not forward \(target). Check the bastion forwarding policy.")
    }

    func shutdown() {
        closed = true
        master?.stop()
        master = nil
        ports.removeAll()
    }
}

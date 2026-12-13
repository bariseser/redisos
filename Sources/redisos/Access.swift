import SwiftUI
import Security

struct Options: Codable, Hashable {
    var username = ""
    var credential: UUID?
    var readOnly = false
    var group = ""
    var sentinel = ""
    var identity = ""
    var idle = 0
}

enum Vault {
    static func query(_ id: UUID) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"local.redora.redis",
         kSecAttrAccount as String:id.uuidString]
    }
    static func add(_ password: String, id: UUID) throws {
        var q = query(id)
        q[kSecValueData as String] = Data(password.utf8)
        guard SecItemAdd(q as CFDictionary,nil) == errSecSuccess else { throw Failure("Cannot save password in Keychain.") }
    }
    static func read(_ id: UUID) throws -> String {
        var q = query(id)
        q[kSecReturnData as String] = true
        var data: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &data) == errSecSuccess,
              let bytes = data as? Data, let password = String(data:bytes,encoding:.utf8) else {
            throw Failure("Redis password unavailable. Edit the connection.")
        }
        return password
    }
    static func delete(_ id: UUID) { SecItemDelete(query(id) as CFDictionary) }

    static func identity(_ label: String) throws -> sec_identity_t? {
        if label.isEmpty { return nil }
        let query: [String:Any] = [kSecClass as String:kSecClassIdentity,kSecAttrLabel as String:label,
                                   kSecReturnRef as String:true]
        var ref: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary,&ref) == errSecSuccess, let ref,
              let identity = sec_identity_create(ref as! SecIdentity) else {
            throw Failure("TLS client identity not found in Keychain.")
        }
        return identity
    }
}

enum Policy {
    static let reads = Set("GET MGET STRLEN GETRANGE EXISTS TYPE TTL PTTL DBSIZE INFO PING TIME SCAN HGET HMGET HGETALL HKEYS HVALS HLEN HSCAN HEXISTS LRANGE LLEN LINDEX SMEMBERS SCARD SISMEMBER SSCAN ZRANGE ZSCORE ZCARD ZSCAN ZRANK XLEN XRANGE XREVRANGE XINFO XPENDING DUMP".split(separator:" ").map(String.init))
    static let subcommands = ["OBJECT":["IDLETIME","ENCODING"],"CLIENT":["LIST","ID","INFO"],"SLOWLOG":["GET","LEN"],"CLUSTER":["SLOTS","INFO","NODES","KEYSLOT"],"MEMORY":["USAGE","STATS"],"PUBSUB":["CHANNELS","NUMSUB","NUMPAT"],"SENTINEL":["GET-MASTER-ADDR-BY-NAME"]]
    static let writes = Set("SET SETNX INCR DECR INCRBY HSET HDEL LPUSH RPUSH SADD SREM ZADD ZREM DEL UNLINK EXPIRE PERSIST PUBLISH XADD XACK XCLAIM XTRIM XGROUP EVAL RESTORE RENAMENX COPY".split(separator:" ").map(String.init))
    static func writing(_ cmd: String, _ first: String?, readOnly: Bool) throws -> Bool {
        if reads.contains(cmd) || subcommands[cmd]?.contains(first?.uppercased() ?? "") == true { return false }
        guard writes.contains(cmd) else { throw Failure("This command is blocked or unsupported.") }
        guard !readOnly else { throw Failure("Read-only connection. Writes are disabled.") }
        return true
    }
}

final class Access: Hashable, @unchecked Sendable {
    static func == (a:Access,b:Access) -> Bool { a === b }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
    let options: Options
    let password: String?
    let label: String
    let identity: sec_identity_t?
    init(_ options: Options, password: String?, label: String) throws {
        self.options = options
        self.password = password
        self.label = label
        self.identity = try Vault.identity(options.identity)
    }
    var auth: Data? {
        guard let password else { return nil }
        let args = ["AUTH"] + (options.username.isEmpty ? [] : [options.username]) + [password]
        return RESP.command(args.map { Data($0.utf8) })
    }
}

actor Audit {
    static let shared = Audit()
    func log(_ target: String, _ command: String) {
        let defaults = UserDefaults.standard
        let line = Date().formatted() + "   " + target + "   " + command
        let entries = defaults.stringArray(forKey:"writeLog") ?? []
        defaults.set([line] + entries.prefix(199), forKey:"writeLog")
    }
}

extension Profile {
    var config: Options { options ?? Options(readOnly: environment == .prod) }
}

extension Profiles {
    func endpoint(_ profile: Profile, password: String? = nil) throws -> Server {
        var node = try routed(profile.server, via: profile.sshID)
        let config = profile.config
        let value = try password ?? config.credential.map { id in try passwords[id] ?? Vault.read(id) }
        guard config.username.isEmpty || value != nil else { throw Failure("Enter the Redis password.") }
        guard config.identity.isEmpty || node.tls else { throw Failure("Enable TLS to use a client identity.") }
        node.access = try Access(config,password:value,label:profile.name)
        return node
    }
}

struct ConfirmWrite: View {
    let profile: Profile
    let summary: String
    let action: () -> Void
    @Environment(\.dismiss) var dismiss
    @LocalState var input = ""
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack { Text("Confirm changes").font(.title2.bold()); Spacer(); profile.badge }
            Text(summary).lineLimit(5)
            Text(profile.server.name).font(.body.monospaced())
            Text("Type “\(profile.name)” to continue.")
            TextField("Connection name",text:$input)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Confirm", role:.destructive) { dismiss(); action() }.disabled(input != profile.name)
            }
        }.padding(24).frame(width:440)
    }
}

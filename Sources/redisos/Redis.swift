import Foundation
import Network

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Reply {
    case value(Data), list([Reply]), missing
    var data: Data? { if case let .value(d) = self { return d }; return nil }
    var items: [Reply] { if case let .list(a) = self { return a }; return [] }
    var text: String {
        switch self {
        case .value(let d): return String(data: d, encoding: .utf8) ?? "base64: " + d.base64EncodedString()
        case .list(let a): return a.map(\.text).joined(separator: "\n")
        case .missing: return "—"
        }
    }
}

struct RESP {
    enum Partial: Error { case incomplete }
    var bytes: Data
    var index = 0
    static func command(_ parts: [Data]) -> Data {
        var d = Data("*\(parts.count)\r\n".utf8)
        for p in parts {
            d.append(contentsOf: "$\(p.count)\r\n".utf8)
            d.append(p)
            d.append(contentsOf: [13,10])
        }
        return d
    }
    mutating func parse(_ depth: Int = 0) throws -> Reply {
        guard depth < 16 else { throw Failure("Response nesting limit exceeded.") }
        guard index < bytes.count, let end = bytes[index...].firstIndex(of: 13),
              end + 1 < bytes.count else { throw Partial.incomplete }
        guard end > index, bytes[end+1] == 10 else { throw Failure("Invalid RESP response") }
        let kind = bytes[index]
        let line = bytes.subdata(in: index+1..<end)
        index = end + 2
        let s = String(decoding: line, as: UTF8.self)
        switch kind {
        case 45: throw Failure(s)
        case 43,58: return .value(line)
        case 36,42:
            guard let n = Int(s), n >= -1, n <= 8_388_608 else { throw Failure("Invalid response size or response exceeds 8 MB.") }
            if n == -1 { return .missing }
            if kind == 42 {
                guard n <= 100_000 else { throw Failure("Too many fields") }
                var fields = [Reply]()
                for _ in 0..<n { fields.append(try parse(depth+1)) }
                return .list(fields)
            }
            guard index+n+2 <= bytes.count else { throw Partial.incomplete }
            guard bytes[index+n] == 13, bytes[index+n+1] == 10 else { throw Failure("Invalid data") }
            defer { index += n+2 }
            return .value(bytes.subdata(in: index..<index+n))
        default: throw Failure("Expected a RESP2 response.")
        }
    }
}

// All callbacks, including the deadline, run on the same serial queue.
private final class Request: @unchecked Sendable {
    let queue = DispatchQueue(label: "redisos.request")
    let connection: NWConnection
    var setup = [Data]()
    var buffer = Data()
    var expected = 1
    var frames = ReplyBuffer()
    var acknowledged = false
    var result: CheckedContinuation<Reply, Error>?
    init(_ host: String, _ port: NWEndpoint.Port, _ tls: Bool, original: String, access: Access?) {

        let options = NWProtocolTLS.Options()
        if tls { sec_protocol_options_set_tls_server_name(options.securityProtocolOptions, original) }
        if let identity = access?.identity { sec_protocol_options_set_local_identity(options.securityProtocolOptions,identity) }
        let params = NWParameters(tls: tls ? options : nil, tcp: NWProtocolTCP.Options())
        connection = NWConnection(host: .init(host), port: port, using: params)
    }
    func finish(_ response: Result<Reply, Error>) {
        guard let result else { return }
        self.result = nil
        buffer = Data()
        connection.cancel()
        result.resume(with: response)
    }
    func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262144) { data, _, closed, error in
            guard self.result != nil else { return }
            if let error { self.finish(.failure(error)); return }
            if let data { self.buffer.append(data) }
            var parser = RESP(bytes: self.buffer)
            do {
                guard self.buffer.count <= 8_388_608 else { throw Failure("Response exceeds 8 MB.") }
                if self.expected == 1 { self.finish(.success(try parser.parse())) }
                else { self.finish(.success(.list(try (0..<self.expected).map { _ in try parser.parse() }))) }
            } catch RESP.Partial.incomplete {
                if closed { self.finish(.failure(Failure("Connection closed."))) }
                else { self.receive() }
            } catch { self.finish(.failure(error)) }
        }
    }
    func send(_ data: Data, completion: @escaping @Sendable (Error?) -> Void) {
        let transmit: @Sendable () -> Void = {
            self.connection.send(content:data,completion:.contentProcessed { completion($0) })
        }
        guard !setup.isEmpty else { transmit(); return }
        let step = setup.removeFirst()
        connection.send(content:step,completion:.contentProcessed { error in
            if let error { completion(error); return }
            self.connection.receive(minimumIncompleteLength:5,maximumLength:4096) { response,_,_,error in
                if let error { completion(error); return }
                guard response == Data("+OK\r\n".utf8) else {
                    let reason = response.map { String(decoding:$0,as:UTF8.self) } ?? "Connection closed."
                    completion(Failure("Redis session setup failed. " + reason))
                    return
                }
                self.send(data, completion:completion)
            }
        })
    }
    func run(_ data: Data) async throws -> Reply {
        try await withCheckedThrowingContinuation { continuation in
            result = continuation
            connection.start(queue: queue)
            send(data, completion: { error in
                if let error { self.finish(.failure(error)) }
                else if self.result != nil { self.receive() }
            })
            queue.asyncAfter(deadline: .now()+6) { [weak self] in self?.finish(.failure(Failure("Connection timed out."))) }
        }
    }
}

struct Server: Hashable {
    let host: String
    let port: UInt16
    let tls: Bool
    var tunnel: SSHTunnel? = nil
    var access: Access? = nil
    var database: Int? = 0 // nil for Redis Cluster, including single-primary clusters
    var name: String { "\(host):\(port)" }
    func call(_ cmd: String, prefix: [String] = [], key: Data? = nil, args: [String] = []) async throws -> Reply {
        var parts = ([cmd] + prefix).map { Data($0.utf8) }
        if let key { parts.append(key) }
        parts += args.map { Data($0.utf8) }
        return try await execute(parts)
    }
    func execute(_ parts: [Data]) async throws -> Reply {
        guard let p = NWEndpoint.Port(rawValue:port), port > 0, let command = parts.first else { throw Failure("Invalid request") }
        let cmd = String(decoding:command,as:UTF8.self).uppercased()
        let first = Policy.subcommands[cmd] == nil ? nil : parts.dropFirst().first.map {String(decoding:$0,as:UTF8.self)}
        let write = try Policy.writing(cmd, first, readOnly: access?.options.readOnly == true)
        let request = try await transport(p)
        let result = try await request.run(RESP.command(parts))
        if write { await Audit.shared.log((access?.label ?? name) + databaseSuffix, cmd) }
        return result
    }
    private func transport(_ p: NWEndpoint.Port) async throws -> Request {
        var destination = (host, p)
        if let tunnel {
            let local = try await tunnel.forward(host: host, port: port)
            guard let endpoint = NWEndpoint.Port(rawValue: local) else { throw Failure("SSH port unavailable.") }
            destination = ("127.0.0.1", endpoint)
        }
        try Task.checkCancellation()
        let request = Request(destination.0, destination.1, tls, original: host, access: access)
        request.setup = setupCommands
        return request
    }
    func subscribe(_ channel: String, pattern: Bool = false) async throws -> AsyncThrowingStream<Reply,Error> {
        guard let p = NWEndpoint.Port(rawValue: port), port > 0 else { throw Failure("Invalid port.") }
        let request = try await transport(p)
        return request.listen(RESP.command([Data((pattern ? "PSUBSCRIBE" : "SUBSCRIBE").utf8), Data(channel.utf8)]))
    }
    func discover() async throws -> [Server] {
        if let service = access?.options.sentinel, !service.isEmpty {
            let pair = try await call("SENTINEL",args:["get-master-addr-by-name",service]).items
            guard pair.count == 2, let number = UInt16(pair[1].text) else { throw Failure("Sentinel master unavailable.") }
            let master = Server(host:pair[0].text,port:number,tls:tls,tunnel:tunnel,access:access)
            _ = try await master.call("PING")
            return [master]
        }
        let info = try await call("INFO", args: ["cluster"]).text
        guard info.contains("cluster_enabled:1") else { return [self] }
        let slots = try await call("CLUSTER", args: ["SLOTS"]).items
        return try primaries(slots)
    }

    func primaries(_ slots: [Reply]) throws -> [Server] {
        var nodes = [Server]()
        for slot in slots {
            guard slot.items.count >= 3 else { throw Failure("Missing slot information.") }
            let master = slot.items[2].items
            guard master.count >= 2, let number = UInt16(master[1].text) else { throw Failure("Missing node information.") }
            let ip = master[0].data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let node = Server(host: ip.isEmpty ? host : ip, port: number, tls: tls, tunnel: tunnel, access: access, database: nil)
            if !nodes.contains(node) { nodes.append(node) }
        }
        guard !nodes.isEmpty else { throw Failure("No active primary found.") }
        return nodes
    }
}

extension Server {
    static func seed(_ address: String, port: String, tls: Bool) throws -> Server {
        let raw = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicit = raw.contains("://")
        guard let url = URLComponents(string: explicit ? raw : "redis://" + raw),
              let scheme = url.scheme?.lowercased(), ["redis","rediss"].contains(scheme),
              let host = url.host, !host.isEmpty, !host.contains(" "),
              url.query == nil, url.fragment == nil, ["","/","/0"].contains(url.path)
        else { throw Failure("Check the Redis address. Use the sidebar to select a database.") }
        guard url.user == nil, url.password == nil else {
            throw Failure("Use the separate ACL username and password fields.")
        }
        guard let number = url.port ?? Int(port), let p = UInt16(exactly: number), p > 0 else {
            throw Failure("Enter a port between 1 and 65535.")
        }
        if explicit && scheme == "redis" && tls {
            throw Failure("Use rediss:// or turn off TLS.")
        }
        return Server(host: host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
                      port: p, tls: tls || scheme == "rediss")
    }
}

struct ReplyBuffer {
    private var pending = Data()
    mutating func append(_ bytes: Data) throws -> [Reply] {
        pending.append(bytes)
        var parser = RESP(bytes: pending)
        var replies = [Reply]()
        var consumed = 0
        while parser.index < pending.count {
            do {
                let response = try parser.parse()
                guard parser.index - consumed <= 8_388_608 else { throw Failure("Message exceeds 8 MB.") }
                replies.append(response)
                consumed = parser.index
            } catch RESP.Partial.incomplete { break }
        }
        if consumed > 0 { pending = Data(pending.dropFirst(consumed)) }
        guard pending.count <= 8_388_608 else { throw Failure("Message exceeds 8 MB.") }
        return replies
    }
}

private extension Request {
    func listen(_ command: Data) -> AsyncThrowingStream<Reply,Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingOldest(256)) { stream in
            stream.onTermination = { [weak self] _ in self?.connection.cancel() }
            connection.start(queue: queue)
            send(command, completion: { error in
                if let error { stream.finish(throwing: error); return }
                self.readEvents(stream)
            })
            queue.asyncAfter(deadline: .now()+6) { [weak self] in
                if let self, !self.acknowledged {
                    stream.finish(throwing: Failure("Subscription timed out."))
                }
            }
        }
    }

    func readEvents(_ stream: AsyncThrowingStream<Reply,Error>.Continuation) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, closed, error in
            do {
                if let error { throw error }
                if let data {
                    for reply in try self.frames.append(data) {
                        self.acknowledged = true
                        switch stream.yield(reply) {
                        case .terminated: return
                        case .dropped: throw Failure("Message buffer full. Subscription stopped.")
                        default: break
                        }
                    }
                }
                if closed { throw Failure("Subscription closed.") }
                self.readEvents(stream)
            } catch { stream.finish(throwing: error) }
        }
    }
}

extension Server {
    func measurements(_ entries:[Entry]) async throws -> [Reply] {
        guard let p = NWEndpoint.Port(rawValue:port), !entries.isEmpty else { return [] }
        let request = try await transport(p)
        var data = Data()
        for entry in entries {
            for command in [["MEMORY","USAGE"],["TYPE"],["TTL"]] {
                data.append(RESP.command(command.map(bytes)+[entry.key]))
            }
        }
        request.expected = entries.count*3
        return try await request.run(data).items
    }
}

import Foundation
import CryptoKit
import Testing
@testable import redisos

@Test func portableKeyRoundtrip() throws {
    let k = PortableKey(key:Data([0,3,5,255]),value:Data([1,2,3,4,254]),expires:2088000000000)
    for format in ["JSON","CSV","Redis"] {
        let encoded = try PortableKey.encode([k],format:format)
        let first = try #require(PortableKey.decode(encoded,format:format).first)
        #expect(first.key == k.key && first.value == k.value && first.expires == k.expires)
    }
    #expect(throws:Failure.self) { try PortableKey.decode(bytes("FLUSHALL"),format:"Redis") }
    let masked = try PortableKey.masked(bytes(#"{"users":[{"Password":"secret","id":3}]}"#),fields:["password"])
    #expect(!String(decoding:masked,as:UTF8.self).contains("secret"))
    #expect(throws:(any Error).self) { try PortableKey.masked(bytes("bad json"),fields:["password"]) }
}

@Test func collectionsAndHistory() throws {
    let command = SavedCommand(statement:"GET user:{{id}}")
    let line = try command.resolve("id=42")
    #expect(line == "GET user:42")
    #expect(throws:Failure.self) { try command.resolve("user=2") }
    let diff = Change(before:"a\n2",after:"a\n3").diff
    #expect(diff == "− 2\n+ 3")
    let entry = Reply.list([.value(bytes("1")),.value(bytes("123456789")),.value(bytes("4800")),.list([.value(bytes("get"))]),.value(bytes("127.0.0.1:4411"))])
    let slow = try #require(SlowEvent(entry,node:"test"))
    #expect(slow.ms == 4.8 && slow.client == "127.0.0.1" && slow.command == "GET")
    let pages = Page.sections.flatMap{$0.1}
    #expect(Set(pages) == Set(Page.allCases))
}

@Test func trustedUpdate() throws {
    let signer = Curve25519.Signing.PrivateKey()
    let digest = Data(SHA256.hash(data:bytes("test")))
    let url = try #require(URL(string:"https://example.org/redisos.dmg"))
    let signature = try signer.signature(for:bytes("8\n"+url.absoluteString+"\n"+digest.base64EncodedString()))
    try Release(build:8,url:url,digest:digest,signature:signature).verify(key:signer.publicKey.rawRepresentation)
    #expect(throws:Failure.self) { try Release(build:9,url:url,digest:digest,signature:signature).verify(key:signer.publicKey.rawRepresentation) }
}

@Test func diagnosticsLocal() async throws {
    guard ProcessInfo.processInfo.environment["REDISOS_LOCAL_READ_TEST"] == "yes" else { return }
    let seed = Server(host:"127.0.0.1",port:6379,tls:false,access:try Access(Options(readOnly:true),password:nil,label:"local"))
    let nodes = try await seed.discover()
    for node in nodes {
        let report = try await RedisReport.fetch(node,previous:nil)
        #expect(!report.slots.isEmpty)
        #expect(report.cluster["cluster_state"] == "ok")
        print(node.name, report.count, report.slots, report.findings.count)
    }
    var scan = Scan(nodes)
    try await scan.next(pattern:"redora:demo:*",streams:false)
    let row = try #require(scan.rows.first)
    let preview = try await Preview.read(row)
    #expect(preview.raw != nil)
    let encoding = try await row.server.call("OBJECT",prefix:["ENCODING"],key:row.key)
    #expect(!encoding.text.isEmpty)
}

@Test @MainActor func isolatedWrites() async throws {
    guard let port = ProcessInfo.processInfo.environment["REDISOS_ISOLATED_PORT"].flatMap(UInt16.init) else { return }
    let seed = Server(host:"127.0.0.1",port:port,tls:false,access:try Access(Options(),password:"redora-fixture",label:"isolated"))
    let server = try seed.selecting(2)
    let profile = try Profile(name:"Fixture",address:"127.0.0.1",port:String(port),tls:false,environment:.local)
    let tools = DataTools(profile:profile,nodes:[server])
    let parts = try tools.generate(1)
    let set = try await server.execute(parts)
    #expect(set.text == "OK")
    let second = try await server.execute(parts)
    #expect(second.data == nil)
    let remaining = try await server.execute([bytes("TTL"),parts[1]])
    #expect((Int(remaining.text) ?? 0) > 0)
    let source = try await server.call("SET",args:["lock:test","new-token","NX"])
    #expect(source.text == "OK")
    let script = ["EVAL",AdvancedSearch.unlock,"1","lock:test"]
    let denied = try await server.call(script[0],args:Array(script.dropFirst())+["stale-token"])
    #expect(denied.text == "0")
    let kept = try await server.call("GET",args:["lock:test"])
    #expect(kept.text == "new-token")
    let ok = try await server.call(script[0],args:Array(script.dropFirst())+["new-token"])
    #expect(ok.text == "1")
    let missing = try await server.call("GET",args:["lock:test"])
    #expect(missing.data == nil)
}

import Testing
import Foundation
@testable import redisos

@Test func binaryRoundTrip() throws {
    let parts = [Data("GET".utf8),Data([0,13,10,255])]
    let bytes = RESP.command(parts)
    for i in 0..<bytes.count {
        var fragment = RESP(bytes: Data(bytes.prefix(i)))
        do {
            _ = try fragment.parse()
            Issue.record("Partial response accepted")
        } catch RESP.Partial.incomplete {}
    }
    var reply = RESP(bytes: bytes)
    let parsed = try reply.parse()
    #expect(parsed.items.compactMap(\.data) == parts)
}

@Test func stream() throws {
    var parser = RESP(bytes: Data("*1\r\n*2\r\n+1-0\r\n*2\r\n+price\r\n:15\r\n".utf8))
    let messages = try parser.parse().items
    #expect(Preview.pairs(messages[0].items[1].items) == "price   15")
}

@Test func redisError() {
    var parser = RESP(bytes: Data("-NOAUTH Authentication required\r\n".utf8))
    #expect(throws: Failure.self) { try parser.parse() }
}

@Test func seedAddress() throws {
    let secure = try Server.seed("rediss://example.com:6380/0", port:"6379", tls:false)
    #expect(secure == Server(host:"example.com",port:6380,tls:true))
    let local = try Server.seed("127.0.0.1", port:"6379", tls:false)
    #expect(local.name == "127.0.0.1:6379")
    #expect(throws: Failure.self) { try Server.seed("http://example.com",port:"6379",tls:false) }
}

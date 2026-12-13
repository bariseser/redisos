import Foundation
import Testing
@testable import redisos

@Test func databaseCounts() {
    let info = "# Keyspace\r\ndb0:keys=605,expires=0,avg_ttl=0\r\ndb2:keys=32,expires=1\r\ndb13:keys=120,expires=9\r\n"
    #expect(Keyspace.counts(info) == [0:605,2:32,13:120])
    #expect(Keyspace.counts("# Keyspace\r\n").isEmpty)
}

@Test func setupOrder() throws {
    let access = try Access(Options(username:"reader"),password:"test",label:"test")
    let seed = Server(host:"localhost",port:6379,tls:false,access:access)
    let selected = try seed.selecting(12)
    let auth = try #require(access.auth)
    #expect(selected.setupCommands == [auth,RESP.command(["SELECT","12"].map(bytes))])
    #expect(seed.setupCommands == [auth])
    let slot = Reply.list([.missing,.missing,.list([.value(bytes("localhost")),.value(bytes("6379"))])])
    let cluster = try #require(seed.primaries([slot]).first)
    #expect(cluster.database == nil)
    #expect(cluster.setupCommands == [auth])
    #expect(throws: Failure.self) { try cluster.selecting(1) }
}

@Test func standaloneSelection() async throws {
    guard let raw = ProcessInfo.processInfo.environment["REDISOS_TEST_STANDALONE_PORT"], let port = UInt16(raw) else { return }
    let node = Server(host:"127.0.0.1",port:port,tls:false,
                      access:try Access(Options(readOnly:true), password:"redora-fixture",label:"fixture"))
    let discovered = try await node.discover()
    #expect(discovered.first?.database == 0)
    let two = try node.selecting(2)
    let value = try await two.call("GET",args:["shared"])
    #expect(value.text == "two")
    let first = try await node.call("GET",args:["shared"])
    #expect(first.text == "zero")
    var scan = Scan([two])
    try await scan.next(pattern:"",streams:false)
    #expect(scan.rows.count == 2)
    let details = try await two.measurements(scan.rows)
    #expect(details.count == 6)
    let keyspace = try await node.call("INFO",args:["keyspace"])
    #expect(Keyspace.counts(keyspace.text) == [0:1,2:2])
    let invalid = try node.selecting(99)
    do {
        _ = try await invalid.call("GET",args:["shared"])
        Issue.record("Unexpected fallback to DB 0")
    } catch { #expect(error.localizedDescription.contains("session setup failed")) }
}

import Testing
import Foundation
@testable import redisos

@Test func policyChecks() throws {
    for command in Policy.writes.union(["FLUSHDB","FLUSHALL","CONFIG","SCRIPT","FUNCTION","GETDEL","EVALSHA"]) {
        #expect(throws: Failure.self) { try Policy.writing(command,nil,readOnly:true) }
    }
    for command in ["FLUSHDB","FLUSHALL","EVAL","RESTORE","AUTH","SHUTDOWN"] {
        #expect(throws: Failure.self) { try ConsoleCommand.parse(command) }
    }
    #expect(throws: Failure.self) { try Policy.writing("CLIENT","KILL",readOnly:true) }
    #expect(throws: Failure.self) { try Policy.writing("SLOWLOG","RESET",readOnly:true) }
    let read = try Policy.writing("MEMORY","usage",readOnly:true)
    #expect(!read)
    let settings = try Profile(name:"Live",address:"localhost",port:"6379",tls:false,environment:.prod)
    #expect(settings.config.readOnly)
}

@Test func denyBeforeNetwork() async throws {
    var server = Server(host:"invalid.invalid",port:0,tls:false)
    server = Server(host:server.host,port:6379,tls:false,access:try Access(Options(readOnly:true),password:nil,label:"test"))
    for cmd in ["PUBLISH","XTRIM","SET","DEL","EVAL","XGROUP","XACK","XCLAIM","RESTORE"] {
        do {
            _ = try await server.call(cmd)
            Issue.record("Expected denial.")
        } catch { #expect(error.localizedDescription.contains("Read-only")) }
    }
}

@Test func tools() throws {
    let parts = try ConsoleCommand.parse("set name 'first last' \"\"")
    #expect(parts == ["SET","name","first last",""])
    #expect(throws:Failure.self) { try ConsoleCommand.parse("get 'unclosed") }
    let json = try ValueTools.query(#"{"users":[{"id":42}]}"#,path:"$.users[0].id")
    #expect(json == "42")
    let server = Server(host:"host",port:6379,tls:false)
    let tree = Branch.make(["root:a","root:b","top"].map { Entry(server:server,key:bytes($0)) })
    #expect(tree.count == 2)
    #expect(tree[0].children?.count == 2)
    let sample = Sample("keyspace_hits:4\r\nkeyspace_misses:1\r\n",previous:nil)
    #expect(sample.metric("Hit ratio %") == 80)
    let auth = try Access(Options(username:"reader"),password:"test",label:"ACL")
    #expect(auth.auth == RESP.command(["AUTH","reader","test"].map(bytes)))
}

@Test func localSmoke() async throws {
    guard ProcessInfo.processInfo.environment["REDISOS_LOCAL_READ_TEST"] == "yes" else { return }
    let seed = Server(host:"127.0.0.1",port:6379,tls:false,access:try Access(Options(readOnly:true),password:nil,label:"local"))
    let nodes = try await seed.discover()
    #expect(nodes.count == 3)
    var scan = Scan(nodes)
    repeat { try await scan.next(pattern:"redora:demo:*",streams:false) } while !scan.cursors.isEmpty
    #expect(scan.rows.count == 600)
    for node in nodes {
        let batch = Array(scan.rows.filter{$0.server == node}.prefix(50))
        let measurements = try await node.measurements(batch)
        #expect(measurements.count == batch.count*3)
        #expect(measurements[1].text == "string")
        let sample = try await node.call("INFO").text
        #expect(Sample(sample,previous:nil).n("used_memory") > 0)
        let result = try await node.call("PUBSUB",args:["CHANNELS"])
        print(node.name, batch.count, "memory samples,", result.items.count, "channels")
    }
    let example = try #require(scan.rows.first)
    let value = try await seed.routedCommand([bytes("GET"),example.key],nodes:nodes)
    #expect(value.data != nil)
}

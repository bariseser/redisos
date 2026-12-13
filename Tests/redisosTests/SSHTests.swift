import Foundation
import Testing
@testable import redisos

@Test @MainActor func routingAndPersistence() throws {
    let suite = "redisosSSH." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let profiles = Profiles(defaults: defaults)
    let jump = SSHProfile(name: "Example", host: "jump.example")
    let p = try Profile(name: "Private", address: "internal", port: "6379", tls: true, sshID: jump.id)
    #expect(throws: Failure.self) { try profiles.routed(p.server, via: p.sshID) }
    try profiles.updateJumps([jump])
    try profiles.save(p)
    let restored = Profiles(defaults: defaults)
    #expect(restored.saved.first?.sshID == jump.id)
    let seed = try restored.routed(p.server, via: p.sshID)
    #expect(seed.tunnel != nil)
    let direct = try restored.routed(p.server, via: nil)
    #expect(direct.tunnel == nil)
    let slots = ["redis-a","redis-b"].map { name in
        Reply.list([.missing, .missing, .list([.value(Data(name.utf8)),.value(Data("6380".utf8))])])
    }
    let nodes = try seed.primaries(slots)
    #expect(nodes.count == 2)
    #expect(nodes.allSatisfy { $0.tunnel === seed.tunnel && $0.tls })
}

@Test func sshOptions() throws {
    let jump = SSHProfile(name:"Bastion",host:"bastion",user:"alice",port:"2222")
    let options = try jump.arguments()
    #expect(options.contains("StrictHostKeyChecking=yes"))
    #expect(options.contains("ForwardAgent=no"))
    for bad in ["-oProxyCommand=x","x y","x;foo",""] {
        #expect(throws: Failure.self) { try SSHProfile(host: bad).arguments() }
    }
}

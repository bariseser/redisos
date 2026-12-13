import Foundation
import Testing
@testable import redisos

@Test @MainActor func profileLifecycle() throws {
    let suite = "redisosTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = Profiles(defaults: defaults)
    let local = try Profile(name: "", address: "127.0.0.1", port: "6379", tls: false)
    let staging = try Profile(name: " Staging ", address: "rediss://example.com:6381/0", port: "6379", tls: false)
    try store.save(local)
    try store.save(staging)
    let reopened = Profiles(defaults: defaults)
    #expect(reopened.saved == [local, staging])
    #expect(local.name == "127.0.0.1:6379")
    #expect(staging.name == "Staging")
    #expect(staging.tls && staging.port == 6381)
    let updated = try Profile(id: local.id, name: "Dev", address: "localhost", port: "6380", tls: false)
    try reopened.save(updated)
    #expect(reopened.saved == [updated, staging])
    try reopened.remove(updated.id)
    #expect(Profiles(defaults: defaults).saved == [staging])
}

@Test func invalidConnection() {
    for host in ["redis://user:secret@example.com", "redis://localhost/1", "bad host", ""] {
        #expect(throws: Failure.self) {
            try Profile(name: "Invalid", address: host, port: "6379", tls: false)
        }
    }
}

@Test @MainActor func environmentPersistence() throws {
    let legacy = Data(#"{"id":"71BEFFD2-18A9-46F7-ACEB-2A62BEE70ADC","name":"Existing","host":"localhost","port":6379,"tls":false}"#.utf8)
    let old = try JSONDecoder().decode(Profile.self, from: legacy)
    #expect(old.environment == nil && old.customColor == nil)
    for env in Deployment.allCases {
        let profile = try Profile(id: old.id, name: old.name, address: old.host, port: "6379",
                                  tls: false, environment: env, customColor: ProfileColor(.cyan))
        let data = try JSONEncoder().encode(profile)
        let restored = try JSONDecoder().decode(Profile.self, from: data)
        #expect(restored == profile)
    }
}

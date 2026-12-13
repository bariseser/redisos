import Testing
@testable import redisos

@Test func createOnly() throws {
    let text = KeyDraft(name: "sample", value: "hello", ttl: "60")
    let args = try text.command()
    #expect(args == ["SET","sample","hello","NX","EX","60"])
    for kind in KeyKind.allCases where kind != .string {
        let draft = KeyDraft(name: "a", kind: kind, field: "field", value: "x'y", ttl: "10")
        let parts = try draft.command()
        #expect(parts[0] == "EVAL")
        #expect(parts[1].contains("if redis.call('EXISTS', KEYS[1]) == 1 then return false end"))
        #expect(!parts[1].contains("x'y"))
        #expect(parts.last == "x'y")
        #expect(parts[4] == "10")
    }
}

@Test func invalidKeyInput() {
    for input in [KeyDraft(), KeyDraft(name:"a", ttl:"0"), KeyDraft(name:"a", ttl:"-2"),
                  KeyDraft(name:"a", kind:.hash), KeyDraft(name:"a", kind:.stream),
                  KeyDraft(name:"a", kind:.sorted, score:"nan")] {
        #expect(throws: Failure.self) { try input.command() }
    }
}

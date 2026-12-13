import Foundation
import Testing
@testable import redisos

@Test func consoleDraft() {
    var history = ConsoleHistory()
    history.add("PING")
    history.add("GET a")
    #expect(history.move(1, current: "GET b") == "GET a")
    #expect(history.move(1, current: "GET a") == "PING")
    #expect(history.move(-1, current: "PING") == "GET a")
    #expect(history.move(-1, current: "GET a") == "GET b")
    for i in 0..<110 { history.add("GET \(i)") }
    #expect(history.lines.count == 100)
}

@Test func consoleCompletion() {
    #expect(ConsoleCommand.suggestions("set", readOnly: true).isEmpty)
    #expect(ConsoleCommand.suggestions("set", readOnly: false).contains("SET"))
    #expect(ConsoleCommand.suggestions("xinfo gr", readOnly: true) == ["XINFO GROUPS"])
    #expect(ConsoleCommand.suggestions("GET a", readOnly: false).isEmpty)
}

@Test func consoleFormatting() {
    let reply = Reply.list([.value(Data("0".utf8)), .list([.missing, .value(Data()), .list([])])])
    let output = ConsoleResult("SCAN 0", "local", 1, reply: reply)
    #expect(output.display == "1) 0\n2) 1) (nil)\n   2) \"\"\n   3) (empty array)")
    #expect(output.raw == reply.text)
    #expect(!output.truncated)
    let large = ConsoleResult("GET a", "local", 1, reply: .value(Data(repeating: 65, count: 64001)))
    #expect(large.truncated)
    #expect(large.raw.count == 64000)
}

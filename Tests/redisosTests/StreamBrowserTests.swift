import Testing
@testable import redisos

@Test func streamBrowserPagination() {
    #expect(StreamPage.range(nil) == ["+", "-", "COUNT", "51"])
    #expect(StreamPage.range("123-4") == ["(123-4", "-", "COUNT", "51"])
}

@Test func streamBrowserFields() throws {
    let values = ["name", "Ada", "name", "Grace", "body", "line one\nline two"]
    let message = try #require(StreamMessage(.list([.value(bytes("1700000000000-2")), .list(values.map { .value(bytes($0)) })])))
    #expect(message.fields.count == 3)
    #expect(message.fields.map { $0.1 } == ["Ada", "Grace", "line one\nline two"])
    #expect(message.matches("GRACE"))
    #expect(message.matches("body"))
    #expect(message.matches("0000-2"))
    #expect(!message.matches("unknown"))
    #expect(!message.stamp.isEmpty)
}

@Test func streamBrowserMalformed() {
    #expect(StreamMessage(.missing) == nil)
    #expect(StreamMessage(.list([.value(bytes("1-0")), .list([.value(bytes("orphan"))])])) == nil)
}

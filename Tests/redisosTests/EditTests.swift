import Testing
import Foundation
@testable import redisos

@Test func editRawValue() throws {
    let data = Data("{ \"a\": 1 }".utf8)
    let fields = EditableValue.fields("string", [.value(data)])
    let value = try #require(fields.first)
    let (script,args) = try value.command(type: "string", value: "x'y")
    #expect(script.contains("KEEPTTL"))
    #expect(script.contains("~= ARGV[2]"))
    #expect(!script.contains("x'y"))
    #expect(Data(args[1].utf8) == data)
    #expect(EditableValue.fields("string", [.value(Data([255]))]).isEmpty)
}

@Test func editCollections() throws {
    let values = EditableValue.fields("list", [.value(Data([255])),.value(Data("second".utf8))])
    let item = try #require(values.first)
    #expect(item.target == "1")
    for type in ["list","hash","set","zset"] {
        let (script,args) = try item.command(type: type, value: "3")
        #expect(script.contains("return 0"))
        #expect(args[1] == "second")
    }
    #expect(throws: Failure.self) { try item.command(type: "zset", value: "NaN") }
    #expect(throws: Failure.self) { try item.command(type: "stream", value: "3") }
}

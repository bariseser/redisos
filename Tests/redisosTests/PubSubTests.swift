import Testing
import Foundation
@testable import redisos

@Test func fragmentedEvents() throws {
    var buffer = ReplyBuffer()
    let first = RESP.command(["subscribe","a","1"].map {Data($0.utf8)})
    let second = RESP.command(["message","a","Hello 🌍"].map {Data($0.utf8)})
    let partial = try buffer.append(first.prefix(3))
    #expect(partial.isEmpty)
    let frames = try buffer.append(Data(first.dropFirst(3)) + second + second.prefix(6))
    #expect(frames.count == 2)
    #expect(frames[1].items.last?.text == "Hello 🌍")
    let remaining = try buffer.append(Data(second.dropFirst(6)))
    #expect(remaining.count == 1)
}

@Test @MainActor func channelPanelSizing() {
    #expect(PubSubView.channelWidth(available: 660, preferred: 225) == 220)
    #expect(PubSubView.channelWidth(available: 950, preferred: 0) == 180)
    #expect(PubSubView.channelWidth(available: 950, preferred: 500) == 310)
    #expect(PubSubView.channelWidth(available: 0, preferred: 225) == 180)
}

@Test func channelMessageFilters() {
    let event = ChannelMessage(time: Date(timeIntervalSince1970: 50), channel: "order:new", text: "Customer")
    #expect(event.matches(channel: "order:new", search: "customer", since: Date(timeIntervalSince1970: 50)))
    #expect(event.matches(channel: nil, search: "ORDER", since: nil))
    #expect(!event.matches(channel: "order", search: "", since: nil))
    #expect(!event.matches(channel: nil, search: "", since: Date(timeIntervalSince1970: 51)))
}

@Test func subscriberAggregation() {
    let a = ChannelCounts.parse(.list(["orders", "3", "events", "0"].map { .value(bytes($0)) }))
    let b = ChannelCounts.parse(.list(["orders", "1", "events", "2"].map { .value(bytes($0)) }))
    #expect(a.merging(b, uniquingKeysWith: +) == ["orders":4, "events":2])
    #expect(ChannelCounts.parse(.missing).isEmpty)
}

@Test @MainActor func publishJSONValidation() {
    #expect(PayloadEditor.valid("{\"id\":1}"))
    #expect(PayloadEditor.valid("[1,false]"))
    #expect(!PayloadEditor.valid("{\"id\":}"))
    #expect(!PayloadEditor.valid(""))
}

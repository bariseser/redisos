import Testing
@testable import redisos

@Test func monitorMissingMetrics() {
    let sample = Sample("keyspace_hits:0\nkeyspace_misses:0\nused_memory:1048576", previous: nil)
    #expect(MonitorSignal.hits.value(sample, previous: nil) == nil)
    #expect(MonitorSignal.cpu.value(sample, previous: nil) == nil)
    #expect(MonitorSignal.operations.value(sample, previous: nil) == nil)
    #expect(MonitorSignal.memory.value(sample, previous: nil) == 1)
}

@Test func monitorClientFields() {
    let client = MonitorRecord.client("id=13 addr=127.0.0.1:6379 name= db=0 idle=9 cmd=ping")
    #expect(client.id == "13")
    #expect(client.columns == ["127.0.0.1:6379", "—", "0", "9 s", "ping"])
}

@Test func monitorCommandDuration() throws {
    let parts = ["9", "1700000000", "12500"].map { Reply.value(bytes($0)) }
    let slow = try #require(MonitorRecord.slow(.list(parts + [.list([.value(bytes("GET")), .value(bytes("test"))])])))
    #expect(slow.columns[1] == "12.500 ms")
    #expect(slow.columns[2] == "GET test")
    #expect(MonitorRecord.slow(.missing) == nil)
}

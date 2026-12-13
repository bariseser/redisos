import Testing
@testable import redisos

@Test func overviewTotals() {
    #expect(OverviewData.sum([5, 0, 7]) == 12)
    #expect(OverviewData.sum([5, nil]) == nil)
    #expect(OverviewData.sum([]) == nil)
    #expect(OverviewData.sum([Int.max, 1]) == nil)
}

@Test func overviewKeyspace() {
    let info = "# Keyspace\r\ndb2:keys=42,expires=1\r\n"
    #expect(OverviewData.sample(info, database: 2).fields["keyCount"] == "42")
    #expect(OverviewData.sample(info, database: 0).fields["keyCount"] == "0")
    #expect(OverviewData.sample("# Server", database: 0).fields["keyCount"] == nil)
}

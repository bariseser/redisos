import Foundation
import Testing
@testable import redisos

@Test func redisConsumerNoHeartbeat() throws {
    let record = Reply.list(["name","plain-client","pending","2","idle","1200"].map { .value(bytes($0)) })
    let consumer = try #require(ConsumerSnapshot.consumer(record))
    #expect(consumer.id == "plain-client")
    #expect(consumer.pending == 2)
    #expect(consumer.idle == 1200)
    #expect(consumer.inactive == nil)
    #expect(ConsumerSnapshot.duration(consumer.inactive) == "—")
    #expect(ConsumerSnapshot.duration(61100) == "1m 1s")
}

@Test func redisConsumerLocal() async throws {
    guard ProcessInfo.processInfo.environment["REDISOS_LOCAL_READ_TEST"] == "yes" else { return }
    let seed = Server(host:"127.0.0.1",port:6379,tls:false,access:try Access(Options(readOnly:true),password:nil,label:"local"))
    var scan = Scan(try await seed.discover())
    repeat { try await scan.next(pattern:"orders",streams:true) } while !scan.cursors.isEmpty
    let row = try #require(scan.rows.first { $0.name == "orders" })
    let snapshot = try await ConsumerSnapshot.read(row,group:"order-processors")
    #expect(snapshot.group == "order-processors")
    print(snapshot.group,snapshot.consumers.count,"consumers, pending",snapshot.pending,"lag",snapshot.lag)
    for consumer in snapshot.consumers {
        let pending = try await snapshot.messages(row,name:consumer.id)
        print(consumer.id,pending.count,"pending messages")
        #expect(pending.count <= 51)
    }
}

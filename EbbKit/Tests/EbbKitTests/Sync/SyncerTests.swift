import Foundation
import Testing
@testable import EbbKit

@Suite("Syncer")
struct SyncerTests {
  static let syncTime = Timestamp("2026-12-01T10:00:00Z")!

  func syncer(_ stub: RelayStub, _ store: EbbStore, key: String? = "device-key-123") -> Syncer {
    Syncer(client: stub.client(key: key), store: store, now: { Self.syncTime })
  }

  /// A tick the server already has, then removed here (leaves a tombstone).
  func pushedThenRemoved(_ store: EbbStore, _ signal: String, at text: String) throws -> Tick {
    let tick = try store.tick(signal, at: Timestamp(text)!)
    try store.markPushed(PendingChanges(addedTicks: [tick]))
    try store.untick(signal, on: tick.day(in: .gmt), in: .gmt)
    return tick
  }

  @Test func notPairedSendsNothing() async {
    await withTempStoreAsync { store in
      let stub = RelayStub(SyncFixture.quietRelay)
      let report = await syncer(stub, store, key: nil).sync()
      #expect(report.needsPairing)
      #expect(stub.requests.isEmpty)
    }
  }

  @Test func unauthorizedNeedsPairingAndStops() async throws {
    try await withTempStoreAsync { store in
      try store.tick("devo", at: Timestamp("2026-12-01T08:00:00Z")!)
      let stub = RelayStub { _ in .error(401, "unauthorized") }
      let report = await syncer(stub, store).sync()
      #expect(report.needsPairing)
      #expect(!report.succeeded)
      #expect(stub.requests.count == 1)
      #expect(store.pendingChanges().addedTicks.count == 1)
      #expect(store.lastSyncedAt() == nil)
    }
  }

  @Test func fullSyncSucceedsAndSendsAuth() async {
    await withTempStoreAsync { store in
      let stub = RelayStub(SyncFixture.quietRelay)
      let report = await syncer(stub, store).sync()
      #expect(report.succeeded)
      #expect(!report.changed)
      #expect(stub.requests.map { "\($0.method) \($0.path)" } == ["GET /v1/plan", "GET /v1/ticks"])
      #expect(stub.requests.allSatisfy { $0.header("Authorization") == "Bearer device-key-123" })
      #expect(stub.requests.last?.query == "limit=500")  // never synced: all ticks
      #expect(store.lastSyncedAt() == Self.syncTime)
    }
  }

  @Test func newPlanIsSavedWithMetadata() async {
    await withTempStoreAsync { store in
      let stub = RelayStub { request in
        request.path == "/v1/plan" ? SyncFixture.planReply(version: 7) : SyncFixture.quietRelay(request)
      }
      let report = await syncer(stub, store).sync()
      #expect(report.planUpdated && report.changed && report.succeeded)
      #expect(store.loadPlan() != nil)
      #expect(store.planMetadata() == PlanMetadata(version: 7, etag: "\"7\"", updatedAt: Timestamp("2026-12-01T04:00:00Z")))
    }
  }

  @Test func notModifiedSendsETagAndKeepsPlan() async throws {
    try await withTempStoreAsync { store in
      let metadata = PlanMetadata(version: 3, etag: "\"3\"", updatedAt: nil)
      try store.savePlan(Fixture.sampleDocument, metadata: metadata)
      let stub = RelayStub(SyncFixture.quietRelay)
      let report = await syncer(stub, store).sync()
      #expect(!report.planUpdated)
      #expect(stub.requests.first?.header("If-None-Match") == "\"3\"")
      #expect(store.planMetadata() == metadata)
      #expect(store.loadPlan() != nil)
    }
  }

  @Test func invalidPlanKeepsLastGood() async throws {
    try await withTempStoreAsync { store in
      let metadata = PlanMetadata(version: 3, etag: "\"3\"", updatedAt: nil)
      try store.savePlan(Fixture.sampleDocument, metadata: metadata)
      let stub = RelayStub { request in
        request.path == "/v1/plan" ? SyncFixture.planReply(SyncFixture.invalidPlan, version: 4)
                                   : SyncFixture.quietRelay(request)
      }
      let report = await syncer(stub, store).sync()
      guard case .invalidPlan(let issues) = report.error else { Issue.record("got \(String(describing: report.error))"); return }
      #expect(!issues.isEmpty)
      #expect(!report.planUpdated)
      #expect(store.loadPlan() != nil)
      #expect(store.planMetadata() == metadata)
      // The tick pull still ran, but the run didn't fully succeed.
      #expect(stub.requests.last?.path == "/v1/ticks")
      #expect(store.lastSyncedAt() == nil)
    }
  }

  @Test func pushesExactlyPendingTicksAndMarksThem() async throws {
    try await withTempStoreAsync { store in
      let a = try store.tick("devo", at: Timestamp("2026-12-01T08:00:00Z")!)
      let b = try store.tick("gym", at: Timestamp("2026-12-01T09:00:00Z")!)
      let old = try store.tick("read", at: Timestamp("2026-11-30T09:00:00Z")!)
      try store.markPushed(PendingChanges(addedTicks: [old]))
      let stub = RelayStub(SyncFixture.quietRelay)
      let report = await syncer(stub, store).sync()
      #expect(report.pushedTicks == 2)
      let post = try #require(stub.requests.first { $0.method == "POST" })
      let ids = try #require((post.json as? [String: [[String: String]]])?["ticks"]).compactMap { $0["id"] }
      #expect(Set(ids) == [a.id.uuidString.lowercased(), b.id.uuidString.lowercased()])
      #expect(store.pendingChanges().isEmpty)
      #expect(store.ticks().count == 3)
    }
  }

  @Test func failedPushKeepsTicksPending() async throws {
    try await withTempStoreAsync { store in
      try store.tick("devo", at: Timestamp("2026-12-01T08:00:00Z")!)
      let stub = RelayStub { request in
        request.method == "POST" ? .error(500, "internal") : SyncFixture.quietRelay(request)
      }
      let report = await syncer(stub, store).sync()
      guard case .server(500, "internal", _) = report.error else { Issue.record("got \(String(describing: report.error))"); return }
      #expect(report.pushedTicks == 0)
      #expect(store.pendingChanges().addedTicks.count == 1)
      #expect(store.lastSyncedAt() == nil)
    }
  }

  @Test func transportFailureStopsRun() async {
    await withTempStoreAsync { store in
      let stub = RelayStub(SyncFixture.quietRelay)
      let client = RelayClient(baseURL: URL(string: "https://relay.test")!, session: stub.session,
                               credentials: InMemoryCredentialStore(deviceKey: "k"))
      StubURLProtocol.unregister(stub.id)  // requests now fail to connect
      let report = await Syncer(client: client, store: store).sync()
      guard case .transport = report.error else { Issue.record("got \(String(describing: report.error))"); return }
      #expect(report.errors.count == 1)
      #expect(!report.needsPairing)
    }
  }

  @Test func pushesRemovalsIncluding404() async throws {
    try await withTempStoreAsync { store in
      let kept = try pushedThenRemoved(store, "devo", at: "2026-12-01T08:00:00Z")
      let unknown = try pushedThenRemoved(store, "gym", at: "2026-12-01T09:00:00Z")
      let stub = RelayStub { request in
        if request.method == "DELETE" {
          return request.path.hasSuffix(unknown.id.uuidString.lowercased())
            ? .error(404, "not_found") : .json(200, "{}")
        }
        return SyncFixture.quietRelay(request)
      }
      let report = await syncer(stub, store).sync()
      #expect(report.succeeded)
      #expect(report.pushedRemovals == 2)
      let paths = Set(stub.requests.filter { $0.method == "DELETE" }.map(\.path))
      #expect(paths == ["/v1/ticks/\(kept.id.uuidString.lowercased())", "/v1/ticks/\(unknown.id.uuidString.lowercased())"])
      #expect(store.pendingChanges().isEmpty)
    }
  }

  @Test func failedRemovalStaysPending() async throws {
    try await withTempStoreAsync { store in
      let tick = try pushedThenRemoved(store, "devo", at: "2026-12-01T08:00:00Z")
      let stub = RelayStub { request in
        request.method == "DELETE" ? .error(500, "internal") : SyncFixture.quietRelay(request)
      }
      let report = await syncer(stub, store).sync()
      #expect(!report.succeeded)
      #expect(store.pendingChanges().removedTickIDs == [tick.id])
    }
  }

  @Test func mergesPulledTicksAndTombstones() async throws {
    try await withTempStoreAsync { store in
      let local = try store.tick("devo", at: Timestamp("2026-12-01T08:00:00Z")!)
      try store.markPushed(PendingChanges(addedTicks: [local]))
      let remote = UUID()
      let stub = RelayStub { request in
        request.path == "/v1/ticks"
          ? SyncFixture.ticksReply([(local.id, "devo", "2026-12-01T08:00:00Z", true),
                                    (remote, "gym", "2026-12-01T09:00:00Z", false)])
          : SyncFixture.quietRelay(request)
      }
      let report = await syncer(stub, store).sync()
      #expect(report.succeeded && report.changed)
      #expect(report.pulledTicks == 1 && report.pulledDeletions == 1)
      #expect(store.ticks().map(\.id) == [remote])
      #expect(store.pendingChanges().isEmpty)
    }
  }

  @Test func pullOverlapsTwoDaysAndAdvancesOnlyOnSuccess() async throws {
    try await withTempStoreAsync { store in
      try store.setLastSyncedAt(Timestamp("2026-11-30T10:00:00Z"))
      let stub = RelayStub { request in
        request.path == "/v1/ticks" ? .error(500, "internal") : SyncFixture.quietRelay(request)
      }
      let failed = await syncer(stub, store).sync()
      #expect(!failed.succeeded)
      #expect(stub.requests.last?.query == "since=2026-11-28T10:00:00Z&limit=500")
      #expect(store.lastSyncedAt() == Timestamp("2026-11-30T10:00:00Z"))

      stub.respond(SyncFixture.quietRelay)
      let worked = await syncer(stub, store).sync()
      #expect(worked.succeeded)
      #expect(store.lastSyncedAt() == Self.syncTime)
    }
  }

  @Test func batchesPushesOf500() async throws {
    try await withTempStoreAsync { store in
      let start = Timestamp("2026-11-01T00:00:00Z")!.date
      for i in 0..<1203 {
        try store.tick("devo", at: Timestamp(start.addingTimeInterval(Double(i) * 60)))
      }
      let stub = RelayStub(SyncFixture.quietRelay)
      let report = await syncer(stub, store).sync()
      #expect(report.succeeded)
      #expect(report.pushedTicks == 1203)
      let sizes = stub.requests.filter { $0.method == "POST" }.compactMap {
        ($0.json as? [String: [Any]])?["ticks"]?.count
      }
      #expect(sizes == [500, 500, 203])
      #expect(store.pendingChanges().isEmpty)
    }
  }

  @Test func partialBatchFailureMarksOnlySentBatches() async throws {
    try await withTempStoreAsync { store in
      let start = Timestamp("2026-11-01T00:00:00Z")!.date
      for i in 0..<600 {
        try store.tick("devo", at: Timestamp(start.addingTimeInterval(Double(i) * 60)))
      }
      let posts = Counter()
      let stub = RelayStub { request in
        if request.method == "POST" {
          return posts.next() == 1 ? .json(200, #"{"received":500}"#) : .error(500, "internal")
        }
        return SyncFixture.quietRelay(request)
      }
      let report = await syncer(stub, store).sync()
      #expect(report.pushedTicks == 500)
      #expect(store.pendingChanges().addedTicks.count == 100)
    }
  }

  @Test func overlappingSyncsRunOnce() async throws {
    try await withTempStoreAsync { store in
      try store.tick("devo", at: Timestamp("2026-12-01T08:00:00Z")!)
      let stub = RelayStub(SyncFixture.quietRelay)
      stub.delay = 0.1
      let syncer = syncer(stub, store)
      async let first = syncer.sync()
      async let second = syncer.sync()
      let (a, b) = await (first, second)
      #expect(a.pushedTicks == 1 && b.pushedTicks == 1)
      #expect(stub.requests.map(\.path) == ["/v1/ticks", "/v1/plan", "/v1/ticks"])

      // A later call runs again.
      _ = await syncer.sync()
      #expect(stub.requests.count == 5)
    }
  }
}

final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0
  func next() -> Int { lock.withLock { value += 1; return value } }
}

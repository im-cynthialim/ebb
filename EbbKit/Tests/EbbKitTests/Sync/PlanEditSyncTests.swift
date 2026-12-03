import Foundation
import Testing
@testable import EbbKit

@Suite("Plan edits from the phone")
struct PlanEditSyncTests {
  func syncer(_ stub: RelayStub, _ store: EbbStore) -> Syncer {
    Syncer(client: stub.client(), store: store, now: { SyncerTests.syncTime })
  }

  /// The sample plan as version 3 from the server, then edited here.
  func editedStore(_ store: EbbStore) throws -> EbbDocument {
    try store.savePlan(Fixture.sampleDocument, metadata: PlanMetadata(version: 3, etag: "\"3\"", updatedAt: nil))
    var plan = try #require(store.loadPlan())
    var node = plan.widgetGates[1].node
    guard case .gate(var gate) = node.component else { throw CancellationError() }
    gate.eyebrow = "GYM TIME"
    node.component = .gate(gate)
    plan = plan.replacingWidgetNode(at: [1], with: node)
    try store.saveEditedPlan(plan)
    return plan
  }

  @Test func savingAnEditKeepsItLocallyAndMarksIt() async throws {
    try await withTempStoreAsync { store in
      let plan = try editedStore(store)
      #expect(store.loadPlan() == plan)
      #expect(store.editedPlan() != nil)
      #expect(store.planMetadata()?.etag == "\"3\"")
    }
  }

  @Test func invalidEditIsRefused() async throws {
    try await withTempStoreAsync { store in
      try store.savePlan(Fixture.sampleDocument)
      var plan = try #require(store.loadPlan())
      plan.version = 99
      #expect(throws: InvalidDocumentError.self) { try store.saveEditedPlan(plan) }
      #expect(store.editedPlan() == nil)
    }
  }

  @Test func syncPushesTheEditWithIfMatch() async throws {
    try await withTempStoreAsync { store in
      let plan = try editedStore(store)
      let stub = RelayStub { request in
        request.method == "PUT"
          ? .json(200, #"{"version":4,"updatedAt":"2026-12-01T10:00:00Z"}"#, headers: ["ETag": "\"4\""])
          : SyncFixture.quietRelay(request)
      }
      let report = await syncer(stub, store).sync()
      #expect(report.succeeded)
      let put = try #require(stub.requests.first { $0.method == "PUT" })
      #expect(put.path == "/v1/plan")
      #expect(put.header("If-Match") == "\"3\"")
      #expect(put.body.flatMap { try? JSONDecoder().decode(EbbDocument.self, from: $0) } == plan)
      #expect(store.editedPlan() == nil)
      #expect(store.planMetadata()?.etag == "\"4\"")
      // The pull afterwards asks with the new version.
      #expect(stub.requests.last { $0.path == "/v1/plan" && $0.method == "GET" }?.header("If-None-Match") == "\"4\"")
    }
  }

  @Test func conflictDropsTheEditAndTakesTheServersPlan() async throws {
    try await withTempStoreAsync { store in
      _ = try editedStore(store)
      let stub = RelayStub { request in
        switch (request.method, request.path) {
        case ("PUT", _): return .error(412, "plan_conflict")
        case ("GET", "/v1/plan"): return SyncFixture.planReply(version: 5)
        default: return SyncFixture.quietRelay(request)
        }
      }
      let report = await syncer(stub, store).sync()
      #expect(!report.succeeded)
      #expect(report.planUpdated)
      #expect(store.editedPlan() == nil)
      #expect(store.loadPlan() == (try EbbDocument.decodeValidated(from: Fixture.sampleDocument)))
      // Asked for the whole plan, not "unchanged since 3".
      #expect(stub.requests.last { $0.path == "/v1/plan" && $0.method == "GET" }?.header("If-None-Match") == nil)
    }
  }

  @Test func offlineKeepsTheEditForNextTime() async throws {
    try await withTempStoreAsync { store in
      _ = try editedStore(store)
      let stub = RelayStub { request in
        request.method == "PUT" ? .error(503, "unavailable") : SyncFixture.quietRelay(request)
      }
      _ = await syncer(stub, store).sync()
      #expect(store.editedPlan() != nil)
    }
  }
}

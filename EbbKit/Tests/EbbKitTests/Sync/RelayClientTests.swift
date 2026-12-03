import Foundation
import Testing
@testable import EbbKit

@Suite("RelayClient")
struct RelayClientTests {
  @Test func sendsBearerKey() async throws {
    let stub = RelayStub { _ in .json(200, #"{"planVersion":7,"planUpdatedAt":"2026-12-01T04:00:00Z","tickCount":3}"#) }
    let status = try await stub.client(key: "secret-key").showStatus()
    #expect(status.planVersion == 7)
    #expect(status.tickCount == 3)
    #expect(status.planUpdatedAt == Timestamp("2026-12-01T04:00:00Z"))
    let request = try #require(stub.requests.first)
    #expect(request.method == "GET")
    #expect(request.path == "/v1/status")
    #expect(request.header("Authorization") == "Bearer secret-key")
  }

  @Test func withoutKeyThrowsNotPairedAndSendsNothing() async {
    let stub = RelayStub()
    await #expect(throws: RelayError.self) { try await stub.client(key: nil).showStatus() }
    #expect(stub.requests.isEmpty)
  }

  @Test func pairingStoresKey() async throws {
    let stub = RelayStub { _ in .json(201, #"{"id":"k3J9","name":"iPhone","role":"device","key":"new-device-key"}"#) }
    let credentials = InMemoryCredentialStore()
    let device = try await stub.client(credentials: credentials).createDevice(setupCode: "code", name: "iPhone")
    #expect(device == .init(id: "k3J9", name: "iPhone"))
    #expect(credentials.deviceKey() == "new-device-key")
    let request = try #require(stub.requests.first)
    #expect(request.method == "POST")
    #expect(request.path == "/v1/devices")
    #expect(request.header("Authorization") == nil)
    let body = try #require(request.json as? [String: String])
    #expect(body == ["setupCode": "code", "name": "iPhone"])
  }

  @Test func wrongSetupCodeIsServerError() async {
    let stub = RelayStub { _ in .error(403, "forbidden", message: "Wrong setup code.") }
    let credentials = InMemoryCredentialStore()
    do {
      try await stub.client(credentials: credentials).createDevice(setupCode: "bad", name: "iPhone")
      Issue.record("expected an error")
    } catch {
      guard case .server(403, "forbidden", _) = error else { Issue.record("got \(error)"); return }
    }
    #expect(credentials.deviceKey() == nil)
  }

  @Test func unauthorizedMapsTo401() async {
    let stub = RelayStub { _ in .error(401, "unauthorized") }
    do {
      _ = try await stub.client().indexDevices()
      Issue.record("expected an error")
    } catch {
      #expect(error.needsPairing)
      guard case .unauthorized = error else { Issue.record("got \(error)"); return }
    }
  }

  @Test func showPlanReadsHeadersAndSendsETag() async throws {
    let stub = RelayStub { _ in SyncFixture.planReply(version: 7) }
    let result = try await stub.client().showPlan(etag: "\"6\"")
    guard case .plan(let data, let metadata) = result else { Issue.record("got \(result)"); return }
    #expect(data == Fixture.sampleDocument)
    #expect(metadata == PlanMetadata(version: 7, etag: "\"7\"", updatedAt: Timestamp("2026-12-01T04:00:00Z")))
    #expect(stub.requests.first?.header("If-None-Match") == "\"6\"")
  }

  @Test func showPlanNotModifiedAndNoPlan() async throws {
    let stub = RelayStub { _ in RelayStub.Reply(status: 304) }
    guard case .notModified = try await stub.client().showPlan(etag: "\"7\"") else { Issue.record("not 304"); return }
    stub.respond { _ in .error(404, "no_plan") }
    guard case .noPlan = try await stub.client().showPlan(etag: nil) else { Issue.record("not no_plan"); return }
    #expect(stub.requests.last?.header("If-None-Match") == nil)
  }

  @Test func createTicksSendsLowercaseWireFormat() async throws {
    let stub = RelayStub { _ in .json(200, #"{"received":1}"#) }
    let tick = Tick(signal: "devo", at: Timestamp("2026-12-01T12:30:00Z")!)
    #expect(try await stub.client().createTicks([tick]) == 1)
    let body = try #require(stub.requests.first?.json as? [String: [[String: String]]])
    #expect(body["ticks"] == [["id": tick.id.uuidString.lowercased(), "signal": "devo", "at": "2026-12-01T12:30:00Z"]])
  }

  @Test func destroyTickTreats404AsDone() async throws {
    let stub = RelayStub { _ in .error(404, "not_found") }
    let id = UUID()
    try await stub.client().destroyTick(id)
    #expect(stub.requests.first?.method == "DELETE")
    #expect(stub.requests.first?.path == "/v1/ticks/\(id.uuidString.lowercased())")
  }

  @Test func indexTicksSplitsTombstones() async throws {
    let live = UUID(), gone = UUID()
    let stub = RelayStub { _ in
      SyncFixture.ticksReply([(live, "devo", "2026-12-01T12:30:00Z", false), (gone, "gym", "2026-12-01T22:10:00Z", true)])
    }
    let result = try await stub.client().indexTicks(since: Timestamp("2026-11-29T00:00:00Z"))
    #expect(result.ticks == [Tick(id: live, signal: "devo", at: Timestamp("2026-12-01T12:30:00Z")!)])
    #expect(result.deleted == [gone])
    #expect(stub.requests.first?.query == "since=2026-11-29T00:00:00Z&limit=500")
  }

  @Test func invalidDocumentCarriesIssues() async throws {
    let stub = RelayStub { _ in
      .error(422, "invalid_document", extra: #","issues":[{"path":"version","message":"bad"}]"#)
    }
    do {
      _ = try await stub.client().showPlan(etag: nil)
      Issue.record("expected an error")
    } catch {
      guard case .invalidPlan(let issues) = error else { Issue.record("got \(error)"); return }
      #expect(issues.map(\.path) == ["version"])
    }
  }

  @Test func devicesAndInstinctKey() async throws {
    let stub = RelayStub { request in
      switch (request.method, request.path) {
      case ("GET", "/v1/devices"): return .json(200, #"{"devices":[{"id":"a1","name":"iPhone","createdAt":"2026-12-01T12:00:00Z","lastSeenAt":null,"current":true}]}"#)
      case ("POST", "/v1/keys/instinct"): return .json(201, #"{"id":"i1","role":"instinct","key":"instinct-key"}"#)
      case ("DELETE", "/v1/devices/a1"): return .json(200, "{}")
      default: return .error(404, "not_found")
      }
    }
    let client = stub.client()
    #expect(try await client.indexDevices().map(\.id) == ["a1"])
    #expect(try await client.createInstinctKey() == "instinct-key")
    try await client.destroyDevice(id: "a1")
    #expect(stub.requests.count == 3)
  }

  @Test func relayConfigParsesURLs() {
    #expect(RelayConfig(string: " https://ebb-relay.example.workers.dev ")?.baseURL.host() == "ebb-relay.example.workers.dev")
    #expect(RelayConfig(string: "not a url") == nil)
    #expect(RelayConfig(string: "ftp://x.test") == nil)
    #expect(RelayConfig.fromInfoPlist(key: "EbbRelayURL-missing") == nil)
  }
}

@Suite("KeychainCredentialStore")
struct KeychainCredentialStoreTests {
  // Writes to the login keychain, so it only runs when asked for:
  // EBB_KEYCHAIN_TESTS=1 swift test
  @Test(.enabled(if: ProcessInfo.processInfo.environment["EBB_KEYCHAIN_TESTS"] == "1"))
  func roundTrip() throws {
    let store = KeychainCredentialStore(service: "ebb.relay.test-\(UUID().uuidString)")
    defer { try? store.clear() }
    #expect(store.deviceKey() == nil)
    try store.setDeviceKey("one")
    try store.setDeviceKey("two")
    #expect(store.deviceKey() == "two")
    try store.clear()
    #expect(store.deviceKey() == nil)
  }

  @Test func indexTicksFollowsEveryPage() async throws {
    let first = UUID(), second = UUID()
    let stub = RelayStub { request in
      request.query?.contains("cursor=page2") == true
        ? SyncFixture.ticksReply([(second, "gym", "2026-12-01T22:10:00Z", false)])
        : SyncFixture.ticksReply([(first, "devo", "2026-12-01T12:30:00Z", false)], nextCursor: "page2")
    }
    let result = try await stub.client().indexTicks(since: nil, pageSize: 1)
    #expect(result.ticks.map(\.id) == [first, second])
    #expect(stub.requests.map { $0.query ?? "" } == ["limit=1", "limit=1&cursor=page2"])
  }
}

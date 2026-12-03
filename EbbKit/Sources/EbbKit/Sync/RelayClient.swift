//
//  RelayClient.swift
//  EbbKit
//
//  One method per relay endpoint the phone uses (see docs/api.md). Every call
//  except `pair` sends "Authorization: Bearer <device key>" from the credential
//  store, and throws `RelayError.notPaired` without a request if there's no key.
//  The client keeps no state of its own; `Syncer` decides what to call when.
//

import Foundation

public struct RelayClient: Sendable {
  public let baseURL: URL
  public let session: URLSession
  public let credentials: any CredentialStore

  /// The relay takes at most this many ticks per `POST /v1/ticks` (ticks.create).
  public static let maxTicksPerRequest = 500
  /// How many ticks to ask for per page of `GET /v1/ticks` (ticks.index).
  public static let ticksPageSize = 500

  public init(baseURL: URL, session: URLSession = .shared, credentials: any CredentialStore) {
    self.baseURL = baseURL
    self.session = session
    self.credentials = credentials
  }

  public init(config: RelayConfig, session: URLSession = .shared, credentials: any CredentialStore) {
    self.init(baseURL: config.baseURL, session: session, credentials: credentials)
  }

  // MARK: - Results

  public enum PlanResult: Sendable {
    /// The plan hasn't changed since the ETag that was sent.
    case notModified
    /// The relay has no plan yet (404 `no_plan`).
    case noPlan
    /// The plan as stored on the relay (not validated yet), and where it came from.
    case plan(Data, PlanMetadata)
  }

  public struct PairedDevice: Hashable, Sendable {
    public var id: String
    public var name: String
  }

  /// A paired device, from `GET /v1/devices`.
  public struct Device: Hashable, Sendable, Decodable {
    public var id: String
    public var name: String
    public var createdAt: Timestamp?
    public var lastSeenAt: Timestamp?
    /// The device making the request.
    public var current: Bool?
  }

  public struct Status: Hashable, Sendable, Decodable {
    public var planVersion: Int?
    public var planUpdatedAt: Timestamp?
    public var tickCount: Int
  }

  // MARK: - Devices and keys

  /// devices.create, `POST /v1/devices`: pairs this device with the relay's
  /// setup code and stores the device key it returns (shown only once).
  @discardableResult
  public func createDevice(setupCode: String, name: String) async throws(RelayError) -> PairedDevice {
    struct Body: Encodable { var setupCode: String; var name: String }
    struct Response: Decodable { var id: String; var name: String; var key: String }
    let response: Response = try await send("POST", "v1/devices", body: Body(setupCode: setupCode, name: name),
                                            authorized: false)
    do {
      try credentials.setDeviceKey(response.key)
    } catch {
      throw .storage(error)
    }
    return PairedDevice(id: response.id, name: response.name)
  }

  /// instinctKey.create, `POST /v1/keys/instinct`: a new Instinct key
  /// (revoking the old one). Shown once.
  public func createInstinctKey() async throws(RelayError) -> String {
    struct Response: Decodable { var key: String }
    let response: Response = try await send("POST", "v1/keys/instinct")
    return response.key
  }

  /// devices.index, `GET /v1/devices`.
  public func indexDevices() async throws(RelayError) -> [Device] {
    struct Response: Decodable { var devices: [Device] }
    let response: Response = try await send("GET", "v1/devices")
    return response.devices
  }

  /// devices.destroy, `DELETE /v1/devices/:id`.
  public func destroyDevice(id: String) async throws(RelayError) {
    _ = try await raw("DELETE", "v1/devices/\(Self.pathSegment(id))", expecting: [200, 204])
  }

  /// status.show, `GET /v1/status`.
  public func showStatus() async throws(RelayError) -> Status {
    try await send("GET", "v1/status")
  }

  // MARK: - Plan

  /// plan.show, `GET /v1/plan`, conditional on `etag` when given.
  public func showPlan(etag: String?) async throws(RelayError) -> PlanResult {
    var headers: [String: String] = [:]
    if let etag { headers["If-None-Match"] = etag }
    let (data, response): (Data, HTTPURLResponse)
    do throws(RelayError) {
      (data, response) = try await raw("GET", "v1/plan", headers: headers, expecting: [200, 304])
    } catch .server(404, "no_plan", _) {
      return .noPlan
    }
    if response.statusCode == 304 { return .notModified }
    let metadata = PlanMetadata(
      version: response.value(forHTTPHeaderField: "Ebb-Plan-Version").flatMap { Int($0) },
      etag: response.value(forHTTPHeaderField: "ETag"),
      updatedAt: response.value(forHTTPHeaderField: "Ebb-Plan-Updated-At").flatMap { Timestamp($0) })
    return .plan(data, metadata)
  }

  /// plan.update, `PUT /v1/plan` from the phone: an edit to the version
  /// `ifMatch` names. Fails with 412 `plan_conflict` if Instinct saved a newer one.
  public func updatePlan(_ document: Data, ifMatch etag: String?) async throws(RelayError) -> PlanMetadata {
    var headers: [String: String] = [:]
    if let etag { headers["If-Match"] = etag }
    let (data, response) = try await raw("PUT", "v1/plan", headers: headers, body: document, expecting: [200])
    let saved = try? JSONDecoder().decode(SavedPlan.self, from: data)
    return PlanMetadata(
      version: saved?.version,
      etag: response.value(forHTTPHeaderField: "ETag") ?? saved.map { "\"\($0.version)\"" },
      updatedAt: saved.flatMap { Timestamp($0.updatedAt) })
  }

  private struct SavedPlan: Decodable {
    var version: Int
    var updatedAt: String
  }

  // MARK: - Ticks

  /// ticks.create, `POST /v1/ticks` with up to `maxTicksPerRequest` ticks.
  /// Returns how many the relay received. Sending a tick again is safe.
  @discardableResult
  public func createTicks(_ ticks: [Tick]) async throws(RelayError) -> Int {
    precondition((1...Self.maxTicksPerRequest).contains(ticks.count),
                 "Send 1–\(Self.maxTicksPerRequest) ticks per request.")
    struct Body: Encodable { var ticks: [WireTick] }
    struct Response: Decodable { var received: Int }
    let body = Body(ticks: ticks.map { WireTick(id: $0.id.uuidString.lowercased(), signal: $0.signal, at: $0.at) })
    let response: Response = try await send("POST", "v1/ticks", body: body)
    return response.received
  }

  /// ticks.destroy, `DELETE /v1/ticks/:id`. A 404 means the relay never had
  /// it, which is as good as deleted.
  public func destroyTick(_ id: UUID) async throws(RelayError) {
    do throws(RelayError) {
      _ = try await raw("DELETE", "v1/ticks/\(id.uuidString.lowercased())", expecting: [200, 204])
    } catch .server(404, _, _) {
      return
    }
  }

  /// ticks.index, `GET /v1/ticks?since=`: live ticks, and the ids of deleted
  /// ones (tombstones). Follows `nextCursor` until the last page.
  public func indexTicks(since: Timestamp?, pageSize: Int = ticksPageSize)
    async throws(RelayError) -> (ticks: [Tick], deleted: [UUID]) {
    struct Page: Decodable { var ticks: [WireTick]; var nextCursor: String? }
    var ticks: [Tick] = []
    var deleted: [UUID] = []
    var cursor: String?
    repeat {
      var query = [URLQueryItem(name: "limit", value: String(pageSize))]
      if let since { query.insert(URLQueryItem(name: "since", value: since.description), at: 0) }
      if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
      let page: Page = try await send("GET", "v1/ticks", query: query)
      for wire in page.ticks {
        guard let id = UUID(uuidString: wire.id) else { continue }
        if wire.deleted == true {
          deleted.append(id)
        } else {
          ticks.append(Tick(id: id, signal: wire.signal, at: wire.at))
        }
      }
      cursor = page.nextCursor
    } while cursor != nil
    return (ticks, deleted)
  }

  // MARK: - Plumbing

  struct WireTick: Codable {
    var id: String
    var signal: String
    var at: Timestamp
    var deleted: Bool?
  }

  private struct NoBody: Encodable {}

  private struct ErrorBody: Decodable {
    struct Detail: Decodable {
      var code: String
      var message: String
      var issues: [Issue]?
      var ids: [String]?
    }
    struct Issue: Decodable { var path: String; var message: String }
    var error: Detail
  }

  private static func pathSegment(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? value
  }

  private func send<Response: Decodable>(
    _ method: String, _ path: String, query: [URLQueryItem] = [], authorized: Bool = true
  ) async throws(RelayError) -> Response {
    try await send(method, path, query: query, body: Optional<NoBody>.none, authorized: authorized)
  }

  private func send<Body: Encodable, Response: Decodable>(
    _ method: String, _ path: String, query: [URLQueryItem] = [], body: Body?, authorized: Bool = true
  ) async throws(RelayError) -> Response {
    var bodyData: Data?
    if let body {
      do { bodyData = try JSONEncoder().encode(body) } catch { throw .transport(error) }
    }
    let (data, _) = try await raw(method, path, query: query, body: bodyData, authorized: authorized,
                                  expecting: [200, 201])
    do {
      return try JSONDecoder().decode(Response.self, from: data)
    } catch {
      throw .transport(error)
    }
  }

  /// Sends a request and returns the body for an expected status, or throws the
  /// relay's error as a `RelayError`.
  private func raw(
    _ method: String, _ path: String, query: [URLQueryItem] = [], headers: [String: String] = [:],
    body: Data? = nil, authorized: Bool = true, expecting expected: Set<Int>
  ) async throws(RelayError) -> (Data, HTTPURLResponse) {
    var url = baseURL.appending(path: path)
    if !query.isEmpty { url.append(queryItems: query) }
    var request = URLRequest(url: url)
    request.httpMethod = method
    // ETags are handled here, so URLSession's own cache must stay out of the way.
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    if authorized {
      guard let key = credentials.deviceKey(), !key.isEmpty else { throw .notPaired }
      request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    }
    if let body {
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      throw .transport(error)
    }
    guard let http = response as? HTTPURLResponse else { throw .transport(URLError(.badServerResponse)) }
    if expected.contains(http.statusCode) { return (data, http) }
    throw Self.error(status: http.statusCode, data: data)
  }

  private static func error(status: Int, data: Data) -> RelayError {
    let detail = try? JSONDecoder().decode(ErrorBody.self, from: data).error
    let code = detail?.code ?? "http_\(status)"
    let message = detail?.message ?? HTTPURLResponse.localizedString(forStatusCode: status)
    switch (status, code) {
    case (401, _):
      return .unauthorized
    case (422, "invalid_document"):
      return .invalidPlan((detail?.issues ?? []).map { ValidationIssue(path: $0.path, message: $0.message) })
    case (409, _):
      return .conflict((detail?.ids ?? []).compactMap(UUID.init(uuidString:)))
    default:
      return .server(status: status, code: code, message: message)
    }
  }
}

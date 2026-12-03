import Foundation
@testable import EbbKit

/// A fake relay. Each stub has its own URLSession whose requests carry an
/// "X-Stub-ID" header; `StubURLProtocol` routes them back here, so tests run in
/// parallel without sharing state, and nothing touches the network.
final class RelayStub: @unchecked Sendable {
  struct Reply: Sendable {
    var status: Int
    var headers: [String: String] = [:]
    var body: Data = Data()

    static func json(_ status: Int = 200, _ text: String, headers: [String: String] = [:]) -> Reply {
      Reply(status: status, headers: headers.merging(["Content-Type": "application/json"]) { a, _ in a },
            body: Data(text.utf8))
    }

    static func error(_ status: Int, _ code: String, message: String = "nope", extra: String = "") -> Reply {
      .json(status, #"{"error":{"code":"\#(code)","message":"\#(message)"\#(extra)}}"#)
    }

    static let empty = Reply.json(200, "{}")
  }

  struct Recorded {
    var method: String
    var url: URL
    var headers: [String: String]
    var body: Data?

    var path: String { url.path() }
    var query: String? { url.query() }
    func header(_ name: String) -> String? {
      headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
    var json: Any? { body.flatMap { try? JSONSerialization.jsonObject(with: $0) } }
  }

  typealias Handler = @Sendable (Recorded) -> Reply

  let id = UUID().uuidString
  let session: URLSession
  /// Seconds to wait before each reply.
  var delay: TimeInterval = 0
  private let lock = NSLock()
  private var handler: Handler
  private var recorded: [Recorded] = []

  init(_ handler: @escaping Handler = { _ in .empty }) {
    self.handler = handler
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubURLProtocol.self]
    config.httpAdditionalHeaders = ["X-Stub-ID": id]
    session = URLSession(configuration: config)
    StubURLProtocol.register(self)
  }

  deinit { StubURLProtocol.unregister(id) }

  func respond(_ handler: @escaping Handler) { lock.withLock { self.handler = handler } }
  var requests: [Recorded] { lock.withLock { recorded } }

  func client(key: String? = "device-key-123", credentials: InMemoryCredentialStore? = nil) -> RelayClient {
    RelayClient(baseURL: URL(string: "https://relay.test")!, session: session,
                credentials: credentials ?? InMemoryCredentialStore(deviceKey: key))
  }

  fileprivate func handle(_ request: Recorded) -> Reply {
    lock.withLock {
      recorded.append(request)
      return handler
    }(request)
  }
}

final class StubURLProtocol: URLProtocol, @unchecked Sendable {
  private nonisolated(unsafe) static var stubs: [String: RelayStub] = [:]
  private static let lock = NSLock()

  static func register(_ stub: RelayStub) { lock.withLock { stubs[stub.id] = stub } }
  static func unregister(_ id: String) { _ = lock.withLock { stubs.removeValue(forKey: id) } }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let id = request.value(forHTTPHeaderField: "X-Stub-ID") ?? ""
    guard let stub = Self.lock.withLock({ Self.stubs[id] }) else {
      client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
      return
    }
    let recorded = RelayStub.Recorded(
      method: request.httpMethod ?? "GET",
      url: request.url!,
      headers: request.allHTTPHeaderFields ?? [:],
      body: request.httpBody ?? request.httpBodyStream.map(Self.read))
    let reply = stub.handle(recorded)
    let finish: @Sendable () -> Void = { [self] in
      let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                     headerFields: reply.headers)!
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      if !reply.body.isEmpty { client?.urlProtocol(self, didLoad: reply.body) }
      client?.urlProtocolDidFinishLoading(self)
    }
    if stub.delay > 0 {
      DispatchQueue.global().asyncAfter(deadline: .now() + stub.delay, execute: finish)
    } else {
      finish()
    }
  }

  override func stopLoading() {}

  private static func read(_ stream: InputStream) -> Data {
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
      let count = stream.read(&buffer, maxLength: buffer.count)
      if count <= 0 { break }
      data.append(buffer, count: count)
    }
    return data
  }
}

// MARK: - Fixtures

enum SyncFixture {
  static let invalidPlan = Data(#"{"version": 2, "surfaces": {}}"#.utf8)

  static func planReply(_ data: Data = Fixture.sampleDocument, version: Int = 7) -> RelayStub.Reply {
    RelayStub.Reply(status: 200, headers: [
      "Content-Type": "application/json",
      "ETag": "\"\(version)\"",
      "Ebb-Plan-Version": "\(version)",
      "Ebb-Plan-Updated-At": "2026-12-01T04:00:00Z",
    ], body: data)
  }

  static func ticksReply(_ ticks: [(UUID, String, String, Bool)], nextCursor: String? = nil) -> RelayStub.Reply {
    let items = ticks.map { id, signal, at, deleted in
      #"{"id":"\#(id.uuidString.lowercased())","signal":"\#(signal)","at":"\#(at)","deleted":\#(deleted)}"#
    }
    let cursor = nextCursor.map { "\"\($0)\"" } ?? "null"
    return .json(200, #"{"ticks":[\#(items.joined(separator: ","))],"nextCursor":\#(cursor)}"#)
  }

  /// A relay where everything succeeds with nothing new.
  static func quietRelay(_ request: RelayStub.Recorded) -> RelayStub.Reply {
    switch (request.method, request.path) {
    case ("POST", "/v1/ticks"): return .json(200, #"{"received":1}"#)
    case ("DELETE", _): return .json(200, "{}")
    case ("GET", "/v1/plan"): return RelayStub.Reply(status: 304)
    case ("GET", "/v1/ticks"): return .json(200, #"{"ticks":[],"nextCursor":null}"#)
    default: return .error(404, "not_found")
    }
  }
}

/// Runs `body` with a store in a fresh temporary directory, removed afterwards.
func withTempStoreAsync<T>(_ body: (EbbStore) async throws -> T) async rethrows -> T {
  let directory = FileManager.default.temporaryDirectory.appending(path: "ebb-sync-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: directory) }
  return try await body(EbbStore(directory: directory))
}

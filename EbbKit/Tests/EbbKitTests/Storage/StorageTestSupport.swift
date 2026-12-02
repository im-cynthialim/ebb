import Foundation
@testable import EbbKit

// Shared by the storage tests.


let toronto = TimeZone(identifier: "America/Toronto")!
let tokyo = TimeZone(identifier: "Asia/Tokyo")!

func moment(_ string: String) -> Timestamp { Timestamp(string)! }
func day(_ string: String) -> LocalDate { LocalDate(string)! }

/// Runs `body` with a store in a fresh temporary directory, removed afterwards.
func withTempStore<T>(_ body: (EbbStore) throws -> T) rethrows -> T {
  let directory = FileManager.default.temporaryDirectory.appending(path: "ebb-store-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: directory) }
  return try body(EbbStore(directory: directory))
}

extension EbbStore {
  /// Files in the store's directory, sorted, without the lock file.
  var fileNames: [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? [])
      .filter { $0 != ".lock" }.sorted()
  }

  func writeRaw(_ text: String, to name: String) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: directory.appending(path: name))
  }
}

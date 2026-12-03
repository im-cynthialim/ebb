//
//  StoreFiles.swift
//  EbbKit
//
//  The file plumbing under EbbStore: one lock for the directory, atomic JSON
//  writes, and forgiving reads.
//
//  Locking: the app, the widget extension and the check-tap App Intent run in
//  different processes on the same App Group directory. Every store operation
//  (reads too) runs inside `withLock`, which holds an exclusive `flock` on
//  `.lock` in that directory. `flock` locks belong to an open file description,
//  so they exclude other processes and also other threads and other `EbbStore`
//  values in this process (each call opens the file afresh). The lock is held
//  only for one small read-modify-write, never across a suspension point, so a
//  suspended process never sits on it. Nothing is cached between calls: every
//  operation reads the current files, which is what keeps two writers from
//  losing each other's ticks.
//
//  Writes go to a temporary file that replaces the old one (`.atomic`), so a
//  reader never sees half a file even if a process dies mid-write.
//
//  Reads: a missing file is the empty default. A file that can't be decoded is
//  moved aside as "<name>.corrupt-<time>.json" (kept, not deleted) and treated
//  as empty. A file that exists but can't be read at all (say, protected before
//  first unlock) is an error, so a write never replaces data it couldn't see.
//

import Foundation

enum StoreFile: String {
  case plan = "plan.json"
  case ticks = "ticks.json"
  case apps = "apps.json"
  case sync = "sync.json"
}

extension EbbStore {
  func url(_ file: StoreFile) -> URL { directory.appending(path: file.rawValue) }

  /// Runs `body` holding the directory's lock.
  func withLock<T>(_ body: () throws -> T) throws -> T {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let fd = open(directory.appending(path: ".lock").path(percentEncoded: false), O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
    guard fd >= 0 else { throw Self.posixError() }
    defer { close(fd) }
    while flock(fd, LOCK_EX) != 0 {
      guard errno == EINTR else { throw Self.posixError() }
    }
    defer { flock(fd, LOCK_UN) }
    return try body()
  }

  /// For reads that can't throw: the default if the store can't be read.
  func readingOr<T>(_ fallback: T, _ body: () throws -> T) -> T {
    (try? withLock(body)) ?? fallback
  }

  /// The file's bytes, or nil if there's no file.
  func data(_ file: StoreFile) throws -> Data? {
    do {
      return try Data(contentsOf: url(file))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    }
  }

  /// The decoded file, or nil if it's missing or corrupt (and then moved aside).
  func read<T: Decodable>(_ type: T.Type, from file: StoreFile) throws -> T? {
    guard let data = try data(file) else { return nil }
    do {
      return try JSONDecoder().decode(T.self, from: data)
    } catch {
      quarantine(file)
      return nil
    }
  }

  func write<T: Encodable>(_ value: T, to file: StoreFile) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try write(encoder.encode(value), to: file)
  }

  func write(_ data: Data, to file: StoreFile) throws {
    try data.write(to: url(file), options: .atomic)
  }

  /// Moves a bad file aside so it can be looked at later, instead of deleting it.
  func quarantine(_ file: StoreFile) {
    let stamp = Int(Date().timeIntervalSince1970)
    let base = (file.rawValue as NSString).deletingPathExtension
    let name = "\(base).corrupt-\(stamp)-\(UUID().uuidString.prefix(8)).json"
    try? FileManager.default.moveItem(at: url(file), to: directory.appending(path: name))
  }

  private static func posixError() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }
}

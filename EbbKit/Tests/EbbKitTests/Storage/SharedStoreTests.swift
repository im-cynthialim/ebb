import Foundation
import Testing
@testable import EbbKit

/// Two stores on one directory stand in for the app and the widget.
@Suite("Two writers")
struct SharedStoreTests {
  @Test func interleavedWritesKeepEveryTick() throws {
    try withTempStore { app in
      let widget = EbbStore(directory: app.directory)
      try app.tick("devo", at: moment("2026-12-01T12:00:00Z"))
      try widget.tick("gym", at: moment("2026-12-01T12:01:00Z"))
      try widget.tick("read", at: moment("2026-12-01T12:02:00Z"))
      try app.untick("gym", on: day("2026-12-01"), in: toronto)

      #expect(app.ticks().map(\.signal) == ["read", "devo"])
      #expect(widget.ticks() == app.ticks())
    }
  }

  @Test func concurrentWritesKeepEveryTick() {
    withTempStore { app in
      let widget = EbbStore(directory: app.directory)
      let start = Date(timeIntervalSince1970: 1_800_000_000)
      DispatchQueue.concurrentPerform(iterations: 100) { i in
        let store = i.isMultiple(of: 2) ? app : widget
        _ = try? store.tick("s\(i)", at: Timestamp(start.addingTimeInterval(Double(i))))
      }
      #expect(app.ticks().count == 100)
      #expect(Set(widget.ticks().map(\.signal)).count == 100)
      #expect(app.pendingChanges().addedTicks.count == 100)
    }
  }
}

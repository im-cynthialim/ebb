import Foundation
import Testing
@testable import EbbKit

@Suite("Redraw timeline")
struct TimelineTests {
  var utc: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
  }

  func date(_ s: String) -> Date {
    let f = ISO8601DateFormatter()
    return f.date(from: s)!
  }

  @Test func collectsEveryWindowEdge() throws {
    let doc = try sample()
    #expect(doc.timeEdges == [TimeOfDay("05:00")!, TimeOfDay("17:00")!, TimeOfDay("21:00")!, .endOfDay])
  }

  @Test func redrawsAtEdgesAndMidnight() throws {
    let doc = try sample()
    let dates = doc.redrawDates(after: date("2026-11-30T12:00:00Z"),
                                until: date("2026-12-01T12:00:00Z"), calendar: utc)
    #expect(dates == [
      date("2026-11-30T17:00:00Z"),
      date("2026-11-30T21:00:00Z"),
      date("2026-12-01T00:00:00Z"),
      date("2026-12-01T05:00:00Z"),
    ])
  }
}

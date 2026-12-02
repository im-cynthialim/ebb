import Foundation
import Testing
@testable import EbbKit

@Suite("UTC timestamps")
struct TimestampTests {
  let toronto = TimeZone(identifier: "America/Toronto")!
  let tokyo = TimeZone(identifier: "Asia/Tokyo")!
  let utc = TimeZone(identifier: "UTC")!

  @Test func parsesUTCOnly() {
    #expect(Timestamp("2026-12-01T04:00:00Z") != nil)
    #expect(Timestamp("2026-12-01T04:00:00.250Z") != nil)
    #expect(Timestamp("2026-12-01T04:00:00-05:00") == nil)  // offsets aren't accepted
    #expect(Timestamp("2026-12-01T04:00:00") == nil)        // nor a missing zone
    #expect(Timestamp("2026-12-01") == nil)                 // a day isn't a moment
    #expect(Timestamp("soon") == nil)
  }

  @Test func roundTripsThroughJSONToTheWholeSecond() throws {
    // Milliseconds are accepted on the way in and dropped.
    for string in ["2026-12-01T04:00:00Z", "2026-12-01T04:00:00.250Z", "2026-12-01T04:00:00.000Z"] {
      let data = Data("\"\(string)\"".utf8)
      let moment = try JSONDecoder().decode(Timestamp.self, from: data)
      #expect(String(decoding: try JSONEncoder().encode(moment), as: UTF8.self) == "\"2026-12-01T04:00:00Z\"")
    }
    #expect(Timestamp("2026-12-01T04:00:00.999Z") == Timestamp("2026-12-01T04:00:00Z"))
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(Timestamp.self, from: Data("\"2026-12-01T04:00:00+09:00\"".utf8))
    }
  }

  @Test func becomesADayWhereThePhoneIs() {
    let lateNight = Timestamp("2026-12-01T04:00:00Z")!  // 11pm Nov 30 in Toronto
    #expect(lateNight.day(in: toronto) == LocalDate("2026-11-30"))
    #expect(lateNight.timeOfDay(in: toronto) == TimeOfDay("23:00"))
    #expect(lateNight.weekday(in: toronto) == .mon)
    #expect(lateNight.day(in: utc) == LocalDate("2026-12-01"))
    #expect(lateNight.day(in: tokyo) == LocalDate("2026-12-01"))
  }

  @Test func followsDaylightSaving() {
    // Toronto switches to EDT on 2026-03-08: 17:00 local is 22:00Z before, 21:00Z after.
    #expect(Timestamp("2026-03-07T22:00:00Z")!.timeOfDay(in: toronto) == TimeOfDay("17:00"))
    #expect(Timestamp("2026-03-09T21:00:00Z")!.timeOfDay(in: toronto) == TimeOfDay("17:00"))
  }

  @Test func alwaysGregorian() {
    // Days come from a time zone only, never the phone's calendar setting, so a
    // phone set to the Hebrew calendar can't produce "month 13".
    let moment = Timestamp("2026-08-20T12:00:00Z")!
    #expect(moment.day(in: utc) == LocalDate("2026-08-20"))
    #expect(moment.weekday(in: utc) == .thu)
  }
}

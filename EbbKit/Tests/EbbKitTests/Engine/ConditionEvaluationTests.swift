import Foundation
import Testing
@testable import EbbKit

@Suite("Conditions at a moment")
struct ConditionEvaluationTests {
  let window = Condition.between(TimeOfDay("17:00")!, TimeOfDay("21:00")!)

  @Test func windowIncludesStartButNotEnd() {
    #expect(!window.isSatisfied(in: at(monday, "16:59")))
    #expect(window.isSatisfied(in: at(monday, "17:00")))
    #expect(window.isSatisfied(in: at(monday, "20:59")))
    #expect(!window.isSatisfied(in: at(monday, "21:00")))
  }

  @Test func weekdaysAndSignals() {
    let weekdays = Condition.days([.mon, .tue, .wed, .thu, .fri])
    #expect(weekdays.isSatisfied(in: at(monday, "12:00")))
    #expect(!weekdays.isSatisfied(in: at(monday.adding(days: -2), "12:00")))  // Saturday

    let log = SignalLog([monday: ["devo"]])
    #expect(Condition.signal("devo").isSatisfied(in: at(monday, "08:00", log: log)))
    #expect(!Condition.not(.signal("devo")).isSatisfied(in: at(monday, "08:00", log: log)))
    // Yesterday's signal doesn't count today.
    #expect(!Condition.signal("devo").isSatisfied(in: at(monday.adding(days: 1), "08:00", log: log)))
  }

  @Test func contextFromAMoment() {
    // 11pm Monday in Toronto is 04:00Z Tuesday.
    let context = DayContext(at: Timestamp("2026-12-01T04:00:00Z")!,
                             in: TimeZone(identifier: "America/Toronto")!)
    #expect(context.date == monday)
    #expect(context.time == TimeOfDay("23:00"))
    #expect(context.weekday == .mon)
  }

  @Test func emptyAllIsFalseEmptyAnyIsFalse() {
    #expect(!Condition.all([]).isSatisfied(in: at(monday, "12:00")))
    #expect(!Condition.any([]).isSatisfied(in: at(monday, "12:00")))
  }
}

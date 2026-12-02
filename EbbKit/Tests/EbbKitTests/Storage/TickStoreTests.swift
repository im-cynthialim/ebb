import Foundation
import Testing
@testable import EbbKit

@Suite("Ticks and fixes")
struct TickStoreTests {
  @Test func tickUntickToggle() throws {
    try withTempStore { store in
      let morning = moment("2026-12-01T13:00:00Z")  // 08:00 in Toronto
      let today = morning.day(in: toronto)

      try store.tick("devo", at: morning)
      try store.tick("devo", at: moment("2026-12-01T14:00:00Z"))
      try store.tick("gym", at: morning)
      #expect(store.signalLog(in: toronto).signals(on: today) == ["devo", "gym"])

      // Unticking removes every devo tick that day, and only those.
      let removed = try store.untick("devo", on: today, in: toronto)
      #expect(removed.count == 2)
      #expect(store.ticks().map(\.signal) == ["gym"])

      #expect(try store.toggle("devo", at: morning, in: toronto) == true)
      #expect(store.signalLog(in: toronto).signals(on: today) == ["devo", "gym"])
      #expect(try store.toggle("devo", at: morning, in: toronto) == false)
      #expect(store.signalLog(in: toronto).signals(on: today) == ["gym"])
    }
  }

  @Test func untickLeavesOtherDaysAlone() throws {
    try withTempStore { store in
      try store.tick("devo", at: moment("2026-11-30T13:00:00Z"))
      try store.tick("devo", at: moment("2026-12-01T13:00:00Z"))
      try store.untick("devo", on: day("2026-12-01"), in: toronto)
      #expect(store.ticks().map(\.at) == [moment("2026-11-30T13:00:00Z")])
    }
  }

  @Test func ticksGroupIntoDaysInTheGivenTimeZone() throws {
    try withTempStore { store in
      try store.tick("devo", at: moment("2026-12-01T04:00:00Z"))
      #expect(store.signalLog(in: toronto).days == [day("2026-11-30"): ["devo"]])
      #expect(store.signalLog(in: tokyo).days == [day("2026-12-01"): ["devo"]])

      // Unticking is by local day too.
      try store.untick("devo", on: day("2026-12-01"), in: toronto)
      #expect(store.ticks().count == 1)
      try store.untick("devo", on: day("2026-12-01"), in: tokyo)
      #expect(store.ticks().isEmpty)
    }
  }

  @Test func signalLogIgnoresTombstonedTicks() {
    let tick = Tick(signal: "gym", at: moment("2026-12-01T13:00:00Z"))
    let log = TickLog(ticks: [tick], removed: [tick.id])
    #expect(log.signalLog(in: toronto).days.isEmpty)
  }

  @Test func fixingADayEditsItsTicks() throws {
    try withTempStore { store in
      let sunday = day("2026-11-29")
      let gym = Habit(countsWhen: .any([.signal("gym"), .signal("rest")]))
      let routine = Habit(countsWhen: .all([.signal("devo"), .signal("read")]))

      // Done adds the first signal that makes it count, at noon on that day.
      try store.setHabit(gym, on: sunday, done: true, in: toronto)
      #expect(store.ticks().map(\.signal) == ["gym"])
      #expect(store.ticks().first?.day(in: toronto) == sunday)
      // Already done: nothing more is added.
      try store.setHabit(gym, on: sunday, done: true, in: toronto)
      #expect(store.ticks().count == 1)

      // An all-of rule gets every signal it needs.
      try store.setHabit(routine, on: sunday, done: true, in: toronto)
      #expect(Set(store.ticks().map(\.signal)) == ["gym", "devo", "read"])
      #expect(routine.counts(on: sunday, log: store.signalLog(in: toronto)))

      // Not done removes that day's ticks for the habit's signals only.
      try store.setHabit(gym, on: sunday, done: false, in: toronto)
      #expect(Set(store.ticks().map(\.signal)) == ["devo", "read"])
      #expect(!gym.counts(on: sunday, log: store.signalLog(in: toronto)))
    }
  }

  @Test func dayContextFeedsTheResolver() throws {
    try withTempStore { store in
      let doc = try store.savePlan(Fixture.sampleDocument)
      let seven = moment("2026-11-30T12:00:00Z")  // Mon 07:00 in Toronto

      let before = doc.resolve(\.widget, in: store.dayContext(at: seven, in: toronto))
      #expect(before.lock?.gates == ["morning"])

      try store.toggle("devo", at: seven, in: toronto)
      let context = store.dayContext(at: moment("2026-11-30T12:30:00Z"), in: toronto)
      #expect(context.todaysSignals == ["devo"])
      let after = doc.resolve(\.widget, in: context)
      #expect(after.lock == nil)
    }
  }
}

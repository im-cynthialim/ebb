import Foundation
import Testing
@testable import EbbKit

@Suite("Habits")
struct HabitTests {
  let gym = Habit(name: "gym", countsWhen: .any([.signal("gym"), .signal("rest")]))

  @Test func eitherSignalCountsTheDay() {
    let log = SignalLog([monday: ["rest"], monday.adding(days: -1): ["gym"]])
    #expect(gym.counts(on: monday, log: log))
    #expect(gym.counts(on: monday.adding(days: -1), log: log))
    #expect(!gym.counts(on: monday.adding(days: -2), log: log))
  }

  @Test func oneSignalCanCountForSeveralHabits() {
    let cardio = Habit(countsWhen: .any([.signal("run"), .signal("swim")]))
    let move = Habit(countsWhen: .any([.signal("run"), .signal("gym")]))
    let log = SignalLog([monday: ["run"]])
    #expect(cardio.counts(on: monday, log: log))
    #expect(move.counts(on: monday, log: log))
  }

  @Test func bothRequiredWithAll() {
    let routine = Habit(countsWhen: .all([.signal("devo"), .signal("read")]))
    #expect(!routine.counts(on: monday, log: SignalLog([monday: ["devo"]])))
    #expect(routine.counts(on: monday, log: SignalLog([monday: ["devo", "read"]])))
  }

  @Test func monthHasTheRightNumberOfDots() {
    #expect(HabitMath.daysInMonth(year: 2026, month: 11) == 30)
    #expect(HabitMath.daysInMonth(year: 2026, month: 12) == 31)
    #expect(HabitMath.daysInMonth(year: 2026, month: 2) == 28)
    #expect(HabitMath.daysInMonth(year: 2028, month: 2) == 29)
  }

  @Test func dotStates() {
    let today = LocalDate("2026-12-03")!
    let log = SignalLog([LocalDate("2026-12-01")!: ["gym"]])
    let dots = HabitMath.monthDots(for: gym, today: today, log: log)
    #expect(dots.count == 31)
    #expect(Array(dots.prefix(4)) == [.done, .missed, .today, .upcoming])

    let doneToday = HabitMath.monthDots(for: gym, today: today,
                                        log: SignalLog([today: ["gym"]]))
    #expect(doneToday[2] == .done)
  }

  @Test func streakSurvivesAnUnfinishedToday() {
    let log = SignalLog([
      monday.adding(days: -1): ["gym"],
      monday.adding(days: -2): ["rest"],
      monday.adding(days: -3): ["gym"],
      monday.adding(days: -5): ["gym"],  // gap on -4
    ])
    #expect(HabitMath.streak(for: gym, today: monday, log: log) == 3)

    var withToday = log
    withToday.days[monday] = ["gym"]
    #expect(HabitMath.streak(for: gym, today: monday, log: withToday) == 4)

    #expect(HabitMath.streak(for: gym, today: monday, log: SignalLog()) == 0)
  }

  @Test func datesCrossMonthsAndYears() {
    #expect(LocalDate("2026-12-31")!.adding(days: 1) == LocalDate("2027-01-01"))
    #expect(LocalDate("2028-03-01")!.adding(days: -1) == LocalDate("2028-02-29"))
    #expect(monday.weekday == .mon)
  }
}

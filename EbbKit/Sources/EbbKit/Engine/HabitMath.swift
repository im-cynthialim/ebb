//
//  HabitMath.swift
//  EbbKit
//
//  Habit days, month dots and streaks, worked out from the signal log.
//  Nothing here is stored: it's recomputed whenever something is drawn.
//

import Foundation

public enum DotState: String, Hashable, Sendable {
  /// The day counted.
  case done
  /// A past day that didn't count.
  case missed
  /// Today, not counted yet.
  case today
  /// A future day.
  case upcoming
}

extension Habit {
  /// Whether `day` counts: a manual fix if there is one, otherwise the rule.
  public func counts(on day: LocalDate, id: String, log: SignalLog, overrides: HabitOverrides) -> Bool {
    if let fixed = overrides[id]?[day] { return fixed }
    return countsWhen.isSatisfied(bySignals: log.signals(on: day))
  }
}

public enum HabitMath {
  /// One dot per day of the month containing `today`: 28, 29, 30 or 31.
  public static func monthDots(for habit: Habit, id: String, today: LocalDate,
                               log: SignalLog, overrides: HabitOverrides = [:]) -> [DotState] {
    monthDots(for: habit, id: id, year: today.year, month: today.month, today: today, log: log, overrides: overrides)
  }

  /// One dot per day of any month, judged against `today` (for history in the app).
  public static func monthDots(for habit: Habit, id: String, year: Int, month: Int, today: LocalDate,
                               log: SignalLog, overrides: HabitOverrides = [:]) -> [DotState] {
    (1...daysInMonth(year: year, month: month)).map { dayNumber in
      let day = LocalDate(year: year, month: month, day: dayNumber)!
      if day > today { return .upcoming }
      if habit.counts(on: day, id: id, log: log, overrides: overrides) { return .done }
      return day == today ? .today : .missed
    }
  }

  /// Days in a row the habit counted, ending today, or yesterday if today isn't done yet.
  /// An unfinished today doesn't break a streak.
  public static func streak(for habit: Habit, id: String, today: LocalDate,
                            log: SignalLog, overrides: HabitOverrides = [:]) -> Int {
    var day = today
    if !habit.counts(on: day, id: id, log: log, overrides: overrides) {
      day = day.adding(days: -1)
    }
    var count = 0
    while habit.counts(on: day, id: id, log: log, overrides: overrides) {
      count += 1
      day = day.adding(days: -1)
      if count >= 3660 { break }  // ten years: stop runaway loops on odd data
    }
    return count
  }

  public static func daysInMonth(year: Int, month: Int) -> Int {
    var c = DateComponents()
    c.year = year
    c.month = month
    let date = Calendar.gregorianUTC.date(from: c)!
    return Calendar.gregorianUTC.range(of: .day, in: .month, for: date)!.count
  }
}

extension LocalDate {
  /// The day `days` after (or before, if negative) this one.
  public func adding(days: Int) -> LocalDate {
    var c = DateComponents()
    c.year = year
    c.month = month
    c.day = day
    let date = Calendar.gregorianUTC.date(from: c)!
    let moved = Calendar.gregorianUTC.date(byAdding: .day, value: days, to: date)!
    return LocalDate(moved, in: TimeZone(identifier: "UTC")!)
  }

  public var weekday: Weekday {
    var c = DateComponents()
    c.year = year
    c.month = month
    c.day = day
    let date = Calendar.gregorianUTC.date(from: c)!
    return Weekday(calendarWeekday: Calendar.gregorianUTC.component(.weekday, from: date))
  }
}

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
  /// Whether `day` counts: the habit's rule over that day's signals. A manual
  /// fix in the app is just a tick added or removed on that day.
  public func counts(on day: LocalDate, log: SignalLog) -> Bool {
    countsWhen.isSatisfied(bySignals: log.signals(on: day))
  }
}

public enum HabitMath {
  /// One dot per day of the month containing `today`: 28, 29, 30 or 31.
  public static func monthDots(for habit: Habit, today: LocalDate, log: SignalLog) -> [DotState] {
    monthDots(for: habit, year: today.year, month: today.month, today: today, log: log)
  }

  /// One dot per day of any month, judged against `today` (for history in the app).
  public static func monthDots(for habit: Habit, year: Int, month: Int, today: LocalDate,
                               log: SignalLog) -> [DotState] {
    (1...daysInMonth(year: year, month: month)).map { dayNumber in
      let day = LocalDate(year: year, month: month, day: dayNumber)!
      if day > today { return .upcoming }
      if habit.counts(on: day, log: log) { return .done }
      return day == today ? .today : .missed
    }
  }

  /// Days in a row the habit counted, ending today, or yesterday if today isn't done yet.
  /// An unfinished today doesn't break a streak.
  public static func streak(for habit: Habit, today: LocalDate, log: SignalLog) -> Int {
    var day = today
    if !habit.counts(on: day, log: log) {
      day = day.adding(days: -1)
    }
    var count = 0
    while habit.counts(on: day, log: log) {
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

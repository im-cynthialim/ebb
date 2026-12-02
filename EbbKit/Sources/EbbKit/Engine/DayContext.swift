//
//  DayContext.swift
//  EbbKit
//
//  Everything the engine needs to answer questions about a moment: the date and
//  time, and what has happened (signals). The engine never reads storage itself;
//  callers build this from the store and pass it in, so tests can use fixed days.
//

import Foundation

/// What happened on each day: the signals recorded (ticks, plus any set by Instinct, like "rest").
public struct SignalLog: Hashable, Sendable {
  public var days: [LocalDate: Set<String>]

  public init(_ days: [LocalDate: Set<String>] = [:]) {
    self.days = days
  }

  public func signals(on day: LocalDate) -> Set<String> {
    days[day] ?? []
  }
}

/// Manual habit fixes made in the app: habit id → day → counts or not.
/// A fix wins over the habit's rule for that day.
public typealias HabitOverrides = [String: [LocalDate: Bool]]

/// A moment to evaluate the document at.
public struct DayContext: Sendable {
  public var date: LocalDate
  public var time: TimeOfDay
  public var weekday: Weekday
  public var log: SignalLog
  public var overrides: HabitOverrides

  public init(date: LocalDate, time: TimeOfDay, weekday: Weekday,
              log: SignalLog = SignalLog(), overrides: HabitOverrides = [:]) {
    self.date = date
    self.time = time
    self.weekday = weekday
    self.log = log
    self.overrides = overrides
  }

  /// The context for a real moment, as seen in `timeZone` (the phone's, by default).
  public init(at moment: Timestamp, in timeZone: TimeZone = .current,
              log: SignalLog = SignalLog(), overrides: HabitOverrides = [:]) {
    self.date = moment.day(in: timeZone)
    self.time = moment.timeOfDay(in: timeZone)
    self.weekday = moment.weekday(in: timeZone)
    self.log = log
    self.overrides = overrides
  }

  /// Signals recorded today.
  public var todaysSignals: Set<String> { log.signals(on: date) }
}

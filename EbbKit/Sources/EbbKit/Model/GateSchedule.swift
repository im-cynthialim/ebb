//
//  GateSchedule.swift
//  EbbKit
//
//  When something shows, as the editor offers it: on some days, in an
//  optional time window. A `visible` rule that's only that ("weekdays 6–11")
//  can be edited this way; any other (say "until devo is done") is shown as a
//  sentence instead.
//

import Foundation

public struct GateSchedule: Hashable, Sendable {
  public var days: Set<Weekday>
  /// The time window; nil means all day.
  public var window: (from: TimeOfDay, to: TimeOfDay)?

  public init(days: Set<Weekday> = Set(Weekday.allCases), window: (from: TimeOfDay, to: TimeOfDay)? = nil) {
    self.days = days
    self.window = window
  }

  /// The schedule a `visible` rule describes, or nil if it isn't only days
  /// and a time window. No rule means every day, all day.
  public init?(_ condition: Condition?) {
    switch condition {
    case nil:
      self.init()
    case .days(let days)?:
      self.init(days: days)
    case .between(let from, let to)?:
      self.init(window: (from, to))
    case .all(let items)? where items.count == 2:
      var days: Set<Weekday>?
      var window: (TimeOfDay, TimeOfDay)?
      for item in items {
        switch item {
        case .days(let d) where days == nil: days = d
        case .between(let from, let to) where window == nil: window = (from, to)
        default: return nil
        }
      }
      guard let days, let window else { return nil }
      self.init(days: days, window: window)
    default:
      return nil
    }
  }

  /// The `visible` rule for this schedule; nil when it's every day, all day.
  public var condition: Condition? {
    let everyDay = days == Set(Weekday.allCases)
    let between = window.map { Condition.between($0.from, $0.to) }
    switch (everyDay, between) {
    case (true, nil): return nil
    case (true, let between?): return between
    case (false, nil): return .days(days)
    case (false, let between?): return .all([.days(days), between])
    }
  }

  /// Whether it can be saved: some day picked, and a window that ends after it starts.
  public var isValid: Bool {
    !days.isEmpty && (window.map { $0.from < $0.to } ?? true)
  }

  /// "weekdays 6–11 am", "every day", "mon, wed · from 8 pm".
  public var summary: String {
    let dayText = Self.describe(days)
    guard let window else { return dayText }
    let timeText = Self.describe(window.from, window.to)
    return days == Set(Weekday.allCases) ? timeText : "\(dayText) \(timeText)"
  }

  public static func == (lhs: GateSchedule, rhs: GateSchedule) -> Bool {
    lhs.days == rhs.days && lhs.window?.from == rhs.window?.from && lhs.window?.to == rhs.window?.to
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(days)
    hasher.combine(window?.from)
    hasher.combine(window?.to)
  }

  // MARK: - Words

  static func describe(_ days: Set<Weekday>) -> String {
    let weekdays: Set<Weekday> = [.mon, .tue, .wed, .thu, .fri]
    switch days {
    case Set(Weekday.allCases): return "every day"
    case weekdays: return "weekdays"
    case [.sat, .sun]: return "weekends"
    case []: return "never"
    default: return Weekday.allCases.filter(days.contains).map(\.rawValue).joined(separator: ", ")
    }
  }

  /// "6–11 am", "11 am–1 pm", "from 8 pm", "until noon".
  static func describe(_ from: TimeOfDay, _ to: TimeOfDay) -> String {
    let start = from == .startOfDay
    let end = to == .endOfDay
    if start && end { return "all day" }
    if start { return "until \(clock(to))" }
    if end { return "from \(clock(from))" }
    let samePeriod = (from.hour < 12) == (to.hour < 12) && to.hour != 12 && from.hour != 12
    return samePeriod
      ? "\(clock(from, period: false))–\(clock(to))"
      : "\(clock(from))–\(clock(to))"
  }

  /// "6 am", "6:30 pm", "noon", "midnight".
  static func clock(_ time: TimeOfDay, period: Bool = true) -> String {
    if time.minute == 0 && time.hour == 12 { return "noon" }
    if time.minute == 0 && (time.hour == 0 || time.hour == 24) { return "midnight" }
    let hour = time.hour % 12 == 0 ? 12 : time.hour % 12
    let digits = time.minute == 0 ? "\(hour)" : String(format: "%d:%02d", hour, time.minute)
    return period ? "\(digits) \(time.hour < 12 ? "am" : "pm")" : digits
  }
}

extension Condition {
  /// The rule in words, e.g. "until devo is done", "weekdays and after gym is done".
  public var summary: String {
    switch self {
    case .signal(let name): return "once \(name) is done"
    case .not(.signal(let name)): return "until \(name) is done"
    case .not(let inner): return "unless \(inner.summary)"
    case .days(let days): return GateSchedule.describe(days)
    case .between(let from, let to): return GateSchedule.describe(from, to)
    case .all(let items):
      if let schedule = GateSchedule(self) { return schedule.summary }
      return items.map(\.summary).joined(separator: " and ")
    case .any(let items): return items.map(\.summary).joined(separator: " or ")
    }
  }
}

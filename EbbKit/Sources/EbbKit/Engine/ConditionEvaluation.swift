//
//  ConditionEvaluation.swift
//  EbbKit
//
//  Answers a Condition for a moment.
//

import Foundation

extension Condition {
  /// Whether the condition holds at `context`'s date and time.
  public func isSatisfied(in context: DayContext) -> Bool {
    isSatisfied(signals: context.todaysSignals, time: context.time, weekday: context.weekday)
  }

  /// Whether a day counts, judged from that day's signals only.
  /// Time parts are treated as false; validation keeps them out of habit rules.
  public func isSatisfied(bySignals signals: Set<String>) -> Bool {
    isSatisfied(signals: signals, time: nil, weekday: nil)
  }

  private func isSatisfied(signals: Set<String>, time: TimeOfDay?, weekday: Weekday?) -> Bool {
    switch self {
    case .signal(let name):
      return signals.contains(name)
    case .between(let from, let to):
      guard let time else { return false }
      return from <= time && time < to
    case .days(let days):
      guard let weekday else { return false }
      return days.contains(weekday)
    case .all(let items):
      return !items.isEmpty && items.allSatisfy { $0.isSatisfied(signals: signals, time: time, weekday: weekday) }
    case .any(let items):
      return items.contains { $0.isSatisfied(signals: signals, time: time, weekday: weekday) }
    case .not(let inner):
      return !inner.isSatisfied(signals: signals, time: time, weekday: weekday)
    }
  }

  /// Every time of day at which this condition could change, from its `between` windows.
  public var timeEdges: Set<TimeOfDay> {
    switch self {
    case .between(let from, let to): return [from, to]
    case .signal, .days: return []
    case .all(let items), .any(let items): return items.reduce(into: []) { $0.formUnion($1.timeEdges) }
    case .not(let inner): return inner.timeEdges
    }
  }
}

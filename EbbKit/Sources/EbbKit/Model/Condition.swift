//
//  Condition.swift
//  EbbKit
//
//  A small expression the phone can answer by itself. Used for:
//  - `visible` on a component: when it shows (time window, weekdays, signals)
//  - `countsWhen` on a habit: which signals make a day count
//
//  JSON forms:
//    {"signal": "gym"}                       that signal happened today
//    {"between": ["17:00", "21:00"]}         current time is in [from, to)
//    {"days": ["mon", "wed", "fri"]}         today is one of these weekdays
//    {"all": [ ... ]}                        every condition is true
//    {"any": [ ... ]}                        at least one is true
//    {"not": { ... }}                        the condition is false
//    "gym"                                   shorthand for {"signal": "gym"}
//

import Foundation

public indirect enum Condition: Hashable, Sendable {
  case signal(String)
  case between(TimeOfDay, TimeOfDay)
  case days(Set<Weekday>)
  case all([Condition])
  case any([Condition])
  case not(Condition)

  /// Every signal name this condition mentions.
  public var signalNames: Set<String> {
    switch self {
    case .signal(let name): return [name]
    case .between, .days: return []
    case .all(let items), .any(let items):
      return items.reduce(into: []) { $0.formUnion($1.signalNames) }
    case .not(let inner): return inner.signalNames
    }
  }

  /// Whether the condition depends on the time of day or weekday.
  /// Habit rules must not: a habit is judged per day, from signals only.
  public var usesTime: Bool {
    switch self {
    case .signal: return false
    case .between, .days: return true
    case .all(let items), .any(let items): return items.contains { $0.usesTime }
    case .not(let inner): return inner.usesTime
    }
  }
}

extension Condition: Codable {
  private enum Key: String, CodingKey { case signal, between, days, all, any, not }

  public init(from decoder: Decoder) throws {
    if let name = try? decoder.singleValueContainer().decode(String.self) {
      self = .signal(name)
      return
    }
    let c = try decoder.container(keyedBy: Key.self)
    guard c.allKeys.count == 1, let key = c.allKeys.first else {
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
        debugDescription: "A condition needs exactly one of: signal, between, days, all, any, not."))
    }
    switch key {
    case .signal:
      self = .signal(try c.decode(String.self, forKey: .signal))
    case .between:
      let pair = try c.decode([TimeOfDay].self, forKey: .between)
      guard pair.count == 2 else {
        throw DecodingError.dataCorruptedError(forKey: .between, in: c,
          debugDescription: "\"between\" takes two times, like [\"17:00\", \"21:00\"].")
      }
      self = .between(pair[0], pair[1])
    case .days:
      self = .days(Set(try c.decode([Weekday].self, forKey: .days)))
    case .all:
      self = .all(try c.decode([Condition].self, forKey: .all))
    case .any:
      self = .any(try c.decode([Condition].self, forKey: .any))
    case .not:
      self = .not(try c.decode(Condition.self, forKey: .not))
    }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Key.self)
    switch self {
    case .signal(let name): try c.encode(name, forKey: .signal)
    case .between(let from, let to): try c.encode([from, to], forKey: .between)
    case .days(let days):
      try c.encode(Weekday.allCases.filter(days.contains), forKey: .days)
    case .all(let items): try c.encode(items, forKey: .all)
    case .any(let items): try c.encode(items, forKey: .any)
    case .not(let inner): try c.encode(inner, forKey: .not)
    }
  }
}

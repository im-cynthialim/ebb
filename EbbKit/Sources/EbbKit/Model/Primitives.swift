//
//  Primitives.swift
//  EbbKit
//
//  Small value types used across the document: a moment (UTC), a calendar day,
//  a time of day, and a weekday. All encode as plain strings so the JSON stays
//  easy to write.
//
//  Time model: moments travel and are stored as UTC timestamps. A moment only
//  becomes a day (or a time of day, or a weekday) on the phone, in the phone's
//  current time zone, and always in the Gregorian calendar whatever calendar
//  the phone is set to.
//

import Foundation

/// A value written in JSON as a single string. Conforming types only say how
/// to parse (`init?(_:)`) and print (`description`); this supplies `Codable`,
/// with an error that names the expected format when parsing fails.
public protocol StringCodable: Codable, CustomStringConvertible {
  init?(_ string: String)
  /// Used in error messages: "Expected <format>, got …".
  static var format: String { get }
}

extension StringCodable {
  public init(from decoder: Decoder) throws {
    let string = try decoder.singleValueContainer().decode(String.self)
    guard let value = Self(string) else {
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
        debugDescription: "Expected \(Self.format), got \"\(string)\"."))
    }
    self = value
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(description)
  }
}

// MARK: - Days

/// A calendar day with no time or time zone, written "yyyy-MM-dd".
public struct LocalDate: Hashable, Comparable, Sendable, StringCodable {
  public static let format = "a date like \"2026-12-01\""

  public let year: Int
  public let month: Int
  public let day: Int

  public init?(year: Int, month: Int, day: Int) {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    // Reject impossible days like Feb 30.
    guard (1...12).contains(month), (1...31).contains(day),
          let date = Calendar.gregorianUTC.date(from: components),
          Calendar.gregorianUTC.component(.day, from: date) == day else { return nil }
    self.year = year
    self.month = month
    self.day = day
  }

  public init?(_ string: String) {
    let parts = string.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
          let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
    self.init(year: y, month: m, day: d)
  }

  /// The day `date` falls on in `timeZone`, in the Gregorian calendar.
  public init(_ date: Date, in timeZone: TimeZone = .current) {
    let c = Calendar.gregorian(in: timeZone).dateComponents([.year, .month, .day], from: date)
    self.year = c.year!
    self.month = c.month!
    self.day = c.day!
  }

  public var description: String {
    String(format: "%04d-%02d-%02d", year, month, day)
  }

  public static func < (lhs: LocalDate, rhs: LocalDate) -> Bool {
    (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
  }
}

// MARK: - Moments

/// A moment in time, always in UTC and to the whole second: "2026-12-01T04:00:00Z".
/// Milliseconds are accepted and dropped. Offsets like "-05:00" are rejected so
/// every sender (Instinct included) uses the same form.
public struct Timestamp: Hashable, Comparable, Sendable, StringCodable {
  public static let format = "a UTC time like \"2026-12-01T04:00:00Z\""

  public let date: Date

  /// Drops anything below a second.
  public init(_ date: Date) {
    self.date = Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded(.down))
  }

  public static var now: Timestamp { Timestamp(Date()) }

  public init?(_ string: String) {
    // The ISO parser accepts offsets too; only "Z" (UTC) is allowed here.
    guard string.hasSuffix("Z"),
          let date = (try? Date(string, strategy: Self.iso))
                  ?? (try? Date(string, strategy: Self.isoWithMilliseconds))
    else { return nil }
    self.init(date)
  }

  /// The day this moment falls on in `timeZone`.
  public func day(in timeZone: TimeZone = .current) -> LocalDate { LocalDate(date, in: timeZone) }

  /// The wall-clock time this moment shows in `timeZone`.
  public func timeOfDay(in timeZone: TimeZone = .current) -> TimeOfDay {
    let c = Calendar.gregorian(in: timeZone).dateComponents([.hour, .minute], from: date)
    return TimeOfDay(hour: c.hour!, minute: c.minute!)!
  }

  /// The weekday this moment falls on in `timeZone`.
  public func weekday(in timeZone: TimeZone = .current) -> Weekday {
    Weekday(calendarWeekday: Calendar.gregorian(in: timeZone).component(.weekday, from: date))
  }

  public var description: String { date.formatted(Self.iso) }

  public static func < (lhs: Timestamp, rhs: Timestamp) -> Bool { lhs.date < rhs.date }

  private static let iso = Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "UTC")!)
  private static let isoWithMilliseconds = Date.ISO8601FormatStyle(includingFractionalSeconds: true,
                                                                   timeZone: TimeZone(identifier: "UTC")!)
}

// MARK: - Times of day

/// A time of day, written "HH:mm" (24-hour). "24:00" is allowed to mean end of day.
public struct TimeOfDay: Hashable, Comparable, Sendable, StringCodable {
  public static let format = "a time like \"17:00\""

  public let hour: Int
  public let minute: Int

  public init?(hour: Int, minute: Int) {
    guard (0...23).contains(hour) && (0...59).contains(minute) || (hour == 24 && minute == 0) else {
      return nil
    }
    self.hour = hour
    self.minute = minute
  }

  public init?(_ string: String) {
    let parts = string.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
          let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
    self.init(hour: h, minute: m)
  }

  public static let startOfDay = TimeOfDay(hour: 0, minute: 0)!
  public static let endOfDay = TimeOfDay(hour: 24, minute: 0)!

  public var minutesSinceMidnight: Int { hour * 60 + minute }

  public var description: String { String(format: "%02d:%02d", hour, minute) }

  public static func < (lhs: TimeOfDay, rhs: TimeOfDay) -> Bool {
    lhs.minutesSinceMidnight < rhs.minutesSinceMidnight
  }
}

// MARK: - Weekdays

/// A day of the week, written "mon" … "sun".
public enum Weekday: String, Codable, CaseIterable, Sendable {
  case mon, tue, wed, thu, fri, sat, sun

  /// `Calendar` numbers weekdays 1 (Sunday) … 7 (Saturday).
  public init(calendarWeekday: Int) {
    let order: [Weekday] = [.sun, .mon, .tue, .wed, .thu, .fri, .sat]
    self = order[(calendarWeekday - 1 + 7) % 7]
  }
}

extension Calendar {
  /// Gregorian in `timeZone`. Used instead of `.current`, which follows the
  /// phone's calendar setting (Hebrew, Buddhist, ...) and would give other numbers.
  static func gregorian(in timeZone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
  }

  /// Gregorian in UTC: for day arithmetic, which has no daylight saving.
  static let gregorianUTC = gregorian(in: TimeZone(identifier: "UTC")!)
}

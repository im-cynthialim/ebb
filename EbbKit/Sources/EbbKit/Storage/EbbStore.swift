//
//  EbbStore.swift
//  EbbKit
//
//  Everything the phone keeps: the plan from Instinct, ticks and your app
//  list, as small JSON files in one directory (the App Group container
//  in the app and widgets; a temporary directory in tests):
//
//    plan.json       the last valid plan, exactly as received
//    ticks.json      ticks, plus unpushed ids and tombstones (TickLog)
//    apps.json       "my apps"
//    sync.json       last sync time and plan metadata (SyncState)
//
//  The store is a plain value holding a directory URL. It caches nothing, so
//  any number of stores, in any number of processes, can share a directory;
//  see StoreFiles.swift for the locking. Writes throw; reads never do, and fall
//  back to empty if the store can't be read.
//

import Foundation

public struct EbbStore: Sendable {
  public let directory: URL

  public init(directory: URL) {
    self.directory = directory
  }

  // MARK: - Plan

  /// Validates `data` and, only if it's valid, makes it the stored plan.
  /// On failure the last good plan stays and the error (`InvalidDocumentError`,
  /// or `DecodingError` for malformed JSON) is thrown.
  @discardableResult
  public func savePlan(_ data: Data, metadata: PlanMetadata? = nil) throws -> EbbDocument {
    let document = try EbbDocument.decodeValidated(from: data)
    try withLock {
      try write(data, to: .plan)
      var sync = try read(SyncState.self, from: .sync) ?? SyncState()
      sync.plan = metadata
      // A plan from the server replaces any edit not sent yet.
      sync.planEdited = nil
      try write(sync, to: .sync)
    }
    return document
  }

  /// The stored plan, or nil if there isn't a valid one.
  public func loadPlan() -> EbbDocument? {
    readingOr(nil) {
      guard let data = try data(.plan) else { return nil }
      do {
        return try EbbDocument.decodeValidated(from: data)
      } catch {
        quarantine(.plan)
        return nil
      }
    }
  }

  /// Where the stored plan came from, if it was saved with metadata.
  public func planMetadata() -> PlanMetadata? {
    readingOr(nil) { try read(SyncState.self, from: .sync)?.plan }
  }

  // MARK: - Ticks

  /// Records that `signal` happened at `moment`.
  @discardableResult
  public func tick(_ signal: String, at moment: Timestamp = .now) throws -> Tick {
    let tick = Tick(signal: signal, at: moment)
    try updateTicks { $0.add(tick) }
    return tick
  }

  /// Removes all of `signal`'s ticks on `day` (as days fall in `timeZone`).
  /// This is what tapping a done check does. Returns the ticks removed.
  @discardableResult
  public func untick(_ signal: String, on day: LocalDate, in timeZone: TimeZone = .current) throws -> [Tick] {
    try updateTicks { $0.remove(signal, on: day, in: timeZone) }
  }

  /// Ticks `signal` if it isn't ticked on `moment`'s day, otherwise unticks it.
  /// Returns whether it's done now.
  @discardableResult
  public func toggle(_ signal: String, at moment: Timestamp = .now, in timeZone: TimeZone = .current) throws -> Bool {
    let day = moment.day(in: timeZone)
    return try updateTicks { log in
      if log.ticks(for: signal, on: day, in: timeZone).isEmpty {
        log.add(Tick(signal: signal, at: moment))
        return true
      }
      _ = log.remove(signal, on: day, in: timeZone)
      return false
    }
  }

  /// All live ticks, newest first.
  public func ticks() -> [Tick] {
    tickLog().ticks
  }

  /// The stored ticks with their sync state.
  public func tickLog() -> TickLog {
    readingOr(TickLog()) { try read(TickLog.self, from: .ticks) ?? TickLog() }
  }

  /// Signals per day, as days fall in `timeZone`.
  public func signalLog(in timeZone: TimeZone = .current) -> SignalLog {
    tickLog().signalLog(in: timeZone)
  }

  func updateTicks<T>(_ change: (inout TickLog) throws -> T) throws -> T {
    try withLock {
      var log = try read(TickLog.self, from: .ticks) ?? TickLog()
      let result = try change(&log)
      try write(log, to: .ticks)
      return result
    }
  }

  // MARK: - Fixing a day

  /// Marks `habit` done or not done on `day` by editing that day's ticks, e.g.
  /// tapping a dot in the app.
  ///
  /// - Done: adds ticks for the habit's signals, in the order its rule names
  ///   them, until the rule passes (`gym` for any[gym, rest]; both for
  ///   all[devo, read]). They're placed at noon on `day` so they stay on it.
  /// - Not done: removes that day's ticks for every signal the habit uses.
  ///
  /// A signal that also feeds another habit changes that habit too.
  public func setHabit(_ habit: Habit, on day: LocalDate, done: Bool,
                       in timeZone: TimeZone = .current) throws {
    let signals = habit.countsWhen.signalsInOrder
    try updateTicks { log in
      if done {
        let noon = Timestamp.noon(on: day, in: timeZone)
        for signal in signals where !habit.counts(on: day, log: log.signalLog(in: timeZone)) {
          if log.ticks(for: signal, on: day, in: timeZone).isEmpty {
            log.add(Tick(signal: signal, at: noon))
          }
        }
      } else {
        for signal in signals {
          _ = log.remove(signal, on: day, in: timeZone)
        }
      }
    }
  }

  // MARK: - My apps

  public func apps() -> [AppList.App] {
    readingOr([]) { try read([AppList.App].self, from: .apps) ?? [] }
  }

  public func setApps(_ apps: [AppList.App]) throws {
    try withLock { try write(apps, to: .apps) }
  }

  // MARK: - Drawing

  /// The context to resolve the plan at, from the stored ticks.
  public func dayContext(at moment: Timestamp = .now, in timeZone: TimeZone = .current) -> DayContext {
    DayContext(at: moment, in: timeZone, log: signalLog(in: timeZone))
  }
}

extension Condition {
  /// Every signal the rule names, first mention first, without repeats.
  var signalsInOrder: [String] {
    switch self {
    case .signal(let name): return [name]
    case .between, .days: return []
    case .not(let inner): return inner.signalsInOrder
    case .all(let items), .any(let items):
      var seen: Set<String> = []
      return items.flatMap(\.signalsInOrder).filter { seen.insert($0).inserted }
    }
  }
}

extension Timestamp {
  /// 12:00 on `day` in `timeZone`: a moment that falls on that day there.
  static func noon(on day: LocalDate, in timeZone: TimeZone) -> Timestamp {
    var c = DateComponents()
    c.year = day.year
    c.month = day.month
    c.day = day.day
    c.hour = 12
    return Timestamp(Calendar.gregorian(in: timeZone).date(from: c)!)
  }
}

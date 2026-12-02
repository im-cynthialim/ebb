//
//  Tick.swift
//  EbbKit
//
//  A tick is one tap of a check: a signal, and the moment it happened. Ticks are
//  stored as UTC moments only, with no time zone. They become days when read,
//  in the phone's current time zone, so travelling moves which day a late-night
//  tick lands on, the same way it moves the clock.
//
//  `TickLog` is the stored list (ticks.json), plus what the server hasn't heard
//  about yet: ticks added here, and tombstones for ticks removed here.
//

import Foundation

public struct Tick: Codable, Hashable, Sendable, Identifiable {
  public var id: UUID
  public var signal: String
  public var at: Timestamp

  public init(id: UUID = UUID(), signal: String, at: Timestamp) {
    self.id = id
    self.signal = signal
    self.at = at
  }

  /// The day this tick falls on in `timeZone`.
  public func day(in timeZone: TimeZone = .current) -> LocalDate { at.day(in: timeZone) }
}

public struct TickLog: Codable, Hashable, Sendable {
  /// Live ticks, newest first.
  public var ticks: [Tick]
  /// Ticks added on this phone and not pushed yet.
  public var unpushed: Set<UUID>
  /// Tombstones: ticks removed on this phone whose removal isn't pushed yet.
  /// They're gone from `ticks`; the ids also stop a pull bringing them back.
  public var removed: Set<UUID>

  public init(ticks: [Tick] = [], unpushed: Set<UUID> = [], removed: Set<UUID> = []) {
    self.ticks = ticks
    self.unpushed = unpushed
    self.removed = removed
  }

  private enum Key: String, CodingKey { case ticks, unpushed, removed }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    ticks = try c.decodeIfPresent([Tick].self, forKey: .ticks) ?? []
    unpushed = try c.decodeIfPresent(Set<UUID>.self, forKey: .unpushed) ?? []
    removed = try c.decodeIfPresent(Set<UUID>.self, forKey: .removed) ?? []
  }

  /// Signals per day, as days fall in `timeZone`. Removed ticks are left out.
  public func signalLog(in timeZone: TimeZone = .current) -> SignalLog {
    var days: [LocalDate: Set<String>] = [:]
    for tick in ticks where !removed.contains(tick.id) {
      days[tick.day(in: timeZone), default: []].insert(tick.signal)
    }
    return SignalLog(days)
  }

  /// The live ticks for `signal` on `day`.
  public func ticks(for signal: String, on day: LocalDate, in timeZone: TimeZone = .current) -> [Tick] {
    ticks.filter { $0.signal == signal && $0.day(in: timeZone) == day && !removed.contains($0.id) }
  }

  // MARK: - Changes (used by EbbStore)

  mutating func add(_ tick: Tick) {
    ticks.append(tick)
    sort()
    unpushed.insert(tick.id)
  }

  /// Removes `signal`'s ticks on `day`. A tick the server never saw is simply
  /// dropped; one it has seen leaves a tombstone so the removal gets pushed.
  mutating func remove(_ signal: String, on day: LocalDate, in timeZone: TimeZone) -> [Tick] {
    let gone = ticks(for: signal, on: day, in: timeZone)
    let ids = Set(gone.map(\.id))
    ticks.removeAll { ids.contains($0.id) }
    for id in ids where unpushed.remove(id) == nil {
      removed.insert(id)
    }
    return gone
  }

  /// Takes in ticks pulled from the server, by id. Server tombstones remove
  /// local ticks; ticks removed here but not pushed yet stay removed.
  mutating func merge(server serverTicks: [Tick], deleted: [UUID]) {
    let deleted = Set(deleted)
    ticks.removeAll { deleted.contains($0.id) }
    unpushed.subtract(deleted)
    removed.subtract(deleted)  // the server already knows

    var known = Set(ticks.map(\.id))
    for tick in serverTicks where !deleted.contains(tick.id) && !removed.contains(tick.id) {
      unpushed.remove(tick.id)  // the server has it, so no need to push it
      if known.insert(tick.id).inserted { ticks.append(tick) }
    }
    sort()
  }

  /// Forgets pending changes the server has now taken.
  mutating func markPushed(added: [UUID], removed pushedRemovals: [UUID]) {
    let live = Set(ticks.map(\.id))
    for id in added {
      unpushed.remove(id)
      // Removed here while its push was in flight: `remove` saw it as unpushed
      // and left no tombstone, but the server has it now, so it needs one.
      if !live.contains(id) { removed.insert(id) }
    }
    removed.subtract(pushedRemovals)
  }

  private mutating func sort() {
    ticks.sort { ($0.at, $0.id.uuidString) > ($1.at, $1.id.uuidString) }
  }
}

//
//  EbbStore+Sync.swift
//  EbbKit
//
//  What the sync layer asks of the store: the changes to push, a way to mark
//  them pushed, the last sync time, and taking in ticks pulled from the server.
//  A push goes: `pendingChanges()` → send → `markPushed(sameValue)`. Changes
//  made while the push is in flight are kept for the next one.
//

import Foundation

extension EbbStore {
  /// Local changes the server hasn't taken yet.
  public func pendingChanges() -> PendingChanges {
    let ticks = tickLog()
    return PendingChanges(
      addedTicks: ticks.ticks.filter { ticks.unpushed.contains($0.id) },
      removedTickIDs: ticks.removed.sorted { $0.uuidString < $1.uuidString }
    )
  }

  /// Forgets changes the server has taken. Pass what `pendingChanges()` returned.
  public func markPushed(_ changes: PendingChanges) throws {
    if !changes.addedTicks.isEmpty || !changes.removedTickIDs.isEmpty {
      try updateTicks { $0.markPushed(added: changes.addedTicks.map(\.id), removed: changes.removedTickIDs) }
    }
  }

  /// Takes in ticks pulled from the server, matched by id so nothing doubles.
  /// `deleted` are the server's tombstones; those ticks are removed here too.
  public func mergeServerTicks(_ ticks: [Tick], deleted: [UUID] = []) throws {
    try updateTicks { $0.merge(server: ticks, deleted: deleted) }
  }

  public func lastSyncedAt() -> Timestamp? {
    readingOr(nil) { try read(SyncState.self, from: .sync)?.lastSyncedAt }
  }

  public func setLastSyncedAt(_ moment: Timestamp?) throws {
    try withLock {
      var sync = try read(SyncState.self, from: .sync) ?? SyncState()
      sync.lastSyncedAt = moment
      try write(sync, to: .sync)
    }
  }

  // MARK: - Plan edits

  /// Saves a plan edited on the phone, if it's valid, and marks it to push.
  /// Where it came from (the server's version) is kept, so the push can say
  /// which version it edits.
  public func saveEditedPlan(_ document: EbbDocument) throws {
    let issues = document.validate()
    guard issues.isEmpty else { throw InvalidDocumentError(issues: issues) }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(document)
    try withLock {
      try write(data, to: .plan)
      var sync = try read(SyncState.self, from: .sync) ?? SyncState()
      sync.planEdited = true
      try write(sync, to: .sync)
    }
  }

  /// The edited plan waiting to be pushed, exactly as stored, or nil.
  public func editedPlan() -> Data? {
    readingOr(nil) {
      guard try read(SyncState.self, from: .sync)?.planEdited == true else { return nil }
      return try data(.plan)
    }
  }

  /// The server took `pushed`: it's now that version. An edit made meanwhile stays pending.
  public func markPlanPushed(_ pushed: Data, metadata: PlanMetadata) throws {
    try withLock {
      var sync = try read(SyncState.self, from: .sync) ?? SyncState()
      sync.plan = metadata
      if try data(.plan) == pushed { sync.planEdited = nil }
      try write(sync, to: .sync)
    }
  }

  /// Gives up on an edit the server won't take (Instinct changed the plan
  /// first, or it's invalid there). The next pull fetches the server's plan
  /// in full and replaces it.
  public func dropPlanEdit() throws {
    try withLock {
      var sync = try read(SyncState.self, from: .sync) ?? SyncState()
      sync.planEdited = nil
      sync.plan?.etag = nil
      try write(sync, to: .sync)
    }
  }
}


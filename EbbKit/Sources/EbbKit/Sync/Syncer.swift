//
//  Syncer.swift
//  EbbKit
//
//  One sync run, in order:
//
//    1. Push: pending ticks (POST, ≤500 per request), then removals (DELETE;
//       404 counts as done). Each batch is marked pushed as soon as the relay
//       takes it, so a failure later keeps only what wasn't sent pending.
//    2. Plan: GET with the stored ETag. A new plan is validated and saved with
//       its metadata; an invalid one is reported and the last good plan stays.
//    3. Ticks: GET since (last sync − 2 days), or all if never synced, then
//       merged (server tombstones remove local ticks).
//    4. Only if every step worked: lastSyncedAt = the moment this run started.
//
//  A 401, a missing key or a transport failure stops the run; other failures
//  (say an invalid plan) are reported and the remaining steps still run.
//  Overlapping `sync()` calls share one run.
//
//  Foundation only: the app reloads widgets itself when `report.changed`.
//

import Foundation

public struct SyncReport: Sendable {
  public var pushedTicks = 0
  public var pushedRemovals = 0
  /// A new plan was saved.
  public var planUpdated = false
  /// Live ticks received (includes ones already known, from the overlap).
  public var pulledTicks = 0
  /// Tombstones received.
  public var pulledDeletions = 0
  /// The merge changed the stored ticks.
  public var ticksChanged = false
  /// Every failure, in order; empty when the run fully succeeded.
  public var errors: [RelayError] = []

  public init() {}

  /// The first failure, if any.
  public var error: RelayError? { errors.first }
  public var succeeded: Bool { errors.isEmpty }
  /// The device must pair again (no key, or the relay rejected it).
  public var needsPairing: Bool { errors.contains { $0.needsPairing } }
  /// Something drawn from the store changed: reload widgets.
  public var changed: Bool { planUpdated || ticksChanged }
}

public actor Syncer {
  /// How far back each pull reaches past the last sync, to catch ticks other
  /// clients recorded with an older `at`.
  public static let overlap: TimeInterval = 2 * 24 * 60 * 60

  public let client: RelayClient
  public let store: EbbStore
  private let now: @Sendable () -> Timestamp
  private var running: Task<SyncReport, Never>?

  public init(client: RelayClient, store: EbbStore, now: @escaping @Sendable () -> Timestamp = { .now }) {
    self.client = client
    self.store = store
    self.now = now
  }

  /// Runs one sync, or joins the one already running.
  public func sync() async -> SyncReport {
    if let running { return await running.value }
    let task = Task { await self.run() }
    running = task
    let report = await task.value
    running = nil
    return report
  }

  private func run() async -> SyncReport {
    let startedAt = now()
    var report = SyncReport()

    // Returns false when the run should stop.
    func record(_ error: RelayError) -> Bool {
      report.errors.append(error)
      switch error {
      case .notPaired, .unauthorized, .transport: return false
      default: return true
      }
    }

    guard client.credentials.deviceKey() != nil else {
      _ = record(.notPaired)
      return report
    }

    // 1. Push
    do throws(RelayError) {
      try await push(&report)
    } catch {
      guard record(error) else { return report }
    }

    // 2. Plan: send an edit made on the phone, then take the server's
    do throws(RelayError) {
      try await pushPlanEdit()
    } catch {
      guard record(error) else { return report }
    }
    do throws(RelayError) {
      report.planUpdated = try await pullPlan()
    } catch {
      guard record(error) else { return report }
    }

    // 3. Ticks
    do throws(RelayError) {
      try await pullTicks(&report)
    } catch {
      guard record(error) else { return report }
    }

    // 4. Done
    if report.errors.isEmpty {
      do {
        try store.setLastSyncedAt(startedAt)
      } catch {
        report.errors.append(.storage(error))
      }
    }
    return report
  }

  private func push(_ report: inout SyncReport) async throws(RelayError) {
    let pending = store.pendingChanges()
    var index = 0
    while index < pending.addedTicks.count {
      let batch = Array(pending.addedTicks[index..<min(index + RelayClient.maxTicksPerRequest, pending.addedTicks.count)])
      try await client.createTicks(batch)
      try markPushed(PendingChanges(addedTicks: batch))
      report.pushedTicks += batch.count
      index += batch.count
    }
    for id in pending.removedTickIDs {
      try await client.destroyTick(id)
      try markPushed(PendingChanges(removedTickIDs: [id]))
      report.pushedRemovals += 1
    }
  }

  /// Sends a plan edited on the phone. If Instinct saved a newer plan first, or
  /// the relay won't take it, the edit is dropped and the server's plan comes
  /// down next; anything else (offline, say) keeps it for the next sync.
  private func pushPlanEdit() async throws(RelayError) {
    guard let edited = store.editedPlan() else { return }
    do throws(RelayError) {
      let metadata = try await client.updatePlan(edited, ifMatch: store.planMetadata()?.etag)
      do { try store.markPlanPushed(edited, metadata: metadata) } catch { throw .storage(error) }
    } catch {
      switch error {
      case .server(412, _, _), .invalidPlan:
        do { try store.dropPlanEdit() } catch { throw .storage(error) }
      default:
        break
      }
      throw error
    }
  }

  private func pullPlan() async throws(RelayError) -> Bool {
    // Without a valid plan stored, ask for the whole thing.
    let etag = store.loadPlan() == nil ? nil : store.planMetadata()?.etag
    switch try await client.showPlan(etag: etag) {
    case .notModified, .noPlan:
      return false
    case .plan(let data, let metadata):
      do {
        try store.savePlan(data, metadata: metadata)
        return true
      } catch let error as InvalidDocumentError {
        throw .invalidPlan(error.issues)
      } catch let error as DecodingError {
        throw .invalidPlan([ValidationIssue(path: "", message: "Not a readable ebb document: \(error)")])
      } catch {
        throw .storage(error)
      }
    }
  }

  private func pullTicks(_ report: inout SyncReport) async throws(RelayError) {
    let since = store.lastSyncedAt().map { Timestamp($0.date.addingTimeInterval(-Self.overlap)) }
    let (ticks, deleted) = try await client.indexTicks(since: since)
    report.pulledTicks = ticks.count
    report.pulledDeletions = deleted.count
    let before = store.tickLog().ticks
    do {
      try store.mergeServerTicks(ticks, deleted: deleted)
    } catch {
      throw .storage(error)
    }
    report.ticksChanged = store.tickLog().ticks != before
  }

  private func markPushed(_ changes: PendingChanges) throws(RelayError) {
    do {
      try store.markPushed(changes)
    } catch {
      throw .storage(error)
    }
  }
}

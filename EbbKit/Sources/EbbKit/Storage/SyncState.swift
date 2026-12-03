//
//  SyncState.swift
//  EbbKit
//
//  Bookkeeping for the sync layer: where the stored plan came from (sync.json),
//  and the local changes waiting to be pushed. Storage never talks to the
//  server; it only records what sync needs to know.
//

import Foundation

/// Where the stored plan came from, for conditional `GET /v1/plan`. All optional:
/// a plan saved without a server has none.
public struct PlanMetadata: Codable, Hashable, Sendable {
  /// The server's revision number for the plan.
  public var version: Int?
  public var etag: String?
  public var updatedAt: Timestamp?

  public init(version: Int? = nil, etag: String? = nil, updatedAt: Timestamp? = nil) {
    self.version = version
    self.etag = etag
    self.updatedAt = updatedAt
  }
}

/// The contents of sync.json.
struct SyncState: Codable, Hashable, Sendable {
  var lastSyncedAt: Timestamp?
  var plan: PlanMetadata?
  /// The stored plan was edited on the phone and the server hasn't taken it yet.
  var planEdited: Bool?
}

/// Local changes the server hasn't taken yet. Push them, then hand the same
/// value to `EbbStore.markPushed(_:)`; anything changed in between stays pending.
public struct PendingChanges: Hashable, Sendable {
  /// For `POST /v1/ticks`.
  public var addedTicks: [Tick]
  /// For `DELETE /v1/ticks/:id`.
  public var removedTickIDs: [UUID]

  public init(addedTicks: [Tick] = [], removedTickIDs: [UUID] = []) {
    self.addedTicks = addedTicks
    self.removedTickIDs = removedTickIDs
  }

  public var isEmpty: Bool { addedTicks.isEmpty && removedTickIDs.isEmpty }
}

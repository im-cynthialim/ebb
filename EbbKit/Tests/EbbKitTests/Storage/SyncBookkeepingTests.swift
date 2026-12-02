import Foundation
import Testing
@testable import EbbKit

@Suite("Sync bookkeeping")
struct SyncBookkeepingTests {
  let noon = moment("2026-12-01T17:00:00Z")

  @Test func newTicksArePendingUntilPushed() throws {
    try withTempStore { store in
      let tick = try store.tick("devo", at: noon)

      let pending = store.pendingChanges()
      #expect(pending.addedTicks == [tick])
      #expect(pending.removedTickIDs.isEmpty)

      try store.markPushed(pending)
      #expect(store.pendingChanges().isEmpty)
      #expect(store.ticks() == [tick])
    }
  }

  @Test func removingAPushedTickLeavesATombstone() throws {
    try withTempStore { store in
      let tick = try store.tick("devo", at: noon)
      try store.markPushed(store.pendingChanges())

      try store.untick("devo", on: noon.day(in: toronto), in: toronto)
      #expect(store.pendingChanges().removedTickIDs == [tick.id])
      try store.markPushed(store.pendingChanges())
      #expect(store.pendingChanges().isEmpty)
    }
  }

  @Test func removingAnUnpushedTickNeedsNoPush() throws {
    try withTempStore { store in
      try store.toggle("devo", at: noon, in: toronto)
      try store.toggle("devo", at: noon, in: toronto)
      #expect(store.pendingChanges().isEmpty)
    }
  }

  @Test func changesDuringAPushStayPending() throws {
    try withTempStore { store in
      try store.tick("devo", at: noon)
      let inFlight = store.pendingChanges()

      // While the push is in flight: the tick is undone and a new one is added.
      try store.untick("devo", on: noon.day(in: toronto), in: toronto)
      let later = try store.tick("gym", at: noon)
      try store.markPushed(inFlight)

      let pending = store.pendingChanges()
      #expect(pending.addedTicks == [later])
      #expect(pending.removedTickIDs == inFlight.addedTicks.map(\.id))  // server has it now, so delete it
    }
  }

  @Test func mergingServerTicksIsIdempotent() throws {
    try withTempStore { store in
      let mine = try store.tick("devo", at: noon)
      let fromServer = Tick(signal: "gym", at: moment("2026-11-30T22:00:00Z"))

      try store.mergeServerTicks([fromServer, mine])
      try store.mergeServerTicks([fromServer, mine])
      #expect(store.ticks() == [mine, fromServer])
      // The server echoed `mine`, so it no longer needs pushing.
      #expect(store.pendingChanges().isEmpty)
    }
  }

  @Test func serverTombstonesRemoveLocalTicks() throws {
    try withTempStore { store in
      let a = Tick(signal: "devo", at: noon)
      let b = Tick(signal: "gym", at: noon)
      try store.mergeServerTicks([a, b])
      try store.mergeServerTicks([], deleted: [a.id])
      try store.mergeServerTicks([a], deleted: [a.id])  // a tombstone wins over the tick
      #expect(store.ticks() == [b])
      #expect(store.pendingChanges().isEmpty)
    }
  }

  @Test func pullDoesNotBringBackALocalRemoval() throws {
    try withTempStore { store in
      let tick = Tick(signal: "devo", at: noon)
      try store.mergeServerTicks([tick])
      try store.untick("devo", on: noon.day(in: toronto), in: toronto)
      try store.mergeServerTicks([tick])  // pulled before the delete was pushed
      #expect(store.ticks().isEmpty)
      #expect(store.pendingChanges().removedTickIDs == [tick.id])
    }
  }

  @Test func lastSyncedAtSetsAndClears() throws {
    try withTempStore { store in
      try store.savePlan(Fixture.sampleDocument, metadata: PlanMetadata(etag: "e1"))
      try store.setLastSyncedAt(noon)
      #expect(store.lastSyncedAt() == noon)
      #expect(store.planMetadata()?.etag == "e1")  // untouched
      try store.setLastSyncedAt(nil)
      #expect(store.lastSyncedAt() == nil)
    }
  }
}

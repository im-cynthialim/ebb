import Foundation
import Testing
@testable import EbbKit

@Suite("Store files")
struct StoreFileTests {
  @Test func emptyStoreReadsAsEmpty() {
    withTempStore { store in
      #expect(store.loadPlan() == nil)
      #expect(store.planMetadata() == nil)
      #expect(store.ticks().isEmpty)
      #expect(store.apps().isEmpty)
      #expect(store.lastSyncedAt() == nil)
      #expect(store.pendingChanges().isEmpty)
    }
  }

  @Test func everythingRoundTrips() throws {
    try withTempStore { store in
      let meta = PlanMetadata(version: 3, etag: "\"abc\"", updatedAt: moment("2026-11-30T12:00:00Z"))
      let saved = try store.savePlan(Fixture.sampleDocument, metadata: meta)
      let tick = try store.tick("devo", at: moment("2026-12-01T13:00:00Z"))
      let apps = [AppList.App(name: "Bible", url: "bible://"), AppList.App(name: "Spotify", url: "spotify://")]
      try store.setApps(apps)
      try store.setLastSyncedAt(moment("2026-12-01T14:00:00Z"))

      // A fresh store on the same directory sees it all.
      let again = EbbStore(directory: store.directory)
      #expect(again.loadPlan() == saved)
      #expect(again.planMetadata() == meta)
      #expect(again.ticks() == [tick])
      #expect(again.apps() == apps)
      #expect(again.lastSyncedAt() == moment("2026-12-01T14:00:00Z"))
      #expect(again.fileNames == ["apps.json", "plan.json", "sync.json", "ticks.json"])
    }
  }

  @Test func invalidPlanKeepsTheLastGoodOne() throws {
    try withTempStore { store in
      let good = try store.savePlan(Fixture.sampleDocument)
      let invalid = Data(#"{ "version": 2, "surfaces": {} }"#.utf8)
      #expect(throws: InvalidDocumentError.self) { try store.savePlan(invalid) }
      #expect(throws: DecodingError.self) { try store.savePlan(Data("not json".utf8)) }
      #expect(store.loadPlan() == good)
    }
  }

  @Test func corruptFilesReadAsEmptyAndAreKeptAside() throws {
    try withTempStore { store in
      try store.writeRaw("{ nope", to: "ticks.json")
      try store.writeRaw("[1, 2", to: "apps.json")
      try store.writeRaw("{\"version\": 1}", to: "plan.json")

      #expect(store.ticks().isEmpty)
      #expect(store.apps().isEmpty)
      #expect(store.loadPlan() == nil)

      let names = store.fileNames
      #expect(!names.contains("ticks.json"))
      #expect(names.contains { $0.hasPrefix("ticks.corrupt-") && $0.hasSuffix(".json") })
      #expect(names.contains { $0.hasPrefix("apps.corrupt-") })
      #expect(names.contains { $0.hasPrefix("plan.corrupt-") })

      // And the store carries on.
      try store.tick("devo")
      #expect(store.ticks().count == 1)
    }
  }

  @Test func missingFieldsDecodeAsEmpty() throws {
    try withTempStore { store in
      try store.writeRaw("{}", to: "ticks.json")
      #expect(store.tickLog() == TickLog())
      #expect(store.fileNames == ["ticks.json"])
    }
  }
}

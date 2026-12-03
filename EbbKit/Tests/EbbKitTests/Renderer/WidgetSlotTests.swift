import Foundation
import Testing
@testable import EbbKit

@Suite("Stacked widgets")
struct WidgetSlotTests {
  func widget(at time: String, signals: Set<String> = []) throws -> ResolvedSurface {
    let doc = try EbbDocument.decodeValidated(from: Fixture.sampleDocument)
    return doc.resolve(\.widget, in: at(monday, time, log: SignalLog([monday: signals])))
  }

  func ids(_ surface: ResolvedSurface) -> [String] {
    guard case .column(let children, _)? = surface.root?.content else { return [] }
    return children.map {
      switch $0.content {
      case .gate: $0.id ?? "gate"
      case .apps: "apps"
      case .text: "text"
      default: "other"
      }
    }
  }

  @Test func aloneShowsEverything() throws {
    let both = try widget(at: "17:30")
    #expect(ids(both.slot(.alone)) == ["morning", "workout", "apps"])
  }

  @Test func theFirstGateFitsOnTopAndTheSecondOverflows() throws {
    let both = try widget(at: "17:30")  // morning and workout gates
    #expect(ids(both.slot(.top)) == ["morning"])
    #expect(ids(both.slot(.bottom)) == ["workout", "apps"])
  }

  @Test func oneGateGoesOnTopAppsBelow() throws {
    let morning = try widget(at: "07:00")
    #expect(ids(morning.slot(.top)) == ["morning"])
    #expect(ids(morning.slot(.bottom)) == ["apps", "text"])
    #expect(morning.slot(.bottom).lock?.gates == ["morning"])  // the lock carries over
  }

  @Test func nothingDueLeavesTheTopEmpty() throws {
    let midday = try widget(at: "12:00", signals: ["devo"])
    #expect(midday.slot(.top).isEmpty)
    #expect(ids(midday.slot(.bottom)) == ["apps", "text"])
  }

  @Test func aBiggerTopTakesMore() throws {
    let both = try widget(at: "17:30")
    #expect(ids(both.slot(.top, topHeight: 400)) == ["morning", "workout"])
  }

  @Test func theLockNoteSitsUnderTheTopWhenItHasSomething() throws {
    #expect(try widget(at: "07:00").lockNoteSlot() == .top)
    // The workout gate overflows below, so the note stays under it, above the apps.
    #expect(try widget(at: "17:30").lockNoteSlot() == .bottom)
    #expect(try widget(at: "12:00", signals: ["devo"]).lockNoteSlot() == nil)  // nothing locked
    // A top too small for any gate leaves the note with the apps.
    #expect(try widget(at: "07:00").lockNoteSlot(topHeight: 40) == .bottom)
    #expect(try widget(at: "07:00").lock?.note == "Unlocks after morning")
  }
}

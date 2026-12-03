import Foundation
import Testing
@testable import EbbKit

@Suite("Resolving a surface")
struct ResolverTests {
  func widgetChildren(_ surface: ResolvedSurface) -> [ResolvedNode] {
    guard case .column(let children, _)? = surface.root?.content else { return [] }
    return children
  }

  @Test func morningGateLocksUntilDevoIsDone() throws {
    let doc = try sample()
    let early = doc.resolve(\.widget, in: at(monday, "07:00"))
    #expect(early.lock?.except == ["bible"])
    #expect(early.lock?.allows("Bible") == true)
    #expect(early.lock?.allows("instagram") == false)
    #expect(widgetChildren(early).first?.id == "morning")

    let after = doc.resolve(\.widget, in: at(monday, "07:30", log: SignalLog([monday: ["devo"]])))
    #expect(after.lock == nil)
    #expect(widgetChildren(after).first?.id != "morning")
  }

  @Test func workoutGateOnWeekdayEvenings() throws {
    let doc = try sample()
    let log = SignalLog([monday: ["devo"]])

    let evening = doc.resolve(\.widget, in: at(monday, "17:30", log: log))
    #expect(evening.lock?.except == ["spotify"])
    #expect(evening.lock?.gates == ["workout"])

    let saturday = monday.adding(days: -2)
    let weekend = doc.resolve(\.widget, in: at(saturday, "17:30", log: SignalLog([saturday: ["devo"]])))
    #expect(weekend.lock == nil)

    let done = doc.resolve(\.widget, in: at(monday, "17:30", log: SignalLog([monday: ["devo", "gym"]])))
    #expect(done.lock == nil)
  }

  @Test func twoLocksAllowOnlyAppsBothAllow() throws {
    let doc = try sample()
    // Devo not done and it's a workout evening: both gates lock.
    let both = doc.resolve(\.widget, in: at(monday, "17:30"))
    #expect(both.lock?.except == [])
    #expect(both.lock?.gates == ["morning", "workout"])
  }

  @Test func checksAndDotsAreFilledIn() throws {
    let doc = try sample()
    let log = SignalLog([monday: ["devo", "gym"], monday.adding(days: -1): ["rest"]])
    let home = doc.resolve(\.home, in: at(monday, "12:00", log: log))
    guard case .column(let children, _)? = home.root?.content else {
      Issue.record("home should be a column"); return
    }
    let gymDots = children.compactMap { node -> [DotState]? in
      if case .dots("gym", _, let dots, _) = node.content { return dots }
      return nil
    }.first
    #expect(gymDots?.count == 30)
    #expect(gymDots?[29] == .done)   // Nov 30, gym ticked
    #expect(gymDots?[28] == .done)   // Nov 29, rest day counts
    #expect(gymDots?[27] == .missed)
  }

  @Test func hiddenThingsAreRemoved() throws {
    let doc = try sample()
    // The caption is hidden during the workout window.
    let during = doc.resolve(\.widget, in: at(monday, "18:00", log: SignalLog([monday: ["devo"]])))
    let hasCaption = widgetChildren(during).contains { if case .text = $0.content { return true }; return false }
    #expect(!hasCaption)
  }

  /// A widget of gates built from JSON, for the cases the sample doesn't cover.
  func gates(_ json: String) throws -> EbbDocument {
    try EbbDocument.decodeValidated(from: Data("""
    { "version": 1, "surfaces": { "widget": { "type": "Column", "children": [\(json)] } } }
    """.utf8))
  }

  @Test func stackedLocksIgnoreCaseAndSpaces() throws {
    let doc = try gates("""
      { "type": "Gate", "id": "a", "locks": { "except": ["Spotify", "bible"] },
        "children": [{ "type": "Check", "title": "a", "signal": "a" }] },
      { "type": "Gate", "id": "b", "locks": { "except": [" spotify "] },
        "children": [{ "type": "Check", "title": "b", "signal": "b" }] }
    """)
    let lock = try #require(doc.resolve(\.widget, in: at(monday, "12:00")).lock)
    #expect(lock.except == ["spotify"])
    #expect(lock.allows("SPOTIFY"))
    #expect(!lock.allows("bible"))
  }

  @Test func checksOutOfTheirWindowDontHoldTheGate() throws {
    let doc = try gates("""
      { "type": "Gate", "id": "early", "locks": { "except": [] },
        "children": [{ "type": "Check", "title": "stretch", "signal": "stretch",
                       "visible": { "between": ["05:00", "09:00"] } }] }
    """)
    #expect(doc.resolve(\.widget, in: at(monday, "07:00")).lock?.gates == ["early"])
    #expect(doc.resolve(\.widget, in: at(monday, "12:00")).lock == nil)
  }

  @Test func aJustTickedGateLingersCrossedOff() throws {
    let doc = try sample()
    let ticked = at(monday, "07:30", log: SignalLog([monday: ["devo"]]))
    // Normally "show until devo" hides the morning gate at once…
    #expect(widgetChildren(doc.resolve(\.widget, in: ticked)).first?.id != "morning")
    // …but lingering, it stays, done and no longer locking.
    let lingering = doc.resolve(\.widget, in: ticked, lingering: ["devo"])
    guard case .gate(_, _, let isDone, let locks)? = widgetChildren(lingering).first?.content else {
      Issue.record("no morning gate"); return
    }
    #expect(widgetChildren(lingering).first?.id == "morning")
    #expect(isDone && !locks)
    #expect(lingering.lock == nil)
  }
}

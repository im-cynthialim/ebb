import Foundation
import Testing
@testable import EbbKit

@Suite("Widget layout")
struct WidgetSlotTests {
  let six = ["bible", "spotify", "messages", "mail", "photos", "maps"].map { AppList.App(name: $0, url: "\($0)://") }

  func layout(at time: String, signals: Set<String> = [], apps: Int = 6) throws -> StackLayout {
    let doc = try EbbDocument.decodeValidated(from: Fixture.sampleDocument)
    return doc.resolve(\.widget, in: at(monday, time, log: SignalLog([monday: signals])))
      .layout(myApps: Array(six.prefix(apps)))
  }

  /// "morning", "apps:bible,spotify", "text"…
  func parts(_ surface: ResolvedSurface) -> [String] {
    guard case .column(let children, _)? = surface.root?.content else { return [] }
    return children.map {
      switch $0.content {
      case .gate: $0.id ?? "gate"
      case .apps(.listed(let apps)): "apps:" + apps.map(\.name).joined(separator: ",")
      case .text: "text"
      default: "other"
      }
    }
  }

  @Test func aloneCutsTheAppListToWhatFits() throws {
    let morning = try layout(at: "07:00")
    // A gate and the quote leave room for four app rows; bible first (usable).
    #expect(parts(morning.alone) == ["morning", "apps:bible,spotify,messages,mail", "text"])
    #expect(parts(try layout(at: "12:00", signals: ["devo"]).alone) == ["apps:bible,spotify,messages,mail,photos,maps", "text"])
  }

  @Test func oneGateOnTopAppsBelowWithTheNoteUnderTheGate() throws {
    let morning = try layout(at: "07:00")
    #expect(parts(morning.top) == ["morning"])
    #expect(parts(morning.bottom) == ["apps:bible,spotify,messages,mail,photos,maps", "text"])
    #expect(morning.lockNote == .top)
    #expect(morning.bottom.lock?.gates == ["morning"])  // the lock carries over
  }

  @Test func aSecondGateOverflowsAndTheNoteFollowsIt() throws {
    let both = try layout(at: "17:30")
    #expect(parts(both.top) == ["morning"])
    #expect(parts(both.bottom).first == "workout")
    #expect(both.lockNote == .bottom)
  }

  @Test func theLargeHoldsEverythingWhenItCan() throws {
    let midday = try layout(at: "12:00", signals: ["devo"])
    #expect(midday.top.isEmpty)
    #expect(parts(midday.bottom) == ["apps:bible,spotify,messages,mail,photos,maps", "text"])
    #expect(midday.lockNote == nil)
  }

  @Test func onlyOverflowMovesUpAndOrderIsKept() throws {
    let doc = try EbbDocument.decodeValidated(from: Fixture.sampleDocument)
    let many = (1...12).map { AppList.App(name: "app\($0)", url: "app\($0)://") }
    let midday = doc.resolve(\.widget, in: at(monday, "12:00", log: SignalLog([monday: ["devo"]])))
      .layout(myApps: many)
    // The first apps go up top, the rest fill the large, and what fits in neither is cut.
    #expect(parts(midday.top) == ["apps:app1,app2,app3"])
    #expect(parts(midday.bottom) == ["apps:app4,app5,app6,app7,app8,app9,app10", "text"])
  }

  @Test func capacityIsWhatFitsWithNothingElse() {
    #expect(WidgetLayout.appCapacity(stacked: false) == 8)
    #expect(WidgetLayout.appCapacity(stacked: true) == 11)
  }

  @Test func lockedAppsGoAfterUsableOnes() throws {
    let morning = try layout(at: "07:00")
    guard case .column(let children, _)? = morning.bottom.root?.content,
          case .apps(.listed(let apps)) = children[0].content else {
      Issue.record("no apps"); return
    }
    #expect(apps.first?.name == "bible")  // the only one the morning gate allows
  }

  @Test func doneGatesGoUnlessJustTicked() throws {
    let doc = try EbbDocument.decodeValidated(from: Fixture.sampleDocument)
    let done = doc.resolve(\.widget, in: at(monday, "17:30", log: SignalLog([monday: ["devo", "gym"]])))
    func gates(_ s: ResolvedSurface) -> [String] {
      guard case .column(let children, _)? = s.root?.content else { return [] }
      return children.filter(\.isGate).compactMap(\.id)
    }
    #expect(gates(done) == ["workout"])                                   // done, still drawn
    #expect(gates(done.hidingDoneGates()).isEmpty)                        // gone, dots and all
    #expect(gates(done.hidingDoneGates(keeping: ["gym"])) == ["workout"]) // just ticked: stays a moment
  }
}

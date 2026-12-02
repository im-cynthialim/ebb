import Foundation
import SwiftUI
import Testing
@testable import EbbKit

#if canImport(AppKit)
import AppKit
#endif


private func at(_ time: String, signals: Set<String> = []) -> DayContext {
  DayContext(date: monday, time: TimeOfDay(time)!, weekday: .mon,
             log: SignalLog([monday: signals, monday.adding(days: -1): ["gym", "devo"],
                             monday.adding(days: -3): ["rest", "devo", "read"]]),
             overrides: [:])
}

private let myApps = [
  AppList.App(name: "bible", url: "youversion://"),
  AppList.App(name: "spotify", url: "spotify://"),
  AppList.App(name: "messages", url: "sms://"),
  AppList.App(name: "mail", url: "message://"),
]

@Suite("Render rules")
struct RenderRuleTests {
  @Test func lockedAppsGoLast() {
    let lock = ActiveLock(except: ["Spotify"], gates: ["workout"])
    let split = RenderRules.split(myApps, lock: lock)
    #expect(split.open.map(\.name) == ["spotify"])
    #expect(split.locked.map(\.name) == ["bible", "messages", "mail"])
    #expect(RenderRules.split(myApps, lock: nil).locked.isEmpty)
  }

  @Test func lockNoteNamesTheGate() {
    #expect(RenderRules.lockNote(ActiveLock(except: [], gates: ["morning"])) == "Unlocks after morning")
    #expect(RenderRules.lockNote(ActiveLock(except: [], gates: ["a", "b"])) == "Unlocks after both")
    #expect(RenderRules.lockNote(ActiveLock(except: [], gates: ["a", "b", "c"])) == "Unlocks after all 3")
    #expect(RenderRules.lockNote(ActiveLock(except: [], gates: ["root.0"])) == "Unlocks when done")
    #expect(RenderRules.lockNote(ActiveLock(except: [], gates: ["morning-routine"])) == "Unlocks after morning routine")
  }

  @Test func checkDetailPrefersTheLink() {
    let link = LinkItem(label: "open hevy", url: "hevy://")
    #expect(RenderRules.checkDetail(Check(title: "gym", detail: "push day", signal: "gym", link: link))
            == "push day · open hevy")
    #expect(RenderRules.checkDetail(Check(title: "gym", signal: "gym", link: link)) == "open hevy")
    #expect(RenderRules.checkDetail(Check(title: "gym", detail: "push day", signal: "gym")) == "push day")
    #expect(RenderRules.checkDetail(Check(title: "gym", signal: "gym")) == nil)
  }

  @Test func dotsCountOrStreak() {
    #expect(RenderRules.dotCount(dots: [.done, .missed, .done, .today], streak: nil) == "2/4")
    #expect(RenderRules.dotCount(dots: [.done], streak: 5) == "5 in a row")
    #expect([DotState.done, .missed, .today, .upcoming].map(DotMark.init)
            == [.filled, .empty, .current, .upcoming])
  }
}

/// Draws the sample document to PNGs so it can be checked by eye.
/// Always renders; writes files only when EBB_SNAPSHOT_DIR is set.
@Suite("Snapshots")
@MainActor
struct SnapshotTests {
  @Test(arguments: [
    ("widget-0700", "07:00", []),
    ("widget-0745", "07:45", ["devo"]),
    ("widget-1730", "17:30", ["devo"]),
    ("widget-1730-both", "17:30", []),
  ] as [(String, String, Set<String>)])
  func widget(name: String, time: String, signals: Set<String>) throws {
    let doc = try EbbDocument.decodeValidated(from: Fixture.sampleDocument)
    let surface = doc.resolve(\.widget, in: at(time, signals: signals))
    let view = SurfaceView(surface, myApps: myApps)
      .padding(EbbSpacing.surfacePadding)
      .frame(width: 338, height: 354, alignment: .top)
      .background(EbbPalette.light.ground.color)
    try snapshot(view, name: name)
  }

  @Test func home() throws {
    let doc = try EbbDocument.decodeValidated(from: Fixture.sampleDocument)
    let surface = doc.resolve(\.home, in: at("12:00", signals: ["devo", "gym"]))
    for (scheme, palette) in [("light", EbbPalette.light), ("dark", .dark)] {
      let view = SurfaceView(surface, myApps: myApps)
        .environment(\.ebbPalette, palette)
        .padding(EbbSpacing.screenPadding)
        .frame(width: 390, alignment: .top)
        .background(palette.canvas.color)
      try snapshot(view, name: "home-\(scheme)")
    }
  }

  private func snapshot(_ view: some View, name: String) throws {
    Self.registerFonts()
    let renderer = ImageRenderer(content: view.environment(\.ebbLinksEnabled, false))
    renderer.scale = 2
    #if canImport(AppKit)
    let image = try #require(renderer.nsImage)
    guard let dir = ProcessInfo.processInfo.environment["EBB_SNAPSHOT_DIR"] else { return }
    let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    #endif
  }

  private static func registerFonts() { EbbFonts.register() }
}

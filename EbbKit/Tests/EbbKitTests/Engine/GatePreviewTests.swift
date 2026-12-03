import Foundation
import Testing
@testable import EbbKit

@Suite("Gate previews and editing")
struct GatePreviewTests {
  /// The top-level nodes a resolved widget draws.
  func top(_ surface: ResolvedSurface) -> [ResolvedContent] {
    guard case .column(let children, _)? = surface.root?.content else { return [] }
    return children.map(\.content)
  }

  func gateEyebrows(_ surface: ResolvedSurface) -> [String?] {
    top(surface).compactMap { content in
      if case .gate(let eyebrow, _, _, _) = content { return eyebrow }
      return nil
    }
  }

  @Test func findsEveryGateInOrder() throws {
    let gates = try sample().widgetGates
    #expect(gates.map(\.path) == [[0], [1]])
    #expect(gates.map(\.id) == ["morning", "workout"])
    #expect(gates.map(\.name) == ["devo", "gym"])
  }

  @Test func basePageHasNoGatesAndNoLock() throws {
    // Monday evening: the workout gate would be up and locking.
    let surface = try sample().resolveWithoutGates(in: at(monday, "18:00"))
    #expect(gateEyebrows(surface).isEmpty)
    #expect(surface.lock == nil)
    #expect(top(surface).contains { if case .apps = $0 { true } else { false } })
  }

  @Test func gatePageShowsOnlyThatGateLockingWhateverTheTime() throws {
    let plan = try sample()
    // Saturday morning, gym already ticked: workout normally hidden and done.
    let saturday = LocalDate("2026-12-05")!
    let log = SignalLog([saturday: ["gym"]])
    let surface = plan.resolvePreview(of: [1], in: at(saturday, "09:00", log: log))
    #expect(gateEyebrows(surface) == ["WORKOUT"])
    #expect(surface.lock?.except == ["spotify"])
    guard case .gate(_, _, let isDone, let locks)? = top(surface).first else {
      Issue.record("Expected the gate first"); return
    }
    #expect(!isDone && locks)
  }

  @Test func previewUsesAnUnsavedEdit() throws {
    let plan = try sample()
    var edited = plan.widgetGates[1].node
    guard case .gate(var gate) = edited.component else { return }
    gate.eyebrow = "GYM TIME"
    edited.component = .gate(gate)
    let surface = plan.resolvePreview(of: [1], node: edited, in: at(monday, "09:00"))
    #expect(gateEyebrows(surface) == ["GYM TIME"])
  }

  @Test func replacingANodeKeepsTheRest() throws {
    let plan = try sample()
    var edited = plan.widgetGates[0].node
    guard case .gate(var gate) = edited.component else { return }
    gate.locks = Gate.Lock(except: ["bible", "whatsapp"])
    edited.component = .gate(gate)
    let updated = plan.replacingWidgetNode(at: [0], with: edited)
    #expect(updated.widgetNode(at: [0]) == edited)
    #expect(updated.widgetNode(at: [1]) == plan.widgetNode(at: [1]))
    #expect(updated.validate().isEmpty)
  }

  // MARK: - Schedules

  @Test func readsSimpleSchedules() {
    let weekdays: Set<Weekday> = [.mon, .tue, .wed, .thu, .fri]
    let window = (TimeOfDay("06:00")!, TimeOfDay("11:00")!)
    #expect(GateSchedule(nil) == GateSchedule())
    #expect(GateSchedule(.days(weekdays)) == GateSchedule(days: weekdays))
    #expect(GateSchedule(.all([.between(window.0, window.1), .days(weekdays)]))
            == GateSchedule(days: weekdays, window: window))
    // Anything else isn't a schedule.
    #expect(GateSchedule(.not(.signal("devo"))) == nil)
    #expect(GateSchedule(.all([.between(window.0, window.1), .not(.signal("devo"))])) == nil)
  }

  @Test func writesTheSmallestRule() {
    let window = (TimeOfDay("06:00")!, TimeOfDay("11:00")!)
    #expect(GateSchedule().condition == nil)
    #expect(GateSchedule(window: window).condition == .between(window.0, window.1))
    #expect(GateSchedule(days: [.sat, .sun]).condition == .days([.sat, .sun]))
    let both = GateSchedule(days: [.mon], window: window)
    #expect(GateSchedule(both.condition) == both)
  }

  @Test func describesSchedules() {
    let weekdays: Set<Weekday> = [.mon, .tue, .wed, .thu, .fri]
    func t(_ s: String) -> TimeOfDay { TimeOfDay(s)! }
    #expect(GateSchedule(days: weekdays, window: (t("06:00"), t("11:00"))).summary == "weekdays 6–11 am")
    #expect(GateSchedule(window: (t("11:00"), t("13:30"))).summary == "11 am–1:30 pm")
    #expect(GateSchedule(days: [.sat, .sun]).summary == "weekends")
    #expect(GateSchedule(days: [.mon, .wed], window: (t("20:00"), .endOfDay)).summary == "mon, wed from 8 pm")
    #expect(GateSchedule().summary == "every day")
    #expect(Condition.all([.between(t("05:00"), .endOfDay), .not(.signal("devo"))]).summary
            == "from 5 am and until devo is done")
  }

  @Test func checksWhatCanBeSaved() {
    func t(_ s: String) -> TimeOfDay { TimeOfDay(s)! }
    #expect(GateSchedule().isValid)
    #expect(!GateSchedule(days: []).isValid)
    #expect(!GateSchedule(window: (t("11:00"), t("06:00"))).isValid)
  }
}

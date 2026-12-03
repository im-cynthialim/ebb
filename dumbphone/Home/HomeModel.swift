//
//  HomeModel.swift
//  dumbphone
//
//  What the home page shows, read from the App Group store: the widget preview
//  pages (your apps, then each gate), and each habit's month. Reloads after a
//  tick, a sync, or coming back to the app.
//

import Foundation
import Observation
import SwiftUI
import WidgetKit
import EbbKit

@MainActor @Observable
final class HomeModel {
  struct HabitMonth: Identifiable {
    let id: String
    let name: String
    let habit: Habit
    let dots: [DotState]
    var doneCount: Int { dots.filter { $0 == .done }.count }
  }

  /// One page of the widget preview: no gates (your apps), or one gate up.
  struct MirrorPage: Identifiable {
    let id: String
    /// Nil for the first page, with no gates.
    let gate: PlanGate?
    let surface: ResolvedSurface
    /// When the gate shows, e.g. "weekdays 6–11 am".
    let schedule: String?
  }

  /// Empty until there's a plan.
  private(set) var pages: [MirrorPage] = []
  private(set) var plan: EbbDocument?
  private(set) var habits: [HabitMonth] = []
  private(set) var today = LocalDate(Date(), in: .current)
  /// The picked apps, in widget order. Observed, so the mirror follows edits.
  private(set) var apps: [AppList.App] = []
  /// Whether the home screen has a medium ebb widget above a large one, so the
  /// mirror shows both, split the same way.
  private(set) var isStacked = false
  /// Signals per day. Observed, so views showing days redraw after a fix.
  private(set) var log = SignalLog()

  private let store = EbbAppGroup.store
  private var context = EbbAppGroup.store.dayContext()

  init() { reload() }

  /// The same check the widgets make: a medium and a large ebb widget installed.
  func refreshStack() {
    WidgetCenter.shared.getCurrentConfigurations { result in
      let families = Set(((try? result.get()) ?? [])
        .filter { $0.kind == "dumbphonewidget" }
        .map(\.family))
      let stacked = families.contains(.systemMedium) && families.contains(.systemLarge)
      Task { @MainActor in self.isStacked = stacked }
    }
  }

  func reload() {
    refreshStack()
    context = store.dayContext()
    today = context.date
    log = context.log
    apps = EbbAppGroup.myApps()
    plan = EbbAppGroup.plan()
    guard let plan else {
      pages = []
      habits = []
      return
    }
    pages = [MirrorPage(id: "apps", gate: nil, surface: plan.resolveWithoutGates(in: context), schedule: nil)]
      + plan.widgetGates.map { gate in
        MirrorPage(id: gate.id, gate: gate, surface: plan.resolvePreview(of: gate.path, in: context),
                   schedule: Self.schedule(of: gate.node))
      }
    habits = Self.months(of: plan, year: today.year, month: today.month, today: today, log: context.log)
  }

  /// Every habit's dots for one month, ordered by name.
  static func months(of plan: EbbDocument, year: Int, month: Int, today: LocalDate,
                     log: SignalLog) -> [HabitMonth] {
    plan.habits
      .map { id, habit in
        HabitMonth(id: id, name: habit.name ?? id, habit: habit,
                   dots: HabitMath.monthDots(for: habit, year: year, month: month, today: today, log: log))
      }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  /// When a gate shows, in words; nil when it always does.
  static func schedule(of node: Node) -> String? {
    guard let visible = node.visible else { return nil }
    return GateSchedule(visible)?.summary ?? visible.summary
  }

  // MARK: - Editing a gate

  /// The widget with `node` (an unsaved edit of `gate`) up, for the lifted preview.
  func preview(_ gate: PlanGate, editedTo node: Node) -> ResolvedSurface {
    plan?.resolvePreview(of: gate.path, node: node, in: context)
      ?? .empty
  }

  /// Saves an edited gate into the plan; the next sync sends it to the relay,
  /// so Instinct sees it. Throws if the plan wouldn't be valid.
  func save(_ gate: PlanGate, as node: Node) throws {
    guard let plan, node != gate.node else { return }
    try store.saveEditedPlan(plan.replacingWidgetNode(at: gate.path, with: node))
    withAnimation(.easeOut(duration: 0.2)) { changed() }
  }

  /// Mark a past (or today's) day done or not, from the full grid.
  func setHabit(_ habit: Habit, on day: LocalDate, done: Bool) {
    try? store.setHabit(habit, on: day, done: done)
    changed()
  }

  private func changed() {
    reload()
    WidgetCenter.shared.reloadAllTimelines()
    Task { await EbbSync.shared.syncNow() }
  }
}

extension LocalDate {
  /// "november", "december 2025": the year only when it isn't this one.
  func monthName(relativeTo today: LocalDate) -> String {
    let names = ["january", "february", "march", "april", "may", "june", "july",
                 "august", "september", "october", "november", "december"]
    let name = names[month - 1]
    return year == today.year ? name : "\(name) \(year)"
  }
}

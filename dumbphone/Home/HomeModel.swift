//
//  HomeModel.swift
//  dumbphone
//
//  What the home page shows, read from the App Group store: the plan, today's
//  widget, and each habit's month. Reloads after a tick, a sync, or coming
//  back to the app.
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

  /// Nil until there's a plan.
  private(set) var widget: ResolvedSurface?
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
  /// Signals ticked a moment ago: their gates stay, crossed off, then go.
  private var justTicked: Set<String> = []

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
    let context = store.dayContext()
    today = context.date
    log = context.log
    apps = EbbAppGroup.myApps()
    guard let plan = EbbAppGroup.plan() else {
      widget = nil
      habits = []
      return
    }
    widget = plan.resolve(\.widget, in: context, lingering: justTicked).hidingDoneGates(keeping: justTicked)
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

  /// Tick or untick a check from the widget mirror.
  func toggle(_ signal: String) {
    let done = (try? store.toggle(signal)) ?? false
    if done { justTicked.insert(signal) }
    withAnimation(.easeOut(duration: 0.2)) { changed() }
    if done {
      // Show it crossed off, then let a finished gate leave.
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(1.2))
        justTicked.remove(signal)
        withAnimation(.easeInOut(duration: 0.35)) { reload() }
      }
    }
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

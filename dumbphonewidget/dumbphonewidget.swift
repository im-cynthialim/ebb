//
//  dumbphonewidget.swift
//  dumbphonewidget
//
//  The ebb widget. Each timeline entry is the plan resolved for one moment:
//  now, then every time a window in the plan opens or closes, and midnight,
//  so gates come and go on their own. Without a plan it falls back to the
//  plain list of picked apps, as before.
//
//  With a medium ebb widget stacked on a large one, they share the work: the
//  medium on top takes what to do first, as much as fits, and the rest
//  overflows into the large one with the apps. With one ebb widget, it shows
//  everything. Both read the same plan and ticks, so ticking in one unlocks
//  the apps in the other.
//

import WidgetKit
import SwiftUI
import EbbKit

struct EbbEntry: TimelineEntry {
  let date: Date
  /// What to draw, or nil when there's no plan (plain app list instead).
  let surface: ResolvedSurface?
  let apps: [AppList.App]
  /// Which part of a medium-over-large stack this widget draws.
  var slot: WidgetSlot = .alone
}

struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> EbbEntry {
    EbbEntry(date: .now, surface: nil, apps: EbbAppGroup.myApps())
  }

  func getSnapshot(in context: Context, completion: @escaping (EbbEntry) -> ()) {
    // The widget gallery shows the whole thing.
    completion(entries(from: .now, slot: .alone).first!)
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<EbbEntry>) -> ()) {
    slot(for: context.family) { slot in
      // Reload once the last entry passes (the next day's redraw times come then).
      completion(Timeline(entries: entries(from: .now, slot: slot), policy: .atEnd))
    }
  }

  /// Where this widget sits: if there's a medium and a large ebb widget, the
  /// medium is the top of the stack and the large the bottom; otherwise alone.
  private func slot(for family: WidgetFamily, _ done: @escaping (WidgetSlot) -> Void) {
    WidgetCenter.shared.getCurrentConfigurations { result in
      let families = Set(((try? result.get()) ?? [])
        .filter { $0.kind == dumbphonewidget.kind }
        .map(\.family))
      guard families.contains(.systemMedium), families.contains(.systemLarge) else {
        return done(.alone)
      }
      switch family {
      case .systemMedium: done(.top)
      case .systemLarge: done(.bottom)
      default: done(.alone)
      }
    }
  }

  /// Now, plus each redraw time in the next 24 hours.
  private func entries(from now: Date, slot: WidgetSlot) -> [EbbEntry] {
    let apps = EbbAppGroup.myApps()
    guard let plan = EbbAppGroup.plan() else {
      return [EbbEntry(date: now, surface: nil, apps: apps, slot: slot)]
    }
    let store = EbbAppGroup.store
    // A gate ticked just now stays a moment, crossed off, then goes.
    let justTicked = Set(store.ticks()
      .prefix { now.timeIntervalSince($0.at.date) < 10 }
      .map(\.signal))
    let settle = justTicked.isEmpty ? [] : [now.addingTimeInterval(3)]
    let dates = [now] + settle + plan.redrawDates(after: now, until: now.addingTimeInterval(24 * 60 * 60))
    return dates.map { date in
      let lingering: Set<String> = date == now ? justTicked : []
      let surface = plan.resolve(\.widget, in: store.dayContext(at: Timestamp(date)), lingering: lingering)
        .hidingDoneGates(keeping: lingering)
      return EbbEntry(date: date, surface: surface, apps: apps, slot: slot)
    }
  }
}

struct dumbphonewidgetEntryView: View {
  @Environment(\.colorScheme) private var colorScheme
  var entry: EbbEntry

  private var palette: EbbPalette { EbbAppGroup.widgetPalette(for: colorScheme) }

  var body: some View {
    EbbFonts.register()
    return content
      // The theme by hand, with the background colour picked in settings.
      .environment(\.ebbPalette, palette)
      .environment(\.ebbLinkRoute, EbbAppGroup.widgetLinkRoute)
      .containerBackground(palette.ground.color, for: .widget)
  }

  @ViewBuilder private var content: some View {
    if let surface = entry.surface {
      WidgetSurfaceView(surface, slot: entry.slot, myApps: entry.apps) { check, isDone in
        Button(intent: ToggleCheckIntent(signal: check.signal)) {
          CheckMark(isDone: isDone)
        }
        .buttonStyle(.plain)
      }
    } else {
      AppListFallback(apps: entry.apps)
    }
  }
}

/// The widget before ebb plans: just the picked apps.
private struct AppListFallback: View {
  let apps: [AppList.App]

  var body: some View {
    VStack(spacing: 10) {
      if apps.isEmpty {
        EbbText("No apps", style: .label, tone: .secondary)
      }
      ForEach(Array(apps.enumerated()), id: \.offset) { _, app in
        if let url = URL(string: app.url) {
          EbbLink(url: url) { AppName(app.name) }
        } else {
          AppName(app.name)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

struct dumbphonewidget: Widget {
  static let kind = "dumbphonewidget"
  let kind: String = dumbphonewidget.kind

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: Provider()) { entry in
      dumbphonewidgetEntryView(entry: entry)
    }
    .configurationDisplayName("ebb")
    .description("Your apps and what to do first. Put a medium above a large to split them.")
    // Links only work in medium and large widgets.
    .supportedFamilies([.systemLarge, .systemMedium])
  }
}

// MARK: - Previews

#if DEBUG
/// The starter plan at moments through a Monday, with a few earlier days logged.
private enum PreviewMoments {
  static let apps = [
    AppList.App(name: "bible", url: "youversion://"),
    AppList.App(name: "spotify", url: "spotify://"),
    AppList.App(name: "messages", url: "sms://"),
    AppList.App(name: "mail", url: "message://"),
  ]

  static func entry(_ time: String, _ signals: Set<String>, slot: WidgetSlot = .alone) -> EbbEntry {
    let monday = LocalDate("2026-11-30")!
    guard let url = Bundle.main.url(forResource: "ebb-starter-plan", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let plan = try? EbbDocument.decodeValidated(from: data) else {
      return EbbEntry(date: .now, surface: nil, apps: apps)
    }
    let log = SignalLog([monday: signals,
                         monday.adding(days: -1): ["gym", "devo"],
                         monday.adding(days: -2): ["rest", "devo"]])
    let context = DayContext(date: monday, time: TimeOfDay(time)!, weekday: .mon, log: log)
    return EbbEntry(date: .now, surface: plan.resolve(\.widget, in: context), apps: apps, slot: slot)
  }
}

#Preview("ebb · large", as: .systemLarge) {
  dumbphonewidget()
} timeline: {
  PreviewMoments.entry("07:00", [])
  PreviewMoments.entry("07:45", ["devo"])
  PreviewMoments.entry("17:30", ["devo"])
  PreviewMoments.entry("17:30", [])
  PreviewMoments.entry("17:30", ["devo", "gym"])
}

#Preview("ebb · medium", as: .systemMedium) {
  dumbphonewidget()
} timeline: {
  PreviewMoments.entry("07:00", [])
  PreviewMoments.entry("17:30", ["devo"])
}

#Preview("stack · medium top", as: .systemMedium) {
  dumbphonewidget()
} timeline: {
  PreviewMoments.entry("07:00", [], slot: .top)
  PreviewMoments.entry("17:30", [], slot: .top)
  PreviewMoments.entry("12:00", ["devo"], slot: .top)
}

#Preview("stack · large bottom", as: .systemLarge) {
  dumbphonewidget()
} timeline: {
  PreviewMoments.entry("07:00", [], slot: .bottom)
  PreviewMoments.entry("17:30", [], slot: .bottom)
  PreviewMoments.entry("12:00", ["devo"], slot: .bottom)
}
#endif

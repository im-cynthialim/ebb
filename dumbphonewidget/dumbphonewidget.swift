//
//  dumbphonewidget.swift
//  dumbphonewidget
//
//  The ebb widget. Each timeline entry is the plan resolved for one moment:
//  now, then every time a window in the plan opens or closes, and midnight,
//  so gates come and go on their own. Without a plan it falls back to the
//  plain list of picked apps, as before.
//

import WidgetKit
import SwiftUI
import EbbKit

struct EbbEntry: TimelineEntry {
  let date: Date
  /// What to draw, or nil when there's no plan (plain app list instead).
  let surface: ResolvedSurface?
  let apps: [AppList.App]
}

struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> EbbEntry {
    EbbEntry(date: .now, surface: nil, apps: EbbAppGroup.myApps())
  }

  func getSnapshot(in context: Context, completion: @escaping (EbbEntry) -> ()) {
    completion(entries(from: .now).first!)
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<EbbEntry>) -> ()) {
    // Reload once the last entry passes (the next day's redraw times come then).
    completion(Timeline(entries: entries(from: .now), policy: .atEnd))
  }

  /// Now, plus each redraw time in the next 24 hours.
  private func entries(from now: Date) -> [EbbEntry] {
    let apps = EbbAppGroup.myApps()
    guard let plan = EbbAppGroup.plan() else {
      return [EbbEntry(date: now, surface: nil, apps: apps)]
    }
    let store = EbbAppGroup.store
    let dates = [now] + plan.redrawDates(after: now, until: now.addingTimeInterval(24 * 60 * 60))
    return dates.map { date in
      EbbEntry(date: date,
               surface: plan.resolve(\.widget, in: store.dayContext(at: Timestamp(date))),
               apps: apps)
    }
  }
}

struct dumbphonewidgetEntryView: View {
  @Environment(\.colorScheme) private var colorScheme
  var entry: EbbEntry

  var body: some View {
    content
      .ebbTheme()
      .environment(\.ebbLinkRoute, EbbAppGroup.widgetLinkRoute)
      .containerBackground(EbbPalette.for(colorScheme).ground.color, for: .widget)
  }

  @ViewBuilder private var content: some View {
    if let surface = entry.surface {
      SurfaceView(surface, myApps: entry.apps) { check, isDone in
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
  let kind: String = "dumbphonewidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: Provider()) { entry in
      dumbphonewidgetEntryView(entry: entry)
    }
    .configurationDisplayName("ebb")
    .description("Your apps, and what to do first.")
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

  static func entry(_ time: String, _ signals: Set<String>) -> EbbEntry {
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
    return EbbEntry(date: .now, surface: plan.resolve(\.widget, in: context), apps: apps)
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
#endif

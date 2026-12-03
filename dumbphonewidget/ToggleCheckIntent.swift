//
//  ToggleCheckIntent.swift
//  dumbphonewidget
//
//  What tapping a check's circle in the widget does: ticks its signal for now,
//  or unticks it if it's already done today. WidgetKit reloads the widget after
//  the intent runs, so the gate, dots and locks update straight away.
//

import AppIntents
import EbbKit

struct ToggleCheckIntent: AppIntent {
  static let title: LocalizedStringResource = "Tick a check"
  static let isDiscoverable = false

  @Parameter(title: "Signal")
  var signal: String

  init() {}

  init(signal: String) {
    self.signal = signal
  }

  func perform() async throws -> some IntentResult {
    _ = try EbbAppGroup.store.toggle(signal)
    return .result()
  }
}

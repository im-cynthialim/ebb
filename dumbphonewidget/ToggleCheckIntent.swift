//
//  ToggleCheckIntent.swift
//  dumbphonewidget
//
//  What tapping a check's circle in the widget does: ticks its signal for now,
//  or unticks it if it's already done today, then sends it to the relay so
//  Instinct sees it without waiting for the app to open. WidgetKit reloads the
//  widget after the intent runs, so the gate, dots and locks update straight away.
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
    // Best effort: offline or not paired, the tick stays pending for the next sync.
    if let relay = EbbAppGroup.relay() {
      _ = await relay.syncer.sync()
    }
    return .result()
  }
}

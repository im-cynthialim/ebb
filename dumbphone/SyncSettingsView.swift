//
//  SyncSettingsView.swift
//  dumbphone
//
//  Pair this phone with the relay, see when it last synced, and make a key
//  for Instinct. A stopgap screen until the new home page; the same pieces
//  move into its settings.
//

import SwiftUI
import EbbKit

struct SyncSettingsView: View {
  @Environment(\.ebbPalette) private var palette
  private var sync = EbbSync.shared
  @State private var setupCode = ""
  @State private var instinctKey: String?
  @State private var copied = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: EbbSpacing.large) {
        EbbText("sync", style: .heading)

        switch sync.state {
        case .notConfigured:
          EbbText("This build has no relay address. Set EbbRelayURL in Info.plist and rebuild.",
                  style: .caption, tone: .secondary)

        case .notPaired:
          EbbText("Pair this phone", style: .body)
          EbbText("Enter the setup code you set on the relay.", style: .caption, tone: .secondary)
          SecureField("setup code", text: $setupCode)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.hairline.color))
          action("Pair", disabled: setupCode.isEmpty) { await sync.pair(setupCode: setupCode) }

        case .idle, .syncing:
          EbbText(statusLine, style: .body)
          action(sync.state == .syncing ? "Syncing…" : "Sync now", disabled: sync.state == .syncing) {
            await sync.syncNow()
          }

          Hairline()

          EbbText("Instinct key", style: .body)
          EbbText("Give this to Instinct with the relay address. Making a new one stops the old one.",
                  style: .caption, tone: .secondary)
          if let instinctKey {
            Text(instinctKey)
              .font(.system(.footnote, design: .monospaced))
              .textSelection(.enabled)
              .padding(12)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.hairline.color))
            action(copied ? "Copied" : "Copy", disabled: false) {
              UIPasteboard.general.string = instinctKey
              copied = true
            }
            EbbText("Shown once. Copy it now.", style: .caption, tone: .secondary)
          } else {
            action("New Instinct key", disabled: false) {
              instinctKey = await sync.newInstinctKey()
              copied = false
            }
          }
        }

        if let error = sync.lastError {
          EbbText(error, style: .caption, tone: .secondary)
        }
      }
      .padding(EbbSpacing.screenPadding)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(palette.canvas.color)
  }

  private var statusLine: String {
    guard let last = sync.lastSyncedAt else { return "Paired. Not synced yet." }
    let ago = RelativeDateTimeFormatter().localizedString(for: last.date, relativeTo: .now)
    return "Synced \(ago)"
  }

  private func action(_ title: String, disabled: Bool, _ run: @escaping () async -> Void) -> some View {
    Button {
      Task { await run() }
    } label: {
      EbbText(title, style: .label)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.ink.color.opacity(0.4)))
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .opacity(disabled ? 0.4 : 1)
  }
}

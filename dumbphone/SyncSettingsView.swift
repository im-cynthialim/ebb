//
//  SyncSettingsView.swift
//  dumbphone
//
//  Pair this phone with the relay, see when it last synced, and make a key
//  for Instinct. A stopgap screen until the new home page; the same pieces
//  move into its settings.
//

import SwiftUI
import WidgetKit
import EbbKit

struct SyncSettingsView: View {
  @Environment(\.ebbPalette) private var palette
  @AppStorage(EbbAppGroup.widgetBackgroundKey, store: EbbAppGroup.shadeDefaults)
  private var widgetBackground = EbbAppGroup.defaultWidgetBackground
  /// What's typed in the hex field; applied once it's a valid colour.
  @State private var hexDraft = ""
  @FocusState private var hexFocused: Bool
  private var sync = EbbSync.shared
  @State private var setupCode = ""
  @State private var instinctKey: String?
  @State private var copied = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: EbbSpacing.large) {
        EbbText("widget", style: .heading)
        EbbText("Background in light mode. Match it to your wallpaper.", style: .caption, tone: .secondary)
        HStack(spacing: 16) {
          ForEach(EbbAppGroup.widgetBackgroundPresets, id: \.hex) { preset in
            swatch(preset.name, hex: preset.hex)
          }
          customSwatch
        }
        HStack(spacing: 8) {
          EbbText("#", style: .body, tone: .secondary)
          TextField("F4F4F4", text: $hexDraft)
            .font(EbbTextStyle.body.font)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .focused($hexFocused)
            .submitLabel(.done)
            .onSubmit { applyDraft() }
            .onChange(of: hexDraft) { _, _ in applyDraft() }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.hairline.color))
        .onAppear { hexDraft = widgetBackground }

        Hairline()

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

  /// Saves a background and redraws the widgets.
  private func setBackground(_ hex: String) {
    guard let rgb = EbbRGB(hexString: hex) else { return }
    widgetBackground = rgb.hexString
    if !hexFocused { hexDraft = rgb.hexString }
    WidgetCenter.shared.reloadAllTimelines()
  }

  private func applyDraft() {
    if EbbRGB(hexString: hexDraft) != nil { setBackground(hexDraft) }
  }

  private func swatchShape(_ fill: Color, selected: Bool) -> some View {
    RoundedRectangle(cornerRadius: 12, style: .continuous)
      .fill(fill)
      .frame(width: 64, height: 64)
      .overlay {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(palette.ink.color.opacity(selected ? 0.8 : 0.12), lineWidth: selected ? 2 : 1)
      }
  }

  private func swatch(_ name: String, hex: String) -> some View {
    let selected = hex.caseInsensitiveCompare(widgetBackground) == .orderedSame
    return Button { setBackground(hex) } label: {
      VStack(spacing: 8) {
        swatchShape(EbbRGB(hexString: hex)?.color ?? .clear, selected: selected)
        EbbText(name, style: .label, tone: selected ? .primary : .secondary)
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(name) widget background")
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  /// Any colour, with the system picker (wheel, sliders, eyedropper).
  private var customSwatch: some View {
    let isCustom = !EbbAppGroup.widgetBackgroundPresets.contains {
      $0.hex.caseInsensitiveCompare(widgetBackground) == .orderedSame
    }
    let current = EbbRGB(hexString: widgetBackground)?.color ?? .white
    return VStack(spacing: 8) {
      ZStack {
        swatchShape(isCustom ? current : palette.canvas.color, selected: isCustom)
        ColorPicker("Custom widget background", selection: Binding(
          get: { current },
          set: { setBackground(Self.hex(of: $0)) }
        ), supportsOpacity: false)
        .labelsHidden()
      }
      EbbText("custom", style: .label, tone: isCustom ? .primary : .secondary)
    }
  }

  private static func hex(of color: Color) -> String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
    func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
    return String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
  }
}

//
//  HomeView.swift
//  dumbphone
//
//  The app's home page, from the canvas (direction C with A's habits):
//  the widget as it is right now (its checks tick), this month's habits,
//  then my apps and settings.
//
//  Tapping the widget mirror (or "my apps") lifts it, dims the rest, and
//  brings up the app editor as a sheet: half height keeps the lifted mirror in
//  view (it follows every change), drag up for full height, down to close.
//

import SwiftUI
import WidgetKit
import EbbKit

struct HomeView: View {
  @Environment(\.ebbPalette) private var palette
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.colorScheme) private var colorScheme
  @AppStorage(EbbAppGroup.widgetBackgroundKey, store: EbbAppGroup.shadeDefaults)
  private var widgetBackground = EbbAppGroup.defaultWidgetBackground
  @State private var model = HomeModel()
  @State private var editingApps = false
  @State private var apps = SharedStorage.loadSelectedApps()
  /// Edits not yet shown on the home-screen widget.
  @State private var widgetNeedsReload = false
  private var sync = EbbSync.shared

  var body: some View {
    ZStack(alignment: .top) {
      NavigationStack {
        ScrollView {
          VStack(alignment: .leading, spacing: EbbSpacing.large) {
            header
            mirror(lifted: false)
              .opacity(editingApps ? 0 : 1)
            habits
            VStack(spacing: 0) {
              Button { openEditor() } label: {
                IndexRow("my apps", detail: "\(apps.count)")
              }
              Hairline()
              NavigationLink {
                SyncSettingsView().ebbTheme()
              } label: {
                IndexRow("settings", detail: syncProblem)
              }
            }
            .buttonStyle(.plain)
          }
          .padding(EdgeInsets(top: 12, leading: EbbSpacing.screenPadding,
                              bottom: EbbSpacing.screenPadding, trailing: EbbSpacing.screenPadding))
        }
        .background(palette.canvas.color)
        .toolbar(.hidden, for: .navigationBar)
      }
      .tint(palette.ink.color)
      // While editing, the page recedes behind the lifted widgets.
      .blur(radius: editingApps ? 10 : 0)

      if editingApps { liftedMirror }
    }
    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: editingApps)
    // Reload the widget once when editing ends, however it was closed (done,
    // dragging the sheet down, or tapping outside). Asking on every edit gets
    // coalesced and delayed by iOS.
    .onChange(of: editingApps) { _, editing in
      guard !editing, widgetNeedsReload else { return }
      widgetNeedsReload = false
      WidgetCenter.shared.reloadTimelines(ofKind: dumbphonewidgetKind)
    }
    .sheet(isPresented: $editingApps) {
      AppEditor(apps: $apps, limit: WidgetLayout.appCapacity(stacked: model.isStacked),
                onChange: appsChanged, onDone: closeEditor)
        .ebbTheme()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(EbbRadius.surface)
        .presentationBackground(palette.ground.color)
        // The dimmed page and the lifted mirror stay tappable at half height.
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { model.reload() }
    }
    .onChange(of: sync.lastSyncedAt) { model.reload() }
  }

  private var header: some View {
    HStack(alignment: .firstTextBaseline) {
      EbbText("ebb", style: .display)
      Spacer()
      EbbText("On your home screen now", style: .eyebrow, tone: .secondary)
    }
  }

  /// The widget, live: same document, same moment, checks you can tick.
  /// Tapping anywhere but a check opens the app editor.
  /// Mirrors your home screen: both widgets, split the same way, when you
  /// have a medium above a large; otherwise the one large widget.
  private func mirror(lifted: Bool) -> some View {
    VStack(spacing: EbbSpacing.large) {
      if model.isStacked {
        widgetCard(.top, height: WidgetLayout.mediumHeight, lifted: lifted)
        widgetCard(.bottom, height: WidgetLayout.largeHeight, lifted: lifted)
      } else {
        widgetCard(.alone, height: WidgetLayout.largeHeight, lifted: lifted)
      }
    }
    .contentShape(Rectangle())
    .onTapGesture { lifted ? closeEditor() : openEditor() }
    .accessibilityAction(named: "Edit apps") { openEditor() }
    .shadow(color: EbbPalette.dark.ground.color.opacity(lifted ? 0.25 : 0), radius: 24, y: 10)
  }

  /// One widget at its real content height, drawn the way the widget draws it.
  private func widgetCard(_ slot: WidgetSlot, height: CGFloat, lifted: Bool = false) -> some View {
    SurfaceCard {
      Group {
        if let widget = model.widget {
          WidgetSurfaceView(widget, slot: slot, myApps: model.apps) { check, isDone in
            Button { model.toggle(check.signal) } label: { CheckMark(isDone: isDone) }
              .buttonStyle(.plain)
              .accessibilityLabel("\(check.title), \(isDone ? "done" : "not done")")
          }
          .environment(\.ebbLinksEnabled, false)
        } else {
          EbbText("Waiting for a plan from Instinct.", style: .caption, tone: .secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .frame(height: height, alignment: .top)
      .clipped()
    }
    // A faint edge so a lifted card reads as raised even on a same-colour page.
    .overlay {
      RoundedRectangle(cornerRadius: EbbRadius.surface, style: .continuous)
        .strokeBorder(palette.ink.color.opacity(lifted ? 0.18 : 0), lineWidth: 1)
    }
    // Draw like the real widget: its background colour from settings.
    .environment(\.ebbPalette, EbbAppGroup.widgetPalette(for: colorScheme, background: widgetBackground))
  }

  // MARK: - Editing apps

  /// The lifted mirror over the dimmed page, above the editor sheet.
  private var liftedMirror: some View {
    ZStack(alignment: .top) {
      // Never pure black. Dark mode needs a deeper shade to read as dimmed.
      scrim
        .ignoresSafeArea()
        .onTapGesture { closeEditor() }
        .transition(.opacity)

      // Shrunk to sit above the half-height sheet; the stack is tall.
      mirror(lifted: true)
        .padding(.horizontal, EbbSpacing.screenPadding)
        .scaleEffect(model.isStacked ? 0.62 : 0.85, anchor: .top)
        .padding(.top, 12)
        .transition(.scale(scale: 0.97).combined(with: .opacity))
    }
  }

  private var scrim: Color {
    palette.scheme == .dark
      ? EbbRGB(0x141313).color.opacity(0.6)
      : EbbPalette.dark.ground.color.opacity(0.45)
  }

  private func openEditor() {
    apps = SharedStorage.loadSelectedApps()
    editingApps = true
  }

  private func closeEditor() {
    editingApps = false
  }

  /// Save and update the mirror now; the widget catches up when editing ends.
  private func appsChanged() {
    SharedStorage.saveSelectedApps(apps)
    widgetNeedsReload = true
    model.reload()
  }

  /// The ebb widget's kind (dumbphonewidget.swift), for reloading just it.
  private let dumbphonewidgetKind = "dumbphonewidget"

  // MARK: - Habits

  /// The whole section opens the full grid.
  private var habits: some View {
    NavigationLink {
      HabitsView(model: model).ebbTheme()
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        HStack {
          EbbText("habits", style: .heading)
          Spacer()
          EbbText(model.today.monthName(relativeTo: model.today), style: .caption, tone: .secondary)
        }
        .frame(minHeight: EbbSpacing.minTap)
        if model.habits.isEmpty {
          EbbText("Instinct hasn't set any habits yet.", style: .caption, tone: .secondary)
            .padding(.bottom, 10)
        }
        ForEach(model.habits) { habit in
          HabitRow(name: habit.name, marks: habit.dots.map(DotMark.init),
                   count: "\(habit.doneCount)/\(habit.dots.count)")
            .accessibilityLabel("\(habit.name): \(habit.doneCount) of \(habit.dots.count) days")
        }
        Hairline().padding(.top, 8)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(model.habits.isEmpty)
  }

  /// Only when something needs attention; otherwise settings is just a link.
  private var syncProblem: String? {
    switch sync.state {
    case .notConfigured: return "not set up"
    case .notPaired: return "not paired"
    case .syncing: return nil
    case .idle: return sync.lastError == nil ? nil : "sync failed"
    }
  }
}

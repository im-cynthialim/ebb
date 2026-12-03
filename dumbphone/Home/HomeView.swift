//
//  HomeView.swift
//  dumbphone
//
//  The app's home page, from the canvas (direction C with A's habits): a
//  preview of the widget you swipe through, this month's habits, then my apps
//  and settings.
//
//  The preview's first page is the widget with no gates (just your apps); each
//  page after it is one gate in the plan, as the widget looks while it's up
//  and locking. Tapping a page lifts it, dims the rest, and brings up its
//  editor as a sheet (your apps, or that gate's fields): half height keeps
//  the lifted page in view (it follows every change), drag up for full
//  height, down to close.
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
  /// The gate whose editor is open, its unsaved edit, and why saving failed.
  @State private var editingGate: PlanGate?
  /// The same gate, kept after the sheet closes so dragging it down still saves.
  @State private var editedGate: PlanGate?
  @State private var gateDraft: Node?
  @State private var gateError: String?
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
            carousel
              .opacity(isLifted ? 0 : 1)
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
      .blur(radius: isLifted ? 10 : 0)

      if isLifted { liftedMirror }
    }
    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: isLifted)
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
    .sheet(item: $editingGate, onDismiss: { _ = saveGate() }) { gate in
      GateEditor(draft: Binding { gateDraft ?? gate.node } set: { gateDraft = $0 },
                 apps: model.apps.map(\.name), error: gateError) {
        if saveGate() { editingGate = nil }
      }
      .ebbTheme()
      .presentationDetents([.medium, .large])
      .presentationDragIndicator(.visible)
      .presentationCornerRadius(EbbRadius.surface)
      .presentationBackground(palette.ground.color)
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
      EbbText("Your widget", style: .eyebrow, tone: .secondary)
    }
  }

  /// The widget page by page: swipe sideways, one at a time, the next one
  /// peeking at the edge. Tap a page to edit it.
  @ViewBuilder
  private var carousel: some View {
    if model.pages.isEmpty {
      widgetCard(.empty, height: WidgetLayout.largeHeight)
    } else {
      ScrollView(.horizontal) {
        LazyHStack(spacing: 12) {
          ForEach(model.pages) { page in
            VStack(spacing: 8) {
              widgetCard(page.surface, height: WidgetLayout.largeHeight)
                .contentShape(Rectangle())
                .onTapGesture { open(page) }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(page.gate.map { "\($0.name), edit" } ?? "Your apps, edit")
              // Same height on every page, so they line up.
              EbbText(page.schedule ?? " ", style: .caption, tone: .secondary)
                .lineLimit(1)
            }
            .containerRelativeFrame(.horizontal) { length, _ in length - 2 * EbbSpacing.screenPadding }
          }
        }
        .scrollTargetLayout()
      }
      .contentMargins(.horizontal, EbbSpacing.screenPadding, for: .scrollContent)
      .scrollTargetBehavior(.viewAligned)
      .scrollIndicators(.hidden)
      .padding(.horizontal, -EbbSpacing.screenPadding)
    }
  }

  /// One widget page at the large widget's content height, drawn the way the
  /// widget draws it. Checks are shown, not ticked: this is a preview.
  private func widgetCard(_ surface: ResolvedSurface, height: CGFloat, lifted: Bool = false) -> some View {
    SurfaceCard {
      Group {
        if surface.root != nil {
          WidgetSurfaceView(surface, slot: .alone, myApps: model.apps)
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
    .shadow(color: EbbPalette.dark.ground.color.opacity(lifted ? 0.25 : 0), radius: 24, y: 10)
    // Draw like the real widget: its background colour from settings.
    .environment(\.ebbPalette, EbbAppGroup.widgetPalette(for: colorScheme, background: widgetBackground))
  }

  private var isLifted: Bool { editingApps || editingGate != nil }

  private func open(_ page: HomeModel.MirrorPage) {
    if let gate = page.gate {
      gateDraft = gate.node
      gateError = nil
      editedGate = gate
      editingGate = gate
    } else {
      openEditor()
    }
  }

  /// Saves the gate being edited. Returns false (and says why) if it can't be.
  private func saveGate() -> Bool {
    guard let gate = editedGate, let draft = gateDraft else { return true }
    do {
      try model.save(gate, as: draft)
      gateDraft = nil
      return true
    } catch let error as InvalidDocumentError {
      gateError = error.issues.first.map { "Can't save: \($0.message)" } ?? "Can't save this."
      return false
    } catch {
      gateError = "Can't save: \(error.localizedDescription)"
      return false
    }
  }

  // MARK: - Editing apps

  /// The lifted mirror over the dimmed page, above the editor sheet.
  private var liftedMirror: some View {
    ZStack(alignment: .top) {
      // Never pure black. Dark mode needs a deeper shade to read as dimmed.
      scrim
        .ignoresSafeArea()
        .onTapGesture { closeEditors() }
        .transition(.opacity)

      // Shrunk to sit above the half-height sheet.
      widgetCard(liftedSurface, height: WidgetLayout.largeHeight, lifted: true)
        .contentShape(Rectangle())
        .onTapGesture { closeEditors() }
        .padding(.horizontal, EbbSpacing.screenPadding)
        .scaleEffect(0.85, anchor: .top)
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

  /// Closes whichever editor is open; a gate's edit is saved on the way.
  private func closeEditors() {
    if editingGate != nil {
      if saveGate() { editingGate = nil }
    } else {
      closeEditor()
    }
  }

  /// What the lifted card shows: the gate being edited, as edited so far, or your apps.
  private var liftedSurface: ResolvedSurface {
    if editingGate != nil, let gate = editedGate {
      return model.preview(gate, editedTo: gateDraft ?? gate.node)
    }
    return model.pages.first?.surface ?? .empty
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

//
//  SurfaceView.swift
//  EbbKit
//
//  Draws a resolved surface with the design system. The same view draws the
//  widget and the app; the only differences come in from outside: what a check
//  mark does when tapped, which apps are "mine", and how links are routed
//  (`ebbLinkRoute` in the environment).
//
//  Widget-safe: no scrolling, no state, no gestures. Only Link and whatever
//  the caller puts in `checkControl` (a Button(intent:) in the widget).
//

import SwiftUI

public struct SurfaceView<CheckControl: View>: View {
  let surface: ResolvedSurface
  let context: RenderContext<CheckControl>

  /// - Parameters:
  ///   - myApps: what an `AppList` of "mine" shows: the apps picked in ebb.
  ///   - checkControl: draws a check's mark. Wrap `CheckMark(isDone:)` in a button
  ///     that logs `check.signal`.
  public init(_ surface: ResolvedSurface, myApps: [AppList.App] = [],
              @ViewBuilder checkControl: @escaping (Check, Bool) -> CheckControl) {
    self.surface = surface
    self.context = RenderContext(lock: surface.lock, myApps: myApps, inGate: false,
                                 checkControl: checkControl)
  }

  public var body: some View {
    if let root = surface.root {
      // Fill the space and start at the top: a widget centres anything that
      // doesn't fill it, and a Spacer in the root needs room to push into.
      NodeView(node: root, context: context)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
  }
}

extension SurfaceView where CheckControl == CheckMark {
  /// Read-only: marks show state but can't be tapped.
  public init(_ surface: ResolvedSurface, myApps: [AppList.App] = []) {
    self.init(surface, myApps: myApps) { check, isDone in
      CheckMark(isDone: isDone)
    }
  }
}

struct RenderContext<CheckControl: View> {
  var lock: ActiveLock?
  var myApps: [AppList.App]
  var inGate: Bool
  var checkControl: (Check, Bool) -> CheckControl
}

private struct NodeView<CheckControl: View>: View {
  let node: ResolvedNode
  let context: RenderContext<CheckControl>

  var body: some View {
    switch node.content {
    case .column(let children, let spacing):
      VStack(alignment: .leading, spacing: spacing.points) {
        nodes(children)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

    case .row(let children, let spacing):
      HStack(alignment: .center, spacing: spacing.points) {
        nodes(children)
      }

    case .text(let block):
      TextView(block: block)

    case .check(let check, let isDone):
      CheckRow(title: check.title,
               detail: RenderRules.checkDetail(check),
               detailURL: check.link.flatMap { URL(string: $0.url) },
               size: context.inGate ? .large : .compact,
               crossedOff: isDone) {
        context.checkControl(check, isDone)
      }

    case .gate(let eyebrow, let children, _, _):
      GateCard(eyebrow: eyebrow) {
        ForEach(Array(children.enumerated()), id: \.element.stableID) { index, child in
          if index > 0, child.isCheck, children[index - 1].isCheck {
            Hairline().padding(.trailing, 10)
          }
          NodeView(node: child, context: gateContext)
        }
      }

    case .link(let link):
      if let url = URL(string: link.url) {
        EbbLink(link.label, url: url)
      } else {
        EbbText(link.label, style: .label)
      }

    case .dots(_, let label, let dots, let streak):
      HabitRow(name: label, marks: dots.map(DotMark.init),
               count: RenderRules.dotCount(dots: dots, streak: streak))

    case .apps(let source):
      AppsView(split: RenderRules.split(apps(source), lock: context.lock), lock: context.lock)

    case .divider:
      Hairline()

    case .spacer:
      Spacer(minLength: 0)
    }
  }

  private var gateContext: RenderContext<CheckControl> {
    var inner = context
    inner.inGate = true
    return inner
  }

  private func nodes(_ children: [ResolvedNode]) -> some View {
    // Stable ids (not positions) so a gate leaving animates out, in the app
    // and between widget timeline entries.
    ForEach(Array(children.enumerated()), id: \.element.stableID) { _, child in
      NodeView(node: child, context: context)
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
    }
  }

  private func apps(_ source: AppList.Source) -> [AppList.App] {
    switch source {
    case .mine: context.myApps
    case .listed(let apps): apps
    }
  }
}

private struct TextView: View {
  let block: TextBlock

  var body: some View {
    switch block.style ?? .body {
    case .eyebrow: EbbText(block.text, style: .eyebrow, tone: .secondary)
    case .title: EbbText(block.text, style: .heading)
    case .body: EbbText(block.text, style: .body)
    case .caption:
      // Centred, so it sits in the same column as the apps.
      EbbText(block.text, style: .caption, tone: .secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
  }
}

/// Usable apps first, then a lock note and the apps that wait, as on the canvas.
private struct AppsView: View {
  @Environment(\.ebbLockNoteWithApps) private var showsLockNote
  let split: RenderRules.AppSplit
  let lock: ActiveLock?

  /// When space runs out (widgets can't scroll), locked apps give way first:
  /// a full list, then one quiet line of names, then just the note.
  enum LockedStyle { case list, line, hidden }

  var body: some View {
    // Tallest first; the first that fits wins. In widgets the list is already
    // cut to what fits (WidgetSlot.swift); this is the safety net.
    ViewThatFits(in: .vertical) {
      apps(locked: .list)
      apps(locked: .line)
      apps(locked: .hidden)
    }
    // Take the space that's left and sit in the middle of it, as on the canvas:
    // gates above, apps centred, a caption after them lands at the bottom.
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func apps(locked lockedStyle: LockedStyle) -> some View {
    VStack(spacing: 10) {
      ForEach(Array(split.open.enumerated()), id: \.offset) { _, app in
        openApp(app)
      }
      if !split.locked.isEmpty, let lock {
        if showsLockNote {
          LockNote(RenderRules.lockNote(lock))
            .padding(.top, split.open.isEmpty ? 0 : 4)
        }
        switch lockedStyle {
        case .list:
          ForEach(Array(split.locked.enumerated()), id: \.offset) { _, app in
            AppName(app.name, isLocked: true)
          }
        case .line:
          EbbText(split.locked.map(\.name).joined(separator: " · "), style: .label, tone: .muted)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            // Keep the line well inside the widget's edges.
            .padding(.horizontal, 28)
        case .hidden:
          EmptyView()
        }
      }
    }
  }

  @ViewBuilder private func openApp(_ app: AppList.App) -> some View {
    if let url = URL(string: app.url) {
      EbbLink(url: url) { AppName(app.name) }
    } else {
      AppName(app.name)
    }
  }
}

extension ActiveLock {
  /// "Unlocks after morning", for drawing the note somewhere else than above
  /// the apps (the top of a widget stack).
  public var note: String { RenderRules.lockNote(self) }
}

private struct EbbLockNoteWithAppsKey: EnvironmentKey {
  static let defaultValue = true
}

extension EnvironmentValues {
  /// False hides the lock note above locked apps, when it's drawn elsewhere.
  /// The apps stay greyed.
  public var ebbLockNoteWithApps: Bool {
    get { self[EbbLockNoteWithAppsKey.self] }
    set { self[EbbLockNoteWithAppsKey.self] = newValue }
  }
}

extension ResolvedNode {
  /// The node's id, or a description of what it is when it has none.
  var stableID: String {
    if let id { return id }
    switch content {
    case .check(let check, _): return "check:\(check.signal)"
    case .text(let text): return "text:\(text.text)"
    case .link(let link): return "link:\(link.url)"
    case .dots(let habit, _, _, _): return "dots:\(habit)"
    case .apps: return "apps"
    case .gate(let eyebrow, _, _, _): return "gate:\(eyebrow ?? "")"
    case .column: return "column"
    case .row: return "row"
    case .divider: return "divider"
    case .spacer: return "spacer"
    }
  }
}

private extension ResolvedNode {
  var isCheck: Bool {
    if case .check = content { return true }
    return false
  }
}

// MARK: - Rules (plain functions, tested)

extension DotMark {
  public init(_ state: DotState) {
    switch state {
    case .done: self = .filled
    case .missed: self = .empty
    case .today: self = .current
    case .upcoming: self = .upcoming
    }
  }
}

extension Optional where Wrapped == Stack.Spacing {
  var points: CGFloat {
    switch self {
    case .none?: EbbSpacing.none
    case .small?: EbbSpacing.small
    case .large?: EbbSpacing.large
    case .medium?, nil: EbbSpacing.medium
    }
  }
}

enum RenderRules {
  struct AppSplit: Equatable {
    var open: [AppList.App]
    var locked: [AppList.App]
  }

  /// Which apps can be tapped right now.
  static func split(_ apps: [AppList.App], lock: ActiveLock?) -> AppSplit {
    guard let lock else { return AppSplit(open: apps, locked: []) }
    return AppSplit(open: apps.filter { lock.allows($0.name) },
                    locked: apps.filter { !lock.allows($0.name) })
  }

  /// "Unlocks after morning", or "after both" / "after all 3" when gates stack.
  static func lockNote(_ lock: ActiveLock) -> String {
    switch lock.gates.count {
    case 0, 1:
      // Gates without an id are named by their path ("root.0"): don't show that.
      guard let id = lock.gates.first, DocumentLimits.isValidIdentifier(id) else {
        return "Unlocks when done"
      }
      return "Unlocks after \(readable(id))"
    case 2: return "Unlocks after both"
    default: return "Unlocks after all \(lock.gates.count)"
    }
  }

  /// The line under a check's title. A link's label wins; a detail joins it.
  static func checkDetail(_ check: Check) -> String? {
    switch (check.detail, check.link?.label) {
    case let (detail?, label?): "\(detail) · \(label)"
    case let (detail, label): label ?? detail
    }
  }

  /// "12 in a row" when the tracker shows a streak, otherwise "12/30".
  static func dotCount(dots: [DotState], streak: Int?) -> String {
    if let streak { return "\(streak) in a row" }
    return "\(dots.filter { $0 == .done }.count)/\(dots.count)"
  }

  private static func readable(_ id: String) -> String {
    id.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
  }
}

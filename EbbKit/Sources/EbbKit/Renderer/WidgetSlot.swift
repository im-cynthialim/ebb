//
//  WidgetSlot.swift
//  EbbKit
//
//  Laying one surface out across ebb's widgets, which can't scroll.
//
//  - Alone (one large widget): everything, with the app list cut off at what
//    fits. Apps past that aren't shown.
//  - Stacked (a medium on top of a large): the large holds everything if it
//    can, and the medium stays blank. Only when the large is full does the
//    start of the content (the first gates, then apps) move up into the
//    medium, keeping the top-to-bottom order. An app list can be split
//    between the two.
//
//  Apps are one per row, usable ones first, then locked ones (greyed). The
//  lock note follows the last gate: at the bottom of the medium when every
//  gate is up there and the apps are all below, otherwise just above the
//  first locked app. Both widgets resolve the same plan at the same moment,
//  so a lock in one greys apps in the other.
//
//  Widgets can't measure each other, so "fits" uses estimated heights. They
//  only need to be roughly right: the renderer still squeezes a little.
//

import Foundation

public enum WidgetSlot: String, CaseIterable, Sendable {
  /// The only ebb widget: draws everything that fits.
  case alone
  /// The medium on top of a stack.
  case top
  /// The large below it.
  case bottom
}

/// Content heights of the widgets, and the estimated sizes used to fill them.
public enum WidgetLayout {
  /// A medium widget's content height in points (roughly, across iPhones).
  public static let mediumHeight: CGFloat = 126
  /// A large widget's content height in points.
  public static let largeHeight: CGFloat = 322
  /// One app name row, including the gap above it.
  static let appRow: CGFloat = 38
  /// The lock note and its gap.
  static let lockNote: CGFloat = 16

  /// How many app rows fit in `height`.
  static func appsFitting(_ height: CGFloat) -> Int {
    max(0, Int((height + 10) / appRow))
  }

  /// How many apps the widgets hold when nothing else is on them: the most
  /// apps that can show at once (the editor marks apps past it).
  public static func appCapacity(stacked: Bool) -> Int {
    stacked ? appsFitting(mediumHeight) + appsFitting(largeHeight) : appsFitting(largeHeight)
  }
}

/// One surface split into what each widget draws.
public struct StackLayout: Hashable, Sendable {
  public var alone: ResolvedSurface
  public var top: ResolvedSurface
  public var bottom: ResolvedSurface
  /// Where the lock note is drawn, if anything is locked.
  public var lockNote: WidgetSlot?

  public func surface(for slot: WidgetSlot) -> ResolvedSurface {
    switch slot {
    case .alone: alone
    case .top: top
    case .bottom: bottom
    }
  }
}

extension ResolvedSurface {
  /// Splits this surface for every widget position. `myApps` fills an app list
  /// of "mine", so it can be split and cut to fit.
  public func layout(myApps: [AppList.App],
                     topHeight: CGFloat = WidgetLayout.mediumHeight,
                     bottomHeight: CGFloat = WidgetLayout.largeHeight) -> StackLayout {
    guard let root, case .column(let children, let spacing) = root.content else {
      return StackLayout(alone: self, top: self, bottom: ResolvedSurface(root: nil, lock: lock), lockNote: nil)
    }
    let gap = spacing.points
    let note = lock == nil ? 0 : WidgetLayout.lockNote

    // Alone: everything except apps past the large widget's height.
    var aloneNodes: [ResolvedNode] = []
    let fixed = children.filter { !$0.isApps }.map(\.estimatedHeight).reduce(0, +)
      + CGFloat(max(children.count - 1, 0)) * gap
    for child in children {
      if let apps = child.apps(from: myApps, lock: lock) {
        let fitting = WidgetLayout.appsFitting(bottomHeight - fixed - note)
        aloneNodes.append(child.withApps(Array(apps.prefix(fitting))))
      } else {
        aloneNodes.append(child)
      }
    }

    // Stacked: the large (bottom) holds everything if it can; only what
    // doesn't fit moves up into the medium (top). Order is kept: the start
    // goes on top. Apps can be split between the two, and if even both
    // widgets together are too small, apps are cut from the end.
    var units: [Unit] = []
    for child in children {
      if let apps = child.apps(from: myApps, lock: lock) {
        units += apps.map { Unit.app($0, from: child) }
      } else {
        units.append(.node(child))
      }
    }
    func height(_ part: ArraySlice<Unit>) -> CGFloat {
      part.map(\.height).reduce(0, +) + CGFloat(max(part.filter(\.isNode).count - 1, 0)) * gap
    }
    var split = 0
    while true {
      // Move the start up until the rest fits the large…
      split = 0
      while split < units.count, height(units[split...]) + note > bottomHeight {
        split += 1
      }
      // …and if then the medium overflows, there are too many apps: cut the last.
      guard height(units[..<split]) > topHeight,
            let last = units.lastIndex(where: { !$0.isNode }) else { break }
      units.remove(at: last)
    }
    let top = Self.nodes(from: units[..<split])
    let bottom = Self.nodes(from: units[split...])

    // The note follows the last gate: under the top when every gate is up
    // there and every app is below; otherwise with the first locked app.
    var noteSlot: WidgetSlot?
    if let lock {
      let topHasGate = top.contains(where: \.isGate)
      let bottomHasGate = bottom.contains(where: \.isGate)
      let topHasApps = top.contains(where: \.isApps)
      if topHasGate && !bottomHasGate && !topHasApps {
        noteSlot = .top
      } else {
        let topLocked = top.contains { $0.hasLockedApp(lock) }
        noteSlot = topLocked ? .top : .bottom
      }
    }

    func surface(_ nodes: [ResolvedNode]) -> ResolvedSurface {
      var part = root
      part.content = .column(nodes, spacing: spacing)
      return ResolvedSurface(root: part, lock: lock)
    }
    return StackLayout(alone: surface(aloneNodes), top: surface(top), bottom: surface(bottom),
                       lockNote: noteSlot)
  }

  /// Whether nothing is left to draw.
  public var isEmpty: Bool {
    guard let root else { return true }
    if case .column(let children, _) = root.content { return children.isEmpty }
    return false
  }
}

/// One piece of a surface for splitting: a whole node, or a single app row.
enum Unit {
  case node(ResolvedNode)
  case app(AppList.App, from: ResolvedNode)

  var isNode: Bool {
    if case .node = self { return true }
    return false
  }

  var height: CGFloat {
    switch self {
    case .node(let node): node.estimatedHeight
    case .app: WidgetLayout.appRow
    }
  }
}

extension ResolvedSurface {
  /// Rebuilds nodes from units: neighbouring app rows from the same list become one list.
  static func nodes(from units: ArraySlice<Unit>) -> [ResolvedNode] {
    var nodes: [ResolvedNode] = []
    var apps: [AppList.App] = []
    var list: ResolvedNode?
    func flush() {
      if let list, !apps.isEmpty { nodes.append(list.withApps(apps)) }
      apps = []
      list = nil
    }
    for unit in units {
      switch unit {
      case .node(let node):
        flush()
        nodes.append(node)
      case .app(let app, let from):
        if list?.id != from.id || list == nil { flush(); list = from }
        apps.append(app)
      }
    }
    flush()
    return nodes
  }
}

extension ResolvedNode {
  var isGate: Bool {
    if case .gate = content { return true }
    return false
  }

  var isApps: Bool {
    if case .apps = content { return true }
    return false
  }

  /// This node's apps in display order (usable first, then locked), or nil
  /// if it isn't an app list.
  func apps(from myApps: [AppList.App], lock: ActiveLock?) -> [AppList.App]? {
    guard case .apps(let source) = content else { return nil }
    let all: [AppList.App]
    switch source {
    case .mine: all = myApps
    case .listed(let listed): all = listed
    }
    guard let lock else { return all }
    return all.filter { lock.allows($0.name) } + all.filter { !lock.allows($0.name) }
  }

  func withApps(_ apps: [AppList.App]) -> ResolvedNode {
    ResolvedNode(id: id, content: .apps(.listed(apps)))
  }

  func hasLockedApp(_ lock: ActiveLock) -> Bool {
    guard case .apps(.listed(let apps)) = content else { return false }
    return apps.contains { !lock.allows($0.name) }
  }

  /// A rough height in points, from the design system's sizes.
  var estimatedHeight: CGFloat {
    switch content {
    case .gate(let eyebrow, let children, _, _):
      let inner = children.map { $0.estimatedHeight(inGate: true) }
      let lines = CGFloat(max(children.count - 1, 0)) * 8
      return 28 + (eyebrow == nil ? 0 : 18) + inner.reduce(0, +) + lines
    default:
      return estimatedHeight(inGate: false)
    }
  }

  private func estimatedHeight(inGate: Bool) -> CGFloat {
    switch content {
    case .check: inGate ? 62 : 44
    case .dots: 30
    case .link: 24
    case .text: 22
    case .divider: 1
    case .spacer: 0
    case .gate: estimatedHeight
    case .column(let children, _), .row(let children, _):
      children.map { $0.estimatedHeight(inGate: inGate) }.reduce(0, +)
    case .apps: WidgetLayout.appRow * 4
    }
  }
}

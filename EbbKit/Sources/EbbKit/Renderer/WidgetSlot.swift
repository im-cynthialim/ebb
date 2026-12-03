//
//  WidgetSlot.swift
//  EbbKit
//
//  Splitting one surface across a medium widget stacked on a large one.
//  Content flows top-down: the medium (top) takes what to do first (gates,
//  checks, habits, links, text) for as long as it fits; whatever doesn't fit
//  overflows into the large widget, which also always holds the apps. Both
//  widgets resolve the same plan at the same moment, so a gate's lock still
//  greys apps in the other widget.
//
//  The lock note follows the last gate. When every gate fits in the top
//  widget, the note moves under them, so the pair reads as one widget and the
//  apps below stay greyed without repeating it. When a gate overflows into the
//  bottom widget, the note stays there, under it and above the apps.
//
//  Widgets can't measure each other, so "fits" uses estimated heights. They
//  only need to be roughly right: the renderer still squeezes a little.
//

import Foundation

public enum WidgetSlot: String, CaseIterable, Sendable {
  /// The only ebb widget: draws the whole surface.
  case alone
  /// The medium on top: what to do first, as much as fits.
  case top
  /// The large below: the overflow, the apps, and the rest.
  case bottom
}

extension ResolvedSurface {
  /// Content height of a medium widget, in points (roughly, across iPhones).
  public static let mediumContentHeight: CGFloat = 126

  /// The part of this surface the widget in `slot` draws. Only the top level
  /// is split; the lock always carries over.
  public func slot(_ slot: WidgetSlot, topHeight: CGFloat = mediumContentHeight) -> ResolvedSurface {
    guard slot != .alone, var root,
          case .column(let children, let spacing) = root.content else { return self }
    let gap = spacing.points
    // Leave room for the lock note at the bottom of the top widget.
    var used: CGFloat = lock == nil ? 0 : Self.lockNoteHeight
    var topCount = 0
    for child in children {
      guard child.flowsToTop else { break }
      let height = child.estimatedHeight + (topCount == 0 ? 0 : gap)
      guard used + height <= topHeight else { break }
      used += height
      topCount += 1
    }
    let part = slot == .top ? Array(children.prefix(topCount)) : Array(children.dropFirst(topCount))
    root.content = .column(part, spacing: spacing)
    return ResolvedSurface(root: root, lock: lock)
  }

  /// The note's line plus its gap.
  static let lockNoteHeight: CGFloat = 16

  /// Where the lock note goes in a stack: under the top's content when every
  /// gate is up there, otherwise with the apps below. Nil when nothing is locked.
  public func lockNoteSlot(topHeight: CGFloat = mediumContentHeight) -> WidgetSlot? {
    guard lock != nil else { return nil }
    if slot(.top, topHeight: topHeight).isEmpty { return .bottom }
    return slot(.bottom, topHeight: topHeight).hasGate ? .bottom : .top
  }

  private var hasGate: Bool {
    guard case .column(let children, _)? = root?.content else { return false }
    return children.contains { if case .gate = $0.content { return true }; return false }
  }

  /// Whether nothing is left to draw.
  public var isEmpty: Bool {
    guard let root else { return true }
    if case .column(let children, _) = root.content { return children.isEmpty }
    return false
  }
}

extension ResolvedNode {
  /// Apps (and anything after them) always live in the bottom widget, where
  /// there's room for the list.
  var flowsToTop: Bool {
    if case .apps = content { return false }
    return true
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
    case .check: inGate ? 62 : EbbSpacingEstimate.minTap
    case .dots: 30
    case .link: 24
    case .text: 22
    case .divider: 1
    case .spacer: 0
    case .gate: estimatedHeight
    case .column(let children, _), .row(let children, _):
      children.map { $0.estimatedHeight(inGate: inGate) }.reduce(0, +)
    case .apps: 120
    }
  }
}

private enum EbbSpacingEstimate {
  static let minTap: CGFloat = 44
}

//
//  DoneGates.swift
//  EbbKit
//
//  A gate whose checks are all done has nothing left to ask, so widgets and
//  the home page drop it, habit dots and all (the home page's habits keep the
//  dots). One you've only just ticked can stay for a moment, crossed off, so
//  you see it land before it goes.
//

import Foundation

extension ResolvedSurface {
  /// This surface without done gates, except gates holding a signal in
  /// `justTicked`, which stay (their checks show crossed off).
  public func hidingDoneGates(keeping justTicked: Set<String> = []) -> ResolvedSurface {
    guard var root else { return self }
    root.content = root.content.withoutDoneGates(keeping: justTicked)
    return ResolvedSurface(root: root, lock: lock)
  }
}

private extension ResolvedContent {
  func withoutDoneGates(keeping justTicked: Set<String>) -> ResolvedContent {
    switch self {
    case .column(let children, let spacing):
      .column(children.compactMap { $0.keptUnlessDone(justTicked) }, spacing: spacing)
    case .row(let children, let spacing):
      .row(children.compactMap { $0.keptUnlessDone(justTicked) }, spacing: spacing)
    default:
      self
    }
  }
}

private extension ResolvedNode {
  func keptUnlessDone(_ justTicked: Set<String>) -> ResolvedNode? {
    if case .gate(_, _, let isDone, _) = content, isDone {
      return signals.isDisjoint(with: justTicked) ? nil : self
    }
    var copy = self
    copy.content = content.withoutDoneGates(keeping: justTicked)
    return copy
  }

  /// Every check signal under this node.
  var signals: Set<String> {
    switch content {
    case .check(let check, _): [check.signal]
    case .gate(_, let children, _, _), .column(let children, _), .row(let children, _):
      children.reduce(into: []) { $0.formUnion($1.signals) }
    default: []
    }
  }
}

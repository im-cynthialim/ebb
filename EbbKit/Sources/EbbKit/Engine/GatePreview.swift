//
//  GatePreview.swift
//  EbbKit
//
//  The widget page by page, for the app's preview: first with no gates (just
//  your apps), then each gate in the plan as it looks while it's up and
//  locking, one at a time. Also finds and replaces a gate, for editing it.
//

import Foundation

/// A gate in the widget, found by where it sits in the tree.
public struct PlanGate: Hashable, Sendable, Identifiable {
  /// Child indexes from the widget's root down to the gate.
  public var path: [Int]
  public var node: Node

  public var id: String { node.id ?? "gate." + path.map(String.init).joined(separator: ".") }

  public var gate: Gate {
    guard case .gate(let gate) = node.component else { preconditionFailure("Not a gate") }
    return gate
  }

  /// What to call it: its first check's title, else its eyebrow.
  public var name: String {
    node.checks.first?.title ?? gate.eyebrow?.lowercased() ?? "gate"
  }
}

extension Node {
  /// Every Check under this node, in order.
  public var checks: [Check] {
    if case .check(let check) = component { return [check] }
    return component.children.flatMap(\.checks)
  }

  /// This node with `visible` dropped here and on everything inside it.
  func alwaysVisible() -> Node {
    var node = self
    node.visible = nil
    node.component = node.component.mappingChildren { $0.alwaysVisible() }
    return node
  }

  var isGate: Bool {
    if case .gate = component { return true }
    return false
  }
}

extension Component {
  /// The same component with `transform` applied to each direct child.
  func mappingChildren(_ transform: (Node) -> Node) -> Component {
    switch self {
    case .column(var stack):
      stack.children = stack.children.map(transform)
      return .column(stack)
    case .row(var stack):
      stack.children = stack.children.map(transform)
      return .row(stack)
    case .gate(var gate):
      gate.children = gate.children.map(transform)
      return .gate(gate)
    default:
      return self
    }
  }

  /// The same component without the direct children `drop` picks.
  func removingChildren(where drop: (Int, Node) -> Bool) -> Component {
    func kept(_ nodes: [Node]) -> [Node] {
      nodes.enumerated().filter { !drop($0.offset, $0.element) }.map(\.element)
    }
    switch self {
    case .column(var stack):
      stack.children = kept(stack.children)
      return .column(stack)
    case .row(var stack):
      stack.children = kept(stack.children)
      return .row(stack)
    case .gate(var gate):
      gate.children = kept(gate.children)
      return .gate(gate)
    default:
      return self
    }
  }
}

extension EbbDocument {
  /// Every gate in the widget, top to bottom.
  public var widgetGates: [PlanGate] {
    guard let root = surfaces.widget else { return [] }
    var found: [PlanGate] = []
    func walk(_ node: Node, path: [Int]) {
      if node.isGate {
        found.append(PlanGate(path: path, node: node))
        return
      }
      for (index, child) in node.component.children.enumerated() {
        walk(child, path: path + [index])
      }
    }
    walk(root, path: [])
    return found
  }

  /// The widget node at `path`, if there is one.
  public func widgetNode(at path: [Int]) -> Node? {
    guard var node = surfaces.widget else { return nil }
    for index in path {
      let children = node.component.children
      guard children.indices.contains(index) else { return nil }
      node = children[index]
    }
    return node
  }

  /// This document with the widget node at `path` replaced.
  public func replacingWidgetNode(at path: [Int], with replacement: Node) -> EbbDocument {
    func replace(_ node: Node, _ rest: ArraySlice<Int>) -> Node {
      guard let index = rest.first else { return replacement }
      var node = node
      var position = 0
      node.component = node.component.mappingChildren { child in
        defer { position += 1 }
        return position == index ? replace(child, rest.dropFirst()) : child
      }
      return node
    }
    var document = self
    if let root = surfaces.widget { document.surfaces.widget = replace(root, path[...]) }
    return document
  }

  /// The widget as it looks with no gates at all: your apps and the rest.
  public func resolveWithoutGates(in context: DayContext) -> ResolvedSurface {
    var document = self
    document.surfaces.widget = surfaces.widget.map { Self.removingGates(from: $0, keeping: nil) }
    return document.resolve(\.widget, in: context)
  }

  /// The widget while `gate` is up and nothing in it is ticked yet: the only
  /// gate shown, whatever its own rules or the time, so its lock shows too.
  /// Pass the gate's node to preview an edit before it's saved.
  public func resolvePreview(of path: [Int], node: Node? = nil, in context: DayContext) -> ResolvedSurface {
    guard let gate = node ?? widgetNode(at: path) else { return resolveWithoutGates(in: context) }
    var document = replacingWidgetNode(at: path, with: gate.alwaysVisible())
    document.surfaces.widget = document.surfaces.widget.map { Self.removingGates(from: $0, keeping: path) }
    var context = context
    context.log.days[context.date] = context.todaysSignals.subtracting(gate.checks.map(\.signal))
    return document.resolve(\.widget, in: context)
  }

  /// `node` without its gates, except the one at `keeping`. Paths refer to
  /// the tree as it was, so children are handled before any are removed.
  private static func removingGates(from node: Node, keeping: [Int]?, at path: [Int] = []) -> Node {
    var node = node
    var index = 0
    node.component = node.component.mappingChildren { child in
      defer { index += 1 }
      return removingGates(from: child, keeping: keeping, at: path + [index])
    }
    node.component = node.component.removingChildren { index, child in
      child.isGate && path + [index] != keeping
    }
    return node
  }
}

extension ResolvedSurface {
  /// Nothing to draw, e.g. before there's a plan.
  public static let empty = ResolvedSurface(root: nil, lock: nil)
}

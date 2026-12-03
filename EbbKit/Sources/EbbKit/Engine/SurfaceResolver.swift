//
//  SurfaceResolver.swift
//  EbbKit
//
//  Turns a surface from the document into exactly what to draw right now:
//  hidden components removed, checks filled in from today's signals, dots and
//  streaks worked out, and whether apps are locked. Renderers only draw this;
//  they never evaluate conditions or read the log themselves.
//

import Foundation

public struct ResolvedSurface: Hashable, Sendable {
  /// What to draw, or nil if everything is hidden.
  public var root: ResolvedNode?
  /// Set when a visible gate with `locks` still has open checks.
  public var lock: ActiveLock?
}

public struct ActiveLock: Hashable, Sendable {
  /// App names that stay usable, lowercased and trimmed. If several gates lock
  /// at once, only apps allowed by all of them.
  public var except: Set<String>
  /// Ids (or paths, when there's no id) of the gates causing the lock.
  public var gates: [String]

  public init(except: Set<String>, gates: [String]) {
    self.except = Set(except.map(Self.normalized))
    self.gates = gates
  }

  /// Whether an app with this name is still usable. Names compare ignoring case
  /// and surrounding spaces.
  public func allows(_ appName: String) -> Bool {
    except.contains(Self.normalized(appName))
  }

  static func normalized(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespaces).lowercased()
  }
}

public struct ResolvedNode: Hashable, Sendable {
  public var id: String?
  public var content: ResolvedContent
}

public enum ResolvedContent: Hashable, Sendable {
  case column([ResolvedNode], spacing: Stack.Spacing?)
  case row([ResolvedNode], spacing: Stack.Spacing?)
  case text(TextBlock)
  case check(Check, isDone: Bool)
  case gate(eyebrow: String?, children: [ResolvedNode], isDone: Bool, locks: Bool)
  case link(LinkItem)
  case dots(habitID: String, label: String, dots: [DotState], streak: Int?)
  case apps(AppList.Source)
  case divider
  case spacer
}

extension EbbDocument {
  /// The surface called `name` ("widget" or "home") resolved for `context`.
  ///
  /// - Parameter lingering: signals ticked a moment ago. They count as done
  ///   everywhere except `visible` rules, so a gate that hides itself once done
  ///   ("show until devo") stays a moment longer to show the check crossed off.
  public func resolve(_ surface: KeyPath<Surfaces, Node?>, in context: DayContext,
                      lingering: Set<String> = []) -> ResolvedSurface {
    guard let root = surfaces[keyPath: surface] else { return ResolvedSurface(root: nil, lock: nil) }
    var resolver = SurfaceResolver(document: self, context: context, lingering: lingering)
    let resolved = resolver.resolve(root, path: "root")
    return ResolvedSurface(root: resolved, lock: resolver.lock)
  }
}

private struct SurfaceResolver {
  let document: EbbDocument
  let context: DayContext
  /// `context` with lingering signals not yet done, for `visible` rules only.
  let visibility: DayContext
  var lock: ActiveLock?

  init(document: EbbDocument, context: DayContext, lingering: Set<String> = []) {
    self.document = document
    self.context = context
    var visibility = context
    if !lingering.isEmpty {
      visibility.log.days[context.date] = context.todaysSignals.subtracting(lingering)
    }
    self.visibility = visibility
  }

  mutating func resolve(_ node: Node, path: String) -> ResolvedNode? {
    if let visible = node.visible, !visible.isSatisfied(in: visibility) { return nil }

    let content: ResolvedContent?
    switch node.component {
    case .column(let stack):
      content = .column(children(stack.children, path: path), spacing: stack.spacing)
    case .row(let stack):
      content = .row(children(stack.children, path: path), spacing: stack.spacing)
    case .text(let text):
      content = .text(text)
    case .check(let check):
      content = .check(check, isDone: context.todaysSignals.contains(check.signal))
    case .gate(let gate):
      let resolvedChildren = children(gate.children, path: path)
      // Done when every check showing right now is ticked. A check hidden by its
      // own condition doesn't hold the gate shut, or a gate whose checks are all
      // out of their time window would lock until midnight.
      let checks = visibleChecks(in: gate.children)
      let isDone = checks.allSatisfy { context.todaysSignals.contains($0.signal) }
      let locking = gate.locks != nil && !isDone
      if locking, let except = gate.locks?.except {
        addLock(except: Set(except), gate: node.id ?? path)
      }
      content = .gate(eyebrow: gate.eyebrow, children: resolvedChildren, isDone: isDone, locks: locking)
    case .link(let link):
      content = .link(link)
    case .dots(let tracker):
      if let habit = document.habits[tracker.habit] {
        let dots = HabitMath.monthDots(for: habit, today: context.date, log: context.log)
        let streak = tracker.showStreak == true
          ? HabitMath.streak(for: habit, today: context.date, log: context.log)
          : nil
        content = .dots(habitID: tracker.habit, label: tracker.label ?? habit.name ?? tracker.habit,
                        dots: dots, streak: streak)
      } else {
        content = nil  // validation reports this; draw nothing rather than crash
      }
    case .apps(let list):
      content = .apps(list.apps)
    case .divider:
      content = .divider
    case .spacer:
      content = .spacer
    case .unknown:
      content = nil
    }
    return content.map { ResolvedNode(id: node.id, content: $0) }
  }

  mutating func children(_ nodes: [Node], path: String) -> [ResolvedNode] {
    nodes.enumerated().compactMap { index, child in resolve(child, path: "\(path).\(index)") }
  }

  mutating func addLock(except: Set<String>, gate: String) {
    if var existing = lock {
      existing.except.formIntersection(ActiveLock(except: except, gates: []).except)
      existing.gates.append(gate)
      lock = existing
    } else {
      lock = ActiveLock(except: except, gates: [gate])
    }
  }

  /// The Checks under these nodes that are showing right now.
  func visibleChecks(in nodes: [Node]) -> [Check] {
    nodes.flatMap { node -> [Check] in
      if let visible = node.visible, !visible.isSatisfied(in: visibility) { return [] }
      if case .check(let check) = node.component { return [check] }
      return visibleChecks(in: node.component.children)
    }
  }
}

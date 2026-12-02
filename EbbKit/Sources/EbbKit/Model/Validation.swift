//
//  Validation.swift
//  EbbKit
//
//  Checks a decoded document beyond what JSON decoding catches. The same rules run
//  on the server (to reject a bad document with readable errors before it reaches
//  the phone) and on the phone (to keep showing the last good document instead).
//

import Foundation

public struct ValidationIssue: Hashable, Sendable, CustomStringConvertible {
  /// Where the problem is, e.g. "surfaces.widget.children[1].signal".
  public var path: String
  public var message: String

  public var description: String { "\(path): \(message)" }
}

public struct InvalidDocumentError: Error, CustomStringConvertible {
  public var issues: [ValidationIssue]
  public var description: String {
    "Invalid ebb document:\n" + issues.map { "  - \($0)" }.joined(separator: "\n")
  }
}

public enum DocumentLimits {
  /// Deepest nesting allowed, counting the surface root as 1.
  public static let maxDepth = 12
  /// Most components allowed in one surface.
  public static let maxNodesPerSurface = 200
  /// Signal and habit ids: 1–40 of lowercase letters, digits, "-" and "_",
  /// starting with a letter or digit.
  public static func isValidIdentifier(_ value: String) -> Bool {
    guard (1...40).contains(value.count), let first = value.unicodeScalars.first else { return false }
    let start = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
    let rest = start.union(CharacterSet(charactersIn: "-_"))
    return start.contains(first) && value.unicodeScalars.allSatisfy(rest.contains)
  }
}

extension EbbDocument {
  /// Decodes JSON and validates it. Throws `DecodingError` or `InvalidDocumentError`.
  public static func decodeValidated(from data: Data) throws -> EbbDocument {
    let document = try JSONDecoder().decode(EbbDocument.self, from: data)
    let issues = document.validate()
    guard issues.isEmpty else { throw InvalidDocumentError(issues: issues) }
    return document
  }

  /// Every problem found, or an empty list if the document is fine.
  public func validate() -> [ValidationIssue] {
    var v = Validator(document: self)
    v.run()
    return v.issues
  }
}

private struct Validator {
  let document: EbbDocument
  var issues: [ValidationIssue] = []
  var seenIDs: [String: String] = [:]  // id → path where first seen

  init(document: EbbDocument) { self.document = document }

  mutating func run() {
    if document.version != EbbDocument.currentVersion {
      issue("version", "This app understands version \(EbbDocument.currentVersion), got \(document.version).")
    }
    if document.surfaces.all.isEmpty {
      issue("surfaces", "Add at least one surface (widget or home).")
    }

    for (id, habit) in document.habits.sorted(by: { $0.key < $1.key }) {
      let path = "habits.\(id)"
      checkIdentifier(id, path: path, kind: "Habit id")
      checkCondition(habit.countsWhen, path: "\(path).countsWhen")
      if habit.countsWhen.usesTime {
        issue("\(path).countsWhen", "Habit rules can only use signals, all, any and not (no between or days).")
      }
      if habit.countsWhen.signalNames.isEmpty {
        issue("\(path).countsWhen", "A habit rule needs at least one signal.")
      }
    }

    for (name, root) in document.surfaces.all {
      var count = 0
      walk(root, path: "surfaces.\(name)", depth: 1, insideGate: false, count: &count)
      if count > DocumentLimits.maxNodesPerSurface {
        issue("surfaces.\(name)", "Too many components (\(count)); the limit is \(DocumentLimits.maxNodesPerSurface).")
      }
    }
  }

  mutating func walk(_ node: Node, path: String, depth: Int, insideGate: Bool, count: inout Int) {
    count += 1
    if depth > DocumentLimits.maxDepth {
      issue(path, "Nested too deeply; the limit is \(DocumentLimits.maxDepth) levels.")
      return
    }
    if let id = node.id {
      if id.isEmpty {
        issue("\(path).id", "An id can't be empty.")
      } else if let first = seenIDs[id] {
        issue("\(path).id", "The id \"\(id)\" is already used at \(first).")
      } else {
        seenIDs[id] = path
      }
    }
    if let visible = node.visible {
      checkCondition(visible, path: "\(path).visible")
    }

    switch node.component {
    case .column(let stack), .row(let stack):
      if stack.children.isEmpty { issue("\(path).children", "A \(node.component.typeName) needs at least one child.") }

    case .text(let text):
      checkNotBlank(text.text, path: "\(path).text")

    case .check(let check):
      checkNotBlank(check.title, path: "\(path).title")
      checkIdentifier(check.signal, path: "\(path).signal", kind: "Signal")
      if let link = check.link { checkLink(link, path: "\(path).link") }

    case .gate(let gate):
      if insideGate { issue(path, "A Gate can't be inside another Gate.") }
      if !containsCheck(gate.children) {
        issue("\(path).children", "A Gate needs at least one Check, otherwise it can never be done.")
      }
      if let except = gate.locks?.except {
        for (i, app) in except.enumerated() where app.trimmingCharacters(in: .whitespaces).isEmpty {
          issue("\(path).locks.except[\(i)]", "App names can't be empty.")
        }
      }

    case .link(let link):
      checkLink(link, path: path)

    case .dots(let dots):
      if document.habits[dots.habit] == nil {
        issue("\(path).habit", "No habit called \"\(dots.habit)\" in \"habits\".")
      }

    case .apps(let list):
      if case .listed(let apps) = list.apps {
        if apps.isEmpty { issue("\(path).apps", "Use \"mine\" or list at least one app.") }
        for (i, app) in apps.enumerated() {
          checkNotBlank(app.name, path: "\(path).apps[\(i)].name")
          checkURL(app.url, path: "\(path).apps[\(i)].url")
        }
      }

    case .divider, .spacer:
      break

    case .unknown(let type):
      issue("\(path).type", "Unknown component type \"\(type)\". Known types: \(Validator.knownTypes).")
    }

    let isGate: Bool
    if case .gate = node.component { isGate = true } else { isGate = false }
    for (i, child) in node.component.children.enumerated() {
      walk(child, path: "\(path).children[\(i)]", depth: depth + 1, insideGate: insideGate || isGate, count: &count)
    }
  }

  static let knownTypes = "Column, Row, Text, Check, Gate, Link, DotTracker, AppList, Divider, Spacer"

  // MARK: Checks

  mutating func checkCondition(_ condition: Condition, path: String) {
    switch condition {
    case .signal(let name):
      checkIdentifier(name, path: path, kind: "Signal")
    case .between(let from, let to):
      if !(from < to) { issue(path, "\"between\" needs the start (\(from)) before the end (\(to)).") }
    case .days(let days):
      if days.isEmpty { issue(path, "\"days\" needs at least one weekday.") }
    case .all(let items), .any(let items):
      if items.isEmpty { issue(path, "\"all\" and \"any\" need at least one condition.") }
      for (i, item) in items.enumerated() { checkCondition(item, path: "\(path)[\(i)]") }
    case .not(let inner):
      checkCondition(inner, path: "\(path).not")
    }
  }

  mutating func checkIdentifier(_ value: String, path: String, kind: String) {
    if !DocumentLimits.isValidIdentifier(value) {
      issue(path, "\(kind) \"\(value)\" must be 1–40 lowercase letters, digits, - or _.")
    }
  }

  mutating func checkNotBlank(_ value: String, path: String) {
    if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      issue(path, "Can't be empty.")
    }
  }

  mutating func checkLink(_ link: LinkItem, path: String) {
    checkNotBlank(link.label, path: "\(path).label")
    checkURL(link.url, path: "\(path).url")
  }

  mutating func checkURL(_ value: String, path: String) {
    guard let url = URL(string: value), let scheme = url.scheme, !scheme.isEmpty else {
      issue(path, "\"\(value)\" isn't a URL with a scheme, like \"hevy://\" or \"https://…\".")
      return
    }
    if ["javascript", "file", "data"].contains(scheme.lowercased()) {
      issue(path, "\"\(scheme):\" links aren't allowed.")
    }
  }

  func containsCheck(_ nodes: [Node]) -> Bool {
    nodes.contains { node in
      if case .check = node.component { return true }
      return containsCheck(node.component.children)
    }
  }

  mutating func issue(_ path: String, _ message: String) {
    issues.append(ValidationIssue(path: path, message: message))
  }
}

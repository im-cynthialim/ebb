//
//  Component.swift
//  EbbKit
//
//  The catalog: the only building blocks Instinct can use. Each is written as a
//  JSON object with a "type", plus two optional fields every component shares:
//    "id"       a stable name (lets the phone remember things about it)
//    "visible"  a Condition; when false, the component isn't shown
//
//  How things look is decided by the app, not the document.
//

import Foundation

/// One component in a surface's tree.
public struct Node: Hashable, Sendable {
  public var id: String?
  public var visible: Condition?
  public var component: Component

  public init(id: String? = nil, visible: Condition? = nil, _ component: Component) {
    self.id = id
    self.visible = visible
    self.component = component
  }
}

public enum Component: Hashable, Sendable {
  /// Children stacked vertically.
  case column(Stack)
  /// Children side by side.
  case row(Stack)
  /// Plain text in one of the design system's styles.
  case text(TextBlock)
  /// Something to tick off. Ticking records `signal` for today.
  case check(Check)
  /// The "do this first" block. Groups checks; can lock apps until they're all done.
  case gate(Gate)
  /// Opens an app or web page.
  case link(LinkItem)
  /// This month's dots for a habit.
  case dots(DotTracker)
  /// A list of apps to open.
  case apps(AppList)
  case divider
  case spacer
  /// A type this version of ebb doesn't know. Kept so validation can report it;
  /// the renderer skips it.
  case unknown(type: String)

  /// The JSON "type" name.
  public var typeName: String {
    switch self {
    case .column: return "Column"
    case .row: return "Row"
    case .text: return "Text"
    case .check: return "Check"
    case .gate: return "Gate"
    case .link: return "Link"
    case .dots: return "DotTracker"
    case .apps: return "AppList"
    case .divider: return "Divider"
    case .spacer: return "Spacer"
    case .unknown(let type): return type
    }
  }

  /// Direct children, for walking the tree.
  public var children: [Node] {
    switch self {
    case .column(let stack), .row(let stack): return stack.children
    case .gate(let gate): return gate.children
    default: return []
    }
  }
}

// MARK: - Component payloads

public struct Stack: Codable, Hashable, Sendable {
  public enum Spacing: String, Codable, Sendable { case none, small, medium, large }
  public var children: [Node]
  public var spacing: Spacing?

  public init(children: [Node], spacing: Spacing? = nil) {
    self.children = children
    self.spacing = spacing
  }
}

public struct TextBlock: Codable, Hashable, Sendable {
  public enum Style: String, Codable, Sendable {
    /// Small uppercase label, e.g. "MORNING ROUTINE".
    case eyebrow
    /// Large bold heading.
    case title
    case body
    /// Small secondary text.
    case caption
  }
  public var text: String
  public var style: Style?

  public init(text: String, style: Style? = nil) {
    self.text = text
    self.style = style
  }
}

public struct Check: Codable, Hashable, Sendable {
  public var title: String
  public var detail: String?
  /// Recorded for today when ticked, e.g. "gym". Habits count signals.
  public var signal: String
  /// Optional link shown under the title, e.g. the Hevy routine.
  public var link: LinkItem?

  public init(title: String, detail: String? = nil, signal: String, link: LinkItem? = nil) {
    self.title = title
    self.detail = detail
    self.signal = signal
    self.link = link
  }
}

public struct Gate: Codable, Hashable, Sendable {
  public struct Lock: Codable, Hashable, Sendable {
    /// App names that stay usable while locked.
    public var except: [String]
    public init(except: [String] = []) { self.except = except }
  }

  public var eyebrow: String?
  /// Usually Checks; can include Text and Links.
  public var children: [Node]
  /// When set, other apps are locked while this gate is visible and any of its checks is open.
  public var locks: Lock?

  public init(eyebrow: String? = nil, children: [Node], locks: Lock? = nil) {
    self.eyebrow = eyebrow
    self.children = children
    self.locks = locks
  }
}

public struct LinkItem: Codable, Hashable, Sendable {
  public var label: String
  /// An app URL ("hevy://") or a web link ("https://…").
  public var url: String

  public init(label: String, url: String) {
    self.label = label
    self.url = url
  }
}

public struct DotTracker: Codable, Hashable, Sendable {
  /// Id of a habit in the document's `habits`.
  public var habit: String
  /// Shown before the dots. Defaults to the habit's name.
  public var label: String?
  public var showStreak: Bool?

  public init(habit: String, label: String? = nil, showStreak: Bool? = nil) {
    self.habit = habit
    self.label = label
    self.showStreak = showStreak
  }
}

public struct AppList: Codable, Hashable, Sendable {
  public struct App: Codable, Hashable, Sendable {
    public var name: String
    public var url: String
    public init(name: String, url: String) {
      self.name = name
      self.url = url
    }
  }

  /// Where the apps come from.
  public enum Source: Hashable, Sendable {
    /// The list you manage in the app.
    case mine
    /// A specific list.
    case listed([App])
  }

  public var apps: Source

  public init(apps: Source = .mine) { self.apps = apps }

  private enum Key: String, CodingKey { case apps }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    if let word = try? c.decode(String.self, forKey: .apps) {
      guard word == "mine" else {
        throw DecodingError.dataCorruptedError(forKey: .apps, in: c,
          debugDescription: "\"apps\" must be \"mine\" or a list of {name, url}.")
      }
      apps = .mine
    } else if c.contains(.apps) {
      apps = .listed(try c.decode([App].self, forKey: .apps))
    } else {
      apps = .mine
    }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Key.self)
    switch apps {
    case .mine: try c.encode("mine", forKey: .apps)
    case .listed(let list): try c.encode(list, forKey: .apps)
    }
  }
}

// MARK: - Coding

extension Node: Codable {
  private enum Key: String, CodingKey { case type, id, visible }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    id = try c.decodeIfPresent(String.self, forKey: .id)
    visible = try c.decodeIfPresent(Condition.self, forKey: .visible)
    let type = try c.decode(String.self, forKey: .type)
    switch type {
    case "Column": component = .column(try Stack(from: decoder))
    case "Row": component = .row(try Stack(from: decoder))
    case "Text": component = .text(try TextBlock(from: decoder))
    case "Check": component = .check(try Check(from: decoder))
    case "Gate": component = .gate(try Gate(from: decoder))
    case "Link": component = .link(try LinkItem(from: decoder))
    case "DotTracker": component = .dots(try DotTracker(from: decoder))
    case "AppList": component = .apps(try AppList(from: decoder))
    case "Divider": component = .divider
    case "Spacer": component = .spacer
    default: component = .unknown(type: type)
    }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Key.self)
    try c.encode(component.typeName, forKey: .type)
    try c.encodeIfPresent(id, forKey: .id)
    try c.encodeIfPresent(visible, forKey: .visible)
    switch component {
    case .column(let v), .row(let v): try v.encode(to: encoder)
    case .text(let v): try v.encode(to: encoder)
    case .check(let v): try v.encode(to: encoder)
    case .gate(let v): try v.encode(to: encoder)
    case .link(let v): try v.encode(to: encoder)
    case .dots(let v): try v.encode(to: encoder)
    case .apps(let v): try v.encode(to: encoder)
    case .divider, .spacer, .unknown: break
    }
  }
}

//
//  EbbDocument.swift
//  EbbKit
//
//  The whole thing Instinct writes: what each surface looks like, and how habits
//  are counted. It never contains state (what you ticked); the phone keeps that
//  and fills it in through `signal` / `habit` references when it draws.
//

import Foundation

public struct EbbDocument: Codable, Hashable, Sendable {
  /// The format version. This build understands 1.
  public var version: Int
  public var surfaces: Surfaces
  /// Habit id → definition. Referenced by DotTracker.
  public var habits: [String: Habit]

  public init(version: Int = EbbDocument.currentVersion, surfaces: Surfaces, habits: [String: Habit] = [:]) {
    self.version = version
    self.surfaces = surfaces
    self.habits = habits
  }

  public static let currentVersion = 1

  private enum Key: String, CodingKey { case version, surfaces, habits }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    version = try c.decode(Int.self, forKey: .version)
    surfaces = try c.decode(Surfaces.self, forKey: .surfaces)
    habits = try c.decodeIfPresent([String: Habit].self, forKey: .habits) ?? [:]
  }
}

/// The places a document can draw. Each is optional; the app falls back to its
/// own default for any that's missing.
public struct Surfaces: Codable, Hashable, Sendable {
  /// The home-screen widget.
  public var widget: Node?
  /// The top of the app's home page.
  public var home: Node?

  public init(widget: Node? = nil, home: Node? = nil) {
    self.widget = widget
    self.home = home
  }

  /// Each surface that's present, with its JSON name.
  public var all: [(name: String, root: Node)] {
    [("widget", widget), ("home", home)].compactMap { name, root in root.map { (name, $0) } }
  }
}

public struct Habit: Codable, Hashable, Sendable {
  /// Display name. Defaults to the habit's id.
  public var name: String?
  /// Which signals make a day count, e.g. {"any": ["gym", "rest"]}.
  public var countsWhen: Condition

  public init(name: String? = nil, countsWhen: Condition) {
    self.name = name
    self.countsWhen = countsWhen
  }
}

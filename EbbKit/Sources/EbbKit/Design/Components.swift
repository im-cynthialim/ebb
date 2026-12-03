//
//  Components.swift
//  EbbKit
//
//  The drawn pieces. They take plain values (a title, whether it's done, dot
//  marks) and know nothing about documents, signals or widgets. The renderer
//  decides what goes in and wraps them in buttons and links.
//

import SwiftUI
import WidgetKit

// MARK: - Text

public struct EbbText: View {
  @Environment(\.ebbPalette) private var palette
  let string: String
  let style: EbbTextStyle
  let tone: EbbTone
  let trailingSymbol: String?

  /// - Parameter trailingSymbol: an SF Symbol drawn after the text, in the same
  ///   colour and size, e.g. "arrow.right". Poppins has no arrows, and the
  ///   characters → ↗ fall back to colour emoji, so arrows are always symbols.
  public init(_ string: String, style: EbbTextStyle = .body, tone: EbbTone = .primary,
              trailingSymbol: String? = nil) {
    self.string = string
    self.style = style
    self.tone = tone
    self.trailingSymbol = trailingSymbol
  }

  public var body: some View {
    // Capitals come from textCase, not the string, so VoiceOver reads the words.
    let words = Text(verbatim: string)
    Group {
      if let trailingSymbol {
        Text("\(words) \(Image(systemName: trailingSymbol))")
      } else {
        words
      }
    }
      .textCase(style.isUppercase ? .uppercase : nil)
      .font(style.font)
      .tracking(style.tracking)
      .foregroundStyle(palette.color(tone))
  }
}

// MARK: - Checks

/// An empty ring, or a filled circle with a tick. Sized for a 44pt tap target.
public struct CheckMark: View {
  @Environment(\.ebbPalette) private var palette
  @Environment(\.ebbCheckRow) private var row
  let isDone: Bool
  let fixedSize: CGFloat?

  /// - Parameter size: leave nil to take the size of the row it sits in
  ///   (28 in a gate, 20 in a list), or 28 on its own.
  public init(isDone: Bool, size: CGFloat? = nil) {
    self.isDone = isDone
    self.fixedSize = size
  }

  private var size: CGFloat { fixedSize ?? row.markSize }

  public var body: some View {
    ZStack {
      if isDone {
        Circle().fill(palette.ink.color)
        TickShape().stroke(palette.ground.color,
                      style: StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round))
      } else {
        Circle().strokeBorder(palette.ink.color, lineWidth: 1.75)
      }
    }
    .frame(width: size, height: size)
    .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isDone)
    .frame(width: EbbSpacing.minTap, height: EbbSpacing.minTap)
    .contentShape(Rectangle())
    .accessibilityLabel(row.title.map { "\($0), \(isDone ? "done" : "not done")" }
                        ?? (isDone ? "Done" : "Not done"))
  }
}

/// What a CheckRow tells the mark inside it: how big to be and what it's for.
public struct EbbCheckRowInfo: Sendable {
  public var markSize: CGFloat = 28
  public var title: String?
}

private struct EbbCheckRowKey: EnvironmentKey {
  static let defaultValue = EbbCheckRowInfo()
}

extension EnvironmentValues {
  public var ebbCheckRow: EbbCheckRowInfo {
    get { self[EbbCheckRowKey.self] }
    set { self[EbbCheckRowKey.self] = newValue }
  }
}

/// The tick inside a done check, drawn on a 24-unit grid.
private struct TickShape: Shape {
  func path(in rect: CGRect) -> Path {
    let s = min(rect.width, rect.height) / 24
    var path = Path()
    path.move(to: CGPoint(x: rect.minX + 7.5 * s, y: rect.minY + 12.3 * s))
    path.addLine(to: CGPoint(x: rect.minX + 10.5 * s, y: rect.minY + 15.3 * s))
    path.addLine(to: CGPoint(x: rect.minX + 16.5 * s, y: rect.minY + 9 * s))
    return path
  }
}

/// A thing to do: its name, an optional detail or link under it, and a mark on the right.
public struct CheckRow<Mark: View>: View {
  public enum Size: Hashable, Sendable {
    /// Inside a gate: big title.
    case large
    /// A plain list row.
    case compact
  }

  let title: String
  let detail: String?
  let detailURL: URL?
  let size: Size
  let isCrossedOff: Bool
  let mark: Mark

  /// `mark` is usually a `CheckMark`, wrapped in whatever makes it tappable.
  /// - Parameter crossedOff: done: the title is struck through and quietened.
  public init(title: String, detail: String? = nil, detailURL: URL? = nil, size: Size = .large,
              crossedOff: Bool = false, @ViewBuilder mark: () -> Mark) {
    self.title = title
    self.detail = detail
    self.detailURL = detailURL
    self.size = size
    self.isCrossedOff = crossedOff
    self.mark = mark()
  }

  public var body: some View {
    HStack(spacing: 8) {
      // With a link, the whole left side (title, detail and the space up to the
      // mark) opens it. The mark stays its own target for ticking.
      if let detailURL {
        EbbLink(url: detailURL) { labels }
      } else {
        labels
      }
      mark
        .environment(\.ebbCheckRow, EbbCheckRowInfo(markSize: size == .large ? 28 : 20, title: title))
    }
    .frame(minHeight: EbbSpacing.minTap)
  }
}

extension CheckRow {
  /// Title and detail, stretched to fill the space before the mark.
  fileprivate var labels: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 2) {
        EbbText(title, style: size == .large ? .title : .body, tone: isCrossedOff ? .secondary : .primary)
          .strikethrough(isCrossedOff)
          .animation(.easeOut(duration: 0.2), value: isCrossedOff)
          .lineLimit(2)
          .minimumScaleFactor(0.8)
        if let detail {
          Group {
            if let detailURL {
              LinkLabel(detail, url: detailURL)
            } else {
              EbbText(detail, style: .label, tone: .secondary)
            }
          }
          .lineLimit(1)
        }
      }
      Spacer(minLength: 0)
    }
    .contentShape(Rectangle())
  }
}

extension CheckRow where Mark == CheckMark {
  /// A row with a plain, untappable mark.
  public init(title: String, detail: String? = nil, detailURL: URL? = nil, size: Size = .large,
              isDone: Bool) {
    self.init(title: title, detail: detail, detailURL: detailURL, size: size, crossedOff: isDone) {
      CheckMark(isDone: isDone)
    }
  }
}

// MARK: - Gates

/// The solid block for "do this first". It draws in the opposite scheme, and
/// everything inside it does too.
public struct GateCard<Content: View>: View {
  @Environment(\.ebbPalette) private var palette
  @Environment(\.widgetRenderingMode) private var renderingMode
  let eyebrow: String?
  let content: Content

  public init(eyebrow: String? = nil, @ViewBuilder content: () -> Content) {
    self.eyebrow = eyebrow
    self.content = content()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let eyebrow {
        EbbText(eyebrow, style: .eyebrow, tone: .secondary)
      }
      content
    }
    .padding(EdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 8))
    .frame(maxWidth: .infinity, alignment: .leading)
    .background { card }
    // In tinted or StandBy widgets the system recolours everything one tint, so
    // a filled card would swallow its own text: draw an outline instead.
    .environment(\.ebbPalette, isFullColor ? palette.inverted : palette)
  }

  private var isFullColor: Bool { renderingMode == .fullColor }

  @ViewBuilder private var card: some View {
    let shape = RoundedRectangle(cornerRadius: EbbRadius.card, style: .continuous)
    if isFullColor {
      shape.fill(palette.inverted.ground.color)
    } else {
      shape.strokeBorder(palette.ink.color, lineWidth: 1.5)
    }
  }
}

/// "UNLOCKS AFTER ROUTINE", with a small lock.
public struct LockNote: View {
  @Environment(\.ebbPalette) private var palette
  let text: String

  public init(_ text: String) { self.text = text }

  public var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "lock")
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(palette.secondary.color)
        .accessibilityHidden(true)
      EbbText(text, style: .eyebrow, tone: .secondary)
    }
  }
}

// MARK: - Links and apps

/// Link text with an arrow: straight for apps, diagonal for web pages.
public struct LinkLabel: View {
  let label: String
  let isWeb: Bool

  public init(_ label: String, url: URL) {
    self.label = label
    self.isWeb = Self.isWeb(url)
  }

  public static func isWeb(_ url: URL) -> Bool {
    ["http", "https"].contains(url.scheme?.lowercased() ?? "")
  }

  public var body: some View {
    EbbText(label, style: .label, trailingSymbol: isWeb ? "arrow.up.right" : "arrow.right")
  }
}

/// Where a tapped link really goes. In the app that's the link itself. A widget
/// can only open its own app, so the widget sets a route that wraps every link
/// in an ebb URL and lets the app pass it on.
public struct EbbLinkRoute: Sendable {
  let transform: @Sendable (URL) -> URL

  public init(_ transform: @escaping @Sendable (URL) -> URL) { self.transform = transform }

  public static let direct = EbbLinkRoute { $0 }

  public func callAsFunction(_ url: URL) -> URL { transform(url) }
}

private struct EbbLinkRouteKey: EnvironmentKey {
  static let defaultValue = EbbLinkRoute.direct
}

private struct EbbLinksEnabledKey: EnvironmentKey {
  static let defaultValue = true
}

extension EnvironmentValues {
  public var ebbLinkRoute: EbbLinkRoute {
    get { self[EbbLinkRouteKey.self] }
    set { self[EbbLinkRouteKey.self] = newValue }
  }

  /// False draws links as plain labels: for previews like the widget mirror, and snapshots.
  public var ebbLinksEnabled: Bool {
    get { self[EbbLinksEnabledKey.self] }
    set { self[EbbLinksEnabledKey.self] = newValue }
  }
}

/// A tappable link. The arrow follows the real target; the tap follows the route.
public struct EbbLink<Label: View>: View {
  @Environment(\.ebbLinkRoute) private var route
  @Environment(\.ebbLinksEnabled) private var isEnabled
  let url: URL
  let label: Label

  public init(url: URL, @ViewBuilder label: () -> Label) {
    self.url = url
    self.label = label()
  }

  public var body: some View {
    if isEnabled {
      Link(destination: route(url)) { label }
    } else {
      label
    }
  }
}

extension EbbLink where Label == LinkLabel {
  public init(_ text: String, url: URL) {
    self.init(url: url) { LinkLabel(text, url: url) }
  }
}

/// An app's name on the widget, greyed out while it's locked.
public struct AppName: View {
  let name: String
  let isLocked: Bool

  public init(_ name: String, isLocked: Bool = false) {
    self.name = name
    self.isLocked = isLocked
  }

  public var body: some View {
    EbbText(name, style: .app, tone: isLocked ? .muted : .primary)
      .lineLimit(1)
      .minimumScaleFactor(0.7)
      .accessibilityLabel(isLocked ? "\(name), locked" : name)
  }
}

// MARK: - Habits

/// How one day looks in a dot strip.
public enum DotMark: Hashable, Sendable {
  /// The day counted.
  case filled
  /// A past day that didn't.
  case empty
  /// Today, still open.
  case current
  /// Not here yet.
  case upcoming
}

/// One dot per day. Dots shrink to fit if the row is narrow, up to `dotSize`.
public struct DotStrip: View {
  @Environment(\.ebbPalette) private var palette
  let marks: [DotMark]
  let dotSize: CGFloat
  let spacing: CGFloat

  public init(_ marks: [DotMark], dotSize: CGFloat = 5, spacing: CGFloat = 2) {
    self.marks = marks
    self.dotSize = dotSize
    self.spacing = spacing
  }

  /// Dots and gaps shrink together to fit the width, never below a third of
  /// full size, so a month still reads as dots in a narrow row.
  public var body: some View {
    let count = CGFloat(max(marks.count, 1))
    let fullWidth = count * dotSize + (count - 1) * spacing
    ViewThatFits(in: .horizontal) {
      ForEach([1.0, 0.8, 0.6, 0.45, 0.34], id: \.self) { scale in
        strip(scale: scale).frame(width: fullWidth * scale)
      }
    }
    .accessibilityHidden(true)
  }

  private func strip(scale: CGFloat) -> some View {
    HStack(spacing: spacing * scale) {
      ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
        dot(mark).frame(width: dotSize * scale, height: dotSize * scale)
      }
    }
  }

  @ViewBuilder private func dot(_ mark: DotMark) -> some View {
    switch mark {
    case .filled: Circle().fill(palette.ink.color)
    case .empty: Circle().fill(palette.dotOff.color)
    case .current: Circle().strokeBorder(palette.ink.color, lineWidth: 1)
    case .upcoming: Circle().strokeBorder(palette.dotOff.color, lineWidth: 1)
    }
  }
}

/// A habit's name, its month of dots, and a count like "12/30".
public struct HabitRow: View {
  let name: String
  let marks: [DotMark]
  let count: String?

  public init(name: String, marks: [DotMark], count: String? = nil) {
    self.name = name
    self.marks = marks
    self.count = count
  }

  public var body: some View {
    HStack(spacing: 12) {
      EbbText(name, style: .body)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(width: 56, alignment: .leading)
      DotStrip(marks)
      Spacer(minLength: 0)
      if let count {
        EbbText(count, style: .caption, tone: .secondary)
          .lineLimit(1)
          .fixedSize()
      }
    }
    .frame(minHeight: 30)
    .accessibilityElement(children: .combine)
  }
}

// MARK: - Structure

/// A thin line between things.
public struct Hairline: View {
  @Environment(\.ebbPalette) private var palette
  public init() {}
  public var body: some View {
    Rectangle().fill(palette.hairline.color).frame(height: 1)
  }
}

/// A big row on the home page: "my apps", "settings". An optional detail (a
/// count, or a problem) sits small on the right.
public struct IndexRow: View {
  let title: String
  let detail: String?

  public init(_ title: String, detail: String? = nil) {
    self.title = title
    self.detail = detail
  }

  public var body: some View {
    HStack(spacing: 12) {
      EbbText(title, style: .heading)
      Spacer(minLength: 0)
      if let detail {
        EbbText(detail, style: .caption, tone: .secondary)
      }
    }
    .frame(minHeight: 64)
    .contentShape(Rectangle())
  }
}

/// The rounded widget-coloured block: the widget's mirror on the home page.
public struct SurfaceCard<Content: View>: View {
  @Environment(\.ebbPalette) private var palette
  let content: Content

  public init(@ViewBuilder content: () -> Content) { self.content = content() }

  public var body: some View {
    content
      .padding(EbbSpacing.surfacePadding)
      .frame(maxWidth: .infinity)
      .background(
        RoundedRectangle(cornerRadius: EbbRadius.surface, style: .continuous)
          .fill(palette.ground.color)
      )
  }
}

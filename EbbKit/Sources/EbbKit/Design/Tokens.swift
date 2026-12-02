//
//  Tokens.swift
//  EbbKit
//
//  ebb's colours, type and spacing, taken from the design canvas.
//  Two greys do almost everything: #252424 and #F4F4F4. Never pure black or white.
//

import CoreText
import SwiftUI

// MARK: - Colour

/// An sRGB colour written as hex, so tokens are plain values that tests can check.
public struct EbbRGB: Hashable, Sendable {
  public var hex: UInt32
  public var opacity: Double

  public init(_ hex: UInt32, opacity: Double = 1) {
    self.hex = hex
    self.opacity = opacity
  }

  public var red: Double { Double((hex >> 16) & 0xFF) / 255 }
  public var green: Double { Double((hex >> 8) & 0xFF) / 255 }
  public var blue: Double { Double(hex & 0xFF) / 255 }

  public var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity) }
}

/// Every colour a component may use. Components read it from the environment,
/// so a gate card can flip it and everything inside draws in the other scheme.
public struct EbbPalette: Hashable, Sendable {
  public enum Scheme: Hashable, Sendable { case light, dark }

  public var scheme: Scheme
  /// The surface things sit on: the widget, cards.
  public var ground: EbbRGB
  /// The app screen behind cards.
  public var canvas: EbbRGB
  /// Main text and filled marks.
  public var ink: EbbRGB
  /// Eyebrows, details, counts.
  public var secondary: EbbRGB
  /// Locked apps and other things you can't use yet.
  public var muted: EbbRGB
  /// Dividers and quiet bars.
  public var hairline: EbbRGB
  /// A past dot that didn't count.
  public var dotOff: EbbRGB

  public static let light = EbbPalette(
    scheme: .light,
    ground: EbbRGB(0xF4F4F4),
    canvas: EbbRGB(0xE9E9E9),
    ink: EbbRGB(0x252424),
    secondary: EbbRGB(0x5E5E5E),
    muted: EbbRGB(0xC4C4C4),
    hairline: EbbRGB(0x252424, opacity: 0.12),
    dotOff: EbbRGB(0xC9C9C9)
  )

  public static let dark = EbbPalette(
    scheme: .dark,
    ground: EbbRGB(0x252424),
    canvas: EbbRGB(0x1E1D1D),
    ink: EbbRGB(0xF4F4F4),
    secondary: EbbRGB(0xABA9A9),
    muted: EbbRGB(0x5C5A5A),
    hairline: EbbRGB(0xF4F4F4, opacity: 0.15),
    dotOff: EbbRGB(0x4A4848)
  )

  public static func `for`(_ colorScheme: ColorScheme) -> EbbPalette {
    colorScheme == .dark ? .dark : .light
  }

  /// The other scheme: what a gate card draws with.
  public var inverted: EbbPalette { scheme == .light ? .dark : .light }

  public func color(_ tone: EbbTone) -> Color {
    switch tone {
    case .primary: ink.color
    case .secondary: secondary.color
    case .muted: muted.color
    }
  }
}

public enum EbbTone: Hashable, Sendable {
  case primary, secondary, muted
}

private struct EbbPaletteKey: EnvironmentKey {
  static let defaultValue = EbbPalette.light
}

extension EnvironmentValues {
  public var ebbPalette: EbbPalette {
    get { self[EbbPaletteKey.self] }
    set { self[EbbPaletteKey.self] = newValue }
  }
}

extension View {
  /// Picks the light or dark palette from the system appearance. Put it once at the root.
  public func ebbTheme() -> some View { modifier(EbbTheme()) }
}

private struct EbbTheme: ViewModifier {
  @Environment(\.colorScheme) private var colorScheme
  func body(content: Content) -> some View {
    EbbFonts.register()
    return content.environment(\.ebbPalette, .for(colorScheme))
  }
}

/// The Poppins files bundled with EbbKit (SIL Open Font License, see Fonts/OFL.txt).
public enum EbbFonts {
  /// Makes the bundled weights usable in this process: the app, the widget, a
  /// preview or a test. Safe to call any number of times; only the first does work.
  public static func register() { _ = registered }

  private static let registered: Bool = {
    for weight in EbbWeight.allCases {
      guard let url = Bundle.module.url(forResource: weight.rawValue, withExtension: "ttf") else { continue }
      // Fails harmlessly if the app has already registered the same font.
      CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
    return true
  }()
}

// MARK: - Type

/// Poppins weights by PostScript name. The files ship in Design/Fonts and are
/// registered by `ebbTheme()`. If one were missing, text would fall back to the
/// system font: it looks off but never breaks.
public enum EbbWeight: String, Hashable, Sendable, CaseIterable {
  case medium = "Poppins-Medium"
  case semibold = "Poppins-SemiBold"
  case bold = "Poppins-Bold"
}

public enum EbbTextStyle: Hashable, Sendable, CaseIterable {
  /// The "ebb" wordmark. 30 bold.
  case display
  /// A gate's check, e.g. "devo". 26 bold.
  case title
  /// Section names: "habits", "my apps". 22 bold.
  case heading
  /// App names on the widget. 20 bold.
  case app
  /// List rows and plain text. 15 semibold.
  case body
  /// Links and details: "open bible", with an arrow. 13 semibold.
  case label
  /// Small notes, counts, the day's line. 12 medium.
  case caption
  /// Small capitals above things: "MORNING ROUTINE". 10 semibold, spaced.
  case eyebrow

  public var weight: EbbWeight {
    switch self {
    case .display, .title, .heading, .app: .bold
    case .body, .label, .eyebrow: .semibold
    case .caption: .medium
    }
  }

  public var size: CGFloat {
    switch self {
    case .display: 30
    case .title: 26
    case .heading: 22
    case .app: 20
    case .body: 15
    case .label: 13
    case .caption: 12
    case .eyebrow: 10
    }
  }

  /// Letter spacing in points.
  public var tracking: CGFloat { self == .eyebrow ? 1.2 : 0 }
  public var isUppercase: Bool { self == .eyebrow }

  /// The system style it scales with under Dynamic Type.
  var relativeTo: Font.TextStyle {
    switch self {
    case .display: .largeTitle
    case .title: .title
    case .heading: .title2
    case .app: .title3
    case .body: .body
    case .label: .subheadline
    case .caption: .caption
    case .eyebrow: .caption2
    }
  }

  public var font: Font { .custom(weight.rawValue, size: size, relativeTo: relativeTo) }
}

// MARK: - Space and shape

public enum EbbSpacing {
  public static let none: CGFloat = 0
  public static let small: CGFloat = 6
  public static let medium: CGFloat = 10
  public static let large: CGFloat = 18

  /// Inside the widget.
  public static let surfacePadding: CGFloat = 12
  /// Around an app screen.
  public static let screenPadding: CGFloat = 24
  /// Smallest tap target.
  public static let minTap: CGFloat = 44
}

public enum EbbRadius {
  /// The widget and its mirror on the home page.
  public static let surface: CGFloat = 22
  /// Gate cards.
  public static let card: CGFloat = 14
}

//
//  EbbAppGroup.swift
//  dumbphone
//
//  What the app and the widget share to run ebb: the store in the App Group,
//  the plan (or the starter plan until Instinct sends one), the apps picked in
//  the app, and how widget links reach other apps.
//
//  Note: target membership is the app and dumbphonewidgetExtension.
//

import Foundation
import SwiftUI
import EbbKit

enum EbbAppGroup {
  static let identifier = "group.com.cynthialimtt.ebb"

  /// ebb's files, in a folder of the App Group container so the app, the widget
  /// and the tick action all read and write the same ones.
  static var store: EbbStore {
    let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
      // Only nil if the App Group entitlement is missing; keep working, unshared.
      ?? FileManager.default.temporaryDirectory
    return EbbStore(directory: container.appendingPathComponent("ebb", isDirectory: true))
  }

  /// The stored plan. Until one arrives from Instinct, the bundled starter plan
  /// is stored and used, so ticks have something to count against.
  static func plan() -> EbbDocument? {
    if let plan = store.loadPlan() { return plan }
    guard let url = Bundle.main.url(forResource: "ebb-starter-plan", withExtension: "json"),
          let data = try? Data(contentsOf: url) else { return nil }
    return try? store.savePlan(data)
  }

  /// The apps picked in the app, for an AppList of "mine".
  static func myApps() -> [AppList.App] {
    SharedStorage.loadSelectedApps().map { AppList.App(name: $0.name, url: $0.urlScheme) }
  }

  /// A widget can only open its own app. Every widget link goes to
  /// dumbphone://openApp?urlScheme=<the real link>, and the app opens it.
  static let widgetLinkRoute = EbbLinkRoute { url in
    var components = URLComponents()
    components.scheme = "dumbphone"
    components.host = "openApp"
    components.queryItems = [URLQueryItem(name: "urlScheme", value: url.absoluteString)]
    return components.url ?? url
  }

  // MARK: - Relay

  /// Keychain group for the device key, so the widget's tap action can sync
  /// too (both targets list it in their entitlements; the prefix is the team id).
  static let keychainGroup = "UMZNXCQRQT.com.cynthialimtt.ebb"

  static var credentials: KeychainCredentialStore {
    KeychainCredentialStore(accessGroup: keychainGroup)
  }

  /// The relay address. It's set once in the app's Info.plist (EbbRelayURL);
  /// the app copies it into the App Group so the widget knows it too.
  static var relayConfig: RelayConfig? {
    if let config = RelayConfig.fromInfoPlist() {
      groupDefaults?.set(config.baseURL.absoluteString, forKey: relayURLKey)
      return config
    }
    return groupDefaults?.string(forKey: relayURLKey).flatMap(RelayConfig.init(string:))
  }

  /// A client and syncer for the relay, or nil when no address is set yet.
  static func relay() -> (client: RelayClient, syncer: Syncer)? {
    guard let config = relayConfig else { return nil }
    let client = RelayClient(config: config, credentials: credentials)
    return (client, Syncer(client: client, store: store))
  }

  private static var groupDefaults: UserDefaults? { UserDefaults(suiteName: identifier) }
  private static let relayURLKey = "ebb.relayURL"

  // MARK: - Widget colour

  /// Ready-made widget backgrounds, from the design system: the light and
  /// dark widget grounds. Any other colour can be picked too.
  static let widgetBackgroundPresets: [(name: String, hex: String)] = [
    ("white", EbbPalette.light.ground.hexString),
    ("grey", EbbPalette.dark.ground.hexString),
  ]

  /// Where the choice is kept, as a hex string ("F4F4F4"): the App Group's
  /// defaults, so the widget sees it.
  static let shadeDefaults = UserDefaults(suiteName: identifier)
  static let widgetBackgroundKey = "ebb.widgetBackground"
  static let defaultWidgetBackground = EbbPalette.light.ground.hexString

  static var widgetBackground: String {
    shadeDefaults?.string(forKey: widgetBackgroundKey) ?? defaultWidgetBackground
  }

  /// The palette widgets (and the app's mirror of them) draw with. In light
  /// mode: the chosen background, with text and cards to suit it (a dark
  /// background draws like dark mode). Dark mode is unchanged.
  static func widgetPalette(for scheme: ColorScheme, background hex: String = widgetBackground) -> EbbPalette {
    guard scheme == .light, let rgb = EbbRGB(hexString: hex) else { return EbbPalette.for(scheme) }
    var palette = rgb.isDark ? EbbPalette.dark : EbbPalette.light
    palette.ground = rgb
    return palette
  }
}

extension EbbRGB {
  /// From "F4F4F4" or "#f4f4f4"; nil unless it's six hex digits.
  init?(hexString: String) {
    let digits = hexString.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
    guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
    self.init(value)
  }

  /// "F4F4F4".
  var hexString: String { String(format: "%06X", hex & 0xFFFFFF) }

  /// Whether light text reads better on it (relative luminance under half).
  var isDark: Bool {
    func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    return luminance < 0.18
  }
}

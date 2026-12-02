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
import EbbKit

enum EbbAppGroup {
  static let identifier = "group.com.cynthialim.dumbphone"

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
}

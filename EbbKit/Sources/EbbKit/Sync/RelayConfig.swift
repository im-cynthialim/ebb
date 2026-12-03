//
//  RelayConfig.swift
//  EbbKit
//
//  Where the relay is. The URL is baked into the build through Info.plist
//  (key "EbbRelayURL"), e.g. https://ebb-relay.<account>.workers.dev
//

import Foundation

public struct RelayConfig: Hashable, Sendable {
  public var baseURL: URL

  public init(baseURL: URL) {
    self.baseURL = baseURL
  }

  /// Reads the relay URL from `bundle`'s Info.plist. Nil if the key is missing,
  /// empty, or not an http(s) URL with a host.
  public static func fromInfoPlist(key: String = "EbbRelayURL", bundle: Bundle = .main) -> RelayConfig? {
    guard let raw = bundle.object(forInfoDictionaryKey: key) as? String else { return nil }
    return RelayConfig(string: raw)
  }

  /// Parses a base URL like "https://ebb-relay.example.workers.dev".
  public init?(string: String) {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed),
          let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
          url.host() != nil else { return nil }
    self.baseURL = url
  }
}

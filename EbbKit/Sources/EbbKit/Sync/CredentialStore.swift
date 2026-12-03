//
//  CredentialStore.swift
//  EbbKit
//
//  Where the device key lives. The key is shown once by the relay (when the
//  device pairs), so losing it means pairing again. Never log or print it.
//
//  KeychainCredentialStore keeps it as a generic password (service "ebb.relay"),
//  readable after first unlock so background refresh and the widget extension
//  can sync while the phone is locked. To share it with the widget, pass the
//  shared Keychain access group (e.g. "$(AppIdentifierPrefix)com.example.ebb")
//  and list that group in both targets' keychain-access-groups entitlement.
//

import Foundation
import Security

public protocol CredentialStore: Sendable {
  /// The stored device key, or nil if this device isn't paired.
  func deviceKey() -> String?
  func setDeviceKey(_ key: String) throws
  /// Forgets the key (e.g. after a 401, or when unpairing).
  func clear() throws
}

// MARK: - Keychain

public struct KeychainCredentialStore: CredentialStore {
  public static let defaultService = "ebb.relay"

  public let service: String
  public let account: String
  public let accessGroup: String?

  public init(service: String = KeychainCredentialStore.defaultService,
              account: String = "device-key",
              accessGroup: String? = nil) {
    self.service = service
    self.account = account
    self.accessGroup = accessGroup
  }

  public struct KeychainError: Error, CustomStringConvertible {
    public let status: OSStatus
    public var description: String {
      let text = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
      return "Keychain error \(status): \(text)"
    }
  }

  private var query: [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
    return query
  }

  public func deviceKey() -> String? {
    var query = self.query
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
          let data = result as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  public func setDeviceKey(_ key: String) throws {
    let data = Data(key.utf8)
    let attributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw KeychainError(status: status) }
  }

  public func clear() throws {
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw KeychainError(status: status)
    }
  }
}

// MARK: - In memory

/// For tests and previews.
public final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
  private let lock = NSLock()
  private var key: String?

  public init(deviceKey: String? = nil) {
    self.key = deviceKey
  }

  public func deviceKey() -> String? {
    lock.withLock { key }
  }

  public func setDeviceKey(_ key: String) {
    lock.withLock { self.key = key }
  }

  public func clear() {
    lock.withLock { key = nil }
  }
}

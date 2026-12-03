//
//  RelayError.swift
//  EbbKit
//
//  What can go wrong talking to the relay (or saving what it sent). The relay's
//  errors look like { "error": { "code", "message", "issues"? } }; see docs/api.md.
//  Descriptions never include a key.
//

import Foundation

public enum RelayError: Error, CustomStringConvertible {
  /// No device key is stored: pair with a setup code first.
  case notPaired
  /// 401: the stored key is missing on the relay, unknown, or revoked. Pair again.
  case unauthorized
  /// The plan was rejected, by the relay (422 `invalid_document`) or by this
  /// phone when it validated what the relay sent. The last good plan is kept.
  case invalidPlan([ValidationIssue])
  /// 409 `tick_conflict`: the relay refused these tick ids.
  case conflict([UUID])
  /// Any other error response.
  case server(status: Int, code: String, message: String)
  /// The request never got a usable response: offline, timed out, bad body.
  case transport(any Error)
  /// The response arrived but couldn't be saved on the phone.
  case storage(any Error)

  /// The app should ask for a setup code again.
  public var needsPairing: Bool {
    switch self {
    case .notPaired, .unauthorized: return true
    default: return false
    }
  }

  public var description: String {
    switch self {
    case .notPaired:
      return "Not paired with the relay."
    case .unauthorized:
      return "The relay didn't accept this device's key."
    case .invalidPlan(let issues):
      return "The plan is invalid:\n" + issues.map { "  - \($0)" }.joined(separator: "\n")
    case .conflict(let ids):
      return "The relay refused \(ids.count) tick(s) as conflicting."
    case .server(let status, let code, let message):
      return "Relay error \(status) \(code): \(message)"
    case .transport(let error):
      return "Couldn't reach the relay: \(error.localizedDescription)"
    case .storage(let error):
      return "Couldn't save what the relay sent: \(error)"
    }
  }
}

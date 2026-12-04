//
//  EbbSync.swift
//  dumbphone
//
//  The app's link to the relay: pairing this phone, syncing (push ticks, pull
//  the plan and ticks), and making a key for Instinct. The relay address is
//  baked into the build as EbbRelayURL in Info.plist; the device key lives in
//  the Keychain. Widgets don't sync themselves: ticks made in a widget go up
//  the next time the app syncs.
//

import BackgroundTasks
import Foundation
import Observation
import UIKit
import WidgetKit
import EbbKit

@MainActor @Observable
final class EbbSync {
  static let shared = EbbSync()

  enum State: Equatable {
    /// This build has no relay address (EbbRelayURL is empty).
    case notConfigured
    /// No device key yet, or the relay no longer accepts it.
    case notPaired
    case idle
    case syncing
  }

  private(set) var state: State
  private(set) var lastSyncedAt: Timestamp?
  private(set) var lastError: String?

  private let client: RelayClient?
  private let syncer: Syncer?

  private init() {
    Self.moveDeviceKeyToSharedGroup()
    if let relay = EbbAppGroup.relay() {
      client = relay.client
      syncer = relay.syncer
      state = EbbAppGroup.credentials.deviceKey() == nil ? .notPaired : .idle
    } else {
      client = nil
      syncer = nil
      state = .notConfigured
    }
    lastSyncedAt = EbbAppGroup.store.lastSyncedAt()
  }

  /// One sync run. Safe to call often; does nothing unless paired and idle.
  func syncNow() async {
    guard let syncer, state == .idle else { return }
    state = .syncing
    let report = await syncer.sync()
    if report.changed { WidgetCenter.shared.reloadAllTimelines() }
    lastSyncedAt = EbbAppGroup.store.lastSyncedAt()
    lastError = report.error.map { String(describing: $0) }
    state = report.needsPairing ? .notPaired : .idle
  }

  /// Exchanges the relay's setup code for a device key, then syncs.
  func pair(setupCode: String) async {
    guard let client else { return }
    do {
      _ = try await client.createDevice(setupCode: setupCode.trimmingCharacters(in: .whitespacesAndNewlines),
                                name: UIDevice.current.name)
      lastError = nil
      state = .idle
      await syncNow()
    } catch {
      lastError = String(describing: error)
    }
  }

  /// A new key for Instinct. The old one stops working. Shown once.
  func newInstinctKey() async -> String? {
    guard let client else { return nil }
    do {
      let key = try await client.createInstinctKey()
      lastError = nil
      return key
    } catch {
      lastError = String(describing: error)
      if (error as? RelayError)?.needsPairing == true { state = .notPaired }
      return nil
    }
  }

  // MARK: - Background

  /// The Background App Refresh task. Listed in Info.plist (BGTaskSchedulerPermittedIdentifiers).
  nonisolated static let refreshTaskID = "com.cynthialimtt.ebb.sync"

  /// Asks iOS to wake the app to sync, no sooner than in 30 minutes. iOS
  /// decides the real time from how the phone is used.
  nonisolated static func scheduleRefresh() {
    let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
    try? BGTaskScheduler.shared.submit(request)
  }

  /// What a background wake does: book the next one, then sync.
  func backgroundRefresh() async {
    Self.scheduleRefresh()
    await syncNow()
  }

  /// Older builds kept the device key where only the app could read it. Move
  /// it to the shared group so the widget can sync too; pairing is kept.
  private static func moveDeviceKeyToSharedGroup() {
    let shared = EbbAppGroup.credentials
    let appOnly = KeychainCredentialStore()
    guard shared.deviceKey() == nil, let key = appOnly.deviceKey() else { return }
    do {
      try shared.setDeviceKey(key)
      try appOnly.clear()
    } catch {
      // Leave it where it was; the next launch tries again.
    }
  }
}

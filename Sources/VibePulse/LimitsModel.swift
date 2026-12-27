import CryptoKit
import Foundation
import UsageExport

/// Subscription limits, kept apart from spend so that neither can delay or break the other.
@MainActor
final class LimitsModel: ObservableObject {
  typealias Read = @Sendable (LimitProvider, RefreshCancellation) throws -> LimitReading

  @Published private(set) var enabledProviders: Set<LimitProvider>
  /// The last good readings. A failed read keeps the old one unless the account changed.
  @Published private(set) var readings: [LimitProvider: LimitReading] = [:]
  @Published private(set) var errors: [LimitProvider: String] = [:]

  // Every menu open asks for a refresh.
  private static let minimumSecondsBetweenReads: TimeInterval = 60
  private static let enabledKey = "limitProviders"

  private let exports: ExportFiles?
  var refreshSeconds = 60 {
    didSet { publish(updatingInterval: true) }
  }
  private let defaults: UserDefaults
  private let read: Read
  private var inFlight: [LimitProvider: RefreshCancellation] = [:]
  private var lastAttempt: [LimitProvider: Date] = [:]
  // Asking these again would use up some of the limit.
  private var costlyProviders: Set<LimitProvider> = []

  init(
    defaults: UserDefaults = .standard,
    exports: ExportFiles? = nil,
    read: @escaping Read = { try LimitReader.read($0, cancellation: $1) }
  ) {
    self.defaults = defaults
    self.exports = exports
    self.read = read
    enabledProviders = Set(
      (defaults.stringArray(forKey: Self.enabledKey) ?? []).compactMap(LimitProvider.init))
  }

  func setProvider(_ provider: LimitProvider, enabled: Bool) {
    guard enabled != enabledProviders.contains(provider) else { return }
    if enabled {
      enabledProviders.insert(provider)
    } else {
      enabledProviders.remove(provider)
      inFlight.removeValue(forKey: provider)?.cancel()
      forget(provider)
      errors[provider] = nil
      lastAttempt[provider] = nil
      costlyProviders.remove(provider)
    }
    publish()
    defaults.set(enabledProviders.map(\.rawValue).sorted(), forKey: Self.enabledKey)
    refresh()
  }

  private func forget(_ provider: LimitProvider) {
    readings[provider] = nil
    defaults.removeObject(forKey: "limitExport.\(provider.rawValue)")
  }

  // Only the random slot key leaves the app. Compare identities locally across launches.
  private func accountKey(for provider: LimitProvider, identity: String?) -> UUID {
    let slot = "limitExport.\(provider.rawValue)"
    let digest = identity.map { Data(SHA256.hash(data: Data($0.utf8))).base64EncodedString() } ?? ""
    if let saved = defaults.dictionary(forKey: slot) as? [String: String],
      saved["identity"] == digest, let key = saved["key"].flatMap(UUID.init(uuidString:))
    {
      return key
    }
    let key = UUID()
    defaults.set(["identity": digest, "key": key.uuidString], forKey: slot)
    return key
  }

  private func publish(updatingInterval: Bool = false) {
    guard let exports else { return }
    let saved = try? exports.readLimits()
    if updatingInterval && readings.isEmpty && saved == nil { return }
    let results = LimitProvider.allCases.compactMap { provider -> Limits.Reading? in
      guard enabledProviders.contains(provider) else { return nil }
      guard let reading = readings[provider] else {
        // A restart clears the menu, but the export can still hold this account's last reading.
        let slot = defaults.dictionary(forKey: "limitExport.\(provider.rawValue)")
        guard let key = slot?["key"] as? String,
          var previous = saved?.readings.first(where: {
            $0.provider == provider.rawValue && $0.accountKey.uuidString == key
          })
        else { return nil }
        if errors[provider] != nil { previous.stale = true }
        return previous
      }
      let windows = reading.windows.compactMap { window -> Limits.Window? in
        guard !window.name.isEmpty, window.usedPercent.isFinite else { return nil }
        return Limits.Window(
          name: window.name, usedPercent: min(max(window.usedPercent, 0), 100),
          windowMinutes: window.duration.flatMap {
            $0 >= 60 ? Int(exactly: ($0 / 60).rounded()) : nil
          },
          resetsAt: window.resetsAt.flatMap {
            Int(exactly: $0.timeIntervalSince1970.rounded(.down))
          })
      }
      guard !windows.isEmpty,
        let observedAt = Int(exactly: reading.asOf.timeIntervalSince1970.rounded(.down)),
        observedAt > 0
      else { return nil }
      return Limits.Reading(
        provider: provider.rawValue,
        accountKey: accountKey(for: provider, identity: reading.accountID), observedAt: observedAt,
        stale: errors[provider] != nil, windows: windows)
    }
    exports.publish(Limits(refreshSeconds: refreshSeconds, readings: results), as: .limits)
  }

  func refresh(now: Date = Date()) {
    for provider in enabledProviders
    where inFlight[provider] == nil && !costlyProviders.contains(provider) {
      if let last = lastAttempt[provider], last <= now,
        now.timeIntervalSince(last) < Self.minimumSecondsBetweenReads
      {
        continue
      }
      let cancellation = RefreshCancellation()
      inFlight[provider] = cancellation
      lastAttempt[provider] = now
      Task { [weak self, read] in
        let result = await Task.detached(priority: .utility) {
          Result { try read(provider, cancellation) }
        }.value
        self?.finish(provider, cancellation: cancellation, result: result)
      }
    }
  }

  private func finish(
    _ provider: LimitProvider, cancellation: RefreshCancellation,
    result: Result<LimitReading, Error>
  ) {
    // The provider was turned off, and maybe on again, while this ran.
    guard inFlight[provider] === cancellation else { return }
    inFlight[provider] = nil
    defer { publish() }
    switch result {
    case .success(let reading):
      readings[provider] = reading
      errors[provider] = nil
    case .failure(let error):
      errors[provider] = error.localizedDescription
      switch error {
      case LimitReader.ReadError.usedTheModel: costlyProviders.insert(provider)
      // The account changed or was signed out, so the old numbers may belong to another one.
      case LimitReader.ReadError.noLimits, LimitReader.ReadError.signedOut:
        forget(provider)
      default: break
      }
    }
  }
}

import Foundation

/// Subscription limits, kept apart from spend so that neither can delay or break the other.
@MainActor
final class LimitsModel: ObservableObject {
  typealias Read = @Sendable (LimitProvider, RefreshCancellation) throws -> LimitReading

  @Published private(set) var enabledProviders: Set<LimitProvider>
  /// The last good readings. A failed read keeps the old one unless the account changed.
  @Published private(set) var readings: [LimitProvider: LimitReading] = [:]
  @Published private(set) var errors: [LimitProvider: String] = [:]
  @Published var menuBarMode: LimitMenuBarMode {
    didSet { defaults.set(menuBarMode.rawValue, forKey: "limitMenuBarMode") }
  }
  @Published var menuBarProvider: LimitProvider? {
    didSet { defaults.set(menuBarProvider?.rawValue, forKey: "limitMenuBarProvider") }
  }

  // Every menu open asks for a refresh.
  private static let minimumSecondsBetweenReads: TimeInterval = 60
  private static let enabledKey = "limitProviders"

  private let defaults: UserDefaults
  private let read: Read
  private let notifier: LimitNotifier
  private var alerts: [LimitProvider: LimitAlerts] = [:]
  @Published private(set) var alertKinds: Set<LimitAlertKind>
  @Published private(set) var requestingAlerts = false
  @Published private(set) var alertDenied = false
  private var inFlight: [LimitProvider: RefreshCancellation] = [:]
  private var lastAttempt: [LimitProvider: Date] = [:]
  private var retryDelay: [LimitProvider: TimeInterval] = [:]
  // Asking these again would use up some of the limit.
  private var costlyProviders: Set<LimitProvider> = []

  init(
    defaults: UserDefaults = .standard,
    notifier: LimitNotifier = LimitNotifier(),
    read: @escaping Read = { try LimitReader.read($0, cancellation: $1) }
  ) {
    self.defaults = defaults
    self.notifier = notifier
    alertKinds = Set(
      (defaults.stringArray(forKey: "limitAlerts") ?? []).compactMap(LimitAlertKind.init))
    self.read = read
    menuBarMode =
      defaults.string(forKey: "limitMenuBarMode").flatMap(LimitMenuBarMode.init) ?? .spend
    menuBarProvider = defaults.string(forKey: "limitMenuBarProvider").flatMap(LimitProvider.init)
    enabledProviders = Set(
      (defaults.stringArray(forKey: Self.enabledKey) ?? []).compactMap(LimitProvider.init))
  }

  func setAlert(_ kind: LimitAlertKind, enabled: Bool) async {
    guard !requestingAlerts else { return }
    alertDenied = false
    if enabled {
      requestingAlerts = true
      defer { requestingAlerts = false }
      guard await notifier.request() else {
        alertDenied = true
        return
      }
      alertKinds.insert(kind)
    } else {
      alertKinds.remove(kind)
    }
    defaults.set(alertKinds.map(\.rawValue).sorted(), forKey: "limitAlerts")
  }

  func setProvider(_ provider: LimitProvider, enabled: Bool) {
    guard enabled != enabledProviders.contains(provider) else { return }
    if enabled {
      enabledProviders.insert(provider)
    } else {
      enabledProviders.remove(provider)
      inFlight.removeValue(forKey: provider)?.cancel()
      readings[provider] = nil
      errors[provider] = nil
      lastAttempt[provider] = nil
      retryDelay[provider] = nil
      costlyProviders.remove(provider)
      alerts[provider] = nil
    }
    defaults.set(enabledProviders.map(\.rawValue).sorted(), forKey: Self.enabledKey)
    refresh()
  }

  func canRead(_ provider: LimitProvider, now: Date, manual: Bool = false) -> Bool {
    guard enabledProviders.contains(provider), inFlight[provider] == nil,
      !costlyProviders.contains(provider)
    else { return false }
    guard let last = lastAttempt[provider], last <= now else { return true }
    // A person can retry after fixing a problem, but the one-minute minimum still applies.
    let minimum = Self.minimumSecondsBetweenReads
    let interval = manual ? minimum : retryDelay[provider] ?? minimum
    return now.timeIntervalSince(last) >= interval
  }

  func refresh(now: Date = Date(), manual: Bool = false) {
    for provider in enabledProviders where canRead(provider, now: now, manual: manual) {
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
    switch result {
    case .success(let reading):
      retryDelay[provider] = nil
      readings[provider] = reading
      errors[provider] = nil
      let events = alerts[provider, default: LimitAlerts()].evaluate(
        reading, now: Date(), enabled: alertKinds)
      for (kind, window) in events {
        notifier.send(kind, window: window, provider: provider.displayName)
      }
    case .failure(let error):
      retryDelay[provider] = min(.hours(1), retryDelay[provider].map { $0 * 2 } ?? 5 * 60)
      errors[provider] = error.localizedDescription
      switch error {
      case LimitReader.ReadError.usedTheModel: costlyProviders.insert(provider)
      // The account changed or was signed out, so the old numbers may belong to another one.
      case LimitReader.ReadError.noLimits, LimitReader.ReadError.signedOut:
        readings[provider] = nil
        alerts[provider] = nil
      default: break
      }
    }
  }
}

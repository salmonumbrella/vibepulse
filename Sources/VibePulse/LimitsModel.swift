import Foundation

/// Subscription limits, kept apart from spend so that neither can delay or break the other.
@MainActor
final class LimitsModel: ObservableObject {
  typealias Read = @Sendable (LimitAccount, RefreshCancellation) throws -> LimitReading

  @Published private(set) var enabledProviders: Set<LimitProvider>
  @Published private(set) var statuses: [LimitProvider: ProviderStatus] = [:]
  private let loadStatus: @Sendable (URL) async -> ProviderStatus?
  private var statusTasks: [LimitProvider: Task<Void, Never>] = [:]
  private var lastStatusCheck: [LimitProvider: Date] = [:]
  /// The last good readings. A failed read keeps the old one unless the account changed.
  @Published private(set) var readings: [LimitAccount: LimitReading] = [:]
  @Published private(set) var errors: [LimitAccount: String] = [:]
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
  private var alerts: [LimitAccount: LimitAlerts] = [:]
  @Published private(set) var alertKinds: Set<LimitAlertKind>
  @Published private(set) var requestingAlerts = false
  @Published private(set) var alertDenied = false
  @Published private(set) var folders: [String: [String]]
  @Published private var nicknames: [String: String]
  private var pending: [LimitProvider: [LimitAccount]] = [:]
  private var inFlight: [LimitAccount: RefreshCancellation] = [:]
  private var lastAttempt: [LimitAccount: Date] = [:]
  private var retryDelay: [LimitAccount: TimeInterval] = [:]
  // Asking these again would use up some of the limit.
  private var costlyProviders: Set<LimitProvider> = []

  init(
    defaults: UserDefaults = .standard,
    notifier: LimitNotifier = LimitNotifier(),
    loadStatus: @escaping @Sendable (URL) async -> ProviderStatus? = { _ in nil },
    read: @escaping Read = { try LimitReader.read($0, cancellation: $1) }
  ) {
    self.defaults = defaults
    self.loadStatus = loadStatus
    folders = defaults.dictionary(forKey: "limitFolders") as? [String: [String]] ?? [:]
    nicknames = defaults.dictionary(forKey: "limitNicknames") as? [String: String] ?? [:]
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

  func accounts(for provider: LimitProvider) -> [LimitAccount] {
    guard provider.folderVariable != nil else { return [provider.primary] }
    return [provider.primary]
      + (folders[provider.rawValue] ?? []).map {
        LimitAccount(provider: provider, folder: $0)
      }
  }

  var visibleAccounts: [LimitAccount] {
    LimitProvider.allCases.filter(enabledProviders.contains).flatMap { provider in
      let sources = accounts(for: provider)
      var best: [String: LimitAccount] = [:]
      for source in sources {
        guard let reading = readings[source], let id = reading.identity else { continue }
        if let previous = best[id], let other = readings[previous] {
          // Prefer a successful read, then the newest observation. Folder order breaks ties.
          if (errors[source] == nil) == (errors[previous] == nil) {
            if reading.asOf <= other.asOf { continue }
          } else if errors[source] != nil {
            continue
          }
        }
        best[id] = source
      }
      return sources.filter { source in
        guard let id = readings[source]?.identity else { return true }
        return best[id] == source
      }
    }
  }

  func nickname(_ account: LimitAccount) -> String {
    nicknames[account.preferenceKey] ?? ""
  }

  func setNickname(_ name: String, for account: LimitAccount) {
    guard !name.contains("@"), !name.contains("/") else { return }
    nicknames[account.preferenceKey] = name.isEmpty ? nil : String(name.prefix(32))
    defaults.set(nicknames, forKey: "limitNicknames")
  }

  func label(_ account: LimitAccount) -> String {
    let provider = account.provider
    let sources = accounts(for: provider)
    let name = nickname(account).trimmingCharacters(in: .whitespacesAndNewlines)
    guard sources.count > 1 || !name.isEmpty else { return provider.displayName }
    let number = (sources.firstIndex(of: account) ?? 0) + 1
    let suffix = name.isEmpty ? "Account \(number)" : name
    return "\(provider.displayName) · \(suffix)"
  }

  func addFolder(_ url: URL, for provider: LimitProvider) {
    let path = url.standardizedFileURL.path
    guard provider.folderVariable != nil, url.isFileURL,
      folders[provider.rawValue]?.contains(path) != true
    else { return }
    folders[provider.rawValue, default: []].append(path)
    if costlyProviders.contains(provider) {
      errors[LimitAccount(provider: provider, folder: path)] =
        LimitReader.ReadError.usedTheModel(provider).localizedDescription
    }
    defaults.set(folders, forKey: "limitFolders")
    refresh()
  }

  func removeAccount(_ account: LimitAccount) {
    guard let folder = account.folder else { return }
    folders[account.provider.rawValue]?.removeAll { $0 == folder }
    defaults.set(folders, forKey: "limitFolders")
    setNickname("", for: account)
    forget(account)
    startNext(for: account.provider)
  }

  private func forget(_ account: LimitAccount) {
    pending[account.provider]?.removeAll { $0 == account }
    // Wait for completion before starting another folder, even on cancellation.
    inFlight[account]?.cancel()
    readings[account] = nil
    errors[account] = nil
    lastAttempt[account] = nil
    retryDelay[account] = nil
    alerts[account] = nil
  }

  func setProvider(_ provider: LimitProvider, enabled: Bool) {
    guard enabled != enabledProviders.contains(provider) else { return }
    if enabled {
      enabledProviders.insert(provider)
    } else {
      enabledProviders.remove(provider)
      statusTasks.removeValue(forKey: provider)?.cancel()
      lastStatusCheck[provider] = nil
      statuses[provider] = nil
      for account in accounts(for: provider) { forget(account) }
      inFlight = inFlight.filter { $0.key.provider != provider }
      costlyProviders.remove(provider)
    }
    defaults.set(enabledProviders.map(\.rawValue).sorted(), forKey: Self.enabledKey)
    refresh()
  }

  func canRead(_ account: LimitAccount, now: Date, manual: Bool = false) -> Bool {
    guard enabledProviders.contains(account.provider), inFlight[account]?.isCancelled != false,
      !costlyProviders.contains(account.provider)
    else { return false }
    guard let last = lastAttempt[account], last <= now else { return true }
    let minimum = Self.minimumSecondsBetweenReads
    let interval = manual ? minimum : retryDelay[account] ?? minimum
    return now.timeIntervalSince(last) >= interval
  }

  func refresh(now: Date = Date(), manual: Bool = false) {
    for provider in enabledProviders {
      refreshStatus(for: provider, now: now)
      for account in accounts(for: provider) where canRead(account, now: now, manual: manual) {
        if pending[provider]?.contains(account) != true {
          pending[provider, default: []].append(account)
        }
      }
      startNext(for: provider, now: now)
    }
  }

  // An outage can explain a failed read, so the tool's retry delay does not apply here.
  private func refreshStatus(for provider: LimitProvider, now: Date) {
    guard let page = provider.statusPage, statusTasks[provider] == nil else { return }
    if let last = lastStatusCheck[provider], last <= now, now.timeIntervalSince(last) < 300 {
      return
    }
    lastStatusCheck[provider] = now
    statusTasks[provider] = Task { [weak self, loadStatus] in
      guard !Task.isCancelled else { return }
      let status = await loadStatus(page)
      // Disabling the provider cancels this task even if it is enabled again right away.
      guard !Task.isCancelled, let self else { return }
      self.statusTasks[provider] = nil
      self.statuses[provider] = status
    }
  }

  // Run one account per tool at a time. A model turn must stop the remaining accounts too.
  private func startNext(for provider: LimitProvider, now: Date = Date()) {
    guard !costlyProviders.contains(provider),
      !inFlight.keys.contains(where: { $0.provider == provider }),
      let account = pending[provider]?.first
    else { return }
    pending[provider]?.removeFirst()
    let cancellation = RefreshCancellation()
    inFlight[account] = cancellation
    lastAttempt[account] = now
    Task { [weak self, read] in
      let result = await Task.detached(priority: .utility) {
        Result { try read(account, cancellation) }
      }.value
      self?.finish(account, cancellation: cancellation, result: result)
    }
  }

  private func finish(
    _ account: LimitAccount, cancellation: RefreshCancellation,
    result: Result<LimitReading, Error>
  ) {
    // The account was turned off, and maybe on again, while this ran.
    guard inFlight[account] === cancellation else { return }
    inFlight[account] = nil
    defer { startNext(for: account.provider) }
    if case .failure(LimitReader.ReadError.usedTheModel) = result {
      costlyProviders.insert(account.provider)
      pending[account.provider] = nil
      for other in accounts(for: account.provider) {
        errors[other] = LimitReader.ReadError.usedTheModel(account.provider).localizedDescription
      }
      return
    }
    guard !cancellation.isCancelled else { return }
    switch result {
    case .success(let reading):
      retryDelay[account] = nil
      let changedLogin = readings[account]?.identity != reading.identity
      if changedLogin { alerts[account] = nil }
      readings[account] = reading
      errors[account] = nil
      guard let id = reading.identity else {
        alerts[account] = nil
        return
      }
      // Two folders can alternate as the freshest source for one login.
      let matches = accounts(for: account.provider).filter { readings[$0]?.identity == id }
      var state = matches.compactMap { alerts[$0] }.first ?? LimitAlerts()
      let events = state.evaluate(reading, now: Date(), enabled: alertKinds)
      for match in matches { alerts[match] = state }
      guard !changedLogin, visibleAccounts.contains(account) else { return }
      for (kind, window) in events {
        notifier.send(kind, window: window, provider: label(account))
      }
    case .failure(let error):
      retryDelay[account] = min(.hours(1), retryDelay[account].map { $0 * 2 } ?? 5 * 60)
      let message = error.localizedDescription
      if accounts(for: account.provider).count > 1 || message.contains("@") || message.contains("/")
      {
        // Tool errors can contain a folder or an email address.
        switch error {
        case LimitReader.ReadError.signedOut: errors[account] = "Sign in to this account."
        case LimitReader.ReadError.usedTheModel, LimitReader.ReadError.timedOut,
          LimitReader.ReadError.noLimits, LimitReader.ReadError.toolNotFound,
          LimitReader.ReadError.unreadable:
          errors[account] = message
        default: errors[account] = "Could not refresh this account."
        }
      } else {
        errors[account] = message
      }
      switch error {
      // The account changed or was signed out, so the old numbers may belong to another one.
      case LimitReader.ReadError.noLimits, LimitReader.ReadError.signedOut:
        readings[account] = nil
        alerts[account] = nil
      default: break
      }
    }
  }
}

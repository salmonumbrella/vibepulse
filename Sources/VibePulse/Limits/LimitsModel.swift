import CryptoKit
import Foundation

enum LimitsRefreshTrigger: Sendable {
  case menuOpened
  case timer
  case user
}

/// Owns everything about limits, so a slow or broken provider cannot delay spend.
@MainActor
final class LimitsModel: ObservableObject {
  @Published var isEnabled: Bool {
    didSet {
      guard isEnabled != oldValue else { return }
      defaults.set(isEnabled, forKey: Key.enabled)
      configurationChanged()
    }
  }
  @Published private(set) var uncheckedProviderIDs: Set<String>
  @Published var menuBarMode: MenuBarMode {
    didSet { defaults.set(menuBarMode.rawValue, forKey: Key.menuBarMode) }
  }
  /// Nil means whichever limit is tightest.
  @Published var menuBarProviderID: String? {
    didSet { defaults.set(menuBarProviderID, forKey: Key.menuBarProvider) }
  }

  @Published private(set) var alertKinds: Set<QuotaAlertKind>
  @Published private(set) var alertError: String?
  /// Which agent's spend sits beside which provider. You choose; names are never matched.
  @Published private(set) var comparisonAgents: [String: String]
  /// Extra folders to read, by provider.
  @Published private(set) var folders: [String: [String]]
  /// Account keys in the order first seen, so "Account 1" stays the same account.
  @Published private(set) var accountOrder: [String: [String]]
  @Published private(set) var nicknames: [String: String]
  /// Which providers have a key. The keys themselves stay in the keychain.
  @Published private(set) var keyedProviderIDs: Set<String>
  @Published private(set) var keyError: String?
  @Published private(set) var readings: [LimitReading] = []
  @Published private(set) var failures: [String: LimitFailure] = [:]
  @Published private(set) var statuses: [String: ProviderStatus] = [:]
  @Published private(set) var isRefreshing = false

  let providers: [LimitProvider]
  let defaults: UserDefaults
  /// Bumped when limits are turned on or off. Work started under an older value is dropped.
  private(set) var generation = 0
  private let queue: OperationQueue = {
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 2
    queue.qualityOfService = .utility
    return queue
  }()
  private var lastRefresh: Date?
  private var backoff = ProviderBackoff()
  private let storage: LimitsStorage?
  private let keys: ServerTokenStoring & Sendable
  private let loadStatus: @Sendable (URL) async -> ProviderStatus?
  private lazy var salt: SymmetricKey? = try? storage?.salt()
  /// Tells readers of limits.json how old a healthy reading can be.
  var refreshIntervalSeconds = 900
  /// The combined database. Limits are not tied to automated or manual sessions.
  var historyStore: UsageStore?
  var notifier = QuotaNotifier()
  private var alerts: QuotaAlertEvaluator

  init(
    defaults: UserDefaults = .standard,
    providers: [LimitProvider] = LimitProvider.all,
    storage: LimitsStorage? = nil,
    keys: ServerTokenStoring & Sendable = KeychainServerTokens(
      service: "com.vibepulse.VibePulse.provider-key"),
    loadStatus: @escaping @Sendable (URL) async -> ProviderStatus? = ProviderStatus.load
  ) {
    self.defaults = defaults
    self.providers = providers
    self.storage = storage
    self.keys = keys
    self.loadStatus = loadStatus
    isEnabled = defaults.bool(forKey: Key.enabled)
    menuBarMode =
      defaults.string(forKey: Key.menuBarMode).flatMap(MenuBarMode.init) ?? .spend
    menuBarProviderID = defaults.string(forKey: Key.menuBarProvider)
    alertKinds = Set(
      (defaults.stringArray(forKey: Key.alertKinds) ?? []).compactMap(QuotaAlertKind.init))
    alerts =
      defaults.data(forKey: Key.alertState)
      .flatMap { try? JSONDecoder().decode(QuotaAlertEvaluator.self, from: $0) }
      ?? QuotaAlertEvaluator()
    comparisonAgents =
      defaults.dictionary(forKey: Key.comparisonAgents) as? [String: String] ?? [:]
    folders = defaults.dictionary(forKey: Key.folders) as? [String: [String]] ?? [:]
    accountOrder = defaults.dictionary(forKey: Key.accountOrder) as? [String: [String]] ?? [:]
    nicknames = defaults.dictionary(forKey: Key.nicknames) as? [String: String] ?? [:]
    keyedProviderIDs = Set(defaults.stringArray(forKey: Key.keyed) ?? [])
    uncheckedProviderIDs = Set(defaults.stringArray(forKey: Key.unchecked) ?? [])
    if isEnabled {
      let saved = (try? storage?.load())?.readings ?? []
      readings = LimitsPolicy.stale(saved, now: Date())
        .filter { !uncheckedProviderIDs.contains($0.providerID) }
      Task { await refresh(.timer) }
    }
  }

  var checkedProviders: [LimitProvider] {
    providers.filter {
      !uncheckedProviderIDs.contains($0.id)
        && ($0.keyServer == nil || keyedProviderIDs.contains($0.id))
    }
  }

  func setProvider(_ id: String, checked: Bool) {
    if checked { uncheckedProviderIDs.remove(id) } else { uncheckedProviderIDs.insert(id) }
    defaults.set(uncheckedProviderIDs.sorted(), forKey: Key.unchecked)
    if checked {
      Task { await refresh(.user, only: [id]) }
    } else {
      readings.removeAll { $0.providerID == id }
      failures[id] = nil
      statuses[id] = nil
      save()
    }
  }

  /// An empty key removes the saved one.
  func setKey(_ key: String, for provider: LimitProvider) {
    guard let server = provider.keyServer else { return }
    let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    keyError = nil
    do { try keys.write(key, server: server) } catch {
      keyError = error.localizedDescription
      return
    }
    if key.isEmpty {
      keyedProviderIDs.remove(provider.id)
    } else {
      keyedProviderIDs.insert(provider.id)
    }
    defaults.set(keyedProviderIDs.sorted(), forKey: Key.keyed)
    readings.removeAll { $0.providerID == provider.id }
    failures[provider.id] = nil
    save()
    if !key.isEmpty { Task { await refresh(.user, only: [provider.id]) } }
  }

  func addFolder(_ path: String, for providerID: String) {
    guard folders[providerID]?.contains(path) != true else { return }
    setFolders((folders[providerID] ?? []) + [path], for: providerID)
  }

  func removeFolder(_ path: String, for providerID: String) {
    setFolders((folders[providerID] ?? []).filter { $0 != path }, for: providerID)
  }

  private func setFolders(_ paths: [String], for providerID: String) {
    folders[providerID] = paths.isEmpty ? nil : paths
    defaults.set(folders, forKey: Key.folders)
    Task { await refresh(.user, only: [providerID]) }
  }

  func setNickname(_ name: String, for accountKey: String) {
    nicknames[accountKey] = name.isEmpty ? nil : name
    defaults.set(nicknames, forKey: Key.nicknames)
  }

  /// A nickname or a number. Never the email.
  func accountLabel(for reading: LimitReading) -> String? {
    guard let key = reading.accountKey else { return nil }
    if let nickname = nicknames[key] { return nickname }
    guard readings.filter({ $0.providerID == reading.providerID }).count > 1,
      let index = accountOrder[reading.providerID]?.firstIndex(of: key)
    else { return nil }
    return "Account \(index + 1)"
  }

  private func rememberOrder(_ fresh: [LimitReading], for providerID: String) {
    var order = accountOrder[providerID] ?? []
    for key in fresh.compactMap(\.accountKey) where !order.contains(key) { order.append(key) }
    guard order != accountOrder[providerID] else { return }
    accountOrder[providerID] = order
    defaults.set(accountOrder, forKey: Key.accountOrder)
  }

  func setAlert(_ kind: QuotaAlertKind, enabled: Bool) async {
    alertError = nil
    if enabled, !(await QuotaNotifier.requestPermission()) {
      alertError = "Allow notifications for VibePulse in System Settings."
      return
    }
    if enabled { alertKinds.insert(kind) } else { alertKinds.remove(kind) }
    defaults.set(alertKinds.map(\.rawValue).sorted(), forKey: Key.alertKinds)
  }

  /// Runs even with alerts off, so turning them on does not announce old news.
  private func evaluateAlerts(_ reading: LimitReading, now: Date) {
    let found = alerts.evaluate(reading, now: now)
    // Save first. A crash may lose an alert but never repeat one.
    defaults.set(try? JSONEncoder().encode(alerts), forKey: Key.alertState)
    let name = providers.first { $0.id == reading.providerID }?.displayName ?? reading.providerID
    for alert in found where alertKinds.contains(alert.kind) {
      notifier.announce(alert, providerName: name, now: now)
    }
  }

  func refresh(
    _ trigger: LimitsRefreshTrigger, only ids: Set<String>? = nil, now: Date = Date()
  ) async {
    guard isEnabled else { return }
    // Reopening the menu does not start another round.
    if trigger == .menuOpened, let lastRefresh, now.timeIntervalSince(lastRefresh) < 60 {
      return
    }
    guard ids != nil || !isRefreshing else { return }
    if ids == nil {
      isRefreshing = true
      lastRefresh = now
    }
    let started = generation
    let (queue, folders, keys) = (queue, folders, keys)
    let targets = checkedProviders.filter {
      (ids?.contains($0.id) ?? true) && (trigger == .user
          || failures[$0.id] != .unsupported && backoff.allows($0.id, at: now))
    }
    // Includes providers that keep failing, since an outage may be why.
    let statusRefresh = Task { await refreshStatuses(only: ids) }
    await withTaskGroup(of: (String, [LimitResult]).self) { group in
      for provider in targets {
        group.addTask {
          await withCheckedContinuation { continuation in
            queue.addOperation {
              let results = provider.readAll(folders: folders[provider.id] ?? [], keys: keys)
              continuation.resume(returning: (provider.id, results))
            }
          }
        }
      }
      // Show each provider when it finishes, without waiting for the slowest.
      for await (id, results) in group {
        // A change to the folders starts its own refresh, so drop what the old list produced.
        guard started == generation, !uncheckedProviderIDs.contains(id),
          folders[id] == self.folders[id], checkedProviders.contains(where: { $0.id == id })
        else { continue }
        apply(results, for: id)
      }
    }
    if ids == nil, started == generation { isRefreshing = false }
    await statusRefresh.value
  }

  private func refreshStatuses(only ids: Set<String>?) async {
    let (started, loadStatus) = (generation, loadStatus)
    let targets = checkedProviders.filter { ids?.contains($0.id) ?? true }
    await withTaskGroup(of: (String, ProviderStatus?).self) { group in
      for provider in targets {
        guard let page = provider.statusPage else { continue }
        group.addTask { (provider.id, await loadStatus(page)) }
      }
      for await (id, status) in group
      where started == generation && !uncheckedProviderIDs.contains(id) {
        statuses[id] = status
      }
    }
  }

  private func apply(_ results: [LimitResult], for providerID: String) {
    var fresh: [LimitReading] = []
    var failed: [LimitsPolicy.SourceFailure] = []
    for result in results {
      switch result.result {
      case .reading(var reading):
        if let identity = result.identity, let salt {
          reading.accountKey = LimitsStorage.accountKey(
            providerID: providerID, identity: identity, salt: salt)
        }
        reading.source = result.source
        fresh.append(reading)
      case .failure(let failure):
        failed.append(.init(source: result.source, failure: failure))
      }
    }
    rememberOrder(fresh, for: providerID)
    fresh.forEach(saveHistory)
    let now = Date()
    fresh.forEach { evaluateAlerts($0, now: now) }
    let previous = readings.filter { $0.providerID == providerID }
    readings.removeAll { $0.providerID == providerID }
    readings += LimitsPolicy.merge(previous: previous, fresh: fresh, failures: failed, now: now)
    failures[providerID] = failed.first?.failure
    backoff.record(providerID, failed: !failed.isEmpty, at: now)
    save()
  }

  private func saveHistory(_ reading: LimitReading) {
    guard let accountKey = reading.accountKey else { return }
    for window in reading.windows {
      _ = try? historyStore?.saveQuotaSample(
        QuotaSample(
          accountKey: accountKey, providerID: reading.providerID, windowID: window.id,
          windowMinutes: window.windowMinutes, resetsAt: window.resetsAt,
          usedPercent: window.usedPercent, recordedAt: reading.observedAt))
    }
  }

  func history(for reading: LimitReading, window: LimitWindow, since: Date) -> [QuotaSample] {
    guard let accountKey = reading.accountKey else { return [] }
    return
      (try? historyStore?.fetchQuotaSamples(
        accountKey: accountKey, windowID: window.id, since: since)) ?? []
  }

  func setComparisonAgent(_ agentID: String?, for providerID: String) {
    comparisonAgents[providerID] = agentID
    defaults.set(comparisonAgents, forKey: Key.comparisonAgents)
  }

  func pastWindows(for reading: LimitReading, window: LimitWindow, now: Date) -> [PastLimitWindow] {
    guard let historyStore else { return [] }
    let since = now.addingTimeInterval(-LimitHistory.retention)
    let timeZone = TimeZone.autoupdatingCurrent
    let spend = comparisonAgents[reading.providerID].map { agentID in
      let rollups = historyStore.fetchDailyRollups(
        since: DateHelper.dateKey(for: since, in: timeZone), timeZone: timeZone)
      return Dictionary(
        rollups.filter { $0.tool.rawValue == agentID }.map { ($0.dateKey, $0.totalCost) },
        uniquingKeysWith: +)
    }
    return PastLimitWindows.build(
      samples: history(for: reading, window: window, since: since), dailySpend: spend,
      timeZone: timeZone, now: now)
  }

  /// Missing one refresh is normal. Missing two is a gap.
  var longestHistoryGap: TimeInterval { max(5400, Double(refreshIntervalSeconds) * 2.5) }

  private func save() {
    // A failed write only costs the next launch its head start.
    try? storage?.save(
      LimitsSnapshot(
        refreshIntervalSeconds: refreshIntervalSeconds,
        readings: readings.filter { $0.accountKey != nil }))
  }

  private func configurationChanged() {
    generation += 1
    readings = []
    failures = [:]
    statuses = [:]
    isRefreshing = false
    lastRefresh = nil
    backoff = ProviderBackoff()
    save()
    if isEnabled { Task { await refresh(.user) } }
  }

  enum Key {
    static let enabled = "limitsEnabled"
    static let menuBarMode = "menuBarMode"
    static let menuBarProvider = "menuBarLimitProvider"
    static let alertKinds = "limitsAlertKinds"
    static let alertState = "limitsAlertState"
    static let comparisonAgents = "limitsComparisonAgents"
    static let folders = "limitsFolders"
    static let accountOrder = "limitsAccountOrder"
    static let nicknames = "limitsAccountNicknames"
    static let keyed = "limitsKeyedProviders"
    static let unchecked = "limitsUncheckedProviders"
  }
}

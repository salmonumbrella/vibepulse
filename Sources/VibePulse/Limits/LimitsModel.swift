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

  @Published private(set) var readings: [LimitReading] = []
  @Published private(set) var failures: [String: LimitFailure] = [:]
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

  init(
    defaults: UserDefaults = .standard,
    providers: [LimitProvider] = LimitProvider.all
  ) {
    self.defaults = defaults
    self.providers = providers
    isEnabled = defaults.bool(forKey: Key.enabled)
    uncheckedProviderIDs = Set(defaults.stringArray(forKey: Key.unchecked) ?? [])
    if isEnabled { Task { await refresh(.timer) } }
  }

  var checkedProviders: [LimitProvider] {
    providers.filter { !uncheckedProviderIDs.contains($0.id) }
  }

  func setProvider(_ id: String, checked: Bool) {
    if checked { uncheckedProviderIDs.remove(id) } else { uncheckedProviderIDs.insert(id) }
    defaults.set(uncheckedProviderIDs.sorted(), forKey: Key.unchecked)
    if checked {
      Task { await refresh(.user, only: [id]) }
    } else {
      readings.removeAll { $0.providerID == id }
      failures[id] = nil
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
    let queue = queue
    let targets = checkedProviders.filter {
      (ids?.contains($0.id) ?? true) && (trigger == .user || failures[$0.id] != .unsupported)
    }
    await withTaskGroup(of: (String, [LimitResult]).self) { group in
      for provider in targets {
        let request = LimitRequest()
        group.addTask {
          await withCheckedContinuation { continuation in
            queue.addOperation {
              continuation.resume(returning: (provider.id, provider.read(request)))
            }
          }
        }
      }
      // Show each provider when it finishes, without waiting for the slowest.
      for await (id, results) in group {
        guard started == generation, !uncheckedProviderIDs.contains(id) else { continue }
        apply(results, for: id)
      }
    }
    if ids == nil, started == generation { isRefreshing = false }
  }

  private func apply(_ results: [LimitResult], for providerID: String) {
    readings.removeAll { $0.providerID == providerID }
    failures[providerID] = nil
    for result in results {
      switch result.result {
      case .reading(let reading): readings.append(reading)
      case .failure(let failure): failures[providerID] = failure
      }
    }
  }

  private func configurationChanged() {
    generation += 1
    readings = []
    failures = [:]
    isRefreshing = false
    lastRefresh = nil
    if isEnabled { Task { await refresh(.user) } }
  }

  enum Key {
    static let enabled = "limitsEnabled"
    static let unchecked = "limitsUncheckedProviders"
  }
}

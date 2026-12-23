import Foundation

enum LimitsPolicy {
  static let longestStaleAge: TimeInterval = 60 * 60

  struct SourceFailure: Equatable {
    /// The folder that failed, or empty for the tool's usual one.
    var source = ""
    var failure: LimitFailure
  }

  /// What to show for one provider after a refresh.
  static func merge(
    previous: [LimitReading], fresh: [LimitReading], failures: [SourceFailure], now: Date
  ) -> [LimitReading] {
    // A timeout says nothing about the account. Any other failure can mean it changed, so
    // the old numbers are hidden.
    let kept = previous.filter { old in
      !fresh.contains { $0.accountKey == old.accountKey }
        && failures.contains { $0.source == old.source && $0.failure == .timedOut }
    }
    return unique(fresh) + stale(kept, now: now)
  }

  /// Two folders can be signed in to the same account. Show it once.
  private static func unique(_ readings: [LimitReading]) -> [LimitReading] {
    var seen: Set<String> = []
    return readings.filter { $0.accountKey.map { seen.insert($0).inserted } ?? true }
  }

  static func stale(_ readings: [LimitReading], now: Date) -> [LimitReading] {
    readings.compactMap { reading in
      let age = now.timeIntervalSince(reading.observedAt)
      guard age >= 0, age <= longestStaleAge else { return nil }
      var reading = reading
      reading.isStale = true
      return reading
    }
  }
}

/// Waits longer after each failure in a row, up to an hour. The Refresh button skips the wait.
struct ProviderBackoff {
  private var failures: [String: (count: Int, retryAt: Date)] = [:]

  func allows(_ providerID: String, at now: Date) -> Bool {
    failures[providerID].map { now >= $0.retryAt } ?? true
  }

  mutating func record(_ providerID: String, failed: Bool, at now: Date) {
    guard failed else {
      failures[providerID] = nil
      return
    }
    let count = (failures[providerID]?.count ?? 0) + 1
    let delay = min(3600, 300 * pow(2, Double(min(count, 10) - 1)))
    failures[providerID] = (count, now.addingTimeInterval(delay))
  }
}

import Foundation

enum LimitsPolicy {
  static let longestStaleAge: TimeInterval = 60 * 60

  /// What to show for one provider after a refresh.
  static func merge(
    previous: [LimitReading], fresh: [LimitReading], failures: [LimitFailure], now: Date
  ) -> [LimitReading] {
    // A timeout says nothing about the account. Any other failure can mean it changed, so
    // the old numbers are hidden.
    guard fresh.isEmpty, !failures.isEmpty, failures.allSatisfy({ $0 == .timedOut }) else {
      return fresh
    }
    return stale(previous, now: now)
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

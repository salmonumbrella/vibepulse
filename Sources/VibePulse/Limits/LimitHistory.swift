import Foundation

struct QuotaSample: Equatable, Sendable {
  let accountKey: String
  let providerID: String
  let windowID: String
  let windowMinutes: Int?
  let resetsAt: Date?
  let usedPercent: Double
  let recordedAt: Date
}

enum LimitHistory {
  static let retention: TimeInterval = 180 * 24 * 60 * 60

  /// Save a sample when something changed, or hourly to show VibePulse was watching.
  static func shouldSave(_ sample: QuotaSample, after last: QuotaSample?) -> Bool {
    guard let last else { return true }
    return abs(sample.usedPercent - last.usedPercent) >= 0.5
      || !isSamePeriod(last, sample)
      || sample.recordedAt.timeIntervalSince(last.recordedAt) >= 3600
  }

  /// Providers move a reset by seconds between reads. A real new period moves it much further.
  static func isSamePeriod(_ a: QuotaSample, _ b: QuotaSample) -> Bool {
    isSameReset(a.resetsAt, b.resetsAt, windowMinutes: b.windowMinutes)
  }

  static func isSameReset(_ a: Date?, _ b: Date?, windowMinutes: Int?) -> Bool {
    guard let a, let b else { return a == nil && b == nil }
    let tolerance = windowMinutes.map { Double($0) * 60 / 4 } ?? 600
    return abs(a.timeIntervalSince(b)) < tolerance
  }

  static func periods(_ samples: [QuotaSample]) -> [[QuotaSample]] {
    split(samples) { isSamePeriod($0, $1) }
  }

  /// Splits where readings are missing, so a chart shows a gap instead of a made-up line.
  static func segments(_ samples: [QuotaSample], longestGap: TimeInterval) -> [[QuotaSample]] {
    split(samples) { $1.recordedAt.timeIntervalSince($0.recordedAt) <= longestGap }
  }

  private static func split(
    _ samples: [QuotaSample], joins: (QuotaSample, QuotaSample) -> Bool
  ) -> [[QuotaSample]] {
    var groups: [[QuotaSample]] = []
    for sample in samples.sorted(by: { $0.recordedAt < $1.recordedAt }) {
      if let last = groups.last?.last, joins(last, sample) {
        groups[groups.count - 1].append(sample)
      } else {
        groups.append([sample])
      }
    }
    return groups
  }
}

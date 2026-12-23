import Foundation

struct PastLimitWindow: Equatable, Identifiable, Sendable {
  let start: Date
  let end: Date
  let usedPercent: Double
  /// False when VibePulse was not watching near the end, so more may have been used.
  let isComplete: Bool
  /// Nil when no agent is chosen for this provider.
  let spend: Double?

  var id: Date { end }
}

enum PastLimitWindows {
  static let weekMinutes = 10_080

  static func build(
    samples: [QuotaSample], dailySpend: [String: Double]?, timeZone: TimeZone, now: Date
  ) -> [PastLimitWindow] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone

    return LimitHistory.periods(samples).compactMap { period -> PastLimitWindow? in
      guard let last = period.last, let end = last.resetsAt, end <= now,
        let minutes = last.windowMinutes, minutes > 0
      else { return nil }
      let length = Double(minutes) * 60
      let start = end.addingTimeInterval(-length)
      // Usage only climbs within a window, so the last reading decides whether we saw it all.
      let unseen = end.timeIntervalSince(last.recordedAt)
      let spend = dailySpend.map { days in
        days.reduce(0.0) { total, day in
          // Spend is saved per day and resets fall mid-day. Give each day to the window that
          // holds its noon, so no day counts twice.
          guard let midnight = DateHelper.date(fromKey: day.key, in: timeZone),
            let noon = calendar.date(byAdding: .hour, value: 12, to: midnight),
            noon >= start, noon < end
          else { return total }
          return total + day.value
        }
      }
      return PastLimitWindow(
        start: start, end: end, usedPercent: period.map(\.usedPercent).max() ?? 0,
        isComplete: unseen <= length * 0.05, spend: spend)
    }
    .reversed()
  }
}

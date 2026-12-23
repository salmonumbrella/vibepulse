import Foundation

enum MenuBarMode: String, CaseIterable, Identifiable {
  case spend
  case limit
  case both

  var id: String { rawValue }
  var title: String {
    switch self {
    case .spend: return "Spend"
    case .limit: return "Limit left"
    case .both: return "Both"
    }
  }
}

enum MenuBarText {
  /// Falls back to spend whenever there is no fresh limit to show.
  static func compose(
    spend: String, mode: MenuBarMode, readings: [LimitReading], providerID: String?, now: Date
  ) -> String {
    guard mode != .spend,
      let window = tightest(in: readings, providerID: providerID, now: now)
    else { return spend }
    let left = LimitsPresentation.percent(window)
    return mode == .limit ? "\(left) left" : "\(spend) · \(left)"
  }

  static func tightest(
    in readings: [LimitReading], providerID: String?, now: Date
  ) -> LimitWindow? {
    readings
      .filter { !$0.isStale && (providerID == nil || $0.providerID == providerID) }
      .flatMap(\.windows)
      .filter { !$0.hasReset(by: now) }
      .min { $0.leftPercent < $1.leftPercent }
  }
}

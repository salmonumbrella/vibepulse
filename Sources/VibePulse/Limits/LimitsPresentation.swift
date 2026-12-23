import Foundation

enum LimitsPresentation {
  static let lowThreshold = 20.0
  static let visibleProviders = 3

  static func isLow(_ window: LimitWindow) -> Bool { window.leftPercent <= lowThreshold }

  /// Smallest amount left first. A window past its reset says nothing about now.
  static func tightestFirst(_ readings: [LimitReading], now: Date) -> [LimitReading] {
    func left(_ reading: LimitReading) -> Double {
      reading.windows.filter { !$0.hasReset(by: now) }.map(\.leftPercent).min() ?? .infinity
    }
    return readings.sorted { first, second in
      let (a, b) = (left(first), left(second))
      return a == b ? first.id < second.id : a < b
    }
  }

  static func shortTitle(_ window: LimitWindow) -> String {
    switch window.windowMinutes {
    case 300: return "5h"
    case 1440: return "Day"
    case 10080: return "Week"
    default: return window.title ?? "Limit"
    }
  }

  static func percent(_ window: LimitWindow) -> String {
    // Round down so a nearly empty limit never looks better than it is.
    "\(Int(window.leftPercent.rounded(.down)))%"
  }

  static func resetText(_ window: LimitWindow, now: Date, calendar: Calendar = .current) -> String {
    guard let reset = window.resetsAt else { return "" }
    if reset <= now { return "reset passed" }
    let minutes = Int((reset.timeIntervalSince(now) / 60).rounded(.up))
    if minutes < 60 { return "resets in \(minutes)m" }
    if minutes < 24 * 60 { return "resets in \(minutes / 60)h \(minutes % 60)m" }
    var style = Date.FormatStyle.dateTime.weekday(.abbreviated).hour().minute()
    style.timeZone = calendar.timeZone
    return "resets \(reset.formatted(style))"
  }

  static func paceText(_ window: LimitWindow, observedAt: Date, now: Date) -> String? {
    guard !window.hasReset(by: now) else { return nil }
    switch window.pace(at: observedAt) {
    case .lastsUntilReset: return "lasts until reset"
    case .runsOut(let date) where date > now:
      let sameDay = Calendar.current.isDate(date, inSameDayAs: now)
      let style = Date.FormatStyle.dateTime.hour().minute()
      return "runs out around \(date.formatted(sameDay ? style : style.weekday(.abbreviated)))"
    case .runsOut, nil: return nil
    }
  }

  static func extrasText(_ extras: LimitExtras) -> String {
    var parts: [String] = []
    if let plan = extras.plan { parts.append(plan) }
    if let credits = extras.creditsLeft {
      parts.append("\(credits.formatted(.number.precision(.fractionLength(0...2)))) credits")
    }
    if let resets = extras.bankedResets, resets > 0 {
      parts.append("\(resets) banked \(resets == 1 ? "reset" : "resets")")
    }
    return parts.joined(separator: " · ")
  }
}

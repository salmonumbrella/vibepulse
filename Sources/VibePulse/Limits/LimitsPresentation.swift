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
}

import Foundation
import UserNotifications

enum QuotaAlertKind: String, CaseIterable, Codable, Identifiable, Sendable {
  case low
  case runsOut
  case available

  var id: String { rawValue }
  var title: String {
    switch self {
    case .low: return "A limit is low"
    case .runsOut: return "A limit will run out before it resets"
    case .available: return "A used-up limit is available again"
    }
  }
}

struct QuotaAlert: Equatable, Sendable {
  let kind: QuotaAlertKind
  let providerID: String
  let window: LimitWindow
  let observedAt: Date
}

/// Decides what to announce. It only sees fresh readings, so stale data and errors stay quiet.
struct QuotaAlertEvaluator: Codable, Equatable, Sendable {
  struct WindowState: Codable, Equatable, Sendable {
    var resetsAt: Date?
    var announced: Set<QuotaAlertKind> = []
    var wasUsedUp = false
    var seenAt: Date
  }
  private(set) var windows: [String: WindowState] = [:]

  mutating func evaluate(_ reading: LimitReading, now: Date) -> [QuotaAlert] {
    guard let accountKey = reading.accountKey, !reading.isStale else { return [] }
    windows = windows.filter { now.timeIntervalSince($0.value.seenAt) < 60 * 24 * 60 * 60 }
    var alerts: [QuotaAlert] = []

    for window in reading.windows where !window.hasReset(by: now) {
      func add(_ kind: QuotaAlertKind) {
        alerts.append(
          QuotaAlert(
            kind: kind, providerID: reading.providerID, window: window,
            observedAt: reading.observedAt))
      }
      let key = "\(accountKey)/\(window.id)"
      let low = LimitsPresentation.isLow(window)
      var runsOut = false
      if case .runsOut? = window.pace(at: reading.observedAt) { runsOut = true }
      let conditions: Set<QuotaAlertKind> = Set(
        (low ? [.low] : []) + (runsOut ? [.runsOut] : []))

      guard var state = windows[key] else {
        // First sight of an account or window. Whatever is true now is not news.
        windows[key] = WindowState(
          resetsAt: window.resetsAt, announced: conditions,
          wasUsedUp: window.leftPercent <= 0, seenAt: now)
        continue
      }
      if state.wasUsedUp && window.leftPercent > 0 {
        add(.available)
        state.announced = []
      }
      if !LimitHistory.isSameReset(
        state.resetsAt, window.resetsAt, windowMinutes: window.windowMinutes)
      {
        state.announced = []
      }
      // Low already says enough. Skip the forecast when both become true.
      let news = conditions.subtracting(state.announced)
      if news.contains(.low) {
        add(.low)
      } else if news.contains(.runsOut), !state.announced.contains(.low) {
        add(.runsOut)
      }
      state.announced.formUnion(conditions)
      state.resetsAt = window.resetsAt
      state.wasUsedUp = window.leftPercent <= 0
      state.seenAt = now
      windows[key] = state
    }
    return alerts
  }
}

struct QuotaNotifier {
  var post: (_ title: String, _ body: String) -> Void = Self.postNotification

  func announce(_ alert: QuotaAlert, providerName: String, now: Date) {
    let name = "\(providerName) \(LimitsPresentation.shortTitle(alert.window))"
    let left = LimitsPresentation.percent(alert.window)
    let reset = LimitsPresentation.resetText(alert.window, now: now)
    switch alert.kind {
    case .low: post("\(name): \(left) left", reset)
    case .runsOut:
      let pace = LimitsPresentation.paceText(alert.window, observedAt: alert.observedAt, now: now)
      post("\(name) may run out early", pace ?? reset)
    case .available: post("\(name) is available again", "\(left) left")
    }
  }

  /// `swift run` has no bundle ID, and UNUserNotificationCenter crashes without one.
  static var isSupported: Bool { Bundle.main.bundleIdentifier != nil }

  static func requestPermission() async -> Bool {
    guard isSupported else { return false }
    return
      (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]))
      ?? false
  }

  private static func postNotification(title: String, body: String) {
    guard isSupported else { return }
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
  }
}

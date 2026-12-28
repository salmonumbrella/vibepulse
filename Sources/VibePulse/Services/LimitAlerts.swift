import Foundation
import UserNotifications

enum LimitAlertKind: String, CaseIterable {
  case low
  case runsOut
  case available

  var label: String {
    switch self {
    case .low: return "20% or less is left"
    case .runsOut: return "A limit may run out before reset"
    case .available: return "A used-up limit is available again"
    }
  }
}

/// Kept only in memory, one instance per provider. An account change starts a quiet baseline.
struct LimitAlerts {
  private struct State {
    let reset: Date?
    var announced: Set<LimitAlertKind>
    let left: Double
  }

  private var account: String?
  private var lastSeen: Date?
  private var windows: [String: State] = [:]

  mutating func evaluate(
    _ reading: LimitReading, now: Date, enabled: Set<LimitAlertKind>
  ) -> [(LimitAlertKind, LimitWindow)] {
    guard let id = reading.accountID?.trimmingCharacters(in: .whitespacesAndNewlines),
      !id.isEmpty
    else {
      self = LimitAlerts()
      return []
    }
    if id != account {
      self = LimitAlerts()
      account = id
    }
    guard reading.isFresh(at: now), lastSeen.map({ reading.asOf > $0 }) ?? true else { return [] }
    lastSeen = reading.asOf

    var alerts: [(LimitAlertKind, LimitWindow)] = []
    // A provider may give multiple windows the same display name. Don't compare unrelated limits.
    for (name, group) in Dictionary(grouping: reading.windows, by: \.name) {
      guard group.count == 1, let window = group.first else {
        windows[name] = nil
        continue
      }
      let forecast = window.forecast(asOf: reading.asOf, now: now)
      guard forecast != .resetPassed else { continue }
      var active: Set<LimitAlertKind> = []
      if window.leftPercent <= 20 { active.insert(.low) }
      if case .runsOut = forecast { active.insert(.runsOut) }

      let previous = windows[name]
      var announced = previous?.announced ?? active
      if let previous {
        // Spending a banked reset can refill a window before its original deadline.
        // Small corrections to the reported time alone do not start a new window.
        let expired = previous.reset.map { $0 <= reading.asOf } ?? false
        let shifted =
          previous.reset.flatMap { old in
            window.resetsAt.map { $0.timeIntervalSince(old) > 60 }
          } ?? false
        if expired || (shifted && window.leftPercent > previous.left) {
          announced = []
        }
      }
      if previous?.left == 0, window.leftPercent > 0 {
        active.insert(.available)
      }
      let news = active.intersection(enabled).subtracting(announced)
      // Send at most one notification per window on a given refresh.
      if let kind = [LimitAlertKind.available, .low, .runsOut].first(where: news.contains) {
        alerts.append((kind, window))
      }
      windows[name] = State(
        reset: window.resetsAt, announced: announced.union(active),
        left: window.leftPercent)
    }
    return alerts
  }
}

struct LimitNotifier {
  var request: () async -> Bool = {
    guard Bundle.main.bundleIdentifier != nil else { return false }
    return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]))
      ?? false
  }

  var post: (String, String) -> Void = { title, body in
    guard Bundle.main.bundleIdentifier != nil else { return }
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil),
      withCompletionHandler: nil)
  }

  func send(_ kind: LimitAlertKind, window: LimitWindow, provider: String) {
    let name = "\(provider) · \(window.name)"
    let left = LimitText.left(window.leftPercent)
    switch kind {
    case .low: post(name, left)
    case .runsOut: post(name, "\(left) · May run out before reset")
    case .available: post(name, "Available again · \(left)")
    }
  }
}

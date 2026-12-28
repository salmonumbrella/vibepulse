import SwiftUI

enum LimitMenuBarMode: String {
  case spend
  case limit
  case both
}

struct MenuBarLabelView: View {
  @ObservedObject var limits: LimitsModel
  let totalText: String
  var updatePending = false

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: updatePending ? "arrow.down.circle.fill" : "waveform.path.ecg")
        .symbolRenderingMode(.hierarchical)
      if limits.menuBarMode == .spend || limits.enabledProviders.isEmpty {
        Text(totalText)
      } else {
        TimelineView(.everyMinute) { _ in
          Text(limits.menuBarText(spend: totalText, now: Date()))
        }
      }
    }
    .font(.system(size: 12, weight: .semibold, design: .rounded))
    .monospacedDigit()
  }
}

extension LimitsModel {
  func menuBarText(spend: String, now: Date) -> String {
    guard menuBarMode != .spend else { return spend }
    let windows = readings.flatMap { provider, reading -> [LimitWindow] in
      guard menuBarProvider == nil || menuBarProvider == provider,
        errors[provider] == nil, reading.isFresh(at: now)
      else { return [] }
      return reading.windows.filter { ($0.resetsAt ?? .distantFuture) > now }
    }
    guard let left = windows.map(\.leftPercent).min() else { return spend }
    return menuBarMode == .limit ? LimitText.left(left) : "\(spend) · \(LimitText.percent(left))"
  }
}

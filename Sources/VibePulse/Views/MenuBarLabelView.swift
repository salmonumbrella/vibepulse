import SwiftUI

struct MenuBarLabelView: View {
  let totalText: String
  var updatePending = false

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: updatePending ? "arrow.down.circle.fill" : "waveform.path.ecg")
        .symbolRenderingMode(.hierarchical)
      Text(totalText)
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .monospacedDigit()
    }
  }
}

/// Observes limits on its own, because AppModel does not publish their changes.
struct LimitsMenuBarLabel: View {
  @ObservedObject var limits: LimitsModel
  let spend: String
  let updatePending: Bool

  var body: some View {
    MenuBarLabelView(
      totalText: MenuBarText.compose(
        spend: spend, mode: limits.isEnabled ? limits.menuBarMode : .spend,
        readings: limits.readings, providerID: limits.menuBarProviderID, now: Date()),
      updatePending: updatePending)
  }
}

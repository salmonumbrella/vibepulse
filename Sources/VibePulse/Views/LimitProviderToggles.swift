import SwiftUI

struct LimitProviderToggles: View {
  @ObservedObject var limits: LimitsModel

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 20) {
        ForEach(LimitProvider.allCases) { provider in
          Toggle(
            provider.displayName,
            isOn: Binding(
              get: { limits.enabledProviders.contains(provider) },
              set: { limits.setProvider(provider, enabled: $0) }
            )
          )
          .toggleStyle(.checkbox)
        }
      }
      Text(
        "Runs each tool's own command in the background with your existing login. "
          + "Checking uses none of the limit."
      )
      .font(.caption)
      .foregroundColor(.secondary)
      if !limits.enabledProviders.isEmpty {
        Picker("Menu bar", selection: $limits.menuBarMode) {
          Text("Spend").tag(LimitMenuBarMode.spend)
          Text("Limit left").tag(LimitMenuBarMode.limit)
          Text("Both").tag(LimitMenuBarMode.both)
        }
        if limits.menuBarMode != .spend {
          Picker("Limit to show", selection: $limits.menuBarProvider) {
            Text("Tightest").tag(LimitProvider?.none)
            ForEach(LimitProvider.allCases) { provider in
              Text(provider.displayName).tag(Optional(provider))
                .disabled(!limits.enabledProviders.contains(provider))
            }
          }
          Text(
            "Shows spend if the limit is unavailable or over 10 minutes old. "
              + "Choose 5-minute updates to keep it fresh between checks."
          )
          .font(.caption)
          .foregroundColor(.secondary)
        }
      }
      if !limits.enabledProviders.isEmpty {
        Text("Notify me when").font(.callout.weight(.medium))
        ForEach(LimitAlertKind.allCases, id: \.self) { kind in
          Toggle(
            kind.label,
            isOn: Binding(
              get: { limits.alertKinds.contains(kind) },
              set: { enabled in Task { await limits.setAlert(kind, enabled: enabled) } }
            )
          )
          .toggleStyle(.checkbox)
          .disabled(limits.requestingAlerts)
        }
        Text("Alerts require a tool that identifies the account. Restarting may repeat an alert.")
          .font(.caption)
          .foregroundColor(.secondary)
        if limits.alertDenied {
          Text("Allow notifications for the installed VibePulse app in System Settings.")
            .font(.caption).foregroundColor(.red)
        }
      }
      ForEach(LimitProvider.allCases.filter { limits.errors[$0] != nil }) { provider in
        Text("\(provider.displayName): \(limits.errors[provider] ?? "")")
          .font(.caption)
          .foregroundColor(.red)
      }
    }
  }
}

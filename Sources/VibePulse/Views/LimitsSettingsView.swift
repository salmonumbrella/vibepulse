import SwiftUI

struct LimitsSettingsView: View {
  @ObservedObject var limits: LimitsModel

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Subscription Limits").font(.headline)
      Toggle("Show how much of each subscription is left", isOn: $limits.isEnabled)
      if limits.isEnabled {
        Text("VibePulse asks the tools you already use. It never reads their logins.")
          .font(.caption).foregroundColor(.secondary)
        Picker("Menu bar", selection: $limits.menuBarMode) {
          ForEach(MenuBarMode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        if limits.menuBarMode != .spend {
          Picker("Limit to show", selection: $limits.menuBarProviderID) {
            Text("Tightest").tag(String?.none)
            ForEach(limits.checkedProviders) { Text($0.displayName).tag(Optional($0.id)) }
          }
        }
        Text("Notify me when").font(.callout)
        ForEach(QuotaAlertKind.allCases) { kind in
          Toggle(
            kind.title,
            isOn: Binding(
              get: { limits.alertKinds.contains(kind) },
              set: { on in Task { await limits.setAlert(kind, enabled: on) } }))
        }
        if let error = limits.alertError {
          Text(error).font(.caption).foregroundColor(.red)
        }
        ForEach(limits.providers) { provider in
          providerRow(provider)
          Text(summary(for: provider)).font(.caption).foregroundColor(.secondary)
        }
      }
    }
    .toggleStyle(.checkbox)
  }

  private func summary(for provider: LimitProvider) -> String {
    if limits.uncheckedProviderIDs.contains(provider.id) { return "Off" }
    if let failure = limits.failures[provider.id] {
      return failure.message.prefix(1).uppercased() + failure.message.dropFirst()
    }
    guard let reading = limits.readings.first(where: { $0.providerID == provider.id }) else {
      return "Not read yet"
    }
    guard !reading.windows.isEmpty else { return "No limits reported" }
    return reading.windows
      .map { window in
        let length = window.windowMinutes.map { $0 < 1440 ? "\($0 / 60)h" : "\($0 / 1440)d" }
        let name = [window.title, length].compactMap { $0 }.joined(separator: " ")
        return "\(name): \(Int(window.leftPercent.rounded(.down)))% left"
      }
      .joined(separator: ", ")
  }

  private func providerRow(_ provider: LimitProvider) -> some View {
    Toggle(
      provider.displayName,
      isOn: Binding(
        get: { !limits.uncheckedProviderIDs.contains(provider.id) },
        set: { limits.setProvider(provider.id, checked: $0) }))
  }
}

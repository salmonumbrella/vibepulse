import AppKit
import SwiftUI

struct LimitsSettingsView: View {
  @ObservedObject var limits: LimitsModel

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Subscription Limits").font(.headline)
      Toggle("Show how much of each subscription is left", isOn: $limits.isEnabled)
      if limits.isEnabled {
        Text(
          """
          VibePulse asks the tools you already use. It never reads their logins.
          The rest need an API key, which stays in your keychain.
          """
        )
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
        if let error = limits.keyError {
          Text(error).font(.caption).foregroundColor(.red)
        }
        ForEach(limits.providers) { provider in
          providerRow(provider)
          if provider.keyServer != nil, !limits.uncheckedProviderIDs.contains(provider.id) {
            KeyField(limits: limits, provider: provider).padding(.leading, 20)
          }
          if provider.folderVariable != nil, !limits.uncheckedProviderIDs.contains(provider.id) {
            accounts(provider).padding(.leading, 20)
          }
          Text(summary(for: provider)).font(.caption).foregroundColor(.secondary)
        }
      }
    }
    .toggleStyle(.checkbox)
  }

  @ViewBuilder
  private func accounts(_ provider: LimitProvider) -> some View {
    let folders = limits.folders[provider.id] ?? []
    ForEach(folders, id: \.self) { folder in
      HStack {
        Text((folder as NSString).abbreviatingWithTildeInPath).font(.caption)
        Button("Remove") { limits.removeFolder(folder, for: provider.id) }
          .buttonStyle(.borderless).font(.caption)
      }
    }
    if !folders.isEmpty {
      let keys = limits.accountOrder[provider.id] ?? []
      ForEach(Array(keys.enumerated()), id: \.element) { index, key in
        TextField(
          "Account \(index + 1)",
          text: Binding(
            get: { limits.nicknames[key] ?? "" }, set: { limits.setNickname($0, for: key) })
        )
        .textFieldStyle(.roundedBorder).frame(width: 200)
      }
    }
    Button("Add another \(provider.displayName) folder…") { chooseFolder(for: provider) }
      .font(.caption)
  }

  private func chooseFolder(for provider: LimitProvider) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.showsHiddenFiles = true
    panel.message = "Choose the folder of another \(provider.displayName) account."
    if panel.runModal() == .OK, let url = panel.url {
      limits.addFolder(url.path, for: provider.id)
    }
  }

  private func summary(for provider: LimitProvider) -> String {
    if limits.uncheckedProviderIDs.contains(provider.id) { return "Off" }
    if provider.keyServer != nil, !limits.keyedProviderIDs.contains(provider.id) {
      return "Needs an API key"
    }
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

private struct KeyField: View {
  @ObservedObject var limits: LimitsModel
  let provider: LimitProvider
  @State private var key = ""

  var body: some View {
    HStack {
      if limits.keyedProviderIDs.contains(provider.id) {
        Text("API key saved").font(.caption)
        Button("Remove") { limits.setKey("", for: provider) }
          .buttonStyle(.borderless).font(.caption)
      } else {
        SecureField("API key", text: $key).textFieldStyle(.roundedBorder).frame(width: 200)
        Button("Save") {
          limits.setKey(key, for: provider)
          key = ""
        }
        .disabled(key.isEmpty)
      }
    }
  }
}

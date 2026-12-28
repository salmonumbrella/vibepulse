import Foundation

/// A tool configuration, not a login. The default uses the tool's inherited environment.
struct LimitAccount: Hashable, Identifiable, Sendable {
  let provider: LimitProvider
  let folder: String?

  var id: Self { self }
  var preferenceKey: String { provider.rawValue + ":" + (folder ?? "") }

  var environment: [String: String] {
    guard let folder, let variable = provider.folderVariable else { return [:] }
    return [variable: folder]
  }
}

extension LimitProvider {
  var primary: LimitAccount { LimitAccount(provider: self, folder: nil) }

  var folderVariable: String? {
    switch self {
    case .codex: return "CODEX_HOME"
    case .claude: return "CLAUDE_CONFIG_DIR"
    case .antigravity: return nil
    }
  }
}

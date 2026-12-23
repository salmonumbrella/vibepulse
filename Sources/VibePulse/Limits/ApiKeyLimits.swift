import Foundation

/// Providers that publish limits to an API key you give VibePulse.
extension LimitProvider {
  /// https://openrouter.ai/docs/api-reference/limits
  static let openRouter = apiKey(
    id: "openrouter", displayName: "OpenRouter", server: "https://openrouter.ai",
    path: "api/v1/key", parse: OpenRouterLimits.parse)

  static let zai = apiKey(
    id: "zai", displayName: "z.ai", server: "https://api.z.ai",
    path: "api/monitor/usage/quota/limit", parse: ZaiLimits.parse)

  private static func apiKey(
    id: String, displayName: String, server: String, path: String,
    parse: @escaping @Sendable (Data) throws -> [LimitWindow]
  ) -> LimitProvider {
    LimitProvider(id: id, displayName: displayName, keyServer: server) { request in
      results(for: id) {
        guard let key = request.apiKey, let url = URL(string: "\(server)/\(path)") else {
          throw LimitFailure.signedOut
        }
        let windows = try parse(LimitHTTP.get(url, key: key))
        // The key stands in for an account. Only its salted hash is ever saved.
        return (key, LimitReading(providerID: id, observedAt: request.now, windows: windows))
      }
    }
  }
}

enum OpenRouterLimits {
  /// The cap set on this key, not the account's balance. A key without a cap has no windows.
  @Sendable static func parse(_ data: Data) throws -> [LimitWindow] {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let key = json["data"] as? [String: Any]
    else { throw LimitFailure.failed }
    guard let limit = LimitJSON.number(key["limit"]), limit > 0,
      let left = LimitJSON.number(key["limit_remaining"])
    else { return [] }
    let minutes = ["daily": 1440, "weekly": 10_080][LimitJSON.text(key["limit_reset"]) ?? ""]
    return [
      LimitWindow(
        id: "key", title: "Key", usedPercent: min(100, max(0, (limit - left) / limit * 100)),
        windowMinutes: minutes, resetsAt: nil)
    ]
  }
}

enum ZaiLimits {
  @Sendable static func parse(_ data: Data) throws -> [LimitWindow] {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let limits = (json["data"] as? [String: Any])?["limits"] as? [[String: Any]]
    else { throw LimitFailure.failed }
    return limits.compactMap { limit in
      guard let type = LimitJSON.text(limit["type"]),
        let used = LimitJSON.number(limit["percentage"])
      else { return nil }
      let unit = LimitJSON.number(limit["unit"]).flatMap { Int(exactly: $0) } ?? 0
      let number = LimitJSON.number(limit["number"]).flatMap { Int(exactly: $0) } ?? 0
      // TIME_LIMIT counts tool calls, and its unit does not describe the window.
      let isTools = type == "TIME_LIMIT"
      let minutes = [1: 1440, 3: 60, 5: 1, 6: 10_080][unit]
        .flatMap { (1...366).contains(number) && !isTools ? $0 * number : nil }
      return LimitWindow(
        id: "\(type.lowercased())/\(unit)/\(number)", title: isTools ? "Tools" : nil,
        usedPercent: max(0, used), windowMinutes: minutes,
        resetsAt: LimitJSON.number(limit["nextResetTime"])
          .map { Date(timeIntervalSince1970: $0 / 1000) })
    }
  }
}

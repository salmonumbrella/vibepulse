import Foundation

/// An outage the provider has announced on its status page.
struct ProviderStatus: Equatable, Sendable {
  enum Level: String, Sendable {
    case minor, major, critical, maintenance
  }
  let level: Level
  let detail: String?

  var title: String {
    switch level {
    case .minor: return "Partial outage"
    case .major: return "Major outage"
    case .critical: return "Critical outage"
    case .maintenance: return "Maintenance"
    }
  }

  /// Statuspage's `/api/v2/status.json`. "none" and levels we do not know get no badge.
  static func parse(_ data: Data) -> ProviderStatus? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let status = json["status"] as? [String: Any],
      let level = LimitJSON.text(status["indicator"]).flatMap(Level.init)
    else { return nil }
    return ProviderStatus(level: level, detail: LimitJSON.text(status["description"]))
  }

  /// Nil when the page cannot be read. That is not worth a message of its own.
  @Sendable static func load(_ page: URL) async -> ProviderStatus? {
    let request = URLRequest(
      url: page.appendingPathComponent("api/v2/status.json"),
      cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
    guard let (data, response) = try? await URLSession.shared.data(for: request),
      (response as? HTTPURLResponse)?.statusCode == 200
    else { return nil }
    return parse(data)
  }
}

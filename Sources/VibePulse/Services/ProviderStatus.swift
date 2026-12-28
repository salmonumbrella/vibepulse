import Foundation

extension LimitProvider {
  var statusPage: URL? {
    switch self {
    case .claude: return URL(string: "https://status.claude.com")
    case .codex: return URL(string: "https://status.openai.com")
    case .antigravity: return nil
    }
  }
}

/// The overall public service status, independent of individual accounts and limits.
enum ProviderStatus: String, Decodable, Sendable {
  case minor
  case major
  case critical
  case maintenance

  var title: String {
    switch self {
    case .minor: return "Partial outage"
    case .major: return "Major outage"
    case .critical: return "Critical outage"
    case .maintenance: return "Maintenance"
    }
  }

  static func parse(_ data: Data) -> ProviderStatus? {
    struct Report: Decodable {
      struct Status: Decodable {
        let indicator: ProviderStatus
      }
      let status: Status
    }
    // "none", unknown statuses and malformed responses all mean no badge.
    return try? JSONDecoder().decode(Report.self, from: data).status.indicator
  }

  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForResource = 10
    return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
  }()

  static func load(_ page: URL) async -> ProviderStatus? {
    let url = page.appendingPathComponent("api/v2/status.json")
    guard let (data, response) = try? await session.data(from: url),
      (response as? HTTPURLResponse)?.statusCode == 200
    else { return nil }
    return parse(data)
  }

  private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }
}

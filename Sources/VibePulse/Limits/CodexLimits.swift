import Foundation

/// Asks Codex's own app server, which publishes a method for this. VibePulse never reads
/// Codex's login, and no thread or turn is started.
/// https://developers.openai.com/codex/app-server
enum CodexLimits {
  static func read(
    executable: URL, environment: [String: String], now: Date, timeout: TimeInterval = 30
  ) throws -> (identity: String?, reading: LimitReading) {
    let session = try LineSession(
      executable: executable, arguments: ["app-server"], environment: environment,
      timeout: timeout)
    defer { session.close() }
    var lastID = 0

    func request(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
      lastID += 1
      try session.send(["id": lastID, "method": method, "params": params])
      while true {
        let message = try session.receive()
        // Notifications have no ID, and requests from the server carry a method.
        guard message["id"] as? Int == lastID, message["method"] == nil else { continue }
        guard let result = message["result"] as? [String: Any] else { throw LimitFailure.failed }
        return result
      }
    }

    _ = try request(
      "initialize",
      ["clientInfo": ["name": "vibepulse", "title": "VibePulse", "version": AppInfo.version]])
    try session.send(["method": "initialized"])
    let account = try request("account/read", ["refreshToken": false])["account"]
    guard let account = account as? [String: Any] else { throw LimitFailure.signedOut }
    // An API key has no plan, so it has no plan limits.
    guard account["type"] as? String == "chatgpt" else { throw LimitFailure.unsupported }
    return try parse(
      account: account, limits: request("account/rateLimits/read", [:]), now: now)
  }

  static func parse(
    account: [String: Any], limits: [String: Any], now: Date
  ) throws -> (identity: String?, reading: LimitReading) {
    let main = limits["rateLimits"] as? [String: Any] ?? [:]
    let mainID = LimitJSON.text(main["limitId"]) ?? "codex"
    var pools = limits["rateLimitsByLimitId"] as? [String: Any] ?? [:]
    pools[mainID] = pools[mainID] ?? main
    // The main limit first, then limits for single models.
    let order = pools.keys.sorted { ($0 == mainID ? 0 : 1, $0) < ($1 == mainID ? 0 : 1, $1) }

    let windows = order.flatMap { id -> [LimitWindow] in
      guard let pool = pools[id] as? [String: Any] else { return [] }
      let title = id == mainID ? nil : LimitJSON.text(pool["limitName"]) ?? id
      return ["primary", "secondary"].compactMap { slot in
        guard let window = pool[slot] as? [String: Any],
          let used = LimitJSON.number(window["usedPercent"])
        else { return nil }
        return LimitWindow(
          id: "\(id)/\(slot)", title: title, usedPercent: max(0, used),
          windowMinutes: LimitJSON.number(window["windowDurationMins"]).flatMap(Int.init(exactly:)),
          resetsAt: LimitJSON.number(window["resetsAt"]).map(Date.init(timeIntervalSince1970:)))
      }
    }
    // The account ID also tells two workspaces under one email apart.
    let identity = LimitJSON.text(limits["accountId"]) ?? LimitJSON.text(account["email"])
    let extras = extras(main: main, limits: limits, account: account)
    return (
      identity,
      LimitReading(providerID: "codex", observedAt: now, windows: windows, extras: extras)
    )
  }

  private static func extras(
    main: [String: Any], limits: [String: Any], account: [String: Any]
  ) -> LimitExtras? {
    var extras = LimitExtras()
    extras.plan = (LimitJSON.text(main["planType"]) ?? LimitJSON.text(account["planType"]))
      .flatMap { $0 == "unknown" ? nil : $0.capitalized }
    // The balance is text, and is missing when Codex does not know it.
    if let credits = main["credits"] as? [String: Any], credits["unlimited"] as? Bool != true {
      extras.creditsLeft = LimitJSON.text(credits["balance"]).flatMap(Double.init)
        .flatMap { $0.isFinite ? $0 : nil }
    }
    if let resets = limits["rateLimitResetCredits"] as? [String: Any] {
      extras.bankedResets = LimitJSON.number(resets["availableCount"])
        .flatMap { Int(exactly: $0) }
    }
    return extras.isEmpty ? nil : extras
  }
}

extension LimitProvider {
  static let codex = LimitProvider(
    id: "codex", displayName: "Codex", folderVariable: "CODEX_HOME",
    statusPage: URL(string: "https://status.openai.com")
  ) { request in
    results(for: "codex") {
      try CodexLimits.read(
        executable: ToolLocator.find("codex"),
        environment: ToolLocator.environment("CODEX_HOME", folder: request.folder),
        now: request.now)
    }
  }
}

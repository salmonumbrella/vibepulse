import Foundation

/// Asks Claude Code for `/usage`, which it answers itself without calling a model.
/// VibePulse never reads Claude's login.
enum ClaudeLimits {
  typealias Runner = (_ arguments: [String]) throws -> ProcessOutput

  static func read(now: Date, run: Runner) throws -> (identity: String?, reading: LimitReading) {
    let account = try status(run)
    let output = try run([
      "-p", "/usage", "--output-format", "json",
      // Skip hooks, plugins and MCP servers, and leave no session for agentsview to count.
      "--safe-mode", "--no-session-persistence",
    ])
    guard output.status == 0 else {
      let error = String(decoding: output.stderr, as: UTF8.self)
      throw error.contains("unknown option") ? LimitFailure.unsupported : .failed
    }
    let windows = try parse(output.stdout, now: now)
    // The report names no account. Make sure it did not change while we asked.
    guard try status(run) == account else { throw LimitFailure.failed }
    return (
      account.identity,
      LimitReading(
        providerID: "claude", observedAt: now, windows: windows,
        extras: account.plan.map { LimitExtras(plan: $0.capitalized) })
    )
  }

  struct Account: Equatable {
    let identity: String
    let plan: String?
  }

  static func status(_ run: Runner) throws -> Account {
    let output = try run(["auth", "status", "--json"])
    guard let status = try? JSONSerialization.jsonObject(with: output.stdout) as? [String: Any]
    else { throw LimitFailure.failed }
    guard status["loggedIn"] as? Bool == true else { throw LimitFailure.signedOut }
    // Without an email this is an API key or a cloud provider, which has no plan limits.
    guard let email = LimitJSON.text(status["email"]) else { throw LimitFailure.unsupported }
    let organization = LimitJSON.text(status["orgId"]) ?? ""
    return Account(
      identity: "\(email.lowercased())\u{0}\(organization)",
      plan: LimitJSON.text(status["subscriptionType"]))
  }

  static func parse(_ data: Data, now: Date) throws -> [LimitWindow] {
    guard let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      report["is_error"] as? Bool == false, let text = report["result"] as? String
    else { throw LimitFailure.failed }
    // A turn means this version sent "/usage" to a model. Never do that on a timer.
    guard report["num_turns"] as? Int == 0 else { throw LimitFailure.unsupported }

    let windows = text.split(whereSeparator: \.isNewline)
      .compactMap { window(String($0), now: now) }
    // The wording belongs to Claude Code and can change. Say so instead of guessing.
    guard !windows.isEmpty else { throw LimitFailure.unsupported }
    return windows
  }

  /// "Current week (all models): 61% used · resets Nov 22 at 4am (America/New_York)"
  private static func window(_ line: String, now: Date) -> LimitWindow? {
    let pattern = #/^\s*Current (session|week)(?: \((.+?)\))?: (\d+(?:\.\d+)?)% used(.*)$/#
    guard let match = try? pattern.wholeMatch(in: line), let used = Double(match.3) else {
      return nil
    }
    let isSession = match.1 == "session"
    let scope = match.2.map(String.init).flatMap { $0 == "all models" ? nil : $0 }
    let base = isSession ? "session" : "week"
    return LimitWindow(
      id: scope.map { "\(base)/\($0.lowercased())" } ?? base, title: scope, usedPercent: used,
      windowMinutes: isSession ? 300 : 10_080, resetsAt: reset(String(match.4), now: now))
  }

  static func reset(_ text: String, now: Date) -> Date? {
    let pattern = #/resets ([A-Z][a-z]{2}) (\d{1,2}) at (\d{1,2})(?::(\d{2}))?(am|pm) \((.+)\)/#
    guard let match = try? pattern.firstMatch(in: text),
      let zone = TimeZone(identifier: String(match.6)),
      let month = months.firstIndex(of: String(match.1)),
      let day = Int(match.2), let hour = Int(match.3), (1...12).contains(hour)
    else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    var parts = DateComponents(
      month: month + 1, day: day, hour: hour % 12 + (match.5 == "pm" ? 12 : 0),
      minute: match.4.flatMap { Int($0) } ?? 0)
    // There is no year, so take the one that puts the reset closest to now.
    let year = calendar.component(.year, from: now)
    return [year - 1, year, year + 1]
      .compactMap { candidate -> Date? in
        parts.year = candidate
        return calendar.date(from: parts)
      }
      .min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
  }

  private static let months = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
  ]
}

extension LimitProvider {
  static let claude = LimitProvider(
    id: "claude", displayName: "Claude", folderVariable: "CLAUDE_CONFIG_DIR",
    statusPage: URL(string: "https://status.claude.com")
  ) { request in
    results(for: "claude") {
      let executable = try ToolLocator.find("claude")
      return try ClaudeLimits.read(now: request.now) { arguments in
        let output = try ProcessRunner.run(
          executable: executable, arguments: arguments,
          environment: ToolLocator.environment("CLAUDE_CONFIG_DIR", folder: request.folder),
          workingDirectory: FileManager.default.homeDirectoryForCurrentUser,
          deadline: 45, outputLimit: 1024 * 1024)
        if output.timedOut { throw LimitFailure.timedOut }
        return output
      }
    }
  }
}

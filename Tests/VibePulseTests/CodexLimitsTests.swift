import XCTest

@testable import VibePulse

final class CodexLimitsTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  func testReadsLimitsFromTheAppServer() throws {
    // Mixes in a notification and noise, as a real server may.
    let result = try read(
      #"""
      read a; echo '{"id":1,"result":{}}'
      read b; read c
      echo 'not json'
      echo '{"method":"account/updated","params":{}}'
      echo '{"id":2,"result":{"account":{"type":"chatgpt","email":"me@example.com"}}}'
      read d
      echo '{"id":3,"result":{"accountId":"acct","rateLimits":{"limitId":"codex","primary":
      {"usedPercent":28,"windowDurationMins":300,"resetsAt":1800007200}}}}' | tr -d '\n'
      echo
      """#)
    XCTAssertEqual(result.identity, "acct")
    XCTAssertEqual(
      result.reading.windows,
      [
        LimitWindow(
          id: "codex/primary", title: nil, usedPercent: 28, windowMinutes: 300,
          resetsAt: now.addingTimeInterval(7200))
      ])
  }

  func testFailuresSayWhatWentWrong() {
    func failure(_ script: String, timeout: TimeInterval = 5) -> LimitFailure? {
      do {
        _ = try read(script, timeout: timeout)
        return nil
      } catch { return error as? LimitFailure }
    }
    let start = "read a; echo '{\"id\":1,\"result\":{}}'; read b; read c; "
    XCTAssertEqual(failure(start + "echo '{\"id\":2,\"result\":{\"account\":null}}'"), .signedOut)
    XCTAssertEqual(
      failure(start + "echo '{\"id\":2,\"result\":{\"account\":{\"type\":\"apiKey\"}}}'"),
      .unsupported)
    XCTAssertEqual(failure(start + "echo '{\"id\":2,\"error\":{\"message\":\"x\"}}'"), .failed)
    XCTAssertEqual(failure("sleep 20", timeout: 0.3), .timedOut)
  }

  func testMainLimitComesFirstAndUnknownUsageIsNotZero() throws {
    let limits: [String: Any] = [
      "rateLimits": ["limitId": "codex", "primary": ["usedPercent": 10]],
      "rateLimitsByLimitId": [
        "alpha": [
          "limitName": "Spark", "primary": ["usedPercent": 5], "secondary": ["resetsAt": 1],
        ],
        "codex": ["primary": ["usedPercent": 10], "secondary": NSNull()],
      ],
    ]
    let result = try CodexLimits.parse(account: ["email": "a@b.c"], limits: limits, now: now)
    XCTAssertEqual(result.identity, "a@b.c")
    XCTAssertEqual(result.reading.windows.map(\.id), ["codex/primary", "alpha/primary"])
    XCTAssertEqual(result.reading.windows.map(\.title), [nil, "Spark"])
  }

  func testMissingToolIsNotInstalled() {
    XCTAssertThrowsError(
      try ToolLocator.find("codex", searchPaths: ["/a"], isExecutable: { _ in false })
    ) { XCTAssertEqual($0 as? LimitFailure, .notInstalled) }
  }

  private func read(
    _ script: String, timeout: TimeInterval = 5
  ) throws -> (identity: String?, reading: LimitReading) {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("codex-\(UUID().uuidString)")
    try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    defer { try? FileManager.default.removeItem(at: url) }
    return try CodexLimits.read(
      executable: url, environment: ["PATH": "/usr/bin:/bin"], now: now, timeout: timeout)
  }
}

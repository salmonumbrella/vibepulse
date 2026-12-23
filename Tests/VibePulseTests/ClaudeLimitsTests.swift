import XCTest

@testable import VibePulse

final class ClaudeLimitsTests: XCTestCase {
  private let now = ISO8601DateFormatter().date(from: "2026-11-20T12:00:00Z")!
  private let account = #"{"loggedIn":true,"email":"Me@Example.com","orgId":"org"}"#

  func testReadsEveryWindow() throws {
    var calls: [[String]] = []
    let report = """
      You are using your plan

      Current session: 12% used · resets Nov 20 at 4:59pm (UTC)
      Current week (all models): 68% used · day 1 of 7 · resets Nov 22 at 4am (America/New_York)
      Current week (Fable): 100% used
      """
    let result = try ClaudeLimits.read(now: now) { arguments in
      calls.append(arguments)
      return output(arguments.first == "auth" ? account : try json(report))
    }
    XCTAssertEqual(result.identity, "me@example.com\u{0}org")
    XCTAssertEqual(result.reading.windows.map(\.id), ["session", "week", "week/fable"])
    XCTAssertEqual(result.reading.windows.map(\.usedPercent), [12, 68, 100])
    XCTAssertEqual(result.reading.windows.map(\.title), [nil, nil, "Fable"])
    let format = ISO8601DateFormatter()
    XCTAssertEqual(
      result.reading.windows.map { $0.resetsAt.map(format.string(from:)) },
      ["2026-11-20T16:59:00Z", "2026-11-22T09:00:00Z", nil])
    XCTAssertEqual(calls.count, 3)
    XCTAssertTrue(calls[1].contains("--safe-mode"))
    XCTAssertTrue(calls[1].contains("--no-session-persistence"))
  }

  func testAModelTurnStopsFutureReads() throws {
    let report = try json("Current session: 12% used", turns: 1)
    XCTAssertEqual(
      failure { try ClaudeLimits.parse(Data(report.utf8), now: self.now) }, .unsupported)
  }

  func testChangedWordingIsNotGuessed() throws {
    let report = try json("Session usage is at twelve percent")
    XCTAssertEqual(
      failure { try ClaudeLimits.parse(Data(report.utf8), now: self.now) }, .unsupported)
  }

  func testAccountChecks() {
    XCTAssertEqual(
      failure { try ClaudeLimits.status { _ in self.output(#"{"loggedIn":false}"#) } }, .signedOut)
    XCTAssertEqual(
      failure { try ClaudeLimits.status { _ in self.output(#"{"loggedIn":true}"#) } },
      .unsupported)
    var emails = ["a", "b"]
    XCTAssertEqual(
      failure {
        try ClaudeLimits.read(now: self.now) { arguments in
          guard arguments.first == "auth" else {
            return self.output(try self.json("Current session: 1% used"))
          }
          return self.output(#"{"loggedIn":true,"email":"\#(emails.removeFirst())"}"#)
        }
      }, .failed)
  }

  func testResetPicksTheNearestYear() {
    let newYear = ISO8601DateFormatter().date(from: "2026-12-30T00:00:00Z")!
    XCTAssertEqual(
      ClaudeLimits.reset("resets Jan 2 at 12am (UTC)", now: newYear),
      ISO8601DateFormatter().date(from: "2027-01-02T00:00:00Z"))
  }

  private func failure<T>(_ body: () throws -> T) -> LimitFailure? {
    do { _ = try body() } catch { return error as? LimitFailure }
    return nil
  }

  private func output(_ text: String) -> ProcessOutput {
    ProcessOutput(stdout: Data(text.utf8), stderr: Data(), status: 0)
  }

  private func json(_ result: String, turns: Int = 0) throws -> String {
    let report: [String: Any] = ["is_error": false, "num_turns": turns, "result": result]
    return String(decoding: try JSONSerialization.data(withJSONObject: report), as: UTF8.self)
  }
}

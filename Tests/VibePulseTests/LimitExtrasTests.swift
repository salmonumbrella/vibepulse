import XCTest

@testable import VibePulse

final class LimitExtrasTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  func testReadsCodexPlanCreditsAndBankedResets() throws {
    let extras = try codex(
      ["planType": "plus", "credits": ["balance": "0", "unlimited": false]],
      resets: ["availableCount": 2])
    XCTAssertEqual(extras, LimitExtras(plan: "Plus", creditsLeft: 0, bankedResets: 2))
  }

  func testMissingBalanceIsNotZero() throws {
    XCTAssertNil(try codex(["planType": "unknown", "credits": ["balance": NSNull()]]))
    XCTAssertNil(try codex(["credits": ["balance": "0", "unlimited": true]]))
  }

  func testZeroBalanceIsShown() {
    XCTAssertEqual(LimitsPresentation.extrasText(LimitExtras(creditsLeft: 0)), "0 credits")
  }

  func testPaceProjectsTheAverageSpeed() {
    // Halfway through a five-hour window.
    XCTAssertEqual(pace(used: 75, resetIn: 9000), .runsOut(now.addingTimeInterval(3000)))
    XCTAssertEqual(pace(used: 50, resetIn: 9000), .lastsUntilReset)
    XCTAssertEqual(pace(used: 20, resetIn: 9000), .lastsUntilReset)
  }

  func testPaceStaysQuietWithoutEnoughToGoOn() {
    XCTAssertNil(pace(used: 10, resetIn: 17_900))
    XCTAssertNil(pace(used: 0, resetIn: 9000))
    XCTAssertNil(pace(used: 100, resetIn: 9000))
    XCTAssertNil(pace(used: 50, resetIn: 20_000))
    XCTAssertNil(pace(used: 50, resetIn: -60))
  }

  private func pace(used: Double, resetIn: TimeInterval) -> LimitPace? {
    LimitWindow(
      id: "w", title: nil, usedPercent: used, windowMinutes: 300,
      resetsAt: now.addingTimeInterval(resetIn)
    ).pace(at: now)
  }

  private func codex(_ main: [String: Any], resets: [String: Any]? = nil) throws -> LimitExtras? {
    var limits: [String: Any] = ["rateLimits": main]
    limits["rateLimitResetCredits"] = resets
    return try CodexLimits.parse(account: [:], limits: limits, now: now).reading.extras
  }
}

import XCTest

@testable import VibePulse

final class QuotaAlertTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  func testLowIsAnnouncedOncePerWindowEvenAfterARelaunch() throws {
    var evaluator = QuotaAlertEvaluator()
    XCTAssertEqual(kinds(&evaluator, used: 50), [])
    XCTAssertEqual(kinds(&evaluator, used: 85), [.low])
    var relaunched = try JSONDecoder().decode(
      QuotaAlertEvaluator.self, from: JSONEncoder().encode(evaluator))
    XCTAssertEqual(kinds(&relaunched, used: 90), [])
    XCTAssertEqual(kinds(&relaunched, used: 90, reset: 36_000), [.low])
  }

  func testFirstSightOfAnAccountIsQuiet() {
    var evaluator = QuotaAlertEvaluator()
    XCTAssertEqual(kinds(&evaluator, used: 95), [])
    XCTAssertEqual(kinds(&evaluator, used: 96), [])
    XCTAssertEqual(kinds(&evaluator, used: 95, account: "other"), [])
  }

  func testAvailableAgainAfterBeingUsedUp() {
    var evaluator = QuotaAlertEvaluator()
    XCTAssertEqual(kinds(&evaluator, used: 100), [])
    XCTAssertEqual(kinds(&evaluator, used: 2, reset: 36_000), [.available])
    XCTAssertEqual(kinds(&evaluator, used: 3, reset: 36_000), [])
  }

  func testForecastOnlyCountsBeforeTheReset() {
    var evaluator = QuotaAlertEvaluator()
    // Halfway through the window, so half used is an even pace.
    XCTAssertEqual(kinds(&evaluator, used: 10, reset: 9000), [])
    XCTAssertEqual(kinds(&evaluator, used: 40, reset: 9000), [])
    XCTAssertEqual(kinds(&evaluator, used: 60, reset: 9000), [.runsOut])
    XCTAssertEqual(kinds(&evaluator, used: 70, reset: 9000), [])
  }

  func testStaleAndUnidentifiedReadingsAreIgnored() {
    var evaluator = QuotaAlertEvaluator()
    XCTAssertEqual(kinds(&evaluator, used: 10), [])
    XCTAssertEqual(kinds(&evaluator, used: 99, stale: true), [])
    XCTAssertEqual(kinds(&evaluator, used: 99, account: nil), [])
  }

  private func kinds(
    _ evaluator: inout QuotaAlertEvaluator, used: Double, reset: TimeInterval = 18_000,
    account: String? = "k", stale: Bool = false
  ) -> [QuotaAlertKind] {
    let window = LimitWindow(
      id: "w", title: nil, usedPercent: used, windowMinutes: 300,
      resetsAt: now.addingTimeInterval(reset))
    let reading = LimitReading(
      providerID: "codex", observedAt: now, windows: [window], accountKey: account, isStale: stale)
    return evaluator.evaluate(reading, now: now).map(\.kind)
  }
}

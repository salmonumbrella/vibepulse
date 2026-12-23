import XCTest

@testable import VibePulse

final class PastLimitWindowsTests: XCTestCase {
  private let utc = TimeZone(identifier: "UTC")!
  private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  func testUsesEachDayOnceAndMarksUnseenEndings() {
    let first = date("2027-01-08T09:00:00Z")
    let second = date("2027-01-15T09:00:00Z")
    let samples = [
      sample("2027-01-03T00:00:00Z", 30, reset: first),
      sample("2027-01-08T08:00:00Z", 80, reset: first),
      sample("2027-01-09T00:00:00Z", 15, reset: second),
      sample("2027-01-11T00:00:00Z", 40, reset: second),
    ]
    // Resets are at 09:00, so January 8 belongs to the second week.
    let spend = ["2027-01-01": 1.0, "2027-01-07": 2, "2027-01-08": 4, "2027-01-15": 8]
    let past = PastLimitWindows.build(
      samples: samples, dailySpend: spend, timeZone: utc, now: date("2027-01-16T00:00:00Z"))
    XCTAssertEqual(past.map(\.usedPercent), [40, 80])
    XCTAssertEqual(past.map(\.isComplete), [false, true])
    XCTAssertEqual(past.map(\.spend), [4, 3])
  }

  func testCurrentWindowIsNotPast() {
    let reset = date("2027-01-15T09:00:00Z")
    let past = PastLimitWindows.build(
      samples: [sample("2027-01-09T00:00:00Z", 15, reset: reset)], dailySpend: nil,
      timeZone: utc, now: date("2027-01-10T00:00:00Z"))
    XCTAssertTrue(past.isEmpty)
  }

  private func sample(_ at: String, _ used: Double, reset: Date) -> QuotaSample {
    QuotaSample(
      accountKey: "k", providerID: "p", windowID: "w", windowMinutes: 10_080, resetsAt: reset,
      usedPercent: used, recordedAt: date(at))
  }
}

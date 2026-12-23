import XCTest

@testable import VibePulse

final class LimitsPresentationTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  func testTightestProviderComesFirstAndExpiredWindowsDoNotCount() {
    let readings = [
      reading("a", [window(used: 30)]),
      reading("b", [window(used: 10), window(used: 92)]),
      reading("c", [window(used: 100, resetIn: -60), window(used: 5)]),
    ]
    XCTAssertEqual(
      LimitsPresentation.tightestFirst(readings, now: now).map(\.providerID), ["b", "a", "c"])
  }

  func testPercentRoundsDown() {
    XCTAssertEqual(LimitsPresentation.percent(window(used: 99.4)), "0%")
    XCTAssertEqual(LimitsPresentation.percent(window(used: 130)), "0%")
    XCTAssertTrue(LimitsPresentation.isLow(window(used: 80)))
    XCTAssertFalse(LimitsPresentation.isLow(window(used: 79)))
  }

  func testCountdown() {
    func text(_ seconds: TimeInterval) -> String {
      LimitsPresentation.resetText(window(used: 0, resetIn: seconds), now: now)
    }
    XCTAssertEqual(text(38 * 60), "resets in 38m")
    XCTAssertEqual(text(134 * 60), "resets in 2h 14m")
    XCTAssertEqual(text(0), "reset passed")
    XCTAssertEqual(LimitsPresentation.resetText(window(used: 0), now: now), "")
  }

  private func reading(_ id: String, _ windows: [LimitWindow]) -> LimitReading {
    LimitReading(providerID: id, observedAt: now, windows: windows)
  }

  private func window(used: Double, resetIn: TimeInterval? = nil) -> LimitWindow {
    LimitWindow(
      id: "\(used)", title: nil, usedPercent: used, windowMinutes: nil,
      resetsAt: resetIn.map(now.addingTimeInterval))
  }
}

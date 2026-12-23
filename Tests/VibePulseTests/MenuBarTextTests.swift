import XCTest

@testable import VibePulse

final class MenuBarTextTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  func testModesAndProviderChoice() {
    let readings = [reading("a", used: 59.5), reading("b", used: 10)]
    XCTAssertEqual(text(.spend, readings), "$12.40")
    XCTAssertEqual(text(.limit, readings), "40% left")
    XCTAssertEqual(text(.both, readings), "$12.40 · 40%")
    XCTAssertEqual(text(.both, readings, provider: "b"), "$12.40 · 90%")
  }

  func testFallsBackToSpend() {
    XCTAssertEqual(text(.limit, []), "$12.40")
    XCTAssertEqual(text(.limit, [reading("a", used: 50, stale: true)]), "$12.40")
    XCTAssertEqual(text(.limit, [reading("a", used: 50, resetIn: -1)]), "$12.40")
    XCTAssertEqual(text(.limit, [reading("a", used: 50)], provider: "gone"), "$12.40")
  }

  private func text(
    _ mode: MenuBarMode, _ readings: [LimitReading], provider: String? = nil
  ) -> String {
    MenuBarText.compose(
      spend: "$12.40", mode: mode, readings: readings, providerID: provider, now: now)
  }

  private func reading(
    _ id: String, used: Double, stale: Bool = false, resetIn: TimeInterval = 60
  ) -> LimitReading {
    LimitReading(
      providerID: id, observedAt: now,
      windows: [
        LimitWindow(
          id: "w", title: nil, usedPercent: used, windowMinutes: 300,
          resetsAt: now.addingTimeInterval(resetIn))
      ], isStale: stale)
  }
}

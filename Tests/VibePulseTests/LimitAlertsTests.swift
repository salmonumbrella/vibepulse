import XCTest

@testable import VibePulse

final class LimitAlertsTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private var alerts = LimitAlerts()

  private func events(
    _ used: Double, at time: Double, account: String? = "a", age: Double = 0,
    reset: Double = 9000, enabled: Set<LimitAlertKind> = Set(LimitAlertKind.allCases)
  ) -> [LimitAlertKind] {
    let window = LimitWindow(
      name: "Session", usedPercent: used, duration: .hours(5),
      resetsAt: now.addingTimeInterval(reset))
    let reading = LimitReading(
      windows: [window], asOf: now.addingTimeInterval(time - age),
      accountID: account)
    return alerts.evaluate(reading, now: now.addingTimeInterval(time), enabled: enabled).map(\.0)
  }

  func testEachKindOnceAndRearmsAfterReset() {
    XCTAssertEqual(events(10, at: 0), [])
    XCTAssertEqual(events(60, at: 1), [.runsOut])
    XCTAssertEqual(events(80, at: 2), [.low])
    XCTAssertEqual(events(100, at: 3), [])
    XCTAssertEqual(events(0, at: 9001, reset: 27000), [.available])
    XCTAssertEqual(events(10, at: 9002, reset: 27000), [])
    XCTAssertEqual(events(85, at: 9003, reset: 27000), [.low])
    XCTAssertEqual(events(90, at: 9004, reset: 27000), [])
  }

  func testQuietBaselinesAndRejectedObservations() {
    XCTAssertEqual(events(10, at: 0), [])
    XCTAssertEqual(events(90, at: 1, age: -1), [])
    XCTAssertEqual(events(90, at: 700, age: 601), [])
    XCTAssertEqual(events(90, at: 701, reset: 701), [])
    XCTAssertEqual(events(90, at: 702, account: "b"), [])
    XCTAssertEqual(events(95, at: 703, account: "b"), [])
    XCTAssertEqual(events(100, at: 704, account: nil), [])
    XCTAssertEqual(events(0, at: 705), [])
    XCTAssertEqual(events(90, at: 706), [.low])
  }

  func testOnlyEnabledAlertsCompeteForPriority() {
    XCTAssertEqual(events(10, at: 0), [])
    XCTAssertEqual(events(85, at: 1, enabled: [.runsOut]), [.runsOut])
    XCTAssertEqual(events(90, at: 2), [])
  }

  func testBankedResetRearmsAlertsButTimingJitterDoesNot() {
    XCTAssertEqual(events(100, at: 0), [])
    XCTAssertEqual(events(0, at: 10, reset: 18010), [.available])
    XCTAssertEqual(events(85, at: 1000, reset: 18010), [.low])
    XCTAssertEqual(events(84, at: 1001, reset: 18011), [])
    XCTAssertEqual(events(0, at: 1002, account: " "), [])
    XCTAssertEqual(events(95, at: 1003, account: " "), [])
  }

  @MainActor
  func testOptInRequiresPermissionAndSavesOnlyChoices() async throws {
    let name = "LimitAlertsTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    var allowed = false
    let notifier = LimitNotifier(
      request: { allowed }, post: { _, _ in XCTFail("Unexpected alert") })
    let model = LimitsModel(defaults: defaults, notifier: notifier)
    XCTAssertTrue(model.alertKinds.isEmpty)
    await model.setAlert(.low, enabled: true)
    XCTAssertTrue(model.alertDenied)
    XCTAssertTrue(model.alertKinds.isEmpty)
    allowed = true
    await model.setAlert(.low, enabled: true)
    let reopened = LimitsModel(defaults: defaults, notifier: notifier)
    XCTAssertEqual(reopened.alertKinds, [.low])
    XCTAssertEqual(defaults.persistentDomain(forName: name)?.keys.sorted(), ["limitAlerts"])
  }
}

import SQLite3
import XCTest

@testable import VibePulse

final class LimitHistoryTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  func testSavesChangesAndAnHourlySample() throws {
    let store = try UsageStore(path: ":memory:")
    XCTAssertTrue(try store.saveQuotaSample(sample(at: 0, used: 10)))
    XCTAssertFalse(try store.saveQuotaSample(sample(at: 600, used: 10.2)))
    XCTAssertTrue(try store.saveQuotaSample(sample(at: 1200, used: 11)))
    XCTAssertTrue(try store.saveQuotaSample(sample(at: 4800, used: 11)))
    let saved = try store.fetchQuotaSamples(accountKey: "k", windowID: "w", since: .distantPast)
    XCTAssertEqual(saved.map(\.usedPercent), [10, 11, 11])
    XCTAssertEqual(saved[0], sample(at: 0, used: 10))
  }

  func testClearingSpendKeepsHistoryAndOldRowsArePruned() throws {
    let store = try UsageStore(path: ":memory:")
    try store.saveQuotaSample(sample(at: 0, used: 10))
    let context = UsageDateContext(now: now)
    try store.deleteCurrentDaySamples(using: context)
    try store.deleteRefreshWindowRollups(using: context)
    func count() throws -> Int {
      try store.fetchQuotaSamples(accountKey: "k", windowID: "w", since: .distantPast).count
    }
    XCTAssertEqual(try count(), 1)
    try store.saveQuotaSample(sample(at: LimitHistory.retention + 1, used: 20))
    XCTAssertEqual(try count(), 1)
  }

  func testUpgradesADatabaseThatHasNoHistoryTable() throws {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("vibepulse-\(UUID().uuidString).sqlite").path
    defer { try? FileManager.default.removeItem(atPath: path) }
    _ = try UsageStore(path: path)
    var database: OpaquePointer?
    XCTAssertEqual(sqlite3_open(path, &database), SQLITE_OK)
    XCTAssertEqual(sqlite3_exec(database, "DROP TABLE quota_samples;", nil, nil, nil), SQLITE_OK)
    sqlite3_close(database)
    try UsageStore(path: path).saveQuotaSample(sample(at: 0, used: 1))
    let reopened = try UsageStore(path: path)
    XCTAssertEqual(
      try reopened.fetchQuotaSamples(accountKey: "k", windowID: "w", since: .distantPast).count, 1)
  }

  func testGapsAndResetsSplitTheLine() {
    let samples = [
      sample(at: 0, used: 10), sample(at: 3600, used: 20, reset: 18_030),
      sample(at: 14_400, used: 30), sample(at: 18_600, used: 1, reset: 36_000),
    ]
    XCTAssertEqual(LimitHistory.periods(samples).map(\.count), [3, 1])
    XCTAssertEqual(
      LimitHistory.segments(Array(samples.prefix(3)), longestGap: 5400).map(\.count), [2, 1])
  }

  private func sample(at offset: TimeInterval, used: Double, reset: TimeInterval = 18_000)
    -> QuotaSample
  {
    QuotaSample(
      accountKey: "k", providerID: "codex", windowID: "w", windowMinutes: 300,
      resetsAt: now.addingTimeInterval(reset), usedPercent: used,
      recordedAt: now.addingTimeInterval(offset))
  }
}

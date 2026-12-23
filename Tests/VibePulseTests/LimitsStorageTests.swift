import CryptoKit
import XCTest

@testable import VibePulse

final class LimitsStorageTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  func testFilesArePrivateAndHoldNoIdentity() throws {
    let storage = temporaryStorage()
    defer { try? FileManager.default.removeItem(at: storage.directory) }
    let key = LimitsStorage.accountKey(
      providerID: "codex", identity: "me@example.com", salt: try storage.salt())
    let snapshot = LimitsSnapshot(
      refreshIntervalSeconds: 900, readings: [reading(age: 0, account: key)])
    try storage.save(snapshot)
    try storage.save(snapshot)

    XCTAssertEqual(try storage.load(), snapshot)
    let names = try FileManager.default.contentsOfDirectory(atPath: storage.directory.path)
    XCTAssertEqual(names.sorted(), ["limits-salt", "limits.json"])
    for name in names {
      let path = storage.directory.appendingPathComponent(name).path
      let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
      XCTAssertEqual(mode, 0o600)
    }
    let text = try String(
      contentsOf: storage.directory.appendingPathComponent("limits.json"), encoding: .utf8)
    XCTAssertFalse(text.contains("example.com"))
  }

  func testAccountKeySurvivesClearingTheCache() throws {
    let storage = temporaryStorage()
    defer { try? FileManager.default.removeItem(at: storage.directory) }
    func key(_ provider: String) throws -> String {
      LimitsStorage.accountKey(providerID: provider, identity: "a", salt: try storage.salt())
    }
    let before = try key("codex")
    try storage.save(LimitsSnapshot(refreshIntervalSeconds: 1, readings: []))
    try FileManager.default.removeItem(at: storage.directory.appendingPathComponent("limits.json"))
    XCTAssertEqual(try key("codex"), before)
    XCTAssertTrue(try key("claude") != before)
  }

  func testOnlyATimeoutKeepsAnOldReading() {
    let old = [reading(age: 600, account: "k")]
    func merged(_ failures: [LimitFailure], _ previous: [LimitReading]) -> [LimitReading] {
      LimitsPolicy.merge(
        previous: previous, fresh: [], failures: failures.map { .init(failure: $0) }, now: now)
    }
    XCTAssertEqual(merged([.timedOut], old).map(\.isStale), [true])
    XCTAssertTrue(merged([.failed], old).isEmpty)
    XCTAssertTrue(merged([.timedOut], [reading(age: 3601, account: "k")]).isEmpty)
    XCTAssertTrue(merged([.timedOut], [reading(age: -60, account: "k")]).isEmpty)
  }

  func testBackoffGrowsAndClears() {
    var backoff = ProviderBackoff()
    backoff.record("x", failed: true, at: now)
    XCTAssertFalse(backoff.allows("x", at: now.addingTimeInterval(299)))
    XCTAssertTrue(backoff.allows("x", at: now.addingTimeInterval(300)))
    for _ in 0..<20 { backoff.record("x", failed: true, at: now) }
    XCTAssertTrue(backoff.allows("x", at: now.addingTimeInterval(3600)))
    backoff.record("x", failed: false, at: now)
    XCTAssertTrue(backoff.allows("x", at: now))
  }

  private func temporaryStorage() -> LimitsStorage {
    LimitsStorage(
      directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("limits-\(UUID().uuidString)"))
  }

  private func reading(age: TimeInterval, account: String?) -> LimitReading {
    LimitReading(
      providerID: "codex", observedAt: now.addingTimeInterval(-age), windows: [],
      accountKey: account)
  }
}

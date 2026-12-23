import XCTest

@testable import VibePulse

@MainActor
final class LimitAccountsTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  func testOneAccountTimingOutDoesNotHideTheOthers() {
    let merged = LimitsPolicy.merge(
      previous: [reading("a"), reading("b", "/b"), reading("c", "/c"), reading("gone", "/d")],
      fresh: [reading("a")],
      failures: [
        .init(source: "/b", failure: .timedOut), .init(source: "/c", failure: .signedOut),
      ], now: now)
    XCTAssertEqual(merged.map(\.accountKey), ["a", "b"])
    XCTAssertEqual(merged.map(\.isStale), [false, true])
  }

  func testTheSameAccountInTwoFoldersShowsOnce() {
    let merged = LimitsPolicy.merge(
      previous: [], fresh: [reading("a"), reading("a", "/b"), reading("c", "/c")], failures: [],
      now: now)
    XCTAssertEqual(merged.map(\.accountKey), ["a", "c"])
  }

  func testReadsEachFolderAndLabelsAccounts() async throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("limits-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let defaults = UserDefaults(suiteName: "limits-\(UUID().uuidString)")!
    defaults.set(["x": ["/work"]], forKey: LimitsModel.Key.folders)
    let provider = LimitProvider(id: "x", displayName: "X", folderVariable: "X_HOME") { request in
      LimitProvider.results(for: "x") {
        (
          request.folder ?? "home",
          LimitReading(providerID: "x", observedAt: request.now, windows: [])
        )
      }
    }
    let model = LimitsModel(
      defaults: defaults, providers: [provider], storage: LimitsStorage(directory: directory))
    model.isEnabled = true
    await model.refresh(.timer)
    XCTAssertEqual(model.readings.map(\.source), ["", "/work"])
    XCTAssertEqual(
      model.readings.map { model.accountLabel(for: $0) }, ["Account 1", "Account 2"])
    model.setNickname("Work", for: try XCTUnwrap(model.readings[1].accountKey))
    XCTAssertEqual(model.accountLabel(for: model.readings[1]), "Work")
    let saved = try String(
      contentsOf: directory.appendingPathComponent("limits.json"), encoding: .utf8)
    XCTAssertFalse(saved.contains("work"))
  }

  func testTheFolderReachesTheTool() {
    XCTAssertEqual(ToolLocator.environment("X_HOME", folder: "/work")["X_HOME"], "/work")
    XCTAssertNil(ToolLocator.environment("X_HOME", folder: nil)["X_HOME"])
  }

  private func reading(_ account: String, _ source: String = "") -> LimitReading {
    LimitReading(
      providerID: "codex", observedAt: now, windows: [], accountKey: account, source: source)
  }
}

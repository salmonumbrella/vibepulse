import XCTest

@testable import VibePulse

final class LimitsCommandTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private let storage = LimitsStorage(
    directory: FileManager.default.temporaryDirectory
      .appendingPathComponent("limits-\(UUID().uuidString)"))

  func testOtherArgumentsStartTheApp() {
    XCTAssertNil(run([]).status)
    XCTAssertNil(run(["-NSDocumentRevisionsDebugMode", "YES"]).status)
    XCTAssertEqual(run(["limits"]).status, 64)
  }

  func testPrintsOnlyTheContract() throws {
    defer { try? FileManager.default.removeItem(at: storage.directory) }
    let window = LimitWindow(
      id: "session", title: nil, usedPercent: 28, windowMinutes: 300, resetsAt: now)
    try storage.save(
      LimitsSnapshot(
        refreshIntervalSeconds: 900,
        readings: [
          LimitReading(
            providerID: "codex", observedAt: now, windows: [window],
            extras: LimitExtras(plan: "Private plan"), accountKey: "abc")
        ]))
    let result = run(["limits", "--json"])
    XCTAssertEqual(result.status, 0)
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: result.output) as? [String: Any])
    XCTAssertEqual(json["schemaVersion"] as? Int, 1)
    XCTAssertEqual(json["refreshIntervalSeconds"] as? Int, 900)
    let reading = try XCTUnwrap((json["readings"] as? [[String: Any]])?.first)
    XCTAssertEqual(reading.keys.sorted(), ["account", "observedAt", "provider", "windows"])
  }

  func testNothingSavedIsEmptyAndBrokenFileIsAnError() throws {
    defer { try? FileManager.default.removeItem(at: storage.directory) }
    XCTAssertEqual(run(["limits", "--json"]).status, 0)
    try FileManager.default.createDirectory(
      at: storage.directory, withIntermediateDirectories: true)
    try Data("oops".utf8).write(to: storage.directory.appendingPathComponent("limits.json"))
    let result = run(["limits", "--json"])
    XCTAssertEqual(result.status, 1)
    XCTAssertTrue(result.output.isEmpty)
  }

  private func run(_ arguments: [String]) -> (status: Int32?, output: Data) {
    var output = Data()
    let status = LimitsCommand.run(
      arguments: arguments, storage: storage, write: { output.append($0) }, writeError: { _ in })
    return (status, output)
  }
}

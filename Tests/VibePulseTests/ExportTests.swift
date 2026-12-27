import UsageExport
import XCTest

@testable import VibePulse

extension XCTestCase {
  func temporaryExports() -> ExportFiles {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    return ExportFiles(directory: directory)
  }
}

final class ExportTests: XCTestCase {
  func testDayEndsAtMidnightAfterSkippedMidnight() throws {
    let files = temporaryExports()
    let zone = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
    let iso = ISO8601DateFormatter()
    let context = UsageDateContext(
      now: try XCTUnwrap(iso.date(from: "2024-09-08T16:00:00Z")), timeZone: zone)
    let midnight = try XCTUnwrap(iso.date(from: "2024-09-09T03:00:00Z"))
    XCTAssertEqual(context.startOfNextDay, midnight)
    let spend = Spend(
      refreshSeconds: 60, day: context.todayKey, timeZone: zone.identifier,
      dayEnd: Int(midnight.timeIntervalSince1970), scope: "local", includeAutomated: false,
      agents: [], observedAt: Int(context.now.timeIntervalSince1970))
    files.publish(spend, as: .spend)
    XCTAssertEqual(files.run(["spend", "--json"], zone: zone) { _ in }, 0)
  }

  func testExportCommandsValidateIndependentPrivateFiles() throws {
    let files = temporaryExports()
    let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
    let context = UsageDateContext(
      now: try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-08T16:00:00Z")), timeZone: zone)
    let observed = Int(context.now.timeIntervalSince1970)
    let args = ["spend", "--json"]
    func noOutput(_ arguments: [String], in timeZone: TimeZone = .gmt) -> Int32 {
      files.run(arguments, zone: timeZone) { _ in XCTFail("Unexpected output") }
    }
    XCTAssertEqual(noOutput(args), 3)
    XCTAssertEqual(noOutput(["spend"]), 2)
    XCTAssertEqual(noOutput(args + ["other"]), 2)
    XCTAssertEqual(noOutput(["other", "--json"]), 2)
    let spend = Spend(
      refreshSeconds: 300, day: context.todayKey, timeZone: zone.identifier,
      dayEnd: Int(context.startOfNextDay.timeIntervalSince1970), scope: "local",
      includeAutomated: true,
      agents: [.init(id: "pi", label: "Pi", cost: nil, observedAt: nil)], observedAt: observed)
    files.publish(spend, as: .spend)
    XCTAssertEqual(noOutput(args), 3)
    let file = files.directory.appendingPathComponent("spend-export.json")
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
    var data = Data()
    XCTAssertEqual(files.run(args, zone: zone) { data = $0 }, 0)
    XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(#""cost":null"#))
    files.publish(Limits(refreshSeconds: 60, readings: []), as: .limits)
    var mixedDays = spend
    mixedDays.agents.append(.init(id: "codex", label: "Codex", cost: 3, observedAt: observed))
    mixedDays.agents.append(
      .init(id: "other", label: "Other", cost: 1, observedAt: observed - 86400))
    files.publish(mixedDays, as: .spend)
    XCTAssertEqual(noOutput(args, in: zone), 1)
    let text = String(decoding: data, as: UTF8.self)
    for invalid in [
      text.replacingOccurrences(of: #""schemaVersion":1"#, with: #""schemaVersion":2"#),
      "invalid",
      text
        .replacingOccurrences(of: #""cost":null"#, with: #""cost":true"#),
    ] {
      try Data(invalid.utf8).write(to: file)
      XCTAssertEqual(noOutput(args, in: zone), 1)
      XCTAssertEqual(files.run(["limits", "--json"]) { _ in }, 0)
    }
  }
}

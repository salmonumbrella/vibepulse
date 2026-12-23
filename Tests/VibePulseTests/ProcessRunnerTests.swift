import XCTest

@testable import VibePulse

final class ProcessRunnerTests: XCTestCase {
  private let shell = URL(fileURLWithPath: "/bin/sh")

  func testRunnerKeepsOutputOfFailedCommand() throws {
    let output = try ProcessRunner.run(
      executable: shell, arguments: ["-c", "echo out; echo err >&2; exit 3"], environment: [:],
      deadline: 5)
    XCTAssertEqual(String(decoding: output.stdout, as: UTF8.self), "out\n")
    XCTAssertEqual(String(decoding: output.stderr, as: UTF8.self), "err\n")
    XCTAssertEqual(output.status, 3)
  }

  func testDeadlineEndsCommandWhoseHelperHoldsThePipes() throws {
    let start = Date()
    let output = try ProcessRunner.run(
      executable: shell, arguments: ["-c", "echo partial; sleep 20 & wait"], environment: [:],
      deadline: 0.3)
    XCTAssertTrue(output.timedOut)
    XCTAssertEqual(String(decoding: output.stdout, as: UTF8.self), "partial\n")
    XCTAssertTrue(Date().timeIntervalSince(start) < 5)
  }

  func testOutputLimitDrainsWithoutBlocking() throws {
    let output = try ProcessRunner.run(
      executable: shell, arguments: ["-c", "head -c 300000 /dev/zero"], environment: [:],
      deadline: 5, outputLimit: 1000)
    XCTAssertEqual(output.stdout.count, 1000)
    XCTAssertTrue(output.truncated)
    XCTAssertEqual(output.status, 0)
  }
}

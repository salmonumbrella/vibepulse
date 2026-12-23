import XCTest

@testable import VibePulse

@MainActor
final class LimitsModelTests: XCTestCase {
  func testOffReadsNothing() async {
    let model = makeModel(enabled: false, [provider("codex") { XCTFail("read while off") }])
    await model.refresh(.user)
    XCTAssertTrue(model.readings.isEmpty)
  }

  func testOneFailureLeavesTheOthersAlone() async {
    let broken = LimitProvider(id: "broken", displayName: "Broken") { _ in
      LimitProvider.results(for: "broken") { throw LimitFailure.signedOut }
    }
    let model = makeModel(enabled: true, [broken, provider("codex")])
    await model.refresh(.timer)
    XCTAssertEqual(model.readings.map(\.providerID), ["codex"])
    XCTAssertEqual(model.failures, ["broken": .signedOut])
  }

  func testUncheckedProvidersAreNotRead() async {
    let model = makeModel(
      enabled: true, [provider("codex"), provider("other") { XCTFail("read while unchecked") }],
      unchecked: ["other"])
    await model.refresh(.timer)
    XCTAssertEqual(model.readings.map(\.providerID), ["codex"])
  }

  func testResultFromBeforeTurningOffIsDropped() async {
    let started = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let slow = provider("codex") {
      started.signal()
      release.wait()
    }
    let model = makeModel(enabled: true, [slow])
    let refresh = Task { await model.refresh(.timer) }
    await Task.detached { waitFor(started) }.value
    model.isEnabled = false
    release.signal()
    await refresh.value
    XCTAssertTrue(model.readings.isEmpty)
    XCTAssertFalse(model.isRefreshing)
  }

  private func provider(
    _ id: String, onRead: @escaping @Sendable () -> Void = {}
  ) -> LimitProvider {
    LimitProvider(id: id, displayName: id) { request in
      onRead()
      return LimitProvider.results(for: id) {
        ("me", LimitReading(providerID: id, observedAt: request.now, windows: []))
      }
    }
  }

  private func makeModel(
    enabled: Bool, _ providers: [LimitProvider], unchecked: [String] = []
  ) -> LimitsModel {
    let defaults = UserDefaults(suiteName: "limits-\(UUID().uuidString)")!
    defaults.set(unchecked, forKey: LimitsModel.Key.unchecked)
    let model = LimitsModel(defaults: defaults, providers: providers)
    // Off at launch, so the test's own refresh is the first one to run.
    if enabled { model.isEnabled = true }
    return model
  }
}

private func waitFor(_ semaphore: DispatchSemaphore) { semaphore.wait() }

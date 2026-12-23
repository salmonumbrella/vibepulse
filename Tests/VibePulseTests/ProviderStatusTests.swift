import XCTest

@testable import VibePulse

@MainActor
final class ProviderStatusTests: XCTestCase {
  func testOnlyRealIncidentsGetABadge() {
    XCTAssertNil(status("none"))
    XCTAssertNil(status("something-new"))
    XCTAssertNil(ProviderStatus.parse(Data("oops".utf8)))
    XCTAssertEqual(status("major")?.title, "Major outage")
    XCTAssertEqual(status("major")?.detail, "Details")
  }

  func testBadgeShowsEvenWhenLimitsCannotBeRead() async {
    let page = URL(string: "https://status.example.com")!
    let provider = LimitProvider(id: "x", displayName: "X", statusPage: page) { _ in
      LimitProvider.results(for: "x") { throw LimitFailure.failed }
    }
    let quiet = LimitProvider(id: "y", displayName: "Y") { _ in [] }
    let model = LimitsModel(
      defaults: UserDefaults(suiteName: "limits-\(UUID().uuidString)")!,
      providers: [provider, quiet],
      loadStatus: { $0 == page ? ProviderStatus(level: .minor, detail: nil) : nil })
    model.isEnabled = true
    await model.refresh(.timer)
    XCTAssertEqual(model.failures, ["x": .failed])
    XCTAssertEqual(model.statuses.keys.sorted(), ["x"])
    model.isEnabled = false
    XCTAssertTrue(model.statuses.isEmpty)
  }

  private func status(_ indicator: String) -> ProviderStatus? {
    ProviderStatus.parse(
      Data(#"{"status":{"indicator":"\#(indicator)","description":"Details"}}"#.utf8))
  }
}

import XCTest

@testable import VibePulse

@MainActor
final class ApiKeyLimitsTests: XCTestCase {
  func testOpenRouterReadsTheKeyCap() throws {
    let windows = try OpenRouterLimits.parse(
      Data(#"{"data":{"limit":20,"limit_remaining":5,"limit_reset":"weekly"}}"#.utf8))
    XCTAssertEqual(windows.map(\.usedPercent), [75])
    XCTAssertEqual(windows.map(\.windowMinutes), [10_080])
    XCTAssertTrue(
      try OpenRouterLimits.parse(Data(#"{"data":{"limit":null,"usage":3}}"#.utf8)).isEmpty)
  }

  func testZaiReadsEachWindow() throws {
    let windows = try ZaiLimits.parse(
      Data(
        #"""
        {"data":{"limits":[
          {"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":40,"nextResetTime":1800000000000},
          {"type":"TIME_LIMIT","unit":5,"number":1,"percentage":7},
          {"type":"TOKENS_LIMIT","unit":6,"number":1}]}}
        """#.utf8))
    XCTAssertEqual(windows.map(\.windowMinutes), [300, nil])
    XCTAssertEqual(windows.map(\.usedPercent), [40, 7])
    XCTAssertEqual(windows.map(\.title), [nil, "Tools"])
    XCTAssertEqual(windows[0].resetsAt, Date(timeIntervalSince1970: 1_800_000_000))
  }

  func testRequestCarriesTheKeyAndRefusalsAreExplained() throws {
    let url = URL(string: "https://example.com/limits")!
    let request = LimitHTTP.request(url, key: "k", timeout: 5)
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer k")
    XCTAssertThrowsError(try LimitHTTP.check(Data(), status: 401)) {
      XCTAssertEqual($0 as? LimitFailure, .keyRejected)
    }
    XCTAssertThrowsError(try LimitHTTP.check(Data(), status: 302)) {
      XCTAssertEqual($0 as? LimitFailure, .failed)
    }
  }

  func testRedirectsAreRefused() {
    let url = URL(string: "https://example.com")!
    let session = URLSession(configuration: .ephemeral)
    var followed: URLRequest? = URLRequest(url: url)
    LimitHTTP.NoRedirects().urlSession(
      session, task: session.dataTask(with: url),
      willPerformHTTPRedirection: HTTPURLResponse(), newRequest: URLRequest(url: url)
    ) { followed = $0 }
    XCTAssertNil(followed)
  }

  func testAKeyTurnsTheProviderOnAndStaysOutOfPreferences() async {
    let suite = "limits-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let keys = FakeKeys()
    let provider = LimitProvider(id: "x", displayName: "X", keyServer: "https://x") { request in
      LimitProvider.results(for: "x") {
        XCTAssertEqual(request.apiKey, "secret")
        return ("me", LimitReading(providerID: "x", observedAt: request.now, windows: []))
      }
    }
    let model = LimitsModel(defaults: defaults, providers: [provider], keys: keys)
    model.isEnabled = true
    await model.refresh(.timer)
    XCTAssertTrue(model.readings.isEmpty)
    XCTAssertTrue(model.failures.isEmpty)

    model.setKey(" secret\n", for: provider)
    await model.refresh(.user, only: ["x"])
    XCTAssertEqual(model.readings.map(\.providerID), ["x"])
    XCTAssertFalse("\(defaults.persistentDomain(forName: suite) ?? [:])".contains("secret"))

    model.setKey("", for: provider)
    XCTAssertTrue(model.readings.isEmpty)
    XCTAssertTrue(model.checkedProviders.isEmpty)
  }
}

private final class FakeKeys: ServerTokenStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var saved: [String: String] = [:]
  func read(server: String) throws -> String { lock.withLock { saved[server] ?? "" } }
  func write(_ token: String, server: String) throws { lock.withLock { saved[server] = token } }
}

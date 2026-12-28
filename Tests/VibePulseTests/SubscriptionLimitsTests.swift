import Combine
import Foundation
import XCTest
import os

@testable import VibePulse

final class SubscriptionLimitsTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  // MARK: Forecast

  func testForecastUsesAverageSpeedSinceTheWindowStarted() {
    // Two days into the week.
    func week(used: Double) -> LimitWindow { window(used: used, resetsIn: .days(5)) }

    XCTAssertEqual(
      week(used: 50).forecast(asOf: now, now: now), .runsOut(now.addingTimeInterval(.days(2))))
    XCTAssertEqual(week(used: 28).forecast(asOf: now, now: now), .lastsUntilReset)
    XCTAssertEqual(week(used: 0).forecast(asOf: now, now: now), .lastsUntilReset)
    XCTAssertEqual(week(used: 100).forecast(asOf: now, now: now), .usedUp)
  }

  func testForecastMeasuresSpeedAtTheReadingNotAtDisplayTime() {
    let halfUsed = window(used: 50, resetsIn: .days(5))
    XCTAssertEqual(
      halfUsed.forecast(asOf: now, now: now.addingTimeInterval(.days(1))),
      .runsOut(now.addingTimeInterval(.days(2))))
    XCTAssertNil(halfUsed.forecast(asOf: now, now: now.addingTimeInterval(.days(3))))
  }

  func testForecastSaysNothingWithoutEnoughToGoOn() {
    let justStarted = window(used: 2, resetsIn: .days(7) - .hours(1))
    XCTAssertNil(justStarted.forecast(asOf: now, now: now))
    let unknownLength = LimitWindow(
      name: "Limit", usedPercent: 50, duration: nil, resetsAt: now.addingTimeInterval(60))
    XCTAssertNil(unknownLength.forecast(asOf: now, now: now))
  }

  func testNumbersFromBeforeAResetAreNotShown() {
    let full = window(used: 100, resetsIn: .hours(1))
    XCTAssertEqual(full.forecast(asOf: now, now: now.addingTimeInterval(.hours(2))), .resetPassed)
  }

  func testTextRoundsDownWithoutHidingWhatIsLeft() {
    XCTAssertEqual(LimitText.left(99.9), "99% left")
    XCTAssertEqual(LimitText.left(0.29 * 100), "29% left")
    XCTAssertEqual(LimitText.left(0.4), "<1% left")
    XCTAssertEqual(LimitText.left(0), "0% left")
    XCTAssertEqual(
      LimitText.countdown(to: now.addingTimeInterval(.days(4) + .hours(16)), now: now), "4d 16h")
    XCTAssertEqual(LimitText.countdown(to: now.addingTimeInterval(109 * 60), now: now), "1h 49m")
  }

  // MARK: Reading answers

  func testCodexLimitsAreFoundAmongNotificationsWithTheMainLimitFirst() throws {
    let output = """
      {"id":1,"result":{"userAgent":"x"}}
      {"method":"account/updated","params":{"planType":"pro"}}
      {"id":2,"result":{"rateLimitsByLimitId":{
      """.replacingOccurrences(of: "\n      ", with: "\n") + """
        "a_side":{"limitId":"a_side","limitName":"Spark","primary":{"usedPercent":1,"windowDurationMins":1440,"resetsAt":null},"secondary":null},\
        "codex":{"limitId":"codex","limitName":null,"primary":{"usedPercent":24,"windowDurationMins":300,"resetsAt":1800003600},"secondary":{"usedPercent":60,"windowDurationMins":10080,"resetsAt":1800086400}}}}}
        """

    let reading = try LimitReader.parseCodex(Data(output.utf8), now: now)

    XCTAssertEqual(reading.asOf, now)
    XCTAssertEqual(
      reading.windows,
      [
        LimitWindow(
          name: "5-hour", usedPercent: 24, duration: 18_000,
          resetsAt: Date(timeIntervalSince1970: 1_800_003_600)),
        LimitWindow(
          name: "Weekly", usedPercent: 60, duration: 604_800,
          resetsAt: Date(timeIntervalSince1970: 1_800_086_400)),
        LimitWindow(name: "Spark 1-day", usedPercent: 1, duration: 86_400, resetsAt: nil),
      ])
  }

  func testAbsurdCodexNumbersDoNotCrash() throws {
    let output =
      #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":5,"windowDurationMins":1e20,"resetsAt":1e300}}}}"#
    let window = try XCTUnwrap(LimitReader.parseCodex(Data(output.utf8), now: now).windows.first)

    XCTAssertEqual(window.name, "Limit")
    XCTAssertEqual(LimitText.countdown(to: try XCTUnwrap(window.resetsAt), now: now), "999d")
  }

  func testClaudeAnswerIsRecognizedWithVerboseOutput() {
    let verbose = #"[{"type":"system"},{"type":"result","num_turns":0}]"#
    XCTAssertNoThrow(try LimitReader.checkAnswer(claudeOutput(verbose), from: .claude))
    XCTAssertThrowsError(
      try LimitReader.checkAnswer(claudeOutput("Usage: 5%"), from: .claude)
    ) {
      guard case LimitReader.ReadError.unreadable = $0 else { return XCTFail("\($0)") }
    }
  }

  func testClaudeLimitsKeepTheTimeTheyWereFetched() throws {
    let reading = try LimitReader.parseClaudeConfig(claudeConfig(cachedFor: "me"))

    XCTAssertEqual(reading.asOf, now)
    XCTAssertEqual(
      reading.windows,
      [
        LimitWindow(
          name: "5-hour", usedPercent: 40, duration: 18_000,
          resetsAt: Date(timeIntervalSince1970: 1_800_003_600)),
        LimitWindow(
          name: "Weekly", usedPercent: 14.3, duration: 604_800,
          resetsAt: Date(timeIntervalSince1970: 1_800_086_400)),
        LimitWindow(name: "Opus weekly", usedPercent: 0, duration: 604_800, resetsAt: nil),
      ])
  }

  func testClaudeLimitsSavedForAnotherAccountAreIgnored() {
    XCTAssertThrowsError(try LimitReader.parseClaudeConfig(claudeConfig(cachedFor: "other"))) {
      guard case LimitReader.ReadError.noLimits = $0 else { return XCTFail("\($0)") }
    }
  }

  func testAntigravityExhaustedLimitIsShownFromItsTextRow() throws {
    let output = #"""
      {"response":"Gemini Models\tWeekly\t0%\t2027-01-16T08:00:00Z\nOther\tWeekly\tNaN%\t\n",
       "command":{"data":{"groups":[
        {"name":"Gemini Models","buckets":[
          {"name":"Weekly","window":"weekly","reset_time":"2027-01-16T08:00:00Z"},
          {"name":"Five Hour","window":"5h","remaining_fraction":0.25}]},
        {"name":"Other","buckets":[{"name":"Weekly","window":"weekly"}]}]}}}
      """#

    let reading = try LimitReader.parseAntigravity(Data(output.utf8), now: now)

    XCTAssertEqual(
      reading.windows,
      [
        LimitWindow(
          name: "Gemini weekly", usedPercent: 100, duration: 604_800,
          resetsAt: Date(timeIntervalSince1970: 1_800_086_400)),
        LimitWindow(name: "Gemini 5-hour", usedPercent: 75, duration: 18_000, resetsAt: nil),
      ])
  }

  func testInputStaysOpenUntilTheToolAnswers() throws {
    // Like `codex app-server`: prints other messages first, and stops when its input closes.
    let script = """
      read question
      echo starting
      exec 3<&0
      (cat <&3 > /dev/null; echo closed) &
      sleep 0.2
      echo "answer to $question"
      wait
      """
    let output = try CommandRunner.run(
      "/bin/sh", arguments: ["-c", script],
      request: CommandRunner.Request(
        input: Data("limits\n".utf8),
        isAnswered: { String(decoding: $0, as: UTF8.self).contains("answer") }),
      timeLimitSeconds: 60, cancellation: nil)

    XCTAssertEqual(
      String(decoding: output.standardOutput, as: UTF8.self),
      "starting\nanswer to limits\nclosed\n")
  }

  // MARK: LimitsModel

  @MainActor
  func testNothingIsReadUntilAProviderIsTurnedOn() async throws {
    let tool = FakeLimitTool([.success(reading(used: 10))])
    let defaults = try makeDefaults()
    let model = LimitsModel(defaults: defaults, read: tool.read)
    model.refresh(now: now)
    XCTAssertEqual(tool.asked, [])

    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.readings[.codex] != nil }

    XCTAssertEqual(tool.asked, [.codex])
    XCTAssertEqual(
      LimitsModel(defaults: defaults, read: tool.read).enabledProviders, [.codex])
  }

  @MainActor
  func testAFailedReadKeepsTheLastNumbersAndSaysWhy() async throws {
    let tool = FakeLimitTool([
      .success(reading(used: 10)), .failure(LimitReader.ReadError.failed("offline")),
    ])
    let model = LimitsModel(defaults: try makeDefaults(), read: tool.read)
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.readings[.codex] != nil }

    model.refresh(now: Date().addingTimeInterval(120))
    await settled(model) { $0.errors[.codex] != nil }

    XCTAssertEqual(model.errors[.codex], "offline")
    XCTAssertEqual(model.readings[.codex], reading(used: 10))
  }

  @MainActor
  func testNumbersAreForgottenWhenTheirAccountIsGone() async throws {
    let signedOutCodex = Data(
      #"{"id":2,"error":{"code":-32600,"message":"authentication required"}}"#.utf8)
    let signedOutAntigravity = CommandRunner.Output(
      status: 1, standardOutput: Data(), standardError: Data("Error: Please sign in".utf8))
    let cases: [(LimitProvider, String, () throws -> Void)] = [
      (
        .codex, "authentication required",
        { _ = try LimitReader.parseCodex(signedOutCodex, now: Date()) }
      ),
      (
        .antigravity, "Please sign in",
        { try LimitReader.checkAnswer(signedOutAntigravity, from: .antigravity) }
      ),
      (
        .claude, "No subscription limits. Check that you are signed in with a subscription.",
        { _ = try LimitReader.parseClaudeConfig(Data("{}".utf8)) }
      ),
    ]
    for (provider, message, answer) in cases {
      let tool = FakeLimitTool([
        .success(reading(used: 10)), Result { try answer() }.map { reading(used: 0) },
      ])
      let model = LimitsModel(defaults: try makeDefaults(), read: tool.read)
      model.setProvider(provider, enabled: true)
      await settled(model) { $0.readings[provider.primary] != nil }

      model.refresh(now: Date().addingTimeInterval(120))
      await settled(model) { $0.errors[provider.primary] != nil }

      XCTAssertNil(model.readings[provider.primary], provider.displayName)
      XCTAssertEqual(model.errors[provider.primary], message)
    }
  }

  @MainActor
  func testAFailingToolIsAskedAtMostOnceAMinute() async throws {
    let tool = FakeLimitTool([])
    let model = LimitsModel(defaults: try makeDefaults(), read: tool.read)
    model.setProvider(.claude, enabled: true)
    await settled(model) { $0.errors[.claude] != nil }

    model.refresh()
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.errors[.codex] != nil }

    XCTAssertEqual(tool.asked, [.claude, .codex])
  }

  @MainActor
  func testAutomaticRetriesBackOffUntilAReadSucceeds() async throws {
    let defaults = try makeDefaults()
    defaults.set(["codex"], forKey: "limitProviders")
    let delays = [5, 10, 20, 40, 60, 60]
    let failures: [Result<LimitReading, Error>] = delays.indices.map {
      .failure(LimitReader.ReadError.failed("offline \($0)"))
    }
    let tool = FakeLimitTool(failures + [.success(reading(used: 10))])
    let model = LimitsModel(defaults: defaults, read: tool.read)
    var attempt = now

    for (index, minutes) in delays.enumerated() {
      model.refresh(now: attempt)
      await settled(model) { $0.errors[.codex] == "offline \(index)" }

      model.refresh(now: attempt.addingTimeInterval(60))
      XCTAssertFalse(model.canRead(.codex, now: attempt.addingTimeInterval(59), manual: true))
      XCTAssertTrue(model.canRead(.codex, now: attempt.addingTimeInterval(60), manual: true))
      attempt.addTimeInterval(TimeInterval(minutes * 60))
      XCTAssertFalse(model.canRead(.codex, now: attempt.addingTimeInterval(-1)))
      XCTAssertTrue(model.canRead(.codex, now: attempt))
    }

    model.refresh(now: attempt)
    await settled(model) { $0.readings[.codex] != nil }
    XCTAssertNil(model.errors[.codex])
    XCTAssertFalse(model.canRead(.codex, now: attempt.addingTimeInterval(59)))
    XCTAssertTrue(model.canRead(.codex, now: attempt.addingTimeInterval(60)))
  }

  @MainActor
  func testBackoffIsPerProviderAndTurningOffForgetsIt() async throws {
    let tool = FakeLimitTool([
      .failure(LimitReader.ReadError.timedOut(.codex)),
      .success(reading(used: 20)),
      .failure(LimitReader.ReadError.failed("offline")),
      .success(reading(used: 30)),
    ])
    let model = LimitsModel(defaults: try makeDefaults(), read: tool.read)
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.errors[.codex] != nil }
    model.setProvider(.claude, enabled: true)
    await settled(model) { $0.readings[.claude] != nil }

    let later = Date().addingTimeInterval(120)
    XCTAssertFalse(model.canRead(.codex, now: later))
    XCTAssertTrue(model.canRead(.claude, now: later))
    model.setProvider(.claude, enabled: false)
    model.setProvider(.codex, enabled: false)
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.errors[.codex] == "offline" }

    // The first failure after re-enabling starts at five minutes again.
    let retry = Date()
    XCTAssertFalse(model.canRead(.codex, now: retry.addingTimeInterval(120)))
    XCTAssertTrue(model.canRead(.codex, now: retry.addingTimeInterval(300)))
    model.refresh(now: retry.addingTimeInterval(60), manual: true)
    await settled(model) { $0.readings[.codex] != nil }
    XCTAssertEqual(tool.asked, [.codex, .claude, .codex, .codex])
  }

  @MainActor
  func testAToolThatSpentATurnIsNotAskedAgain() async throws {
    // A turn that failed was still used.
    let answer = claudeOutput(#"{"num_turns":1,"is_error":true}"#, status: 1)
    let tool = FakeLimitTool([
      Result { try LimitReader.checkAnswer(answer, from: .claude) }.map { reading(used: 0) }
    ])
    let model = LimitsModel(defaults: try makeDefaults(), read: tool.read)
    model.setProvider(.claude, enabled: true)
    await settled(model) { $0.errors[.claude] != nil }

    model.refresh(now: Date().addingTimeInterval(.hours(2)), manual: true)
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.errors[.codex] != nil }

    XCTAssertEqual(tool.asked, [.claude, .codex])
  }

  @MainActor
  func testTurningAProviderOffAndOnUsesOnlyTheNewAnswer() async throws {
    let firstAsked = expectation(description: "first read started")
    let reads = OSAllocatedUnfairLock(initialState: 0)
    let (old, new) = (reading(used: 10), reading(used: 20))
    let model = LimitsModel(
      defaults: try makeDefaults(),
      read: { _, cancellation in
        let count = reads.withLock {
          $0 += 1
          return $0
        }
        guard count == 1 else { return new }
        let stop = DispatchSemaphore(value: 0)
        cancellation.withStopAction({ stop.signal() }) {
          firstAsked.fulfill()
          stop.wait()
        }
        return old
      })
    var shown: [LimitReading] = []
    let subscription = model.$readings.compactMap { $0[.codex] }.sink { shown.append($0) }
    model.setProvider(.codex, enabled: true)
    await fulfillment(of: [firstAsked], timeout: 3)

    model.setProvider(.codex, enabled: false)
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.readings[.codex] == new }

    XCTAssertEqual(shown, [new])
    withExtendedLifetime(subscription) {}
  }

  @MainActor
  func testMenuBarUsesTheTightestFreshWindowOrPinnedProvider() async throws {
    let defaults = try makeDefaults()
    let tool = FakeLimitTool([
      .success(reading(used: 59)),
      .success(
        LimitReading(
          windows: [window(used: 100, resetsIn: 0), window(used: 99.5, resetsIn: 60)], asOf: now)),
    ])
    let model = LimitsModel(defaults: defaults, read: tool.read)
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.readings[.codex] != nil }
    model.setProvider(.claude, enabled: true)
    await settled(model) { $0.readings[.claude] != nil }

    func label(_ seconds: TimeInterval = 0) -> String {
      model.menuBarText(spend: "$12.40", now: now.addingTimeInterval(seconds))
    }
    XCTAssertEqual(label(), "$12.40")
    model.menuBarMode = .limit
    XCTAssertEqual(label(), "<1% left")
    XCTAssertEqual(label(60), "41% left")
    XCTAssertEqual(label(601), "$12.40")
    XCTAssertEqual(label(-1), "$12.40")
    model.menuBarMode = .both
    model.menuBarProvider = .codex
    XCTAssertEqual(label(), "$12.40 · 41%")
    let reopened = LimitsModel(defaults: defaults, read: tool.read)
    XCTAssertEqual(reopened.menuBarMode, .both)
    XCTAssertEqual(reopened.menuBarProvider, .codex)
    model.setProvider(.codex, enabled: false)
    XCTAssertEqual(label(), "$12.40")
  }

  @MainActor
  func testMenuBarOmitsLastGoodReadingAfterFailure() async throws {
    let tool = FakeLimitTool([
      .success(reading(used: 90)), .failure(LimitReader.ReadError.failed("offline")),
    ])
    let model = LimitsModel(defaults: try makeDefaults(), read: tool.read)
    model.menuBarMode = .limit
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.readings[.codex] != nil }
    model.refresh(now: Date().addingTimeInterval(120))
    await settled(model) { $0.errors[.codex] != nil }
    XCTAssertEqual(model.menuBarText(spend: "$2", now: now), "$2")
  }

  func testCodexPlanDetailsUseTheMainSnapshotAndPreserveZero() throws {
    let output =
      #"{"id":2,"result":{"rateLimits":{"planType":"plus","credits":{"balance":"0","unlimited":false}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":20}}},"rateLimitResetCredits":{"availableCount":1}}}"#
    let reading = try LimitReader.parseCodex(Data(output.utf8), now: now)
    XCTAssertEqual(LimitText.details(reading), "Plus · 0 credits · 1 banked reset")
    XCTAssertEqual(reading.windows.first?.leftPercent, 80)
  }

  func testMissingOrMalformedExtrasDoNotHideWindowsOrInventCredits() throws {
    for credits in [
      "null", #"{"balance":"0","unlimited":true}"#, #"{"balance":"NaN"}"#,
      #"{"balance":37}"#, #"{"balance":null}"#,
    ] {
      let output =
        #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":2},"planType":"unknown","credits":\#(credits)},"rateLimitResetCredits":{"availableCount":0.5}}}"#
      let reading = try LimitReader.parseCodex(Data(output.utf8), now: now)
      XCTAssertNil(LimitText.details(reading))
      XCTAssertEqual(reading.windows.first?.usedPercent, 2)
    }
  }

  func testClaudePlanComesFromTheMatchingAccount() throws {
    let input = String(decoding: claudeConfig(cachedFor: "me"), as: UTF8.self)
      .replacingOccurrences(
        of: #""oauthAccount":{"#, with: #""oauthAccount":{"subscriptionType":"max","#)
    let reading = try LimitReader.parseClaudeConfig(Data(input.utf8))
    XCTAssertEqual(LimitText.details(reading), "Max")
  }

  func testCreditUnitsFollowTheDisplayedAmount() {
    var sample = reading(used: 20)
    sample.credits = 1.001
    XCTAssertEqual(LimitText.details(sample), "1 credit")
    sample.credits = 0.001
    XCTAssertEqual(LimitText.details(sample), "<0.01 credits")
  }

  @MainActor
  func testFreshIdentifiedReadingsNotifyAfterCrossingThreshold() async throws {
    let start = Date().addingTimeInterval(-90)
    func sample(_ used: Double, after seconds: Double) -> LimitReading {
      let window = LimitWindow(
        name: "Weekly", usedPercent: used, duration: .days(7),
        resetsAt: start.addingTimeInterval(.days(3)))
      return LimitReading(
        windows: [window], asOf: start.addingTimeInterval(seconds), accountID: "example")
    }
    let tool = FakeLimitTool([.success(sample(10, after: 0)), .success(sample(95, after: 60))])
    var messages: [String] = []
    let notifier = LimitNotifier(request: { true }, post: { messages.append("\($0) \($1)") })
    let model = LimitsModel(defaults: try makeDefaults(), notifier: notifier, read: tool.read)
    await model.setAlert(.low, enabled: true)
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.readings[.codex] != nil }
    XCTAssertTrue(messages.isEmpty)
    model.refresh(now: Date().addingTimeInterval(120))
    await settled(model) { $0.readings[.codex]?.windows.first?.usedPercent == 95 }
    XCTAssertEqual(messages, ["Codex · Weekly 5% left"])
  }

  func testReadersExposeOnlyTheAccountIdentifierNeededForAlerts() throws {
    let output =
      #"{"id":2,"result":{"accountId":"sample","rateLimits":{"primary":{"usedPercent":3}}}}"#
    XCTAssertEqual(try LimitReader.parseCodex(Data(output.utf8), now: now).accountID, "sample")
    XCTAssertEqual(try LimitReader.parseClaudeConfig(claudeConfig(cachedFor: "me")).accountID, "me")
  }

  func testFolderOverrideReachesOnlyTheSelectedToolAndUsageCopy() throws {
    let extra = LimitAccount(provider: .claude, folder: "/fixture/second")
    XCTAssertEqual(LimitReader.claudeConfigURL(for: extra).path, "/fixture/second/.claude.json")
    XCTAssertEqual(extra.environment, ["CLAUDE_CONFIG_DIR": "/fixture/second"])
    XCTAssertEqual(LimitProvider.codex.primary.environment, [:])
    let codex = LimitAccount(provider: .codex, folder: "/fixture/work")
    let output = try CommandRunner.run(
      "/bin/sh", arguments: ["-c", #"printf "%s" "$CODEX_HOME""#],
      environmentOverrides: codex.environment, timeLimitSeconds: 5, cancellation: nil)
    XCTAssertEqual(String(decoding: output.standardOutput, as: UTF8.self), "/fixture/work")
  }

  @MainActor
  func testExtraAccountsHaveSeparateReadingsAndAnonymousLabels() async throws {
    let defaults = try makeDefaults()
    var first = reading(used: 10)
    first.accountID = "first-private-id"
    var second = reading(used: 80)
    second.accountID = "second-private-id"
    let tool = FakeLimitTool([.success(first), .success(second), .success(second)])
    let model = LimitsModel(defaults: defaults, read: tool.read)
    let work = URL(fileURLWithPath: "/fixture/work")
    model.addFolder(work, for: .codex)
    model.addFolder(work, for: .codex)
    model.addFolder(work, for: .antigravity)
    XCTAssertTrue(tool.asked.isEmpty)
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.readings.count == 2 }
    XCTAssertEqual(
      model.visibleAccounts.map(model.label), ["Codex · Account 1", "Codex · Account 2"])
    let extra = try XCTUnwrap(model.visibleAccounts.last)
    model.menuBarMode = .limit
    XCTAssertEqual(model.menuBarText(spend: "$2", now: now), "20% left")
    model.setNickname("Work", for: extra)
    let reopened = LimitsModel(defaults: defaults, read: tool.read)
    XCTAssertEqual(
      reopened.visibleAccounts.map(reopened.label), ["Codex · Account 1", "Codex · Work"])
    XCTAssertTrue(reopened.readings.isEmpty)
    model.addFolder(URL(fileURLWithPath: "/fixture/duplicate"), for: .codex)
    await settled(model) { $0.readings.count == 3 }
    XCTAssertEqual(model.visibleAccounts.count, 2)
    model.removeAccount(extra)
    XCTAssertNil(model.readings[extra])
    XCTAssertEqual(model.visibleAccounts.count, 2)
  }

  @MainActor
  func testAccountFailureDoesNotBlockTheNextFolderButModelUseDoes() async throws {
    let tool = FakeLimitTool([
      .failure(LimitReader.ReadError.failed("oops@example.test")),
      .failure(LimitReader.ReadError.usedTheModel(.claude)),
      .success(reading(used: 50)),
    ])
    let model = LimitsModel(defaults: try makeDefaults(), read: tool.read)
    model.addFolder(URL(fileURLWithPath: "/fixture/second"), for: .claude)
    model.addFolder(URL(fileURLWithPath: "/fixture/third"), for: .claude)
    model.setProvider(.claude, enabled: true)
    let accounts = model.accounts(for: .claude)
    await settled(model) { $0.errors[accounts[1]] != nil }
    XCTAssertFalse(try XCTUnwrap(model.errors[accounts[0]]).contains("@"))
    XCTAssertFalse(model.canRead(accounts[2], now: now, manual: true))
    XCTAssertEqual(tool.asked, [.claude, .claude])
  }

  @MainActor
  func testRemovingAnAccountCancelsItsReadAndRejectsLateResults() async throws {
    let started = expectation(description: "reading extra folder")
    let stopped = expectation(description: "cancelled")
    let sample = reading(used: 30)
    let model = LimitsModel(
      defaults: try makeDefaults(),
      read: { account, cancellation in
        guard account.folder != nil else { return sample }
        let gate = DispatchSemaphore(value: 0)
        cancellation.withStopAction({ gate.signal() }) {
          started.fulfill()
          gate.wait()
        }
        stopped.fulfill()
        return sample
      })
    model.addFolder(URL(fileURLWithPath: "/fixture/second"), for: .codex)
    model.setProvider(.codex, enabled: true)
    await fulfillment(of: [started], timeout: 3)
    let extra = try XCTUnwrap(model.visibleAccounts.last)
    model.removeAccount(extra)
    await fulfillment(of: [stopped], timeout: 3)
    XCTAssertEqual(model.visibleAccounts, [.codex])
    XCTAssertEqual(model.readings, [.codex: sample])
  }

  @MainActor
  func testFreshDuplicateWinsAndOneLoginOnlyAlertsOnce() async throws {
    let time = Date().addingTimeInterval(-100)
    func sample(_ used: Double, _ seconds: Double) -> LimitReading {
      let window = LimitWindow(
        name: "Session", usedPercent: used, duration: .hours(5),
        resetsAt: time.addingTimeInterval(.hours(2)))
      return LimitReading(
        windows: [window], asOf: time.addingTimeInterval(seconds),
        accountID: seconds == 0 ? " same " : "same")
    }
    let tool = FakeLimitTool([
      .success(sample(20, -800)), .success(sample(10, 0)),
      .success(sample(85, 10)), .success(sample(86, 20)),
    ])
    var messages: [String] = []
    let notifier = LimitNotifier(request: { true }, post: { _, body in messages.append(body) })
    let model = LimitsModel(defaults: try makeDefaults(), notifier: notifier, read: tool.read)
    await model.setAlert(.low, enabled: true)
    model.menuBarMode = .limit
    model.menuBarProvider = .claude
    model.addFolder(URL(fileURLWithPath: "/fixture/other"), for: .claude)
    model.setProvider(.claude, enabled: true)
    await settled(model) { $0.readings.count == 2 }
    XCTAssertEqual(model.visibleAccounts.count, 1)
    XCTAssertEqual(model.menuBarText(spend: "$1", now: Date()), "90% left")
    model.refresh(now: Date().addingTimeInterval(120))
    let other = model.accounts(for: .claude)[1]
    await settled(model) { $0.readings[other]?.asOf == time.addingTimeInterval(20) }
    XCTAssertEqual(messages, ["15% left"])
  }

  @MainActor
  func testRemovedFolderCanStillPauseItsToolBeforeAnotherRead() async throws {
    let started = expectation(description: "second folder running")
    let sample = reading(used: 30)
    let model = LimitsModel(
      defaults: try makeDefaults(),
      read: { account, cancellation in
        guard let folder = account.folder else { return sample }
        guard folder == "/fixture/second" else {
          XCTFail("The next folder must not run")
          return sample
        }
        let gate = DispatchSemaphore(value: 0)
        cancellation.withStopAction({ gate.signal() }) {
          started.fulfill()
          gate.wait()
        }
        throw LimitReader.ReadError.usedTheModel(.claude)
      })
    model.addFolder(URL(fileURLWithPath: "/fixture/second"), for: .claude)
    model.addFolder(URL(fileURLWithPath: "/fixture/third"), for: .claude)
    model.setProvider(.claude, enabled: true)
    await fulfillment(of: [started], timeout: 3)
    let accounts = model.accounts(for: .claude)
    model.removeAccount(accounts[1])
    await settled(model) { $0.errors[accounts[2]] != nil }
    XCTAssertNil(model.errors[accounts[1]])
    XCTAssertFalse(model.canRead(accounts[2], now: now, manual: true))
  }

  func testOnlyRecognizedServiceIncidentsHaveBadges() {
    func parse(_ indicator: String) -> ProviderStatus? {
      ProviderStatus.parse(Data(#"{"status":{"indicator":"\#(indicator)"}}"#.utf8))
    }
    XCTAssertNil(parse("none"))
    XCTAssertNil(parse("unexpected"))
    XCTAssertNil(ProviderStatus.parse(Data("offline".utf8)))
    XCTAssertEqual(parse("minor"), .minor)
    XCTAssertEqual(parse("major"), .major)
    XCTAssertEqual(parse("critical"), .critical)
    XCTAssertEqual(parse("maintenance"), .maintenance)
    XCTAssertEqual(LimitProvider.claude.statusPage?.absoluteString, "https://status.claude.com")
    XCTAssertEqual(LimitProvider.codex.statusPage?.absoluteString, "https://status.openai.com")
    XCTAssertNil(LimitProvider.antigravity.statusPage)
  }

  @MainActor
  func testStatusIsPerEnabledProviderEvenIfTheToolFails() async throws {
    let requests = OSAllocatedUnfairLock(initialState: [URL]())
    let model = LimitsModel(
      defaults: try makeDefaults(),
      loadStatus: { page in
        requests.withLock {
          $0.append(page)
          return $0.count == 1 ? .minor : nil
        }
      },
      read: { _, _ in throw LimitReader.ReadError.failed("offline") })
    model.refresh()
    model.setProvider(.antigravity, enabled: true)
    await settled(model) { $0.errors[LimitProvider.antigravity.primary] != nil }
    XCTAssertEqual(requests.withLock { $0.count }, 0)
    model.addFolder(URL(fileURLWithPath: "/fixture/work"), for: .codex)
    model.setProvider(.codex, enabled: true)
    await settled(model) { $0.statuses[.codex] == .minor && $0.errors.count == 3 }
    model.refresh(now: Date().addingTimeInterval(120), manual: true)
    await Task.yield()
    let page = try XCTUnwrap(LimitProvider.codex.statusPage)
    XCTAssertEqual(requests.withLock { $0 }, [page])
    model.refresh(now: Date().addingTimeInterval(301))
    await settled(model) { $0.statuses.isEmpty }
    XCTAssertEqual(requests.withLock { $0 }, [page, page])
    XCTAssertEqual(model.errors.count, 3)
  }

  @MainActor
  func testDisableAndReenableRejectsALateOutageReport() async throws {
    let started = expectation(description: "first request started")
    let cancelled = expectation(description: "first request cancelled")
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let model = LimitsModel(
      defaults: try makeDefaults(),
      loadStatus: { _ in
        let first = calls.withLock { count in
          count += 1
          return count == 1
        }
        if first {
          started.fulfill()
          do {
            try await Task.sleep(nanoseconds: 10_000_000_000)
          } catch {
            cancelled.fulfill()
          }
          return .critical
        }
        return .maintenance
      },
      read: { _, _ in throw LimitReader.ReadError.timedOut(.claude) })
    var shown: [ProviderStatus] = []
    let subscription = model.$statuses.compactMap { $0[.claude] }.sink { shown.append($0) }
    model.setProvider(.claude, enabled: true)
    await fulfillment(of: [started], timeout: 3)
    model.setProvider(.claude, enabled: false)
    model.setProvider(.claude, enabled: true)
    await fulfillment(of: [cancelled], timeout: 3)
    await settled(model) { $0.statuses[.claude] == .maintenance }
    model.setProvider(.claude, enabled: false)
    XCTAssertTrue(model.statuses.isEmpty)
    XCTAssertEqual(shown, [.maintenance])
    withExtendedLifetime(subscription) {}
  }

  // MARK: Helpers

  private func window(used: Double, resetsIn: TimeInterval) -> LimitWindow {
    LimitWindow(
      name: "Weekly", usedPercent: used, duration: .days(7),
      resetsAt: now.addingTimeInterval(resetsIn))
  }

  private func reading(used: Double) -> LimitReading {
    LimitReading(windows: [window(used: used, resetsIn: .days(1))], asOf: now)
  }

  private func claudeOutput(_ text: String, status: Int32 = 0) -> CommandRunner.Output {
    CommandRunner.Output(status: status, standardOutput: Data(text.utf8), standardError: Data())
  }

  private func claudeConfig(cachedFor account: String) -> Data {
    Data(
      """
      {"oauthAccount":{"accountUuid":"me"},"cachedUsageUtilization":{
        "accountUuid":"\(account)","fetchedAtMs":1800000000000,"utilization":{"five_hour":null,"limits":[
          {"kind":"session","percent":40,"resets_at":"2027-01-15T09:00:00.000000+00:00","scope":null},
          {"kind":"weekly_all","percent":15,"percent_precise":14.3,"resets_at":"2027-01-16T08:00:00+00:00","scope":null},
          {"kind":"weekly_scoped","percent":0,"resets_at":null,"scope":{"model":{"display_name":"Opus"}}}]}}}
      """.utf8)
  }

  private func makeDefaults() throws -> UserDefaults {
    let name = "SubscriptionLimitsTests-\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    addTeardownBlock { defaults.removePersistentDomain(forName: name) }
    return defaults
  }

  @MainActor
  private func settled(_ model: LimitsModel, until done: @escaping (LimitsModel) -> Bool) async {
    let settled = expectation(description: "read finished")
    settled.assertForOverFulfill = false
    // objectWillChange fires before the change; look once it has landed.
    let subscription = model.objectWillChange.receive(on: DispatchQueue.main).sink {
      if done(model) { settled.fulfill() }
    }
    if done(model) { settled.fulfill() }
    await fulfillment(of: [settled], timeout: 3)
    withExtendedLifetime(subscription) {}
  }
}

private final class FakeLimitTool: Sendable {
  private struct State {
    var answers: [Result<LimitReading, Error>]
    var asked: [LimitProvider] = []
  }
  private let state: OSAllocatedUnfairLock<State>

  init(_ answers: [Result<LimitReading, Error>]) {
    state = OSAllocatedUnfairLock(uncheckedState: State(answers: answers))
  }

  var asked: [LimitProvider] { state.withLock { $0.asked } }

  @Sendable func read(_ account: LimitAccount, _: RefreshCancellation) throws -> LimitReading {
    try state.withLockUnchecked { state in
      state.asked.append(account.provider)
      return state.answers.isEmpty
        ? .failure(LimitReader.ReadError.noLimits(account.provider)) : state.answers.removeFirst()
    }.get()
  }
}

extension LimitAccount {
  fileprivate static let codex = LimitProvider.codex.primary
  fileprivate static let claude = LimitProvider.claude.primary
}

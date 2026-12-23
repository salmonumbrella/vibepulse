import Foundation

struct LimitWindow: Codable, Equatable, Identifiable, Sendable {
  let id: String
  /// Set only for a limit on part of the plan, such as one model.
  let title: String?
  let usedPercent: Double
  let windowMinutes: Int?
  let resetsAt: Date?

  var leftPercent: Double { min(100, max(0, 100 - usedPercent)) }

  func hasReset(by now: Date) -> Bool { resetsAt.map { $0 <= now } ?? false }

  /// Assumes use goes on at this window's average speed so far. Nil when there is too little to
  /// go on: no use yet, a limit already used up, or less than 5% of the window behind us.
  func pace(at observedAt: Date) -> LimitPace? {
    guard let resetsAt, let windowMinutes, usedPercent > 0, usedPercent < 100 else { return nil }
    let length = Double(windowMinutes) * 60
    let elapsed = length - resetsAt.timeIntervalSince(observedAt)
    guard elapsed >= length * 0.05, elapsed < length else { return nil }
    let runsOut = observedAt.addingTimeInterval((100 - usedPercent) / usedPercent * elapsed)
    return runsOut < resetsAt ? .runsOut(runsOut) : .lastsUntilReset
  }
}

enum LimitPace: Equatable, Sendable {
  case lastsUntilReset
  case runsOut(Date)
}

/// Amounts reported beside the limits. They never count toward spend.
struct LimitExtras: Codable, Equatable, Sendable {
  var plan: String?
  /// Nil means unknown. Zero means the provider reported a balance of zero.
  var creditsLeft: Double?
  var bankedResets: Int?

  var isEmpty: Bool { self == LimitExtras() }
}

/// One account's limits at one moment.
struct LimitReading: Codable, Equatable, Identifiable, Sendable {
  let providerID: String
  let observedAt: Date
  let windows: [LimitWindow]
  var extras: LimitExtras?
  /// A salted hash of the account. Nil when the provider named no account; those are never saved.
  var accountKey: String?
  /// True for a reading carried over from an earlier refresh or launch.
  var isStale = false
  /// The extra folder it was read from, or empty for the usual one. Never saved.
  var source = ""

  var id: String { "\(providerID)/\(accountKey ?? "")" }

  private enum CodingKeys: String, CodingKey {
    case providerID, observedAt, windows, extras, accountKey
  }
}

enum LimitFailure: Error, Equatable, Sendable {
  case notInstalled
  case signedOut
  case keyRejected
  case timedOut
  /// The tool answered in a way this version cannot use. Asking again will not help.
  case unsupported
  case failed

  var message: String {
    switch self {
    case .notInstalled: return "not installed"
    case .signedOut: return "signed out"
    case .keyRejected: return "did not accept the key"
    case .timedOut: return "took too long"
    case .unsupported: return "needs an update"
    case .failed: return "could not refresh"
    }
  }
}

/// What a provider answered. `identity` can hold an email, so it is never saved or shown.
struct LimitResult: Equatable, Sendable {
  let providerID: String
  let identity: String?
  let result: Result
  var source = ""

  enum Result: Equatable, Sendable {
    case reading(LimitReading)
    case failure(LimitFailure)
  }
}

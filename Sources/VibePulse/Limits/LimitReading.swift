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
}

/// One account's limits at one moment.
struct LimitReading: Codable, Equatable, Identifiable, Sendable {
  let providerID: String
  let observedAt: Date
  let windows: [LimitWindow]
  /// A salted hash of the account. Nil when the provider named no account; those are never saved.
  var accountKey: String?
  /// True for a reading carried over from an earlier refresh or launch.
  var isStale = false

  var id: String { "\(providerID)/\(accountKey ?? "")" }

  private enum CodingKeys: String, CodingKey {
    case providerID, observedAt, windows, accountKey
  }
}

enum LimitFailure: Error, Equatable, Sendable {
  case notInstalled
  case signedOut
  case timedOut
  /// The tool answered in a way this version cannot use. Asking again will not help.
  case unsupported
  case failed

  var message: String {
    switch self {
    case .notInstalled: return "not installed"
    case .signedOut: return "signed out"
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

  enum Result: Equatable, Sendable {
    case reading(LimitReading)
    case failure(LimitFailure)
  }
}

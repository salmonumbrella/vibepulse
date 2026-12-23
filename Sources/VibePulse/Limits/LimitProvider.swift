import Foundation

struct LimitRequest: Sendable {
  var now = Date()
}

/// A service whose limits VibePulse can read. Adding one means writing its `read`.
struct LimitProvider: Identifiable, Sendable {
  let id: String
  let displayName: String
  /// Blocks while it works, so it runs off the main thread. A failure is a result like any
  /// other, so one provider can never stop the rest.
  let read: @Sendable (LimitRequest) -> [LimitResult]

  static let all: [LimitProvider] = [.codex, .claude]
}

extension LimitProvider {
  /// Turns a throwing reader for one account into a result.
  static func results(
    for providerID: String, _ body: () throws -> (identity: String?, reading: LimitReading)
  ) -> [LimitResult] {
    do {
      let (identity, reading) = try body()
      return [
        LimitResult(providerID: providerID, identity: identity, result: .reading(reading))
      ]
    } catch {
      let failure = error as? LimitFailure ?? .failed
      return [LimitResult(providerID: providerID, identity: nil, result: .failure(failure))]
    }
  }
}

/// Finds a command the way VibePulse finds agentsview. Apps opened from Finder have a short PATH.
enum ToolLocator {
  static func find(
    _ name: String, searchPaths: [String] = UsageFetcher.buildSearchPaths(),
    isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
  ) throws -> URL {
    guard let path = searchPaths.map({ $0 + "/" + name }).first(where: isExecutable) else {
      throw LimitFailure.notInstalled
    }
    return URL(fileURLWithPath: path)
  }

  static func environment() -> [String: String] {
    var environment = ProcessInfo.processInfo.environment
    environment["PATH"] = UsageFetcher.buildSearchPaths().joined(separator: ":")
    return environment
  }
}

/// Reads untyped JSON without trusting it.
enum LimitJSON {
  static func number(_ value: Any?) -> Double? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
      number.doubleValue.isFinite
    else { return nil }
    return number.doubleValue
  }

  static func text(_ value: Any?) -> String? {
    guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty
    else { return nil }
    return text
  }
}

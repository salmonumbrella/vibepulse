import Foundation

struct LimitRequest: Sendable {
  var now = Date()
  /// Another folder the tool is signed in from. Nil means its usual one.
  var folder: String?
  /// Set only for providers with a `keyServer`.
  var apiKey: String?
}

/// A service whose limits VibePulse can read. Adding one means writing its `read`.
struct LimitProvider: Identifiable, Sendable {
  let id: String
  let displayName: String
  /// The tool's own setting for using another folder. Nil when it has none.
  var folderVariable: String?
  /// A public page run on Statuspage.
  var statusPage: URL?
  /// Where an API key is sent. Nil for tools that hold their own login.
  var keyServer: String?
  /// Blocks while it works, so it runs off the main thread. A failure is a result like any
  /// other, so one provider can never stop the rest.
  let read: @Sendable (LimitRequest) -> [LimitResult]

  /// Reads the usual folder, then each extra one.
  func readAll(
    folders: [String], keys: ServerTokenStoring, now: Date = Date()
  ) -> [LimitResult] {
    if let keyServer {
      guard let key = try? keys.read(server: keyServer), !key.isEmpty else {
        return Self.results(for: id) { throw LimitFailure.signedOut }
      }
      return read(LimitRequest(now: now, apiKey: key))
    }
    let extra = folderVariable == nil ? [] : folders
    return read(LimitRequest(now: now))
      + extra.flatMap { folder in
        read(LimitRequest(now: now, folder: folder)).map { result in
          var result = result
          result.source = folder
          return result
        }
      }
  }

  static let all: [LimitProvider] = [.codex, .claude, .openRouter, .zai]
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

  static func environment(_ variable: String, folder: String?) -> [String: String] {
    var environment = ProcessInfo.processInfo.environment
    environment["PATH"] = UsageFetcher.buildSearchPaths().joined(separator: ":")
    if let folder { environment[variable] = folder }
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

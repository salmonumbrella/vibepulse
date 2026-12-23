import CryptoKit
import Foundation

/// What VibePulse last saw. This is a cache: deleting it loses nothing but a few minutes.
struct LimitsSnapshot: Codable, Equatable, Sendable {
  static let currentVersion = 1

  var schemaVersion = Self.currentVersion
  var refreshIntervalSeconds: Int
  var readings: [LimitReading]
}

struct LimitsStorage: Sendable {
  let directory: URL

  private var cacheURL: URL { directory.appendingPathComponent("limits.json") }
  /// Kept apart from the cache, so clearing the cache does not change every account key and
  /// orphan the history saved under them.
  private var saltURL: URL { directory.appendingPathComponent("limits-salt") }

  static func standard() -> LimitsStorage {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return LimitsStorage(directory: base.appendingPathComponent("VibePulse", isDirectory: true))
  }

  func load() throws -> LimitsSnapshot? {
    guard FileManager.default.fileExists(atPath: cacheURL.path) else { return nil }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let snapshot = try decoder.decode(LimitsSnapshot.self, from: Data(contentsOf: cacheURL))
    return snapshot.schemaVersion == LimitsSnapshot.currentVersion ? snapshot : nil
  }

  func save(_ snapshot: LimitsSnapshot) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = .sortedKeys
    try writePrivately(encoder.encode(snapshot), to: cacheURL)
  }

  /// Read or create the salt. If that fails, callers keep readings in memory only.
  func salt() throws -> SymmetricKey {
    if FileManager.default.fileExists(atPath: saltURL.path) {
      let data = try Data(contentsOf: saltURL)
      guard data.count == 32 else { throw CocoaError(.fileReadCorruptFile) }
      return SymmetricKey(data: data)
    }
    let key = SymmetricKey(size: .bits256)
    try writePrivately(key.withUnsafeBytes { Data($0) }, to: saltURL)
    return key
  }

  static func accountKey(providerID: String, identity: String, salt: SymmetricKey) -> String {
    HMAC<SHA256>.authenticationCode(for: Data("\(providerID)\u{0}\(identity)".utf8), using: salt)
      .prefix(16).map { String(format: "%02x", $0) }.joined()
  }

  private func writePrivately(_ data: Data, to url: URL) throws {
    let files = FileManager.default
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    // Create the file with its final permissions, then swap it in.
    let temporary = directory.appendingPathComponent(
      ".\(url.lastPathComponent)-\(UUID().uuidString)")
    guard
      files.createFile(
        atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600])
    else { throw CocoaError(.fileWriteUnknown) }
    guard rename(temporary.path, url.path) == 0 else {
      try? files.removeItem(at: temporary)
      throw CocoaError(.fileWriteUnknown)
    }
  }
}

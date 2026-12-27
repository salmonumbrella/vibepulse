import Foundation

package struct ExportFiles {
  package static let standard = FileManager.default.urls(
    for: .applicationSupportDirectory,
    in: .userDomainMask
  ).first.map { ExportFiles(directory: $0.appendingPathComponent("VibePulse")) }

  package let directory: URL
  package init(directory: URL) { self.directory = directory }

  package enum Kind: String { case spend, limits }

  private func url(_ kind: Kind) -> URL {
    directory.appendingPathComponent("\(kind.rawValue)-export.json")
  }

  package func remove(_ kind: Kind) { unlink(url(kind).path) }

  package func publish(_ value: some Encodable, as kind: Kind) {
    let files = FileManager.default
    let temporary = directory.appendingPathComponent(UUID().uuidString)
    do {
      try files.createDirectory(at: directory, withIntermediateDirectories: true)
      let data = try JSONEncoder().encode(value)
      defer { try? files.removeItem(at: temporary) }
      guard
        files.createFile(
          atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]),
        rename(temporary.path, url(kind).path) == 0
      else { throw CocoaError(.fileWriteUnknown) }
    } catch {
      remove(kind)
    }
  }

  package func readLimits() throws -> Limits {
    let limits = try JSONDecoder().decode(Limits.self, from: Data(contentsOf: url(.limits)))
    guard limits.valid else { throw CocoaError(.fileReadCorruptFile) }
    return limits
  }

  package func run(_ arguments: [String], zone: TimeZone = .current, output: (Data) -> Void)
    -> Int32
  {
    guard arguments.count == 2, arguments[1] == "--json", let kind = Kind(rawValue: arguments[0])
    else { return 2 }
    do {
      // Re-encode only contract fields, even if the file contains extra keys.
      switch kind {
      case .spend:
        let data = try Data(contentsOf: url(kind))
        let spend = try JSONDecoder().decode(Spend.self, from: data)
        guard spend.timeZone == zone.identifier else { return 3 }
        guard spend.valid(in: zone) else { return 1 }
        output(try JSONEncoder().encode(spend))
      case .limits:
        output(try JSONEncoder().encode(readLimits()))
      }
      return 0
    } catch CocoaError.fileReadNoSuchFile {
      return 3
    } catch {
      return 1
    }
  }
}

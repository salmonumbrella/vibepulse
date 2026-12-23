import Foundation

/// `VibePulse limits --json`: prints what the app last saw. It contacts nothing.
enum LimitsCommand {
  struct Output: Codable, Equatable {
    struct Reading: Codable, Equatable {
      let provider: String
      /// Opaque and stable on this Mac. It is not an email or a hash someone else can check.
      let account: String
      let observedAt: Date
      let windows: [Window]
    }
    struct Window: Codable, Equatable {
      let id: String
      let title: String?
      let usedPercent: Double
      let windowMinutes: Int?
      let resetsAt: Date?
    }
    var schemaVersion = 1
    /// A reading older than about twice this means the app is closed or cannot refresh.
    let refreshIntervalSeconds: Int?
    let readings: [Reading]
  }

  /// Nil when the arguments are not this command, so the app should start as usual.
  static func run(
    arguments: [String], storage: LimitsStorage,
    write: (Data) -> Void = { FileHandle.standardOutput.write($0) },
    writeError: (String) -> Void = { FileHandle.standardError.write(Data($0.utf8)) }
  ) -> Int32? {
    guard arguments.first == "limits" else { return nil }
    guard arguments == ["limits", "--json"] else {
      writeError("usage: VibePulse limits --json\n")
      return 64
    }
    do {
      var data = try encode(output(from: storage.load()))
      data.append(0x0A)
      write(data)
      return 0
    } catch {
      // The decoding error can quote the file, so leave it out.
      writeError("VibePulse could not read its saved limits.\n")
      return 1
    }
  }

  static func output(from snapshot: LimitsSnapshot?) -> Output {
    Output(
      refreshIntervalSeconds: snapshot?.refreshIntervalSeconds,
      readings: (snapshot?.readings ?? []).compactMap { reading in
        guard let account = reading.accountKey else { return nil }
        return Output.Reading(
          provider: reading.providerID, account: account, observedAt: reading.observedAt,
          windows: reading.windows.map {
            Output.Window(
              id: $0.id, title: $0.title, usedPercent: $0.usedPercent,
              windowMinutes: $0.windowMinutes, resetsAt: $0.resetsAt)
          })
      })
  }

  private static func encode(_ output: Output) throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(output)
  }
}

import Foundation

extension Calendar {
  package func startOfNextDay(after dayStart: Date) -> Date? {
    date(byAdding: .day, value: 1, to: dayStart).map { startOfDay(for: $0) }
  }
}

// Contract fields that can be null must still be present.
@propertyWrapper
package struct Nullable<Value: Codable>: Codable {
  package var wrappedValue: Value?
  package init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }
  package init(from decoder: Decoder) throws { wrappedValue = try Value?(from: decoder) }
  package func encode(to encoder: Encoder) throws { try wrappedValue.encode(to: encoder) }
}

package struct Spend: Codable {
  package struct Agent: Codable {
    package let id, label: String
    @Nullable package var cost: Double?
    @Nullable package var observedAt: Int?

    package init(id: String, label: String, cost: Double?, observedAt: Int?) {
      self.id = id
      self.label = label
      self.cost = cost
      self.observedAt = observedAt
    }
  }

  package var schemaVersion = 1
  package var currency = "USD"
  package var refreshSeconds: Int
  package let day, timeZone, scope: String
  package let dayEnd: Int
  package let includeAutomated: Bool
  package var agents: [Agent]
  package var observedAt: Int

  package init(
    refreshSeconds: Int, day: String, timeZone: String, dayEnd: Int,
    scope: String, includeAutomated: Bool, agents: [Agent], observedAt: Int
  ) {
    self.refreshSeconds = refreshSeconds
    self.day = day
    self.timeZone = timeZone
    self.dayEnd = dayEnd
    self.scope = scope
    self.includeAutomated = includeAutomated
    self.agents = agents
    self.observedAt = observedAt
  }

  func valid(in zone: TimeZone) -> Bool {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let date = Date(timeIntervalSince1970: Double(observedAt))
    let start = calendar.startOfDay(for: date)
    guard
      calendar.startOfNextDay(after: start)?.timeIntervalSince1970 == Double(dayEnd)
    else { return false }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = zone
    formatter.dateFormat = "yyyy-MM-dd"
    return schemaVersion == 1 && currency == "USD" && refreshSeconds > 0
      && ["local", "server"].contains(scope) && day == formatter.string(from: date)
      && (agents.compactMap(\.observedAt).max() ?? observedAt) == observedAt
      && agents.allSatisfy {
        !$0.id.isEmpty && !$0.label.isEmpty && ($0.cost ?? 0) >= 0
          && ($0.cost == nil || $0.observedAt != nil)
          && Double($0.observedAt ?? observedAt) >= start.timeIntervalSince1970
      }
  }
}

package struct Limits: Codable {
  package struct Window: Codable {
    package let name: String
    package let usedPercent: Double
    @Nullable package var windowMinutes: Int?
    @Nullable package var resetsAt: Int?

    package init(name: String, usedPercent: Double, windowMinutes: Int?, resetsAt: Int?) {
      self.name = name
      self.usedPercent = usedPercent
      self.windowMinutes = windowMinutes
      self.resetsAt = resetsAt
    }
  }

  package struct Reading: Codable {
    package let provider: String
    package let accountKey: UUID
    package let observedAt: Int
    package var stale: Bool
    package let windows: [Window]

    package init(
      provider: String, accountKey: UUID, observedAt: Int, stale: Bool, windows: [Window]
    ) {
      self.provider = provider
      self.accountKey = accountKey
      self.observedAt = observedAt
      self.stale = stale
      self.windows = windows
    }
  }

  package var schemaVersion = 1
  package var refreshSeconds: Int
  package let readings: [Reading]

  package init(refreshSeconds: Int, readings: [Reading]) {
    self.refreshSeconds = refreshSeconds
    self.readings = readings
  }

  var valid: Bool {
    schemaVersion == 1 && refreshSeconds > 0
      && readings.allSatisfy { reading in
        !reading.provider.isEmpty && reading.observedAt > 0 && !reading.windows.isEmpty
          && reading.windows.allSatisfy {
            !$0.name.isEmpty && (0...100).contains($0.usedPercent) && ($0.windowMinutes ?? 1) > 0
          }
      }
  }
}

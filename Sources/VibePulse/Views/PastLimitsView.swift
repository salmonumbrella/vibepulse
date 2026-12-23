import SwiftUI

struct PastLimitsView: View {
  @EnvironmentObject private var model: AppModel
  @ObservedObject var limits: LimitsModel
  let reading: LimitReading
  let window: LimitWindow

  var body: some View {
    let past = limits.pastWindows(for: reading, window: window, now: Date())
    VStack(alignment: .leading, spacing: 4) {
      Picker("Compare with", selection: agentSelection) {
        Text("No agent").tag(String?.none)
        ForEach(model.discoveredAgents) { agent in
          Text(agent.displayName).tag(Optional(agent.rawValue))
        }
      }
      ForEach(past.prefix(4)) { week in
        HStack {
          Text("Week to \(week.end.formatted(.dateTime.month().day()))")
          Spacer()
          Text("\(week.isComplete ? "" : "at least ")\(Int(week.usedPercent.rounded()))% used")
          if let spend = week.spend {
            Text("~\(Formatters.currencyString(spend))").monospacedDigit()
          }
        }
      }
      Text(
        past.isEmpty
          ? "Past weeks appear here after a reset."
          : "Spend is what the agent's tokens would cost, matched to the nearest whole day."
      )
      .foregroundColor(.secondary)
      .fixedSize(horizontal: false, vertical: true)
    }
    .font(.caption)
  }

  private var agentSelection: Binding<String?> {
    Binding(
      get: { limits.comparisonAgents[reading.providerID] },
      set: { limits.setComparisonAgent($0, for: reading.providerID) })
  }
}

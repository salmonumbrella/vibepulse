import SwiftUI

struct LimitsSectionView: View {
  @ObservedObject var limits: LimitsModel
  @State private var showsAll = false
  @State private var expandedWindow: String?

  var body: some View {
    if limits.isEnabled {
      // Countdowns keep moving while the menu stays open.
      TimelineView(.periodic(from: .now, by: 60)) { timeline in
        content(now: timeline.date)
      }
    }
  }

  private func content(now: Date) -> some View {
    let readings = LimitsPresentation.tightestFirst(
      limits.readings.filter { !$0.windows.isEmpty }, now: now)
    let shown = showsAll ? readings : Array(readings.prefix(LimitsPresentation.visibleProviders))
    let hidden = readings.count - LimitsPresentation.visibleProviders

    return VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text("Limits left").font(.headline)
        Spacer()
        if limits.isRefreshing {
          ProgressView().controlSize(.mini)
        } else if let oldest = readings.map(\.observedAt).min() {
          Text("as of \(oldest.formatted(date: .omitted, time: .shortened))")
            .font(.caption).foregroundColor(.secondary)
        }
      }
      if readings.isEmpty && limits.failures.isEmpty {
        note(limits.isRefreshing ? "Reading limits…" : "No limits yet")
      }
      ForEach(shown) { reading in
        if let account = limits.accountLabel(for: reading) {
          note("\(name(reading.providerID)) · \(account)")
        }
        ForEach(reading.windows) { window in
          LimitRow(
            // Later rows name what they cover, such as one model.
            name: window.id == reading.windows.first?.id
              ? name(reading.providerID) : window.title ?? "",
            window: window, now: now
          )
          .contentShape(Rectangle())
          .onTapGesture { toggle(reading, window) }
          .accessibilityAddTraits(.isButton)
          .accessibilityHint("Shows how fast this limit is being used")
          if let pace = LimitsPresentation.paceText(
            window, observedAt: reading.observedAt, now: now)
          {
            note(pace)
          }
          if expandedWindow == key(reading, window) { history(reading, window, now: now) }
        }
        if let extras = reading.extras { note(LimitsPresentation.extrasText(extras)) }
        if reading.isStale {
          note("Last read \(reading.observedAt.formatted(.relative(presentation: .named)))")
        }
      }
      ForEach(limits.failures.sorted { $0.key < $1.key }, id: \.key) { id, failure in
        note("\(name(id)) \(failure.message)")
      }
      // Listed apart from the limits, so an outage shows even when nothing could be read.
      ForEach(limits.statuses.sorted { $0.key < $1.key }, id: \.key) { id, status in
        badge(status, providerID: id)
      }
      if hidden > 0 {
        Button(showsAll ? "Show fewer" : "\(hidden) more") { showsAll.toggle() }
          .buttonStyle(.borderless)
          .font(.caption)
      }
    }
  }

  @ViewBuilder
  private func badge(_ status: ProviderStatus, providerID: String) -> some View {
    let label = Label(
      "\(name(providerID)): \(status.title)",
      systemImage: status.level == .maintenance
        ? "wrench.fill" : "bolt.trianglebadge.exclamationmark"
    )
    .font(.caption)
    .help(status.detail ?? status.title)
    if let page = limits.providers.first(where: { $0.id == providerID })?.statusPage {
      Link(destination: page) { label }
    } else {
      label
    }
  }

  private func key(_ reading: LimitReading, _ window: LimitWindow) -> String {
    "\(reading.id)/\(window.id)"
  }

  private func toggle(_ reading: LimitReading, _ window: LimitWindow) {
    let key = key(reading, window)
    expandedWindow = expandedWindow == key ? nil : key
  }

  @ViewBuilder
  private func history(_ reading: LimitReading, _ window: LimitWindow, now: Date) -> some View {
    let length = Double(window.windowMinutes ?? 10080) * 60
    let samples = limits.history(
      for: reading, window: window, since: now.addingTimeInterval(-length))
    if samples.count < 2 {
      note("Not enough history yet")
    } else {
      LimitBurndownChart(samples: samples, longestGap: limits.longestHistoryGap)
    }
    if window.windowMinutes == PastLimitWindows.weekMinutes, reading.accountKey != nil {
      PastLimitsView(limits: limits, reading: reading, window: window)
    }
  }

  private func name(_ providerID: String) -> String {
    limits.providers.first { $0.id == providerID }?.displayName ?? providerID
  }

  private func note(_ text: String) -> some View {
    Text(text).font(.caption).foregroundColor(.secondary).lineLimit(1)
  }
}

private struct LimitRow: View {
  let name: String
  let window: LimitWindow
  let now: Date

  var body: some View {
    let expired = window.hasReset(by: now)
    let low = !expired && LimitsPresentation.isLow(window)
    HStack(spacing: 6) {
      Text(name).frame(width: 64, alignment: .leading)
      Text(LimitsPresentation.shortTitle(window)).frame(width: 40, alignment: .leading)
      ProgressView(value: expired ? 0 : window.leftPercent, total: 100)
        .tint(low ? .red : .accentColor)
      HStack(spacing: 2) {
        // Low is a symbol as well as a color.
        if low { Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.red) }
        Text(expired ? "–" : LimitsPresentation.percent(window)).monospacedDigit()
      }
      .frame(width: 48, alignment: .trailing)
      Text(LimitsPresentation.resetText(window, now: now))
        .foregroundColor(.secondary)
        .frame(width: 104, alignment: .leading)
    }
    .font(.caption)
    .lineLimit(1)
    .accessibilityElement(children: .combine)
  }
}

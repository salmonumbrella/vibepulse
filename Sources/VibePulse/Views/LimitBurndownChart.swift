import Charts
import SwiftUI

struct LimitBurndownChart: View {
  let samples: [QuotaSample]
  let longestGap: TimeInterval

  var body: some View {
    let period = LimitHistory.periods(samples).last ?? []
    let segments = LimitHistory.segments(period, longestGap: longestGap)
    Chart {
      if let last = period.last, let reset = last.resetsAt, let minutes = last.windowMinutes {
        // An even pace uses the whole limit exactly at the reset.
        LineMark(
          x: .value("Time", reset.addingTimeInterval(-Double(minutes) * 60)),
          y: .value("Left", 100), series: .value("Line", "even")
        )
        .foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [3]))
        LineMark(
          x: .value("Time", reset), y: .value("Left", 0), series: .value("Line", "even")
        )
        .foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [3]))
      }
      ForEach(segments.indices, id: \.self) { index in
        ForEach(segments[index], id: \.recordedAt) { sample in
          LineMark(
            x: .value("Time", sample.recordedAt),
            y: .value("Left", max(0, 100 - sample.usedPercent)),
            series: .value("Line", "\(index)"))
          PointMark(
            x: .value("Time", sample.recordedAt),
            y: .value("Left", max(0, 100 - sample.usedPercent))
          )
          .symbolSize(8)
        }
      }
    }
    .chartYScale(domain: 0...100)
    .frame(height: 90)
    .accessibilityLabel("Limit left over this window, against an even pace")
  }
}

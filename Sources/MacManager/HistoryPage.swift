import Charts
import SwiftUI

struct HistoryPage: View {
  @Bindable var monitor: Monitor
  private var range: TimeRange { monitor.historyRange }
  private var metric: Metric { monitor.historyMetric }
  @State private var cursor: Date?
  @State private var clear = false

  private func formatted(_ value: Double) -> String {
    if metric == .memory { return bytes(value, memory: true) }
    return metric.rate ? bytes(value) + "/s" : percent(value)
  }
  private var targets: [HistoryTarget] {
    var entries: [HistoryTarget] = [.mac]
    for group in ActivityGroup.allCases where group != .remainder {
      entries.append(HistoryTarget(key: .group(group), title: group.rawValue))
    }
    entries += monitor.activity.devices.map { .device($0) }.sorted { $0.title < $1.title }
    entries += (monitor.activity.members[.apps] ?? []).map { .row($0, grouped: true) }.sorted {
      $0.title < $1.title
    }
    if !entries.contains(monitor.target) { entries.append(monitor.target) }
    return entries
  }

  var body: some View {
    let points = monitor.archive.series(monitor.target.key, metric: metric, range: range)
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Picker("Workload", selection: $monitor.target) {
          ForEach(targets, id: \.self) { target in Text(target.title).tag(target) }
        }.frame(maxWidth: 360)
        Spacer()
        Picker("Time range", selection: $monitor.historyRange) {
          ForEach(TimeRange.allCases) { Text($0.label).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).frame(width: 320)
      }
      VStack(alignment: .leading, spacing: 20) {
        HStack {
          ForEach(Metric.allCases) { m in
            Button {
              monitor.historyMetric = m
            } label: {
              Label(m.rawValue, systemImage: m.symbol).fontWeight(.medium)
                .foregroundStyle(metric == m ? m.color : Color.secondary)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(metric == m ? m.color.opacity(0.12) : .clear, in: Capsule())
            }.buttonStyle(.plain).accessibilityAddTraits(metric == m ? .isSelected : [])
          }
          Spacer()
          Text(
            metric == .memory && monitor.target.key != .mac
              ? "Resident RAM (RSS)" : monitor.target.title
          ).lineLimit(1).foregroundStyle(.secondary)
        }
        if let last = points.last, let first = points.first {
          let peak = points.map(\.value).max() ?? 0
          let average = points.reduce(0.0) { $0 + $1.value } / Double(points.count)
          let focus =
            cursor.flatMap { time in
              points.min {
                abs($0.date.timeIntervalSince(time)) < abs($1.date.timeIntervalSince(time))
              }
            } ?? last
          HStack(spacing: 42) {
            stat(cursor == nil ? "Last reading" : "Selected", focus.value)
            stat("Sample average", average)
            stat("Peak", peak)
            Spacer()
            Text(focus.date, format: .dateTime.hour().minute().second()).monospacedDigit()
              .foregroundStyle(.secondary)
          }
          let ceiling = metric == .memory || metric.rate ? max(1, peak * 1.1) : 100
          let end = monitor.updated ?? last.date
          let start = min(first.date, end.addingTimeInterval(-10))
          Chart {
            ForEach(points) { p in
              LineMark(
                x: .value("Time", p.date), y: .value("Usage", p.value),
                series: .value("Interval", p.segment)
              )
              .foregroundStyle(metric.color).lineStyle(
                StrokeStyle(lineWidth: 2.25, lineJoin: .round))
            }
            RuleMark(x: .value("Reading", focus.date)).foregroundStyle(.secondary.opacity(0.45))
            PointMark(x: .value("Time", focus.date), y: .value("Usage", focus.value))
              .foregroundStyle(metric.color)
          }
          .chartYScale(domain: 0...ceiling).chartXScale(domain: start...end)
          .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in
              AxisGridLine()
              AxisValueLabel { if let number = value.as(Double.self) { Text(formatted(number)) } }
            }
          }
          .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { value in
              AxisGridLine()
              AxisValueLabel {
                if let date = value.as(Date.self) {
                  if end.timeIntervalSince(start) < 300 {
                    Text(date, format: .dateTime.hour().minute().second())
                  } else {
                    Text(date, format: .dateTime.hour().minute())
                  }
                }
              }
            }
          }
          .chartOverlay { proxy in
            GeometryReader { geo in
              Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                if case .active(let location) = phase, let frame = proxy.plotFrame {
                  if let date = proxy.value(atX: location.x - geo[frame].minX, as: Date.self) {
                    let nearest = points.min {
                      abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
                    }?.date
                    if cursor != nearest { cursor = nearest }
                  }
                } else {
                  cursor = nil
                }
              }
            }
          }
          Text(
            "\(points.count) \(points.count == 1 ? "reading" : "readings") since \(first.date.formatted(date:.abbreviated,time:.standard)) · Up to \(range.label) · Move over the chart to inspect a reading."
          )
          .font(.callout).foregroundStyle(.secondary)
        } else {
          ContentUnavailableView(
            "No readings in this range", systemImage: "chart.xyaxis.line",
            description: Text(
              "Try another metric or time range. Some processes don’t expose every counter.")
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }.padding(22).background(.background, in: RoundedRectangle(cornerRadius: 18))
      HStack {
        Text(
          "History stays in memory for up to 24 hours. Quit to discard it. Right-click a process to view its history."
        )
        .foregroundStyle(.secondary)
        Spacer()
        Button("Clear History…") { clear = true }
      }
    }.onChange(of: metric) { cursor = nil }.onChange(of: range) { cursor = nil }.onChange(
      of: monitor.target
    ) { cursor = nil }
    .alert("Clear monitoring history?", isPresented: $clear) {
      Button("Clear", role: .destructive) {
        monitor.archive = ActivityArchive()
        monitor.history = [:]
        monitor.coreHistory = CoreHistory()
        monitor.check = LoadCheck()
      }
      Button("Cancel", role: .cancel) {}
    }
  }
  private func stat(_ title: String, _ value: Double) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).foregroundStyle(.secondary)
      Text(formatted(value)).font(.system(size: 26, weight: .semibold, design: .rounded))
        .monospacedDigit()
    }
  }
}

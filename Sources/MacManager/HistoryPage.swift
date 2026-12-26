import Charts
import SwiftUI

struct HistoryPage: View {
  @Bindable var monitor: Monitor
  private var range: TimeRange { monitor.historyRange }
  private var metric: Metric { monitor.historyMetric }
  @State private var clear = false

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
        }.frame(maxWidth: 360, alignment: .leading)
        Spacer()
        Picker("Time range", selection: $monitor.historyRange) {
          ForEach(TimeRange.allCases) { Text($0.label).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).frame(width: 284)
      }
      VStack(alignment: .leading, spacing: 20) {
        Picker("Resource", selection: $monitor.historyMetric) {
          ForEach(Metric.allCases) { m in
            Text(m == .memory && monitor.target.key != .mac ? "RAM (RSS)" : m.rawValue).tag(m)
          }
        }.labelsHidden().pickerStyle(.segmented).fixedSize().frame(
          maxWidth: .infinity, alignment: .leading)
        if let last = points.last, let first = points.first {
          HistoryPlot(
            points: points, first: first, last: last, end: monitor.updated ?? last.date,
            metric: metric
          )
          .id(PlotKey(target: monitor.target.key, metric: metric, range: range))
          Text(
            "\(points.count) \(points.count == 1 ? "reading" : "readings") since \(first.date.formatted(date:.abbreviated,time:.standard)) · Up to \(range.label) · Use ← and → or hover to inspect."
          )
          .font(.callout).foregroundStyle(Color.supportingText)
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
        .foregroundStyle(Color.supportingText)
        Spacer()
        Button("Clear History…") { clear = true }
      }
    }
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
}

private struct PlotKey: Hashable {
  let target: HistoryKey
  let metric: Metric
  let range: TimeRange
}

// Cursor changes redraw only the plot, without rebuilding the workload picker
// or retrieving a new series from the archive.
private struct HistoryPlot: View {
  let points: [HistoryPoint]
  let first: HistoryPoint
  let last: HistoryPoint
  let end: Date
  let metric: Metric
  @State private var cursor: Date?
  @FocusState private var inspecting: Bool
  private func step(_ direction: Int) {
    inspecting = true
    cursor = points.adjacent(to: cursor, direction: direction)?.date
  }
  private func formatted(_ value: Double) -> String {
    if metric == .memory { return bytes(value, memory: true) }
    return metric.rate ? bytes(value) + "/s" : percent(value)
  }
  var body: some View {
    let peak = points.reduce(0.0) { max($0, $1.value) }
    let average = points.timeAverage
    let focus = cursor.flatMap { points.nearest(to: $0) } ?? last
    HStack(spacing: 20) {
      stat(cursor == nil ? "Last reading" : "Selected", focus.value)
      stat("Time average", average).help("Weighted by time between readings, excluding gaps.")
      stat("Peak", peak)
      Spacer()
      Button {
        step(-1)
      } label: {
        Image(systemName: "chevron.left")
      }.accessibilityLabel("Previous reading").keyboardShortcut("[", modifiers: .command)
      Text(focus.date, format: .dateTime.hour().minute().second()).monospacedDigit()
      Button {
        step(1)
      } label: {
        Image(systemName: "chevron.right")
      }.accessibilityLabel("Next reading").keyboardShortcut("]", modifiers: .command)
    }
    let ceiling = metric == .memory || metric.rate ? max(1, peak * 1.1) : 100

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
        AxisValueLabel(anchor: .trailing) {
          if let number = value.as(Double.self) {
            Text(formatted(number)).foregroundStyle(Color.supportingText)
          }
        }
      }
    }
    .chartXAxis {
      AxisMarks(values: .automatic(desiredCount: 6)) { value in
        AxisGridLine()
        AxisValueLabel(anchor: .top) {
          if let date = value.as(Date.self) {
            if end.timeIntervalSince(start) < 300 {
              Text(date, format: .dateTime.hour().minute().second()).foregroundStyle(
                Color.supportingText)
            } else {
              Text(date, format: .dateTime.hour().minute()).foregroundStyle(Color.supportingText)
            }
          }
        }
      }
    }
    .focusable()
    .focused($inspecting)
    .onTapGesture { inspecting = true }
    .onKeyPress(.leftArrow) {
      step(-1)
      return .handled
    }
    .onKeyPress(.rightArrow) {
      step(1)
      return .handled
    }
    .onKeyPress(.escape) {
      cursor = nil
      return .handled
    }
    .accessibilityLabel("\(metric.rawValue) history")
    .accessibilityValue(
      "\(focus.date.formatted(date:.abbreviated,time:.standard)), \(formatted(focus.value))"
    )
    .accessibilityAdjustableAction { direction in step(direction == .increment ? 1 : -1) }
    .chartOverlay { proxy in
      GeometryReader { geo in
        Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
          if case .active(let location) = phase, let frame = proxy.plotFrame {
            if let date = proxy.value(atX: location.x - geo[frame].minX, as: Date.self) {
              let nearest = points.nearest(to: date)?.date
              if cursor != nearest { cursor = nearest }
            }
          } else if !inspecting {
            cursor = nil
          }
        }
      }
    }
  }
  private func stat(_ title: String, _ value: Double?) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).foregroundStyle(Color.supportingText)
      Text(value.map(formatted) ?? "—").font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.8)
        .monospacedDigit()
    }
  }
}

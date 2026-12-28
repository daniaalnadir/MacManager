import Charts
import Stats
import SwiftUI

struct Inspection: Identifiable {
  let id: Identity
  let target: HistoryTarget
  init(_ row: Row, grouped: Bool) {
    id = row.id
    target = .row(row, grouped: grouped)
  }
  @MainActor func row(in monitor: Monitor) -> Row? {
    guard let row = monitor.sample.rows[id.pid], row.id == id else { return nil }
    if case .app = target.key {
      return monitor.activity.members[.apps]?.first { $0.id == id }
    }
    return row
  }
}

struct ProcessDetails {
  let path: String
  let threads: Int32
  let started: Date
  static func read(_ id: Identity) -> Self? {
    var buffer = [CChar](repeating: 0, count: 4096)
    var start: UInt64 = 0
    var threads: Int32 = 0
    guard inspectTask(id.pid, id.start, &buffer, 4096, &start, &threads) != 0 else { return nil }
    let path = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    return Self(path: path, threads: threads, started: Date(timeIntervalSince1970: Double(start)))
  }
}

struct Inspector: View {
  let monitor: Monitor
  let inspection: Inspection
  var readDetails: (Identity) -> ProcessDetails? = ProcessDetails.read
  @Environment(\.dismiss) private var dismiss
  @State private var metric: Metric = .cpu
  var body: some View {
    let row = inspection.row(in: monitor)
    let points = monitor.archive.series(inspection.target.key, metric: metric, range: .minutes)
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Process Inspector").font(.title2.bold())
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      Text(inspection.target.title).font(.headline).lineLimit(1).truncationMode(.middle)
        .textSelection(.enabled)
      if let row {
        let details = readDetails(row.id)
        let parent =
          monitor.sample.rows[row.parent].map { "\($0.name) (\(row.parent))" }
          ?? "PID \(row.parent)"
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
          GridRow {
            Text("Parent")
            Text(parent).lineLimit(1).truncationMode(.middle)
            Text("Threads")
            Text(details.map { String($0.threads) } ?? "—")
          }
          GridRow {
            Text("Running time")
            Text(
              details.map {
                Duration.seconds(max(0, (monitor.updated ?? Date()).timeIntervalSince($0.started)))
                  .formatted(.time(pattern: .hourMinuteSecond))
              } ?? "—")
            Text("Footprint")
            Text(row.limited ? "—" : bytes(row.memory, memory: true))
          }
          GridRow {
            Text("Executable")
            Text(details.flatMap { $0.path.isEmpty ? nil : $0.path } ?? "Unavailable").lineLimit(2)
              .truncationMode(.middle).gridCellColumns(3)
          }
        }.textSelection(.enabled)
        if row.count > 1 {
          Text(
            "Resource readings include \(row.count) processes. Details describe the main process."
          ).font(.callout).foregroundStyle(Color.supportingText)
        }
      } else {
        Text("This task is no longer in the current sample. Its earlier readings are shown below.")
      }
      Divider()
      Picker("Metric", selection: $metric) {
        ForEach(Metric.allCases) { m in Text(m == .memory ? "RAM" : m.rawValue).tag(m) }
      }.pickerStyle(.segmented).labelsHidden()
      HStack {
        Text("Last 5 minutes").foregroundStyle(Color.supportingText)
        Spacer()
        if let value = points.last?.value {
          Text(
            "Last reading  "
              + (metric == .memory
                ? bytes(value, memory: true) : metric.rate ? bytes(value) + "/s" : percent(value))
          ).monospacedDigit()
        }
      }
      if points.isEmpty {
        ContentUnavailableView("No readings available", systemImage: "chart.xyaxis.line")
      } else {
        Chart(points) { point in
          LineMark(
            x: .value("Time", point.date), y: .value(metric.rawValue, point.value),
            series: .value("Sample", point.segment))
          PointMark(x: .value("Time", point.date), y: .value(metric.rawValue, point.value))
            .symbolSize(6)
        }.foregroundStyle(metric.color).chartYAxis {
          AxisMarks(values: .automatic(desiredCount: 4)) { value in
            AxisGridLine()
            AxisValueLabel {
              if let n = value.as(Double.self) {
                Text(
                  metric == .memory
                    ? bytes(n, memory: true) : metric.rate ? bytes(n) + "/s" : percent(n))
              }
            }
          }
        }
      }
      Button("View History") {
        dismiss()
        monitor.showHistory(inspection.target, metric: metric)
      }
    }.padding(24).frame(width: 610, height: 500)
  }
}

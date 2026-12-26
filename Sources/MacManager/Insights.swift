import SwiftUI

struct Insights: View {
  let monitor: Monitor
  private var sample: Sample { monitor.sample }
  private var activity: ActivityGroups { monitor.activity }
  private var workloads: [Row] {
    ActivityGroup.allCases.flatMap { activity.members[$0] ?? [] }
  }

  var body: some View {
    let rows = workloads
    ScrollView {
      VStack(spacing: 16) {
        if monitor.page == .memory {
          memory
          ranking("Largest resident workloads", rows: rows, column: .resident, count: 12)
        } else {
          diagnosis(rows)
          if monitor.page == .overview {
            HStack(alignment: .top, spacing: 16) {
              ranking("Top CPU workloads", rows: rows, column: .cpu, count: 5)
              breakdown
            }
          } else {
            HStack(alignment: .top, spacing: 16) {
              ranking("Top CPU workloads", rows: rows, column: .cpu, count: 6)
              ranking("Top GPU workloads", rows: rows, column: .gpu, count: 6)
            }
            memory
          }
        }
      }
    }
  }

  private var breakdown: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("CPU by group").font(.title3.bold())
        Spacer()
        Button("View apps") { monitor.page = .apps }
      }
      ForEach(ActivityGroup.allCases) { group in
        let raw = group == .remainder ? activity.gap : activity.totals[group]?.cpu ?? 0
        HStack {
          Text(raw < 0 ? "Sampling overlap" : group.rawValue).frame(width: 155, alignment: .leading)
          ProgressView(value: min(100, max(0, raw)), total: 100).tint(
            group == .remainder ? .gray : .blue)
          Text(sample.cpu == nil ? "—" : (raw < 0 ? "−" : "") + percent(abs(raw))).monospacedDigit()
            .frame(width: 70, alignment: .trailing)
        }.frame(height: 27)
      }
    }.panel()
  }

  private var memory: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Memory pressure").font(.title3.bold())
        PressureBadge(pressure: sample.pressure)
        Spacer()
        Text("Swap on disk  " + (sample.swap.map { bytes($0, memory: true) } ?? "—"))
          .monospacedDigit()
      }
      Text(sample.pressure.advice)
      RAMSummary(sample: sample)
      Text("RSS includes shared pages. The same memory can appear in several workloads.")
        .foregroundStyle(.secondary)
    }.panel()
  }

  private func diagnosis(_ rows: [Row]) -> some View {
    let cpu = rows.max { $0.cpu < $1.cpu }
    let device = activity.devices.max { $0.total.cpu < $1.total.cpu }
    let gpu = rows.filter { $0.gpu != nil }.max { ($0.gpu ?? 0) < ($1.gpu ?? 0) }
    let check = monitor.check
    let pressure = sample.pressure
    let busy = monitor.attention
    return VStack(alignment: .leading, spacing: 13) {
      HStack {
        Label("What’s slowing down my Mac?", systemImage: "waveform.path.ecg").font(.title2.bold())
        Spacer()
        if monitor.page == .overview {
          Button("View diagnostics") { monitor.page = .diagnostics }
        } else {
          Button("View history") { monitor.showHistory(.mac) }
        }
      }
      Divider()
      if sample.cpu == nil {
        Text("Gathering the first readings…")
      } else {
        if check.highCPU {
          finding(
            "cpu",
            "CPU usage has stayed at 85% or higher for at least 10 seconds. Review busy tasks before starting more work.",
            .orange)
        }
        if check.highGPU {
          finding(
            "square.3.layers.3d",
            "GPU usage has stayed at 90% or higher for at least 10 seconds. Review graphics-heavy apps and rendering jobs.",
            .orange)
        }
        if !busy {
          finding(
            check.ready ? "checkmark.circle" : "clock",
            check.ready
              ? (check.gpuAvailable
                ? "No sustained CPU or GPU saturation detected."
                : "No sustained CPU saturation detected. GPU readings are incomplete.")
              : "Checking for sustained load over 10 seconds…", check.ready ? .green : .secondary)
        }
        finding(
          "memorychip", "Memory pressure · \(pressure.label). \(pressure.advice)", pressure.color)
        if let cpu, cpu.cpu >= 1 {
          finding(
            "cpu",
            "\(cpu.name) is the largest measured CPU workload right now at \(percent(cpu.cpu)) of the Mac.",
            .blue)
        }
        if let device, let total = activity.totals[.simulators], total.cpu >= 10 {
          finding(
            "iphone",
            "Simulators use \(percent(total.cpu)) CPU. \(device.device.label) leads at \(percent(device.total.cpu)). Review unused devices in Apps.",
            .indigo)
        }
        if let gpu, let share = gpu.gpu, share >= 15 {
          finding(
            "square.3.layers.3d",
            "\(gpu.name) accounts for an estimated \(percent(share)) GPU usage.", .pink)
        }
        if activity.gap >= 10 {
          finding(
            "info.circle",
            "\(percent(activity.gap)) CPU is unattributed. Kernel work and short-lived processes may account for part of it.",
            .secondary)
        }
        if monitor.page == .diagnostics {
          Text(
            "These are possible contributors. Sustained flags require consecutive readings. Disk and network transfer rates alone don’t establish a bottleneck."
          ).font(.callout).foregroundStyle(.secondary)
        }
      }
    }.panel()
  }
  private func finding(_ symbol: String, _ text: String, _ color: Color) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(systemName: symbol).foregroundStyle(color).frame(width: 20)
      Text(text).fixedSize(horizontal: false, vertical: true)
    }
  }

  private func ranking(_ title: String, rows: [Row], column: ProcessColumn, count: Int) -> some View
  {
    let groups = CoreGroups(monitor.coreHistory.kinds)
    let top = rows.compactMap { row -> (Row, Double)? in
      guard let value = column.value(row, groups: groups), value > 0 else { return nil }
      return (row, value)
    }.sorted { $0.1 > $1.1 }.prefix(count)
    return VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(title).font(.title3.bold())
        Spacer()
        Image(systemName: "chart.xyaxis.line").foregroundStyle(.secondary)
      }.frame(height: 22)
      if top.isEmpty { Text("No recorded activity").foregroundStyle(.secondary) }
      ForEach(Array(top), id: \.0.id) { entry in
        let row = entry.0
        let device = activity.devices.first { $0.id == row.id }
        Button {
          let target =
            device.map(HistoryTarget.device) ?? .row(row, grouped: monitor.apps[row.id.pid] != nil)
          monitor.showHistory(
            target, metric: column == .gpu ? .gpu : column == .resident ? .memory : .cpu)
        } label: {
          HStack(spacing: 9) {
            if let icon = monitor.apps[row.id.pid]?.icon {
              Image(nsImage: icon).resizable().frame(width: 24, height: 24)
            } else {
              Image(systemName: device == nil ? "gearshape.2" : "iphone").foregroundStyle(
                .secondary
              ).frame(width: 24)
            }
            Text(row.name).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(column == .resident ? bytes(entry.1, memory: true) : percent(entry.1))
              .monospacedDigit().foregroundStyle(column.color)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
          }.frame(height: 27).contentShape(Rectangle())
        }.buttonStyle(.plain).help("View history for " + row.name)
      }
    }.panel()
  }
}
extension View {
  fileprivate func panel() -> some View {
    frame(maxWidth: .infinity, alignment: .leading).padding(18).background(
      .background, in: RoundedRectangle(cornerRadius: 16))
  }
}

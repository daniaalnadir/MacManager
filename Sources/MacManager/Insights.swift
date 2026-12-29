import SwiftUI

struct Insights: View {
  let monitor: Monitor
  var compact = false
  private var sample: Sample { monitor.sample }
  private var activity: ActivityGroups { monitor.activity }
  private func leaders(_ column: ProcessColumn, _ count: Int) -> [(Row, Double)] {
    let sections = ActivityGroup.allCases.compactMap { activity.members[$0] }
    return column.leaders(
      inSections: sections, groups: CoreGroups(monitor.coreHistory.kinds), limit: count)
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 16) {
        if sample.memory == 0 {
          ProgressView("Gathering the first readings…").frame(maxWidth: .infinity).padding(28)
        } else if monitor.page == .memory {
          memory
          ranking("Largest resident workloads", top: leaders(.resident, 12), column: .resident)
        } else {
          let stack =
            compact
            ? AnyLayout(VStackLayout(spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
          if monitor.page == .overview {
            let cpu = leaders(.cpu, 5)
            summary(cpu.first?.0)
            stack {
              ranking("Top CPU workloads", top: cpu, column: .cpu)
              breakdown
            }
          } else {
            diagnosis
            stack {
              ranking("Top CPU workloads", top: leaders(.cpu, 6), column: .cpu)
              ranking("Top GPU workloads", top: leaders(.gpu, 6), column: .gpu)
            }
          }
        }
      }
    }
  }

  private func summary(_ top: Row?) -> some View {
    let verdict =
      monitor.attention ? monitor.warningReasons.joined(separator: " · ") : monitor.loadSummary
    return HStack(spacing: 14) {
      Image(systemName: monitor.attention ? "exclamationmark.triangle.fill" : "waveform.path.ecg")
        .font(.title2).foregroundStyle(monitor.attention ? Color.orange : Color.blue)
      VStack(alignment: .leading, spacing: 5) {
        Text(verdict).font(.headline)
        if let top, top.cpu > 0 {
          Text("Top CPU workload · \(top.name) · \(percent(top.cpu))").lineLimit(2).help(top.name)
        }
      }
      Spacer()
      Button("View diagnostics") { monitor.page = .diagnostics }
    }.panel()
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
        .foregroundStyle(Color.supportingText)
    }.panel()
  }

  private var diagnosis: some View {
    let pressure = sample.pressure
    let check = monitor.check
    let sim = activity.totals[.simulators]?.cpu ?? 0
    return VStack(alignment: .leading, spacing: 14) {
      Text("What’s slowing down my Mac?").font(.title2.bold())
      Text(
        monitor.paused
          ? "Monitoring paused. Resume to check sustained load."
          : monitor.attention
            ? "Review the flagged resources first."
            : check.ready
              ? "Select a workload below to inspect its history."
              : "Checking for 10 seconds of sustained load…")
      ForEach(DiagnosticKind.prioritized(check: check, pressure: pressure), id: \.self) { kind in
        Divider()
        switch kind {
        case .memory:
          evidence(
            .memory, "Memory pressure · " + pressure.label, pressure.advice, "View memory",
            warning: pressure == .critical || pressure == .warning
          ) { monitor.page = .memory }
        case .cpu:
          evidence(
            .cpu, "CPU · " + (sample.cpu.map(percent) ?? "—"),
            check.highCPU
              ? "At least 85% busy for 10 seconds or longer. Pause nonessential work."
              : "A warning appears after at least 10 seconds at 85% or higher.", "CPU history",
            warning: check.highCPU
          ) { monitor.showHistory(.mac) }
        case .gpu:
          evidence(
            .gpu, "GPU · " + (sample.gpu.map(percent) ?? "—"),
            sample.gpu == nil
              ? "GPU counters are unavailable."
              : check.highGPU
                ? "At least 90% busy for 10 seconds or longer. Check rendering jobs and graphics-heavy apps."
                : "A warning appears after at least 10 seconds at 90% or higher.", "GPU history",
            warning: check.highGPU
          ) { monitor.showHistory(.mac, metric: .gpu) }
        }
      }
      if sim >= 10, let device = activity.devices.max(by: { $0.total.cpu < $1.total.cpu }) {
        Divider()
        evidence(
          .cpu, "Simulators · " + percent(sim),
          "\(device.device.label) leads at \(percent(device.total.cpu)). Review unused devices.",
          "Device history", warning: false
        ) { monitor.showHistory(.device(device)) }
      }
      if activity.gap >= 10 {
        Divider()
        Text(
          "\(percent(activity.gap)) of CPU time is unattributed. Kernel work and short-lived processes can contribute to this difference."
        ).font(.callout)
      }
    }.panel()
  }

  private func evidence(
    _ metric: Metric, _ title: String, _ detail: String, _ action: String, warning: Bool,
    perform: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 14) {
      Image(systemName: warning ? "exclamationmark.triangle.fill" : metric.symbol).foregroundStyle(
        warning ? Color.orange : metric.color
      ).frame(width: 20).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline)
        Text(detail).font(.callout).fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
      Button(action, action: perform).fixedSize()
    }
  }
  private func ranking(_ title: String, top: [(Row, Double)], column: ProcessColumn) -> some View {
    return VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(title).font(.title3.bold())
        Spacer()
        Image(systemName: "chart.xyaxis.line").foregroundStyle(Color.supportingText)
      }.frame(height: 22)
      if top.isEmpty { Text("No recorded activity").foregroundStyle(Color.supportingText) }
      ForEach(top, id: \.0.id) { entry in
        let row = entry.0
        let device = activity.devices.first { $0.id == row.id }
        let high = device == nil && row.highRAM
        Button {
          let target =
            device.map(HistoryTarget.device) ?? .row(row, grouped: monitor.apps[row.id.pid] != nil)
          monitor.showHistory(
            target, metric: column == .gpu ? .gpu : column == .resident ? .memory : .cpu)
        } label: {
          HStack(spacing: 9) {
            if let icon = monitor.icons[row.id] {
              Image(nsImage: icon).resizable().frame(width: 24, height: 24)
            } else {
              Image(systemName: device == nil ? "gearshape.2" : "iphone").foregroundStyle(
                .secondary
              ).frame(width: 24)
            }
            Text(row.name).lineLimit(1).truncationMode(.middle)
            Spacer()
            if high, let share = row.highRAMShare {
              RAMWarningBadge(label: "RAM " + share).fixedSize()
            }
            Text(column == .resident ? bytes(entry.1, memory: true) : percent(entry.1))
              .monospacedDigit().foregroundStyle(.primary)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Color.supportingText)
          }.padding(.horizontal, 7).frame(height: 27).contentShape(
            Rectangle())
        }.buttonStyle(.plain).help(
          "View history for " + row.name + (high ? "\n" + row.ramWarning : "")
        ).accessibilityHint(high ? row.ramWarning : "View history")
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

enum DiagnosticKind: CaseIterable {
  case memory, cpu, gpu
  static func prioritized(check: LoadCheck, pressure: Pressure) -> [Self] {
    func flagged(_ kind: Self) -> Bool {
      switch kind {
      case .memory: pressure == .critical || pressure == .warning
      case .cpu: check.highCPU
      case .gpu: check.highGPU
      }
    }
    return allCases.filter(flagged) + allCases.filter { !flagged($0) }
  }
}

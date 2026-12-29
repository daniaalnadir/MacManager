import SwiftUI

enum SectionPage: String, CaseIterable, Identifiable {
  case overview = "Overview"
  case apps = "Apps"
  case processes = "All Processes"
  case performance = "Performance"
  case memory = "Memory"
  case history = "History"
  case incidents = "Incidents"
  case diagnostics = "Diagnostics"
  case feedback = "Feedback"
  var id: Self { self }
  var isList: Bool { self == .apps || self == .processes }
  var icon: String {
    switch self {
    case .overview: "square.grid.2x2"
    case .apps: "macwindow.on.rectangle"
    case .processes: "list.bullet.rectangle"
    case .performance: "cpu"
    case .memory: "memorychip"
    case .history: "clock.arrow.circlepath"
    case .incidents: "exclamationmark.bubble"
    case .diagnostics: "waveform.path.ecg"
    case .feedback: "bubble.left.and.bubble.right"
    }
  }
}

enum Pressure: Int, Sendable {
  case unknown = 0
  case normal = 1
  case warning = 2
  case critical = 4
  static func read() -> Self {
    var level: Int32 = 0
    var length = MemoryLayout.size(ofValue: level)
    guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &length, nil, 0) == 0 else {
      return .unknown
    }
    return Self(rawValue: Int(level)) ?? .unknown
  }
  var label: String {
    switch self {
    case .unknown: "Unavailable"
    case .normal: "Normal"
    case .warning: "Elevated"
    case .critical: "Critical"
    }
  }
  var color: Color {
    switch self {
    case .unknown: .secondary
    case .normal: .green
    case .warning: .orange
    case .critical: .red
    }
  }
  var advice: String {
    switch self {
    case .unknown: "macOS did not report a pressure level."
    case .normal: "macOS is meeting current memory demand. High RAM use alone is normal."
    case .warning:
      "Memory is under pressure. Review large workloads and close ones you no longer need."
    case .critical:
      "Memory is critically constrained. Save your work and close unused apps or simulators."
    }
  }
}

struct LoadCheck {
  private var recent: [(Date, Double, Double?)] = []
  mutating func update(_ sample: Sample, at date: Date) {
    guard let cpu = sample.cpu else {
      recent = []
      return
    }
    if let last = recent.last, !(0...5).contains(date.timeIntervalSince(last.0)) { recent = [] }
    recent.append((date, cpu, sample.gpu))
    recent.removeAll { date.timeIntervalSince($0.0) > 15 }
  }
  var ready: Bool {
    guard let first = recent.first, let last = recent.last else { return false }
    return last.0.timeIntervalSince(first.0) >= 10
  }
  var gpuAvailable: Bool { recent.allSatisfy { $0.2 != nil } }
  var highCPU: Bool { ready && recent.allSatisfy { $0.1 >= 85 } }
  var highGPU: Bool { ready && recent.allSatisfy { ($0.2 ?? 0) >= 90 } }
}

@MainActor @Observable final class Monitor {
  private let sampler = Sampler()
  var sample = Sample()
  var activity = ActivityGroups(Sample(), names: [:])
  var apps = [Int32: NSRunningApplication]()
  private(set) var icons = [Identity: NSImage]()
  var coreHistory = CoreHistory()
  var history = [Metric: [Double?]]()
  var archive = ActivityArchive()
  var check = LoadCheck()
  let incidents = IncidentLog()
  var inspection: Inspection?
  var compact = UserDefaults.standard.bool(forKey: "compactMenu") {
    didSet { UserDefaults.standard.set(compact, forKey: "compactMenu") }
  }
  var feedback = FeedbackDraft()
  var page: SectionPage = .overview
  var historyMetric: Metric = .cpu
  var historyRange: TimeRange = .minutes
  var target: HistoryTarget = .mac
  var paused = false {
    didSet {
      if paused {
        incidents.interrupt()
        check = LoadCheck()
        archive.interrupt()
        Task { await sampler.stopNetwork() }
      }
    }
  }
  var updated: Date?
  var statusText: String { paused ? "Paused" : sample.cpu == nil ? "Sampling…" : "Live" }
  var warningReasons: [String] {
    var reasons = [String]()
    if sample.pressure == .critical || sample.pressure == .warning {
      reasons.append("Memory pressure is " + sample.pressure.label.lowercased())
    }
    if check.highCPU { reasons.append("Sustained CPU load") }
    if check.highGPU { reasons.append("Sustained GPU load") }
    return reasons
  }
  var loadSummary: String {
    if paused { return "Monitoring paused" }
    if !check.ready { return "Checking for sustained load…" }
    if !check.gpuAvailable { return "No sustained CPU load. GPU data is incomplete." }
    if sample.pressure == .unknown {
      return "No sustained CPU or GPU load. Memory pressure unavailable."
    }
    return "No sustained load detected"
  }
  var attention: Bool {
    sample.pressure == .critical || sample.pressure == .warning || check.highCPU || check.highGPU
  }
  @ObservationIgnored private var loop: Task<Void, Never>?

  func start() {
    guard loop == nil else { return }
    loop = Task { [weak self] in
      while !Task.isCancelled {
        if let self, !self.paused { await self.refresh() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        do {
          try await Task.sleep(until: deadline - .milliseconds(35), clock: .continuous)
          guard let self else { return }
          if !self.paused { await self.sampler.prepareSnapshot() }
          try await Task.sleep(until: deadline, clock: .continuous)
        } catch {
          await self?.sampler.stopNetwork()
          return
        }
      }
    }
  }

  func refresh(force: Bool = false) async {
    let runningApps = Dictionary(
      NSWorkspace.shared.runningApplications.filter {
        $0.activationPolicy == .regular && $0.processIdentifier > 0
      }.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
    let (next, grouped) = await sampler.groupedSample(
      names: runningApps.compactMapValues { $0.localizedName })
    guard !paused || force else { return }
    if paused { await sampler.stopNetwork() }
    let now = Date()
    if let updated, now.timeIntervalSince(updated) > 5 {
      history.removeAll()
      coreHistory = CoreHistory()
      archive.interrupt()
    }
    sample = next
    updated = now
    coreHistory.append(next.coreLoads)
    // Fetch app icons once per process lifetime, outside the header click path.
    // Discard exited processes and never reuse a cached icon for a recycled PID.
    let active = Set(runningApps.keys.compactMap { next.rows[$0]?.id })
    if icons.keys.count != active.count || !active.allSatisfy({ icons[$0] != nil }) {
      var current = [Identity: NSImage]()
      for id in active { current[id] = icons[id] ?? runningApps[id.pid]?.icon }
      icons = current
    }
    apps = runningApps
    activity = grouped
    for m in Metric.allCases {
      history[m] = Array(((history[m] ?? []) + [m.value(next)]).suffix(60))
    }
    check.update(next, at: now)
    if !paused {
      incidents.update(next, groups: grouped, at: now)
      if incidents.checkResponse {
        let front = NSWorkspace.shared.frontmostApplication.flatMap {
          next.rows[$0.processIdentifier]
        }
        incidents.checkFrontmost(front, at: now)
      }
    }
    archive.record(next, groups: activity, at: now)
  }

  func showHistory(_ target: HistoryTarget, metric: Metric = .cpu) {
    historyMetric = metric
    self.target = target
    page = .history
  }
}

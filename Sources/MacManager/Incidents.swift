import ApplicationServices
import Foundation
import UserNotifications

struct Incident: Codable, Identifiable, Equatable {
  enum Kind: String, Codable {
    case cpu = "Sustained CPU use"
    case gpu = "Sustained GPU use"
    case pressure = "Critical memory pressure"
    case ram = "High resident memory"
    case response = "App may be unresponsive"
    case growth = "Memory growth"
  }
  let id: UUID
  let date: Date
  let kind: Kind
  let detail: String
  let contributors: [String]
  let advice: String
}

struct IncidentDetector {
  private struct Signal: Hashable {
    let kind: Incident.Kind
    let identity: Identity?
    init(_ kind: Incident.Kind, _ identity: Identity? = nil) {
      self.kind = kind
      self.identity = identity
    }
  }
  private var since = [Signal: Date]()
  private var active = Set<Signal>()
  private var last: Date?
  private var checkpoint: Date?
  private var footprints = [Identity: [Double]]()
  private var growing = Set<Identity>()

  mutating func update(_ sample: Sample, groups: ActivityGroups, at now: Date) -> [Incident] {
    if let last, now <= last || now.timeIntervalSince(last) > 5 { self = Self() }
    last = now
    var events = [Incident]()
    var observed = Set<Signal>()
    let measure = checkpoint.map { now.timeIntervalSince($0) >= 30 } ?? true
    if measure { checkpoint = now }
    var next = [Identity: [Double]]()
    var nextGrowing = Set<Identity>()

    func triggered(_ signal: Signal, after delay: Double) -> Bool {
      observed.insert(signal)
      if since[signal] == nil { since[signal] = now }
      return now.timeIntervalSince(since[signal] ?? now) >= delay && active.insert(signal).inserted
    }
    // Several alerts may share the same top three. Scan only when triggered.
    var summaries = [ProcessColumn: [String]]()
    func record(_ kind: Incident.Kind, _ detail: String, _ advice: String) {
      let column: ProcessColumn =
        switch kind {
        case .cpu: .cpu
        case .gpu: .gpu
        case .growth: .memory
        default: .resident
        }
      let top: [String]
      if let cached = summaries[column] {
        top = cached
      } else {
        let ranked = column.leaders(
          inSections: Array(groups.members.values), groups: CoreGroups([]), limit: 3)
        top = ranked.map { row, value in
          row.name + "  " + (column.isMemory ? bytes(value, memory: true) : percent(value))
        }
        summaries[column] = top
      }
      events.append(
        Incident(
          id: UUID(), date: now, kind: kind, detail: detail,
          contributors: top, advice: advice))
    }
    if let cpu = sample.cpu, cpu >= 85, triggered(Signal(.cpu), after: 15) {
      record(
        .cpu, "Whole Mac at \(percent(cpu)) after 15 seconds at or above 85%.",
        "Check the busiest tasks before starting more work.")
    }
    if let gpu = sample.gpu, gpu >= 90, triggered(Signal(.gpu), after: 15) {
      record(
        .gpu, "GPU at \(percent(gpu)) after 15 seconds at or above 90%.",
        "Pause graphics-heavy work. Individual GPU readings are estimates.")
    }
    if sample.pressure == .critical, triggered(Signal(.pressure), after: 5) {
      record(.pressure, "Memory pressure stayed critical for 5 seconds.", sample.pressure.advice)
    }
    for rows in groups.members.values {
      for row in rows {
        if let rss = row.resident, rss >= ram * 0.25, triggered(Signal(.ram, row.id), after: 30) {
          record(
            .ram, "\(row.name) used \(bytes(rss,memory:true)) of RAM, at least 25% for 30 seconds.",
            "Shared memory can appear in several tasks. Check memory pressure before quitting.")
        }
        if sample.cpu != nil, row.cpu >= 50, triggered(Signal(.cpu, row.id), after: 30) {
          record(
            .cpu, "\(row.name) used \(percent(row.cpu)) of total CPU, at least 50% for 30 seconds.",
            "Inspect the app to check whether the work is expected.")
        }
        guard measure, row.id.start != 0, !row.limited, row.memory > 0 else { continue }
        var values = footprints[row.id] ?? []
        values.append(row.memory)
        if values.count > 11 { values.removeFirst() }
        next[row.id] = values
        guard values.count == 11, let first = values.first,
          row.memory - first >= max(256 * 1024 * 1024, first * 0.25),
          zip(values, values.dropFirst()).lazy.filter({ $1 > $0 }).count >= 8
        else { continue }
        nextGrowing.insert(row.id)
        if !growing.contains(row.id) {
          record(
            .growth,
            "\(row.name) footprint grew from \(bytes(first,memory:true)) to \(bytes(row.memory,memory:true)) over about 5 minutes.",
            "Check whether memory falls after the task finishes. Growth alone does not prove a leak."
          )
        }
      }
    }
    if measure {
      footprints = next
      growing = nextGrowing
    }
    since = since.filter { observed.contains($0.key) }
    active.formIntersection(observed)
    return events
  }
}

@MainActor @Observable final class IncidentLog {
  @ObservationIgnored private var detector = IncidentDetector()
  @ObservationIgnored private var lastNotification: Date?
  @ObservationIgnored private var response = ResponseCheck()
  @ObservationIgnored private var lastProbe: Date?
  @ObservationIgnored private var probe: Task<Void, Never>?
  var checkResponse = false
  var accessMissing = false
  private let defaults: UserDefaults
  private(set) var entries: [Incident] = []
  var notifications: Bool { didSet { defaults.set(notifications, forKey: "notifyIncidents") } }
  var remember: Bool { didSet { save() } }
  var permissionMessage: String?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    checkResponse = defaults.bool(forKey: "responseCheck")
    notifications = defaults.bool(forKey: "notifyIncidents")
    remember = defaults.bool(forKey: "rememberIncidents")
    accessMissing = checkResponse && !AXIsProcessTrusted()
    if remember, let data = defaults.data(forKey: "incidents"),
      let saved = try? JSONDecoder().decode([Incident].self, from: data)
    {
      entries = Array(saved.prefix(100))
    }
  }

  private func save() {
    defaults.set(remember, forKey: "rememberIncidents")
    if remember {
      defaults.set(try? JSONEncoder().encode(entries), forKey: "incidents")
    } else {
      defaults.removeObject(forKey: "incidents")
    }
  }

  func clear() {
    entries = []
    save()
  }
  func interrupt() {
    detector = IncidentDetector()
    response = ResponseCheck()
    probe?.cancel()
    probe = nil
    lastProbe = nil
  }

  func setResponse(_ enabled: Bool) {
    checkResponse = enabled
    defaults.set(enabled, forKey: "responseCheck")
    accessMissing = enabled && !AXIsProcessTrusted()
    response = ResponseCheck()
    probe?.cancel()
    probe = nil
  }

  func checkFrontmost(_ row: Row?, at now: Date) {
    guard checkResponse, let row, row.id.pid != getpid() else {
      if checkResponse { response = ResponseCheck() }
      return
    }
    guard probe == nil, lastProbe.map({ now.timeIntervalSince($0) >= 5 }) ?? true else { return }
    lastProbe = now
    accessMissing = !AXIsProcessTrusted()
    guard !accessMissing else { return }
    probe = Task {
      let timedOut = await Responsiveness.timedOut(row.id)
      guard !Task.isCancelled else { return }
      probe = nil
      if response.record(row.id, timedOut: timedOut, at: now) {
        append(
          [
            Incident(
              id: UUID(), date: now, kind: .response,
              detail: "\(row.name) missed three consecutive response checks.", contributors: [],
              advice: "Check whether the app is still working before you quit it.")
          ], at: now)
      }
    }
  }
  func update(_ sample: Sample, groups: ActivityGroups, at now: Date) {
    let new = detector.update(sample, groups: groups, at: now)
    if !new.isEmpty { append(new, at: now) }
  }
  private func append(_ new: [Incident], at now: Date) {
    guard let first = new.first else { return }
    entries = Array((new + entries).prefix(100))
    if remember { save() }
    guard notifications, lastNotification.map({ now.timeIntervalSince($0) >= 300 }) ?? true else {
      return
    }
    lastNotification = now
    let content = UNMutableNotificationContent()
    content.title = first.kind.rawValue
    content.body = first.detail
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(
        identifier: first.id.uuidString,
        content: content, trigger: nil)
    ) { error in
      if error != nil {
        Task { @MainActor in
          self.permissionMessage = "Check MacManager in System Settings → Notifications."
        }
      }
    }
  }

  func setNotifications(_ enabled: Bool) {
    permissionMessage = nil
    notifications = enabled
    if enabled {
      Task {
        let granted = try? await UNUserNotificationCenter.current().requestAuthorization(options: [
          .alert
        ])
        if granted != true && notifications {
          notifications = false
          permissionMessage = "Allow MacManager in System Settings → Notifications."
        }
      }
    }
  }
}

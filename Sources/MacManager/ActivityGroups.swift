import Foundation

enum ActivityGroup: String, CaseIterable, Identifiable {
  case apps = "Applications"
  case simulators = "iOS Simulators"
  case background = "Background Services"
  case system = "macOS System"
  case remainder = "Unattributed CPU"
  var id: Self { self }
  var symbol: String {
    switch self {
    case .apps: "square.grid.2x2"
    case .simulators: "iphone.gen3"
    case .background: "gearshape.2"
    case .system: "desktopcomputer"
    case .remainder: "questionmark.circle"
    }
  }
}

extension Row {
  // Compare unrounded resident bytes, including helpers for an app row.
  var highRAM: Bool {
    guard let resident, ram > 0 else { return false }
    return resident > ram * 0.90
  }

  var highRAMShare: String? {
    guard highRAM, let resident else { return nil }
    let share = resident * 100 / ram
    return share < 90.05 ? ">90%" : percent(share)
  }

  var ramWarning: String {
    guard let share = highRAMShare else { return "" }
    return "High RAM (\(share) of installed memory). Shared pages can count more than once."
  }

  mutating func include(_ row: Row) {
    if let work = row.coreWork {
      if let existing = coreWork { coreWork = existing + work } else if cpu == 0 { coreWork = work }
    } else if row.cpu > 0 {
      coreWork = nil
    }
    cpu += row.cpu
    memory += row.memory
    if count == 0 {
      resident = row.resident
    } else if let current = resident, let child = row.resident {
      resident = current + child
    } else {
      resident = nil
    }
    if let g = row.gpu { gpu = min(100, (gpu ?? 0) + g) }
    disk = disk + row.disk
    network = network + row.network
    limited = limited || row.limited
    count += row.count
  }
  static func total(_ rows: [Row], name: String, id: Identity = Identity(pid: -1, start: 0)) -> Row
  {
    var result = Row(
      id: id, parent: 0, name: name, cpu: 0, memory: 0, disk: Traffic(),
      network: Traffic(), count: 0)
    for row in rows { result.include(row) }
    return result
  }
}

struct DeviceActivity: Identifiable {
  let id: Identity
  let device: SimulatorDevice
  let rows: [Row]
  let total: Row
  let containsHighRAM: Bool
}

// Cache both hits and misses for this sample. Mark each node before walking
// its parent, so a cycle is a miss without allocating a visited set per row.
private struct Ancestors {
  private var resolved = [Int32: Int32]()
  private var path = [Int32]()

  mutating func owner(of pid: Int32, rows: [Int32: Row], root: (Int32) -> Bool) -> Int32? {
    guard pid > 1 else { return nil }
    if root(pid) { return pid }
    if let cached = resolved[pid] { return cached == 0 ? nil : cached }
    path.removeAll(keepingCapacity: true)
    var current = pid
    var owner: Int32 = 0
    while current > 1 {
      if let cached = resolved[current] {
        owner = cached
        break
      }
      resolved[current] = 0
      path.append(current)
      guard let parent = rows[current]?.parent else { break }
      if root(parent) {
        owner = parent
        break
      }
      current = parent
    }
    guard owner != 0 else { return nil }
    for node in path { resolved[node] = owner }
    return owner
  }
}

struct ActivityGroups {
  var members = [ActivityGroup: [Row]]()
  var devices = [DeviceActivity]()
  var totals = [ActivityGroup: Row]()
  var highRAMGroups = Set<ActivityGroup>()
  var gap = 0.0

  init(_ sample: Sample, names: [Int32: String]) {
    let rows = sample.rows
    // Device ownership takes precedence over an app even for nested app helpers.
    var owners = [Int32: Int32]()
    if !sample.devices.isEmpty {
      var forest = Ancestors()
      for (pid, row) in rows {
        if let owner = forest.owner(of: pid, rows: rows, root: { sample.devices[$0] != nil }) {
          owners[pid] = owner
          continue
        }
        // Name-only matches belong to the individual helper, not its descendants.
        if row.name.hasPrefix("SimMetalHost (") || row.name.hasPrefix("SimRenderServer (") {
          let matches = sample.devices.filter { row.name.contains("(" + $0.value.name + ":") }
          if matches.count == 1 { owners[pid] = matches.first?.key }
        }
      }
    }
    var apps = [Int32: Row](minimumCapacity: names.count)
    for (pid, name) in names where owners[pid] == nil {
      guard var app = rows[pid], !app.system else { continue }
      app.name = name
      apps[pid] = app
    }
    var appAncestors = Ancestors()
    var byDevice = [Int32: [Row]]()
    var services = [Row]()
    var system = [Row]()
    for row in rows.values {
      if let owner = owners[row.id.pid] {
        byDevice[owner, default: []].append(row)
        continue
      }
      if row.system {
        system.append(row)
        continue
      }
      if apps.isEmpty {
        services.append(row)
        continue
      }
      if apps[row.id.pid] != nil { continue }
      if row.parent <= 1 {
        services.append(row)
        continue
      }
      if let parent = appAncestors.owner(of: row.parent, rows: rows, root: { apps[$0] != nil }) {
        apps[parent]?.include(row)
      } else {
        services.append(row)
      }
    }
    members[.apps] = Array(apps.values)
    members[.system] = system
    members[.background] = services
    for (pid, children) in byDevice {
      guard let device = sample.devices[pid], let root = rows[pid] else { continue }
      let total = Row.total(children, name: device.label, id: root.id)
      devices.append(
        DeviceActivity(
          id: root.id, device: device, rows: children, total: total,
          containsHighRAM: children.contains(where: \.highRAM)))
    }
    members[.simulators] = devices.map(\.total)
    for group in ActivityGroup.allCases where group != .remainder {
      let rows = members[group] ?? []
      totals[group] = Row.total(rows, name: group.rawValue)
      let high =
        group == .simulators
        ? devices.contains(where: \.containsHighRAM) : rows.contains(where: \.highRAM)
      if high { highRAMGroups.insert(group) }
    }
    gap = (sample.cpu ?? 0) - totals.values.reduce(0) { $0 + $1.cpu }
  }
}

enum ActivityItem: Identifiable {
  enum Key: Hashable {
    case group(ActivityGroup), device(Identity), process(Identity), note(ActivityGroup)
  }
  case group(ActivityGroup, Row, Bool)
  case device(DeviceActivity, Bool)
  case process(Row, Int)
  case note(ActivityGroup, String)
  var id: Key {
    switch self {
    case .group(let group, _, _): .group(group)
    case .device(let device, _): .device(device.id)
    case .process(let row, _): .process(row.id)
    case .note(let group, _): .note(group)
    }
  }
  var row: Row? {
    if case .process(let row, _) = self { return row }
    return nil
  }
}

extension ActivityGroups {
  // The detailed breakdown and history keep simulator totals separate.
  // In the task list, each device is a single workload under Apps.
  static let sections: [ActivityGroup] = [.apps, .background, .system]
  static let initiallyOpen = Set(sections.map(ActivityItem.Key.group))

  func sectionCount(_ group: ActivityGroup) -> Int {
    (members[group]?.count ?? 0) + (group == .apps ? devices.count : 0)
  }

  func sectionHasHighRAM(_ group: ActivityGroup) -> Bool {
    highRAMGroups.contains(group) || (group == .apps && highRAMGroups.contains(.simulators))
  }

  func items(
    open: Set<ActivityItem.Key>, query: String, overrides: Set<ActivityItem.Key> = [],
    index: OutlineIndex, order: TableOrder
  ) -> [ActivityItem] {
    index.retainDevices(devices)
    let searching = !query.isEmpty
    var items = [ActivityItem]()
    for group in Self.sections {
      guard var total = totals[group] else { continue }
      total.name = group.sectionTitle
      if group == .apps, let simulatorTotal = totals[.simulators], !devices.isEmpty {
        total.include(simulatorTotal)
      }
      let key = ActivityItem.Key.group(group)
      let expanded = searching ? !overrides.contains(key) : open.contains(key)
      let entire =
        !searching || total.name.localizedCaseInsensitiveContains(query)
        || group.rawValue.localizedCaseInsensitiveContains(query)
      var children = [ActivityItem]()
      if expanded || searching {
        let rows = members[group] ?? []
        if group == .apps && !devices.isEmpty {
          children = appItems(
            rows, open: open, query: entire ? "" : query, searching: searching,
            overrides: overrides, index: index,
            order: order)
        } else {
          children = index.items(rows, in: key, query: entire ? "" : query, depth: 1, order: order)
        }
        if children.isEmpty && entire {
          children.append(.note(group, "No processes in this group."))
        }
      }
      if searching && children.isEmpty { continue }
      items.append(.group(group, total, expanded))
      if expanded { items += children }
    }
    return items
  }

  private func appItems(
    _ apps: [Row], open: Set<ActivityItem.Key>, query: String, searching: Bool,
    overrides: Set<ActivityItem.Key>, index: OutlineIndex, order: TableOrder
  ) -> [ActivityItem] {
    let devicesByID = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
    let workloads = apps + devices.map(\.total)
    var result = [ActivityItem]()
    for row in workloads.sorted(by: order.before) {
      let matches =
        query.isEmpty || row.name.localizedCaseInsensitiveContains(query)
        || String(row.id.pid).contains(query)
      guard let device = devicesByID[row.id] else {
        if matches { result.append(.process(row, 1)) }
        continue
      }
      let entire =
        matches || device.device.udid.localizedCaseInsensitiveContains(query)
        || ActivityGroup.simulators.rawValue.localizedCaseInsensitiveContains(query)
      let key = ActivityItem.Key.device(row.id)
      let expanded = searching ? (!entire != overrides.contains(key)) : open.contains(key)
      let children =
        expanded || !entire
        ? index.items(device.rows, in: key, query: entire ? "" : query, depth: 2, order: order) : []
      if !entire && children.isEmpty { continue }
      result.append(.device(device, expanded))
      if expanded { result += children }
    }
    return result
  }
}

extension ActivityGroup {
  var sectionTitle: String {
    switch self {
    case .apps: "Apps"
    case .background: "Background processes"
    case .system: "macOS processes"
    default: rawValue
    }
  }
}

extension Array where Element == ActivityItem {
  func nextSelectable(after current: ActivityItem.Key?, step: Int) -> ActivityItem.Key? {
    guard !isEmpty, step == 1 || step == -1 else { return nil }
    let position = current.flatMap { selected in firstIndex { $0.id == selected } }
    var i = (position ?? (step == 1 ? -1 : count)) + step
    while indices.contains(i) {
      if case .note = self[i] {
        i += step
        continue
      }
      return self[i].id
    }
    return position.map { self[$0].id }
  }
}

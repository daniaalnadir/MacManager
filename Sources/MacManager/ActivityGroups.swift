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
}

struct ActivityGroups {
  var members = [ActivityGroup: [Row]]()
  var devices = [DeviceActivity]()
  var totals = [ActivityGroup: Row]()
  var gap = 0.0

  init(_ sample: Sample, names: [Int32: String]) {
    let rows = sample.rows
    // Device ownership takes precedence over an app even for nested app helpers.
    var owners = [Int32: Int32]()
    var seen = Set<Int32>()
    if !sample.devices.isEmpty {
      for (pid, row) in rows {
        if sample.devices[pid] != nil {
          owners[pid] = pid
          continue
        }
        if sample.devices[row.parent] != nil {
          owners[pid] = row.parent
          continue
        }
        if row.parent > 1 {
          var ancestor = row.parent
          seen.removeAll(keepingCapacity: true)
          while ancestor > 1 && seen.insert(ancestor).inserted {
            guard let next = rows[ancestor]?.parent else { break }
            if sample.devices[next] != nil {
              owners[pid] = next
              break
            }
            ancestor = next
          }
        }
        if owners[pid] == nil
          && (row.name.hasPrefix("SimMetalHost (") || row.name.hasPrefix("SimRenderServer ("))
        {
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
      var parent = row.parent
      seen.removeAll(keepingCapacity: true)
      while parent > 1 && apps[parent] == nil && seen.insert(parent).inserted {
        guard let next = rows[parent]?.parent else { break }
        parent = next
      }
      if apps[parent] != nil {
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
      devices.append(DeviceActivity(id: root.id, device: device, rows: children, total: total))
    }
    members[.simulators] = devices.map(\.total)
    for group in ActivityGroup.allCases where group != .remainder {
      totals[group] = Row.total(members[group] ?? [], name: group.rawValue)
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
  func items(
    open: Set<ActivityItem.Key>, query: String, overrides: Set<ActivityItem.Key> = [],
    index: OutlineIndex, order: TableOrder
  )
    -> [ActivityItem]
  {
    func matches(_ row: Row) -> Bool {
      query.isEmpty || row.name.localizedCaseInsensitiveContains(query)
        || String(row.id.pid).contains(query)
    }
    index.retainDevices(devices)
    var items = [ActivityItem]()
    for group in ActivityGroup.allCases {
      let searching = !query.isEmpty
      let entire = !searching || group.rawValue.localizedCaseInsensitiveContains(query)
      let expanded = searching ? !overrides.contains(.group(group)) : open.contains(.group(group))
      var children = [ActivityItem]()
      if group == .remainder {
        guard entire else { continue }
        var total = Row.total([], name: gap < -0.0001 ? "Sampling overlap" : group.rawValue)
        total.cpu = gap
        total.limited = true
        items.append(.group(group, total, expanded))
        if expanded {
          items.append(
            .note(
              group,
              gap < 0
                ? "Process samples slightly exceed the whole Mac reading. The signed adjustment accounts for different sampling times."
                : "CPU time outside the measured rows can include kernel work, short-lived processes and inaccessible counters. macOS doesn’t identify an owner for this difference."
            ))
        }
        continue
      }
      if expanded || searching {
        if group == .simulators {
          for device in devices.sorted(by: { order.before($0.total, $1.total) }) {
            let all =
              entire || matches(device.total)
              || device.device.udid.localizedCaseInsensitiveContains(query)
            let opened =
              searching
              ? (!all != overrides.contains(.device(device.id))) : open.contains(.device(device.id))
            let deviceRows =
              opened || !all
              ? index.items(
                device.rows, in: .device(device.id), query: all ? "" : query, depth: 2, order: order
              ) : []
            if !all && deviceRows.isEmpty { continue }
            children.append(.device(device, opened))
            if opened { children += deviceRows }
          }
          if devices.isEmpty && entire {
            children.append(.note(group, "No running simulator devices detected."))
          }
        } else {
          let rows = members[group] ?? []
          children = index.items(
            rows, in: .group(group), query: entire ? "" : query, depth: 1, order: order)
          if rows.isEmpty && entire { children.append(.note(group, "No processes in this group.")) }
        }
      }
      if let total = totals[group], !searching || !children.isEmpty {
        items.append(.group(group, total, expanded))
        if expanded { items += children }
      }
    }
    return items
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

import Stats
import SwiftUI

@main struct Manager: App {
  var body: some Scene {
    Window("MacManager", id: "main") {
      Dashboard().onAppear {
        if let icon = AppIcon.image { NSApp.applicationIconImage = icon }
      }
    }
      .defaultSize(width: 1100, height: 740)
      .windowStyle(.hiddenTitleBar)
  }
}

@MainActor private enum AppIcon {
  static let image = Bundle.main.url(forResource: "MacManagerPulse", withExtension: "icns")
    .flatMap { NSImage(contentsOf: $0) }
}

struct Dashboard: View {
  @State private var sampler = Sampler()
  @State private var sample = Sample()
  @State private var history = [Metric: [Double?]]()
  @State private var apps = [Int32: NSRunningApplication]()
  @State private var paused = false
  @State private var expanded: Metric?
  enum Page { case apps, processes, performance }
  @State private var page: Page = .apps
  @State private var coreHistory = CoreHistory()
  private var all: Bool { page == .processes }
  @State private var query = ""
  @State private var selection: Identity?
  @State private var sort: ProcessColumn? = .cpu
  @State private var descending = true
  @State private var pending: Row?
  @State private var shutdownTarget: ShutdownTarget?
  @State private var stopping = Set<String>()
  @State private var error: String?
  @FocusState private var searching: Bool

  @State private var open: Set<ActivityItem.Key> = []
  @State private var searchOverrides: Set<ActivityItem.Key> = []

  private func toggle(_ key: ActivityItem.Key) {
    if !query.isEmpty {
      if !searchOverrides.insert(key).inserted { searchOverrides.remove(key) }
    } else if !open.insert(key).inserted {
      open.remove(key)
    }
    selection = nil
  }

  private func items(_ activity: ActivityGroups, groups: CoreGroups) -> [ActivityItem] {
    func ordered(_ a: Row, _ b: Row) -> Bool {
      if let result = sort?.precedes(a, b, groups: groups, descending: descending) { return result }
      let cmp = a.name.localizedCaseInsensitiveCompare(b.name)
      if cmp == .orderedSame { return a.id.pid < b.id.pid }
      return sort == nil && descending ? cmp == .orderedDescending : cmp == .orderedAscending
    }
    if page == .performance { return [] }
    if all {
      return sample.rows.values.filter {
        query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
          || String($0.id.pid).contains(query)
      }.sorted(by: ordered).map { .process($0, 0) }
    }
    return activity.items(open: open, query: query, overrides: searchOverrides, ordered: ordered)
  }

  var body: some View {
    let activity = ActivityGroups(sample, names: apps.compactMapValues { $0.localizedName })
    let groups = CoreGroups(coreHistory.kinds)
    let visible = items(activity, groups: groups)
    let selected = selection.flatMap { id in visible.first { $0.row?.id == id }?.row }
    VStack(spacing: 16) {
      HStack(spacing: 14) {
        Image(nsImage: AppIcon.image ?? NSApp.applicationIconImage)
          .resizable().scaledToFit().frame(width: 40, height: 40).accessibilityHidden(true)
        Text("MacManager").font(.title.bold())
        Spacer()
        if page != .performance {
          HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search by name or PID", text: $query).textFieldStyle(.plain).focused(
              $searching)
            if !query.isEmpty {
              Button {
                query = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
              }.buttonStyle(.plain)
            }
          }.padding(8).frame(width: 235).background(.background, in: Capsule())
        }
        Button {
          paused.toggle()
        } label: {
          Label(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill")
        }.controlSize(.large)
        if page != .performance {
          Button("End Task…") { pending = selected }.controlSize(.large).disabled(
            selected == nil || selected.flatMap(TaskPolicy.reason) != nil
          )
          .help(selected.flatMap(TaskPolicy.reason) ?? "End the selected task")
        }
      }
      HStack(spacing: 12) {
        ForEach(Metric.allCases) { m in
          Button {
            expanded = expanded == m ? nil : m
          } label: {
            Tile(metric: m, sample: sample, history: history[m] ?? [], expanded: expanded == m)
          }.buttonStyle(.plain).help(m.detail(sample))
        }
      }
      if let m = expanded {
        VStack(alignment: .leading) {
          HStack {
            Text(m.detail(sample))
            Spacer()
            Text("Last 60 samples").foregroundStyle(.secondary)
          }
          if m == .memory { RAMSummary(sample: sample) }
          Trend(points: history[m] ?? [], metric: m).frame(height: m == .memory ? 44 : 85)
        }.padding().background(.background, in: RoundedRectangle(cornerRadius: 14))
      }
      HStack {
        Picker("Show", selection: $page) {
          Text("Apps").tag(Page.apps)
          Text("All Processes").tag(Page.processes)
          Text("Performance").tag(Page.performance)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 315)
        Spacer()
        if page == .apps {
          Button(open.isEmpty ? "Expand groups" : "Collapse all") {
            open = open.isEmpty ? Set(ActivityGroup.allCases.map { .group($0) }) : []
            selection = nil
          }.disabled(!query.isEmpty)
        }
        CPUBreakdown(sample: sample, gap: activity.gap)
        Spacer()
        Circle().fill(paused ? .orange : .green).frame(width: 7, height: 7)
        Text(paused ? "Paused" : sample.cpu == nil ? "Sampling…" : "Live").foregroundStyle(
          .secondary)
      }
      if page == .performance {
        Performance(history: coreHistory)
      } else {
        VStack(spacing: 0) {
          HStack(spacing: 8) {
            header(nil).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(ProcessColumn.allCases) { m in
              header(m).frame(width: m.columnWidth, alignment: .trailing)
            }
          }.padding(.horizontal, 16).frame(height: 38)
          Divider()
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(visible) { item in
                switch item {
                case .group(let group, let total, let expanded):
                  GroupLine(
                    group: group, total: total, expanded: expanded, frame: sample, groups: groups,
                    memberCount: activity.members[group]?.count
                  ) { toggle(item.id) }
                case .device(let device, let expanded):
                  GroupLine(
                    group: .simulators, total: device.total, expanded: expanded, frame: sample,
                    groups: groups, device: true
                  ) { toggle(item.id) }
                  .contextMenu {
                    if let root = sample.rows[device.id.pid] {
                      simulatorMenu(ShutdownTarget(root: root, device: device.device))
                    }
                  }
                case .note(_, let message):
                  Text(message).font(.callout).foregroundStyle(.secondary).frame(
                    maxWidth: .infinity, alignment: .leading
                  ).padding(14)
                case .process(let row, let depth):
                  ProcessLine(
                    row: row, icon: apps[row.id.pid]?.icon, selected: selection == row.id,
                    frame: sample, groups: groups, depth: depth
                  )
                  .onTapGesture { selection = row.id }
                  .contextMenu {
                    if let device = sample.devices[row.id.pid] {
                      simulatorMenu(ShutdownTarget(root: row, device: device))
                    } else if let reason = TaskPolicy.reason(row) {
                      Label(reason, systemImage: "lock.fill")
                      Button("End Task…") {}.disabled(true)
                    } else {
                      Button("End Task…") { pending = row }
                    }
                  }
                }
              }
            }
          }.overlay {
            if visible.isEmpty {
              Text(sample.cpu == nil ? "Reading processes…" : "No matching processes")
                .foregroundStyle(.secondary)
            }
          }
        }.background(.background, in: RoundedRectangle(cornerRadius: 16)).clipShape(
          RoundedRectangle(cornerRadius: 16))
        if let selected {
          CoreDetail(row: selected, groups: groups) { selection = nil }
        } else {
          Text(
            all
              ? "\(visible.count) processes shown • Select a row for its CPU time split."
              : query.isEmpty
                ? "Right-click a simulator to shut it down or a process to end it. Protected services stay locked."
                : "Group totals include all members, even when search hides some rows."
          )
          .font(.caption).foregroundStyle(.secondary)
        }
      }
    }.padding(.horizontal, 22).padding(.bottom, 16).padding(.top, 8)
      .frame(minWidth: 1040, minHeight: 630)
      .background(Color(nsColor: .windowBackgroundColor))
      .background(Button("Find") { searching = true }.keyboardShortcut("f").hidden())
      .onChange(of: query) { searchOverrides = [] }
      .onChange(of: page) { selection = nil }
      .task {
        while !Task.isCancelled {
          if !paused {
            let next = await sampler.sample()
            if !paused {
              sample = next
              coreHistory.append(next.coreLoads)
              apps = Dictionary(
                uniqueKeysWithValues: NSWorkspace.shared.runningApplications.filter {
                  $0.activationPolicy == .regular && $0.processIdentifier > 0
                }.map { ($0.processIdentifier, $0) })
              for m in Metric.allCases {
                history[m] = Array(((history[m] ?? []) + [m.value(next)]).suffix(60))
              }
            }
          }
          try? await Task.sleep(for: .seconds(1))
        }
      }
      .alert(
        "End \(pending?.name ?? "")?",
        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
        presenting: pending
      ) { row in
        Button("Quit") { end(row, force: false) }
        Button("Force Quit", role: .destructive) { end(row, force: true) }
        Button("Cancel", role: .cancel) {}
      } message: { row in
        Text("PID \(row.id.pid) • Force quitting can lose unsaved changes.")
      }
      .alert(
        "Shut down \(shutdownTarget?.device.label ?? "simulator")?",
        isPresented: Binding(
          get: { shutdownTarget != nil }, set: { if !$0 { shutdownTarget = nil } }),
        presenting: shutdownTarget
      ) { target in
        Button("Shut Down", role: .destructive) { shutDown(target) }
        Button("Cancel", role: .cancel) {}
      } message: { target in
        Text(
          "This stops running apps and tests on this simulator only. Unsaved changes may be lost.\n\nDevice ID  \(target.device.udid)"
        )
      }
      .alert(
        "Action unavailable", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })
      ) {
        Button("OK") {}
      } message: {
        Text(error ?? "")
      }
  }
  func header(_ m: ProcessColumn?) -> some View {
    Button {
      if sort == m {
        descending.toggle()
      } else {
        sort = m
        descending = m != nil
      }
    } label: {
      HStack(spacing: 5) {
        Text(m?.rawValue ?? "Name").lineLimit(1).minimumScaleFactor(0.9)
        if sort == m {
          Image(systemName: descending ? "chevron.down" : "chevron.up").font(.caption.bold())
        }
      }.font(.headline).foregroundStyle(sort == m ? Color.primary : .secondary)
    }.buttonStyle(.plain).help(m?.help ?? "Sort by name")
  }
  @ViewBuilder func simulatorMenu(_ target: ShutdownTarget) -> some View {
    if target.arguments == nil {
      Label("Simulator ID unavailable", systemImage: "lock.fill")
    }
    let busy = stopping.contains(target.device.udid)
    Button(busy ? "Shutting Down…" : "Shut Down Simulator…") { shutdownTarget = target }
      .disabled(busy || target.arguments == nil)
  }

  func shutDown(_ target: ShutdownTarget) {
    guard stopping.insert(target.device.udid).inserted else { return }
    Task {
      let failure = await target.shutdown()
      stopping.remove(target.device.udid)
      if let failure {
        error = failure
      } else if paused {
        let next = await sampler.sample()
        if paused {
          sample = next
          selection = nil
        }
      }
    }
  }

  func end(_ row: Row, force: Bool) {
    if let reason = TaskPolicy.reason(row) {
      error = reason
      return
    }
    if let app = apps[row.id.pid] {
      if !(force ? app.forceTerminate() : app.terminate()) { error = "macOS declined the request." }
    } else if kill(row.id.pid, force ? SIGKILL : SIGTERM) != 0 {
      error = String(cString: strerror(errno))
    }
  }
}

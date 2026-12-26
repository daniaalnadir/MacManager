import Stats
import SwiftUI

@main struct Manager: App {
  @State private var monitor = Monitor()
  @NSApplicationDelegateAdaptor(StatusController.self) private var status
  @Environment(\.openWindow) private var openWindow
  var body: some Scene {
    Window("MacManager", id: "main") {
      Dashboard(monitor: monitor).onAppear {
        status.install(monitor) {
          openWindow(id: "main")
          NSApp.activate(ignoringOtherApps: true)
        }
        monitor.start()
        if let icon = AppIcon.image { NSApp.applicationIconImage = icon }
      }
    }
    .defaultSize(width: 1280, height: 800)
    .windowStyle(.hiddenTitleBar)
    .commands {
      CommandGroup(after: .windowArrangement) {
        Button("Show Menu Bar Monitor") { status.toggle() }.keyboardShortcut(
          "m", modifiers: [.command, .shift])
      }
    }
  }
}

@MainActor enum AppIcon {
  static let image = Bundle.main.url(forResource: "MacManagerPulse", withExtension: "icns")
    .flatMap { NSImage(contentsOf: $0) }
}

struct Dashboard: View {
  @Bindable var monitor: Monitor
  @State private var expanded: Metric?
  @State private var sidebar = true
  private var page: SectionPage { monitor.page }
  private var sample: Sample { monitor.sample }
  private var apps: [Int32: NSRunningApplication] { monitor.apps }
  private var paused: Bool { monitor.paused }
  private var all: Bool { page == .processes }
  @State private var listCache = VisibleListCache()
  @State private var outlineIndex = OutlineIndex()
  @State private var processIndex = ProcessIndex()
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
    let sort = self.sort
    let descending = self.descending
    let query = self.query
    if !page.isList { return [] }
    if all {
      return processIndex.items(
        sample.rows, query: query, column: sort, descending: descending, groups: groups)
    }
    return activity.items(
      open: open, query: query, overrides: searchOverrides, index: outlineIndex,
      order: TableOrder(column: sort, descending: descending, groups: groups))
  }

  var body: some View {
    let activity = monitor.activity
    let groups = CoreGroups(monitor.coreHistory.kinds)
    let visible = listCache.rows(
      for: .init(
        updated: monitor.updated, page: page, query: query,
        column: sort, descending: descending, open: open, overrides: searchOverrides,
        locale: Locale.current)
    ) {
      items(activity, groups: groups)
    }
    let selected = selection.flatMap { id in visible.first { $0.row?.id == id }?.row }
    let protection = selected.flatMap(TaskPolicy.reason)
    HStack(spacing: 0) {
      if sidebar {
        SidePanel(monitor: monitor)
        Divider()
      }
      VStack(spacing: 16) {
        HStack(spacing: 14) {
          Button {
            sidebar.toggle()
          } label: {
            Image(systemName: "sidebar.left")
          }.buttonStyle(.plain).help("Toggle sidebar").accessibilityLabel("Toggle sidebar")
          Text(page.rawValue).font(.title.bold())
          Spacer()
          if page != .feedback {
            Circle().fill(paused ? .orange : .green).frame(width: 7, height: 7)
            Text(paused ? "Paused" : sample.cpu == nil ? "Sampling…" : "Live").foregroundStyle(
              .secondary)
            if page.isList {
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
              monitor.paused.toggle()
            } label: {
              Label(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill")
            }.controlSize(.large)
            if page.isList {
              Button("End Task…") { pending = selected }.controlSize(.large).disabled(
                selected == nil || protection != nil
              )
              .help(protection ?? "End the selected task")
            }
          }
        }
        if page == .feedback {
          FeedbackPage(draft: $monitor.feedback)
        } else if page != .history {
          HStack(spacing: 12) {
            ForEach(Metric.allCases) { m in
              Button {
                expanded = expanded == m ? nil : m
              } label: {
                Tile(
                  metric: m, sample: sample, history: monitor.history[m] ?? [],
                  expanded: expanded == m)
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
              Trend(points: monitor.history[m] ?? [], metric: m).frame(
                height: m == .memory ? 44 : 85)
            }.padding().background(.background, in: RoundedRectangle(cornerRadius: 14))
          }
        }
        if page.isList {
          HStack {
            if page == .apps {
              Button(open.isEmpty ? "Expand groups" : "Collapse all") {
                open = open.isEmpty ? Set(ActivityGroup.allCases.map { .group($0) }) : []
                selection = nil
              }.disabled(!query.isEmpty)
            }
            CPUBreakdown(sample: sample, gap: activity.gap)
            Spacer()
          }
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
                      group: group, total: total, expanded: expanded,
                      scale: RowScale(sample, row: total), groups: groups,
                      memberCount: activity.members[group]?.count
                    ) { toggle(item.id) }
                  case .device(let device, let expanded):
                    GroupLine(
                      group: .simulators, total: device.total, expanded: expanded,
                      scale: RowScale(sample, row: device.total),
                      groups: groups, device: true
                    ) { toggle(item.id) }
                    .contextMenu {
                      Button("View History") { monitor.showHistory(.device(device)) }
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
                      scale: RowScale(sample, row: row), groups: groups, depth: depth
                    )
                    .equatable()
                    .onTapGesture { selection = row.id }
                    .contextMenu {
                      Button("View History") {
                        monitor.showHistory(.row(row, grouped: !all && apps[row.id.pid] != nil))
                      }
                      Divider()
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
        } else if page != .feedback {
          switch page {
          case .performance: Performance(history: monitor.coreHistory)
          case .history: HistoryPage(monitor: monitor)
          case .overview, .diagnostics, .memory: Insights(monitor: monitor)
          default: EmptyView()
          }
        }
      }.padding(.horizontal, 22).padding(.bottom, 16).padding(.top, 8)
        .frame(minWidth: 1040, minHeight: 650)
        .background(Color(nsColor: .windowBackgroundColor))
    }
    .background(
      Button("Find") {
        if !page.isList { monitor.page = .processes }
        searching = true
      }.keyboardShortcut("f").hidden()
    )
    .onChange(of: query) { searchOverrides = [] }
    .onChange(of: page) {
      selection = nil
      expanded = nil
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
        await monitor.refresh(force: true)
        selection = nil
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

import Sparkle
import Stats
import SwiftUI

@main struct Manager: App {
  private let updates = SPUStandardUpdaterController(
    startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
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
      CommandGroup(after: .appInfo) {
        Button("Check for Updates…") { updates.checkForUpdates(nil) }
        Toggle(
          "Automatically Check for Updates",
          isOn: Binding(
            get: { updates.updater.automaticallyChecksForUpdates },
            set: {
              if !$0 { updates.updater.automaticallyDownloadsUpdates = false }
              updates.updater.automaticallyChecksForUpdates = $0
            }))
        Toggle(
          "Automatically Install Updates",
          isOn: Binding(
            get: { updates.updater.automaticallyDownloadsUpdates },
            set: {
              if $0 { updates.updater.automaticallyChecksForUpdates = true }
              updates.updater.automaticallyDownloadsUpdates = $0
            }))
      }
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
  @State private var sidebar = true
  var body: some View {
    GeometryReader { geometry in
      let narrow = geometry.size.width < 1080
      let showSidebar = !narrow && sidebar
      HStack(spacing: 0) {
        if showSidebar {
          SidePanel(monitor: monitor)
          Divider()
        }
        VStack(spacing: 14) {
          if monitor.page == .feedback {
            HStack(spacing: 14) {
              PageTitle(monitor: monitor, narrow: narrow, sidebar: $sidebar)
              Spacer()
              Link(destination: FeedbackDraft.issues) {
                Label("Browse existing issues", systemImage: "arrow.up.right.square")
              }
            }
            FeedbackPage(draft: $monitor.feedback)
          } else {
            MonitoringPage(
              monitor: monitor, width: geometry.size.width - (showSidebar ? 195 : 0),
              narrow: narrow, sidebar: $sidebar)
          }
        }.padding(.horizontal, 20).padding(.bottom, 14).padding(.top, 8)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .background(Color(nsColor: .windowBackgroundColor))
      }
    }.frame(minWidth: 720, minHeight: 610)
      .sheet(item: $monitor.inspection) { Inspector(monitor: monitor, inspection: $0) }
  }
}

private struct PageTitle: View {
  @Bindable var monitor: Monitor
  let narrow: Bool
  @Binding var sidebar: Bool
  var body: some View {
    if narrow {
      Menu {
        ForEach(SectionPage.allCases) { page in
          Button {
            monitor.page = page
          } label: {
            Label(page.rawValue, systemImage: page.icon)
          }
        }
      } label: {
        Image(systemName: "sidebar.left")
      }.menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Navigate").help("Navigate")
    } else {
      Button {
        sidebar.toggle()
      } label: {
        Image(systemName: "sidebar.left")
      }
      .buttonStyle(.plain).help("Toggle sidebar").accessibilityLabel("Toggle sidebar")
    }
    Text(monitor.page.rawValue).font(.title.bold()).lineLimit(1).accessibilityAddTraits(.isHeader)
  }
}

private struct MonitoringPage: View {
  @Bindable var monitor: Monitor
  let width: CGFloat
  let narrow: Bool
  @Binding var sidebar: Bool
  @State private var expanded: Metric?
  @AppStorage("optionalProcessColumns") private var preferences: ColumnPreferences = []
  @FocusState private var tableFocused: Bool
  private var columns: [ProcessColumn] { preferences.columns }
  private var page: SectionPage { monitor.page }
  private var sample: Sample { monitor.sample }
  private var apps: [Int32: NSRunningApplication] { monitor.apps }
  private var paused: Bool { monitor.paused }
  private var all: Bool { page == .processes }
  @State private var listCache = VisibleListCache()
  @State private var outlineIndex = OutlineIndex()
  @State private var processIndex = ProcessIndex()
  @State private var query = ""
  @State private var selection: ActivityItem.Key?
  @State private var sort: ProcessColumn? = .cpu
  @State private var descending = true
  @State private var pending: Row?
  @State private var shutdownTarget: ShutdownTarget?
  @State private var stopping = Set<String>()
  @State private var error: String?
  @FocusState private var searching: Bool

  @State private var open = ActivityGroups.initiallyOpen
  @State private var searchOverrides: Set<ActivityItem.Key> = []

  private func toggle(_ key: ActivityItem.Key) {
    if !query.isEmpty {
      if !searchOverrides.insert(key).inserted { searchOverrides.remove(key) }
    } else if !open.insert(key).inserted {
      open.remove(key)
    }
    selection = nil
  }

  private struct SortDirection: Equatable {
    let column: ProcessColumn?
    let descending: Bool
  }

  private func items(_ activity: ActivityGroups, groups: CoreGroups) -> [ActivityItem] {
    let sort = self.sort
    let descending = self.descending
    let query = self.query
    if !page.isList || (sample.rows.isEmpty && sample.cpu == nil) { return [] }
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
    let columns = self.columns
    let sample = self.sample
    let apps = self.apps
    let icons = monitor.icons
    let groups = CoreGroups(monitor.coreHistory.kinds)
    let visible = listCache.rows(
      for: .init(
        updated: monitor.updated, page: page, query: query,
        column: sort, descending: descending, open: open, overrides: searchOverrides,
        locale: Locale.current)
    ) {
      items(activity, groups: groups)
    }
    let selected = selection.flatMap { id in visible.first { $0.id == id }?.row }
    let protection = selected.flatMap(TaskPolicy.reason)
    VStack(spacing: 14) {
      HStack(spacing: width < 850 ? 8 : 14) {
        PageTitle(monitor: monitor, narrow: narrow, sidebar: $sidebar)
        Spacer()
        Circle().fill(paused ? Color.orange : (sample.cpu == nil ? .secondary : .green)).frame(
          width: 7, height: 7)
        Text(monitor.statusText).foregroundStyle(Color.supportingText)
        if page.isList {
          HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.supportingText)
            TextField(width < 850 ? "Name or PID" : "Search by name or PID", text: $query)
              .textFieldStyle(.plain).focused(
                $searching)
            if !query.isEmpty {
              Button {
                query = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
              }.buttonStyle(.plain).accessibilityLabel("Clear search")
            }
          }.padding(8).frame(width: width < 850 ? 164 : 235).background(.background, in: Capsule())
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
      if page != .history && page != .diagnostics && page != .incidents {
        HStack(spacing: 12) {
          ForEach(Metric.allCases) { m in
            Button {
              expanded = expanded == m ? nil : m
            } label: {
              Tile(
                metric: m, sample: sample, history: monitor.history[m] ?? [],
                expanded: expanded == m, compact: width < 920)
            }.buttonStyle(.plain).help(m.detail(sample)).accessibilityValue(
              expanded == m ? "Expanded" : "Collapsed")
          }
        }
        if let m = expanded {
          VStack(alignment: .leading) {
            HStack {
              Text(m.detail(sample))
              Spacer()
              Text("Last 60 samples").foregroundStyle(Color.supportingText)
            }
            if m == .memory && sample.memory > 0 { RAMSummary(sample: sample) }
            Trend(points: monitor.history[m] ?? [], metric: m).frame(
              height: m == .memory ? 44 : 85)
          }.padding().background(.background, in: RoundedRectangle(cornerRadius: 14))
        }
      }
      if page.isList {
        HStack {
          if page == .apps {
            let anyOpen = !open.isDisjoint(with: ActivityGroups.initiallyOpen)
            Button(anyOpen ? "Collapse all" : "Expand groups") {
              open = anyOpen ? [] : ActivityGroups.initiallyOpen
              selection = nil
            }.disabled(!query.isEmpty)
          }
          CPUBreakdown(sample: sample, gap: activity.gap)
          Spacer()
          Menu("Columns") { columnChoices }
            .fixedSize().help("Choose optional columns for both process lists")
        }
        GeometryReader { viewport in
          ScrollView(.horizontal) {
            VStack(spacing: 0) {
              HStack(spacing: 8) {
                header(nil).frame(maxWidth: .infinity, alignment: .leading)
                Text("PID").help("Process ID").font(.headline).frame(
                  width: 54, alignment: .trailing)
                ForEach(columns) { m in
                  header(m).frame(width: m.columnWidth, alignment: .trailing)
                }
              }.padding(.horizontal, 16).frame(height: 38)
                .contentShape(Rectangle())
                .contextMenu { columnChoices }
              Divider()
              ScrollViewReader { proxy in
                ScrollView {
                  LazyVStack(spacing: 0) {
                    // Reuse screen positions during a reorder. Selection and every
                    // action still use the current task's PID and start time.
                    ForEach(visible.indices, id: \.self) { index in
                      let item = visible[index]
                      VStack(spacing: 0) {
                        switch item {
                        case .group(let group, let total, let expanded):
                          GroupLine(
                            group: group, total: total, expanded: expanded, columns: columns,
                            scale: RowScale(sample, row: total), groups: groups,
                            containsHighRAM: activity.sectionHasHighRAM(group),
                            memberCount: activity.sectionCount(group)
                          ) { toggle(item.id) }
                        case .device(let device, let expanded):
                          GroupLine(
                            group: .simulators, total: device.total, expanded: expanded,
                            columns: columns,
                            scale: RowScale(sample, row: device.total),
                            groups: groups, containsHighRAM: device.containsHighRAM, device: true
                          ) { toggle(item.id) }
                          .contextMenu {
                            Button("View History") { monitor.showHistory(.device(device)) }
                            if let root = sample.rows[device.id.pid] {
                              simulatorMenu(ShutdownTarget(root: root, device: device.device))
                            }
                          }
                        case .note(_, let message):
                          Text(message).font(.callout).foregroundStyle(Color.supportingText).frame(
                            maxWidth: .infinity, alignment: .leading
                          ).padding(14)
                        case .process(let row, let depth):
                          ProcessLine(
                            row: row, icon: icons[row.id], selected: selection == item.id,
                            columns: columns,
                            scale: RowScale(sample, row: row), groups: groups, depth: depth
                          )
                          .equatable()
                          .simultaneousGesture(
                            TapGesture(count: 2).onEnded {
                              monitor.inspection = Inspection(
                                row, grouped: !all && apps[row.id.pid] != nil)
                            }
                          )
                          .onTapGesture {
                            tableFocused = true
                            selection = item.id
                          }
                          .accessibilityAddTraits(.isButton)
                          .accessibilityAction {
                            tableFocused = true
                            selection = item.id
                          }
                          .accessibilityAction(named: "Inspect process") {
                            monitor.inspection = Inspection(
                              row, grouped: !all && apps[row.id.pid] != nil)
                          }
                          .accessibilityAction(named: "View history") {
                            monitor.showHistory(.row(row, grouped: !all && apps[row.id.pid] != nil))
                          }
                          .contextMenu {
                            Button("Inspect Process…") {
                              monitor.inspection = Inspection(
                                row, grouped: !all && apps[row.id.pid] != nil)
                            }
                            Button("View History") {
                              monitor.showHistory(
                                .row(row, grouped: !all && apps[row.id.pid] != nil))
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
                      .background(selection == item.id ? Color.accentColor.opacity(0.16) : .clear)
                      .accessibilityAddTraits(selection == item.id ? .isSelected : [])
                    }
                  }
                }
                .focusable()
                .onChange(of: selection) {
                  if let selection, let index = visible.firstIndex(where: { $0.id == selection }) {
                    proxy.scrollTo(index)
                  }
                }
                .onChange(of: SortDirection(column: sort, descending: descending)) {
                  // Keep the task identity selected, but show the new leaders immediately.
                  // Scrolling to the old selection can jump through thousands of rows.
                  if !visible.isEmpty { proxy.scrollTo(0, anchor: .top) }
                }
                .onKeyPress(.upArrow) {
                  move(-1, in: visible)
                  return .handled
                }
                .onKeyPress(.downArrow) {
                  move(1, in: visible)
                  return .handled
                }
                .onKeyPress(.escape) {
                  selection = nil
                  return .handled
                }
                .accessibilityLabel(page.rawValue)
                .accessibilityHint(
                  "Use the arrow keys to select rows. Press Return to toggle a group or view a process history."
                )
                .focused($tableFocused)
                .onKeyPress(.return) {
                  guard let item = visible.first(where: { $0.id == selection }) else {
                    return .ignored
                  }
                  switch item {
                  case .device, .group:
                    toggle(item.id)
                    selection = item.id
                  case .process(let row, _):
                    monitor.showHistory(.row(row, grouped: !all && apps[row.id.pid] != nil))
                  case .note: return .ignored
                  }
                  return .handled
                }
                .overlay {
                  if visible.isEmpty {
                    Text(sample.cpu == nil ? "Reading processes…" : "No matching processes")
                      .foregroundStyle(Color.supportingText)
                  }
                }
              }
            }.frame(
              width: max(viewport.size.width, preferences.minimumTableWidth),
              height: viewport.size.height)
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
          .font(.caption).foregroundStyle(Color.supportingText)
        }
      } else {
        switch page {
        case .incidents: IncidentPage(log: monitor.incidents)
        case .performance: Performance(history: monitor.coreHistory)
        case .history: HistoryPage(monitor: monitor)
        case .overview, .diagnostics, .memory: Insights(monitor: monitor, compact: width < 920)
        default: EmptyView()
        }
      }
    }
    .background {
      HStack {
        Button("Find") {
          if !page.isList { monitor.page = .processes }
          searching = true
        }.keyboardShortcut("f")
        if page.isList {
          Button("Focus rows") {
            tableFocused = true
            if !visible.contains(where: { $0.id == selection }) { move(1, in: visible) }
          }.keyboardShortcut("l", modifiers: [.command, .option])
        }
      }.hidden()
    }
    .onChange(of: columns) {
      if let sort, !columns.contains(sort) {
        self.sort = .cpu
        descending = true
      }
    }
    .onChange(of: query) {
      searchOverrides = []
      selection = nil
    }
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
      Text("PID \(String(row.id.pid)) • Force quitting can lose unsaved changes.")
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
  private func move(_ direction: Int, in visible: [ActivityItem]) {
    selection = visible.nextSelectable(after: selection, step: direction)
    guard let selection, let item = visible.first(where: { $0.id == selection }) else { return }
    let text: String
    switch item {
    case .process(let row, _):
      text = "\(row.name), PID \(String(row.id.pid)), \(percent(row.cpu)) CPU " + row.ramWarning
    case .group(_, let total, let expanded):
      text = total.name + (expanded ? ", expanded" : ", collapsed")
    case .device(let device, let expanded):
      text = device.device.label + (expanded ? ", expanded" : ", collapsed")
    case .note: return
    }
    if NSWorkspace.shared.isVoiceOverEnabled, let window = NSApp.keyWindow {
      NSAccessibility.post(
        element: window, notification: .announcementRequested,
        userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
  }
  private func enabled(_ option: ColumnPreferences) -> Binding<Bool> {
    Binding(
      get: { preferences.contains(option) },
      set: { value in
        if value { preferences.insert(option) } else { preferences.remove(option) }
      })
  }

  @ViewBuilder private var columnChoices: some View {
    Toggle(ProcessColumn.performance.rawValue, isOn: enabled(.performance))
    Toggle(ProcessColumn.efficiency.rawValue, isOn: enabled(.efficiency))
    Toggle(ProcessColumn.memory.rawValue, isOn: enabled(.footprint))
    Divider()
    Button("Restore Default Columns") { preferences = [] }.disabled(preferences.isEmpty)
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
      }.font(.headline).foregroundStyle(sort == m ? Color.primary : Color.supportingText)
        .frame(
          maxWidth: .infinity, maxHeight: .infinity, alignment: m == nil ? .leading : .trailing
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain).help(m?.help ?? "Sort by name")
      .accessibilityLabel(m?.rawValue ?? "Name")
      .accessibilityValue(
        sort == m ? (descending ? "Sorted descending" : "Sorted ascending") : "Unsorted"
      )
      .keyboardShortcut(
        KeyEquivalent(
          Character(String((m.flatMap { ProcessColumn.allCases.firstIndex(of: $0) } ?? -1) + 1))),
        modifiers: [.command, .option])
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

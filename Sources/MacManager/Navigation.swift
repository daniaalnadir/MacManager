import SwiftUI
import UserNotifications

struct PressureBadge: View {
  let pressure: Pressure
  var body: some View {
    HStack(spacing: 6) {
      Circle().fill(pressure.color).frame(width: 8, height: 8)
      Text(pressure.label).fontWeight(.medium)
    }.accessibilityElement(children: .combine).help(pressure.advice)
  }
}

struct SidePanel: View {
  @Bindable var monitor: Monitor
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 8) {
        Image(nsImage: AppIcon.image ?? NSApp.applicationIconImage)
          .resizable().scaledToFit().frame(width: 38, height: 38).accessibilityHidden(true)
        Text("MacManager").font(.title3.bold())
      }.padding(.leading, 4)
      VStack(spacing: 4) {
        ForEach(SectionPage.allCases) { page in
          if page == .history { Divider().padding(.vertical, 10) }
          Button {
            monitor.page = page
          } label: {
            HStack(spacing: 9) {
              Image(systemName: page.icon).frame(width: 20).foregroundStyle(.blue)
              Text(page.rawValue).fontWeight(page == monitor.page ? .semibold : .regular)
              Spacer()
              if page == .diagnostics && monitor.attention {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
              }
            }.padding(.horizontal, 10).frame(height: 36)
              .background(
                page == monitor.page ? Color.accentColor.opacity(0.16) : .clear,
                in: RoundedRectangle(cornerRadius: 9)
              )
              .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(page == monitor.page ? .isSelected : [])
        }
      }
      Spacer()
      Button {
        monitor.page = .memory
      } label: {
        VStack(alignment: .leading, spacing: 8) {
          Text("Memory pressure").font(.caption).foregroundStyle(Color.supportingText)
          PressureBadge(pressure: monitor.sample.pressure)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(
          .thinMaterial, in: RoundedRectangle(cornerRadius: 12))
      }.buttonStyle(.plain)
    }.padding(12).frame(width: 194).background(.regularMaterial)
  }
}

@MainActor
final class StatusController: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  private var item: NSStatusItem?
  private let popover = NSPopover()
  private var monitor: Monitor?
  private var showWindow: (() -> Void)?

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  func install(_ monitor: Monitor, showWindow: @escaping () -> Void) {
    UNUserNotificationCenter.current().delegate = self
    self.showWindow = showWindow
    guard item == nil else { return }
    self.monitor = monitor
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item = status
    status.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    status.button?.target = self
    status.button?.action = #selector(toggle)
    status.button?.setAccessibilityLabel("MacManager resource monitor")
    popover.behavior = .transient
    popover.contentViewController = NSHostingController(
      rootView: MenuPanel(
        monitor: monitor,
        showWindow: { [weak self] in
          self?.popover.performClose(nil)
          self?.showWindow?()
        }))
    update()
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .list]
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    await MainActor.run {
      self.monitor?.inspection = nil
      self.monitor?.page = .incidents
      self.showWindow?()
    }
  }

  @objc func toggle() {
    guard let button = item?.button else { return }
    if popover.isShown {
      popover.performClose(nil)
    } else {
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
  }

  private func update() {
    guard let monitor else { return }
    withObservationTracking {
      let s = monitor.sample
      let cpu = s.cpu.map { String(Int($0.rounded())) + "%" } ?? "—"
      let gpu = s.gpu.map { String(Int($0.rounded())) + "%" } ?? "—"
      let memory = s.memory > 0 ? String(Int((s.memory * 100 / ram).rounded())) + "%" : "—"
      let prefix = monitor.paused ? "Ⅱ " : monitor.attention ? "! " : ""
      let summary = "CPU \(cpu)  RAM \(memory)  GPU \(gpu)"
      item?.button?.title = prefix + (monitor.compact ? "CPU " + cpu : summary)
      let reason = monitor.warningReasons.joined(separator: ", ")
      let value = [
        monitor.statusText, summary,
        reason.isEmpty ? "Memory pressure " + s.pressure.label : reason,
      ].joined(separator: " · ")
      item?.button?.toolTip = "MacManager · " + value
      item?.button?.setAccessibilityValue(value)
    } onChange: { [weak self] in
      Task { @MainActor in self?.update() }
    }
  }
}

struct MenuPanel: View {
  @Bindable var monitor: Monitor
  let showWindow: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack {
        Text("MacManager").font(.headline)
        Spacer()
        Text(monitor.statusText).foregroundStyle(Color.supportingText)
      }
      ForEach(Metric.allCases) { m in
        HStack {
          HStack(spacing: 6) {
            Image(systemName: m.symbol).foregroundStyle(m.color).accessibilityHidden(true)
            Text(m.rawValue).foregroundStyle(.primary)
          }.frame(
            width: 90, alignment: .leading)
          Trend(points: monitor.history[m] ?? [], metric: m).frame(height: 24)
          Text(m.value(monitor.sample).map { m.rate ? bytes($0) + "/s" : percent($0) } ?? "—")
            .monospacedDigit().frame(width: 95, alignment: .trailing)
        }
      }
      HStack {
        Text("Memory pressure")
        Spacer()
        PressureBadge(pressure: monitor.sample.pressure)
      }
      if monitor.attention {
        Label(
          monitor.warningReasons.joined(separator: " · "), systemImage: "exclamationmark.triangle"
        ).fixedSize(horizontal: false, vertical: true)
      }
      Button("View diagnostics") {
        monitor.page = .diagnostics
        showWindow()
      }
      Divider()
      Toggle("Compact menu bar", isOn: $monitor.compact).toggleStyle(.switch).controlSize(.small)
      HStack {
        Button("Open MacManager") {
          showWindow()
        }.buttonStyle(.borderedProminent)
        Spacer()
        Button(monitor.paused ? "Resume" : "Pause") { monitor.paused.toggle() }
        Button("Quit") { NSApp.terminate(nil) }
      }
    }.padding(16).frame(width: 335)
  }
}

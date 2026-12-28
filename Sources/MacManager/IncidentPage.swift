import SwiftUI

// Direct bindings avoid Swift 6.3's crash converting isolated method references.
extension IncidentLog {
  fileprivate var notificationSetting: Bool {
    get { notifications }
    set { setNotifications(newValue) }
  }
  fileprivate var responseSetting: Bool {
    get { checkResponse }
    set { setResponse(newValue) }
  }
}

struct IncidentPage: View {
  @Bindable var log: IncidentLog
  @State private var clearing = false
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 14) {
        Toggle("Notify me", isOn: $log.notificationSetting)
        Toggle(
          "Check for hangs", isOn: $log.responseSetting
        )
        .help("Checks the frontmost app every five seconds. Requires Accessibility access.")
        Toggle("Save locally", isOn: $log.remember)
        Spacer()
        Button("Clear Incidents…") { clearing = true }.disabled(log.entries.isEmpty)
      }.toggleStyle(.switch).controlSize(.small)
      Text(
        log.permissionMessage
          ?? "Up to 100 incidents · \(log.remember ? "Task names and readings saved locally" : "Cleared when you quit") · At most one notification every 5 minutes"
      )
      .foregroundStyle(Color.supportingText).font(.callout)
      if log.accessMissing {
        Text(
          "Response checks are paused. Allow MacManager in System Settings → Privacy & Security → Accessibility, or turn off response checks."
        ).foregroundStyle(Color.supportingText)
      }
      Divider()
      if log.entries.isEmpty {
        ContentUnavailableView(
          "No incidents recorded", systemImage: "waveform.path.ecg",
          description: Text(
            "Sustained CPU or GPU load, critical memory pressure, high RAM use and steady memory growth will appear here."
          )
        ).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(log.entries) { entry in
              VStack(alignment: .leading, spacing: 8) {
                HStack {
                  Label(
                    entry.kind.rawValue,
                    systemImage: entry.kind == .response
                      ? "hourglass"
                      : entry.kind == .cpu
                        ? "cpu" : entry.kind == .gpu ? "square.3.layers.3d" : "memorychip"
                  )
                  .font(.headline)
                  Spacer()
                  Text(entry.date.formatted(date: .abbreviated, time: .standard)).foregroundStyle(
                    Color.supportingText)
                }
                Text(entry.detail)
                if !entry.contributors.isEmpty {
                  Text(
                    "Highest at detection  ·  " + entry.contributors.joined(separator: "    ·    ")
                  )
                  .monospacedDigit().font(.callout).foregroundStyle(Color.supportingText)
                }
                Text(entry.advice).foregroundStyle(Color.supportingText)
              }.padding(.vertical, 16).textSelection(.enabled)
              Divider()
            }
          }.padding(.trailing, 12)
        }
      }
    }.alert("Clear all incident records?", isPresented: $clearing) {
      Button("Clear", role: .destructive) { log.clear() }
      Button("Cancel", role: .cancel) {}
    }
  }
}

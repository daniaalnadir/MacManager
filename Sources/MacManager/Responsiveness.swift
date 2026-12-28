import ApplicationServices
import Foundation
import Stats

// Only query the frontmost app's role. Never request access or read window contents.
enum Responsiveness {
  static func timedOut(_ id: Identity) async -> Bool {
    guard AXIsProcessTrusted(), matchesProcess(id.pid, id.start) != 0 else { return false }
    let element = AXUIElementCreateApplication(id.pid)
    guard AXUIElementSetMessagingTimeout(element, 0.8) == .success else { return false }
    var role: CFTypeRef?
    let start = ContinuousClock.now
    let result = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
    return result == .cannotComplete && start.duration(to: .now) >= .milliseconds(750)
      && matchesProcess(id.pid, id.start) != 0
  }
}

struct ResponseCheck {
  private var previous: Identity?
  private var last: Date?
  private var misses = 0
  mutating func record(_ id: Identity, timedOut: Bool, at now: Date) -> Bool {
    if previous != id || last.map({ !(0...10).contains(now.timeIntervalSince($0)) }) == true {
      misses = 0
    }
    previous = id
    last = now
    misses = timedOut ? misses + 1 : 0
    return misses == 3
  }
}

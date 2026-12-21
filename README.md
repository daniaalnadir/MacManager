# MacManager

MacManager is a native SwiftUI task manager for macOS. It shows CPU use as a share of the entire Mac and groups simulator workloads by device. Live charts cover CPU, memory, disk, network and GPU activity.

## Build and run

Use macOS 14 or later with Xcode and a Swift 6 toolchain. From the repository root, run

```sh
swift test
./build.sh
open MacManager.app
```

The script builds a release app and signs it locally. It does not notarize or distribute the app. Tests include read-only live sampling and do not stop any processes or simulators.

## Find a workload

- **Apps** groups processes into Applications, iOS Simulators, Background Services and macOS System. Expand a simulator to see its processes. Short device IDs distinguish simulators with the same name.
- **All Processes** shows individual tasks. Click a column heading to sort and click again to reverse the order. Missing readings stay last. Pause to inspect a stable list.
- **Performance** charts the last 60 samples for each logical CPU core and core type. Select a process in either list to see how its CPU time splits between performance and efficiency cores.

Search filters the rows while group totals continue to include all their children. Count each top-level group once. Simulator trees take precedence over app grouping. Rendering helpers with ambiguous device names stay in Background Services. Outside simulator trees, system accounts with UIDs below 500 are grouped under macOS System.

## Read the numbers

| Reading | Meaning |
| --- | --- |
| CPU | One busy core on a 14-core Mac uses about 7.1% of total CPU capacity. The host graph uses busy ticks. Unattributed CPU covers the difference from measured tasks, including short-lived processes and kernel work. A negative adjustment indicates sampling overlap. |
| P-Cores and E-Cores | Each column shows a share of that group's capacity. App totals include helper processes. Unknown hardware and unavailable counters show a dash. |
| RAM (RSS) | Physical memory currently resident for each process. A shared page can appear in multiple processes, so adding rows can exceed installed RAM. App and device totals sum their members' resident sizes. |
| Footprint | Memory charged to processes. Compressed pages may be counted at their original size. |
| Disk and network | Combined read/write and download/upload rates for measured tasks. Short-lived processes and counter resets can cause gaps. |
| GPU | Estimated from Metal queue times on supported Apple Silicon devices. Overlapping work is scaled to fit 100%. The device graph uses an independent driver counter. |

Click **Memory** for an estimated breakdown of installed RAM into app memory, wired memory, compressed memory and available space including reclaimable caches. Swap is on disk and is excluded from this bar. Memory uses 1024-based units and transfer rates use 1000-based units.

## Manage tasks

Right-click a device and choose **Shut Down Simulator**. MacManager confirms the device ID, checks that the same instance is still running and uses Xcode’s simctl to stop that device. This interrupts its apps and tests.

**End Task** offers Quit and Force Quit for eligible user-owned tasks. Force quitting may lose unsaved work. MacManager blocks protected services, system accounts, simulator infrastructure and tasks whose identity it cannot verify. A service manager may restart a stopped process.

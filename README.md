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

## Monitoring

The sidebar opens on **Overview**. Its workload rankings link to history. **Diagnostics** flags CPU usage at or above 85% and GPU usage at or above 90% after at least 10 seconds of consecutive high readings. It also points out busy simulators, the current top contributors and CPU usage that could not be attributed to a task. These observations help identify possible causes of a slowdown.

**Memory** reports the macOS memory pressure level separately from RAM occupancy. Green means normal, amber means elevated and red means critical. Unsupported readings are shown as unavailable.

**History** covers the past five minutes, hour or day. Choose the Mac, a group, an app or a simulator, or right-click an individual process and choose **View History**. Hover over a chart to read a timestamp and value. The Mac memory chart uses estimated physical memory in use. Workload charts use resident memory. Older readings are sampled less frequently, so brief peaks can be missed. Averages and peaks describe the displayed samples. History starts at launch, stays in memory for up to 24 hours and is discarded when you clear it or quit.

The **menu bar** shows CPU, RAM and GPU percentages. Click it for live graphs, pressure, pause and resume, or switch to CPU-only compact mode. With MacManager active, press Shift-Command-M to toggle the panel. Closing the dashboard leaves monitoring active. Use **Quit** to stop it.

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

## Publish a release

The [release workflow](.github/workflows/release.yml) tests and builds the universal app on pull requests to main. Only a push of a stable version tag like `v1.2.3` can run the release job. The tagged commit must be on main. Both bundle version fields use the three numeric components of the tag. Do not use leading zeros.

### One-time setup for the maintainer

In GitHub, restrict the `release` environment to tags matching `v*`. Only trusted maintainers should be able to create release tags. In [Settings → Environments → release](https://github.com/daniaalnadir/MacManager/settings/environments), add these environment secrets.

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12` | Base64 of a password-protected Developer ID Application certificate export including its private key |
| `DEVELOPER_ID_P12_PASSWORD` | Password used when exporting the .p12 file |
| `APPLE_TEAM_ID` | Apple Developer team ID matching the signing identity |
| `APPLE_ID` | Apple Account email for that team |
| `APPLE_PASSWORD` | [App-specific password](https://support.apple.com/en-us/102654) for notarization |

Keep signing material outside the repository. A Developer ID Application identity can sign multiple Mac apps for the same team.

### Cut a version

Choose a new version on an up-to-date main branch. For example, to release 1.2.3, run

```sh
git tag -a v1.2.3 -m 'MacManager 1.2.3'
git push origin v1.2.3
```

The job builds for Intel and Apple silicon, signs with hardened runtime and a secure timestamp, waits for Apple to accept the submission, then staples the ticket. It checks the extracted ZIP with codesign, stapler and Gatekeeper before publishing a [GitHub release](https://github.com/daniaalnadir/MacManager/releases) with generated notes, a universal ZIP and its SHA-256 checksum. Missing credentials or failed verification stop publication. Check the [Actions log](https://github.com/daniaalnadir/MacManager/actions/workflows/release.yml) before retrying a failed run.

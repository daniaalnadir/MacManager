# MacManager

MacManager shows how much of your **whole Mac** each app uses. An app keeping one of 10 CPU cores busy shows 10% CPU. You can compare CPU, RAM, disk, network and GPU usage side by side.

![MacManager’s Apps view with three expanded sections, two iOS simulators and rows sorted by CPU](docs/apps.png)

*Example readings with CPU sorted highest first. Apps use 36%, background processes use 3.3% and macOS processes use 4.2%, accounting for the full 43.5% shown above the table.*

## Get started

MacManager runs on macOS 14 or later. To build from source, install Xcode with a Swift 6 toolchain, then run these commands in Terminal.

```sh
git clone https://github.com/daniaalnadir/MacManager.git
cd MacManager
./build.sh
open MacManager.app
```

You can move the built app to Applications. Check [Releases](https://github.com/daniaalnadir/MacManager/releases) for packaged builds.

## Updates

Download [the latest release](https://github.com/daniaalnadir/MacManager/releases/latest), unzip it and move MacManager into Applications. If you have v1.0.0, install v1.1.0 manually once. Starting with v1.1.0, MacManager checks GitHub for signed updates through Sparkle. Use the **MacManager** menu to check now, disable automatic checks or opt into automatic installation.

## Find out what’s slowing down your Mac

1. Open **Overview** to see live CPU, memory, disk, network and GPU activity. **Diagnostics** highlights sustained load and memory pressure.
2. Open **Apps**. **Apps**, **Background processes** and **macOS processes** start expanded and stay in that order. Each iOS simulator has its own row under Apps. Expand a device to see its processes.
3. Click **CPU** or another heading to sort within each section. Click again to reverse the order. To rank every process together, open **All Processes**. Click **Pause** to keep rows still while you inspect them.
4. Right-click a process or simulator and choose **View History** to investigate a spike. Choose five minutes, one hour or 24 hours and hover over the chart or use its arrow buttons to inspect a reading. The time average weights the plotted values by elapsed time, excluding gaps.

**History** starts when you launch MacManager. It stays in memory for up to 24 hours and clears when you quit. Older samples are spaced farther apart, so brief peaks can be missed.

<details>
<summary>See the Overview dashboard with sample data</summary>

![MacManager Overview with resource charts, workload rankings and diagnostics](docs/overview.png)

</details>

## Inspect a task

Double-click a task in **Apps** or **All Processes**, or right-click and choose **Inspect Process**. Switch between five minutes of CPU, RAM, disk, network and GPU readings. The inspector also shows the parent process, thread count, running time, footprint and executable path where available. For grouped apps, resource totals include helpers while process details refer to the main process.

## Review incidents

Open **Incidents** to see what was happening during a slowdown. Each record includes the time, what triggered it and a suggested next step. Resource alerts show the busiest measured workloads at detection time.

- **Notify me** enables macOS notifications, limited to one every five minutes. Click a notification to open Incidents.
- **Save locally** retains up to 100 incidents, including task names and readings, between launches. Turning it off removes the saved copy. **Clear Incidents** also clears the current list.
- **Check for hangs** optionally checks whether the frontmost app responds every five seconds. It requires Accessibility access and reads only the app’s accessibility role. Three consecutive timeouts trigger a warning. A busy app can recover on its own.

MacManager records whole-Mac CPU at or above 85% or GPU at or above 90% for 15 seconds, critical memory pressure for five seconds, or a workload using at least 50% of total CPU or 25% of installed RAM for 30 seconds.

A **Memory growth** incident means a workload’s footprint increased in at least eight of ten 30-second intervals and grew by at least 256 MiB and 25% overall. Caches and legitimate workloads can also grow. Check whether usage falls when the work finishes.

## Customize the process list

**Apps** and **All Processes** show CPU, RAM, Disk, Network and GPU by default. Right-click any column header or open **Columns** to toggle P-Cores, E-Cores and Footprint independently. Both lists remember the same layout across launches. Choose **Restore Default Columns** to reset it.

In a narrow window, use the navigation menu next to the page title and scroll sideways to see any extra columns.

## Navigate with the keyboard

In **Apps** or **All Processes**, press **Option-Command-L** to focus the rows. Use the up and down arrows to select a task and **Return** to open its history or expand a group. Press **Option-Command-1** to sort by CPU and press it again to reverse the order. In **History**, press **Command-[** or **Command-]** for the previous or next reading. When the chart has focus, the left and right arrows also work.

## Understand the readings

| Reading | What it tells you |
| --- | --- |
| CPU | Share of the entire Mac. Group totals already include their children, even during a search. Unattributed CPU is the gap between the system total and measured tasks. |
| P-Cores and E-Cores | Share of each core group’s capacity. Select a task to see its CPU split. **Performance** shows individual cores. |
| Memory pressure | Green means normal, amber means elevated and red means critical. High RAM usage alone can be normal. Click **Memory** to see RAM and swap separately. |
| RAM | Memory currently resident in RAM. Shared pages can appear in several processes, so adding rows can exceed installed RAM. |
| Footprint | Memory charged to a workload. Compressed pages can count at their original size. |
| Disk and network | Combined read/write and download/upload speeds. Click a graph to see each direction. Network rates use the last completed interval and take a few seconds to appear after launch or resume. |
| GPU | An estimate based on Metal activity on supported Apple silicon Macs. The whole-Mac graph is measured separately. |

A red RAM cell shows the amount and percentage when a task’s resident memory exceeds 90% of installed RAM. Apps include their helpers. Expand a group marked **High RAM** to find the task that triggered the warning. Shared pages can count more than once, so check **Memory pressure** for the system-wide picture.

A dash means a reading is unavailable. Zero means no activity was measured.

## Manage tasks

Right-click an eligible task and choose **End Task**. Try **Quit** first. **Force Quit** can lose unsaved changes. Critical macOS services are protected.

To stop one simulator, right-click its device row under **Apps** and choose **Shut Down Simulator**. Check the device ID before confirming. This interrupts apps and tests on that device.

## Monitor from the menu bar

Click the menu bar readings for live graphs, memory pressure and a CPU-only compact mode. With MacManager active, press **Shift-Command-M** to toggle the panel. Closing the window keeps monitoring active. Choose **Quit** to stop it.

## Feedback

Open **Feedback** in the sidebar to report a bug, suggest a feature or share a comment. Enter a title and details, then choose **Review on GitHub**. Check the draft and select **Create issue** on GitHub to publish it. You can also [browse existing issues](https://github.com/daniaalnadir/MacManager/issues).

Issues are public. Leave out sensitive information. The app only includes version details if you opt in.

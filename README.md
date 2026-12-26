# MacManager

A native macOS task manager that shows how much of your **whole Mac** each app uses. If an app keeps one of 10 CPU cores busy, it reads 10%. Expand an app group or simulator to see where the work is happening.

![MacManager Overview with CPU, memory, disk, network and GPU charts, workload rankings and diagnostics](docs/overview.png)

*Overview with example readings and simulated workloads.*

## Get started

MacManager runs on macOS 14 or later. To build from source, install Xcode with a Swift 6 toolchain, then run these commands in Terminal.

```sh
git clone https://github.com/daniaalnadir/MacManager.git
cd MacManager
./build.sh
open MacManager.app
```

You can move the built app to Applications. Check [Releases](https://github.com/daniaalnadir/MacManager/releases) for packaged builds.

## Find out what’s slowing down your Mac

1. Open **Overview** to see live CPU, memory, disk, network and GPU activity. **Diagnostics** highlights sustained load and memory pressure.
2. Open **Apps** to compare applications, iOS simulators, background services and macOS system work. Expand a simulator to see its processes. Use **All Processes** to search by name or process ID.
3. Click a column heading to sort. Click **Pause** to keep rows still while you inspect them. Select a row to see how its CPU time splits between performance and efficiency cores.
4. Right-click a process or simulator and choose **View History** to investigate a spike. Choose five minutes, one hour or 24 hours and hover over the chart or use its arrow buttons to inspect a reading. The time average weights the plotted values by elapsed time, excluding gaps.

**History** starts when you launch MacManager. It stays in memory for up to 24 hours and clears when you quit. Older samples are spaced farther apart, so brief peaks can be missed.

## Navigate with the keyboard

In **Apps** or **All Processes**, press **Option-Command-L** to focus the rows. Use the up and down arrows to select a task and **Return** to open its history or expand a group. Press **Option-Command-1** to sort by CPU and press it again to reverse the order. In **History**, press **Command-[** or **Command-]** for the previous or next reading. When the chart has focus, the left and right arrows also work.

**Apps** and **All Processes** show CPU, RAM, Disk, Network and GPU by default. Right-click any column header or open **Columns** to toggle P-Cores, E-Cores and Footprint independently. Both lists remember the same layout across launches. Choose **Restore Default Columns** to reset it.

In a narrow window, use the navigation menu next to the page title and scroll sideways to see any extra columns.

## Understand the readings

| Reading | What it tells you |
| --- | --- |
| CPU | Share of the entire Mac. Group totals already include their children, even during a search. Unattributed CPU is the gap between the system total and measured tasks. |
| P-Cores and E-Cores | Share of each core group’s capacity. **Performance** shows individual cores. |
| Memory pressure | Green means normal, amber means elevated and red means critical. High RAM usage alone can be normal. Click **Memory** to see RAM and swap separately. |
| RAM | Memory currently resident in RAM. Shared pages can appear in several processes, so adding rows can exceed installed RAM. |
| Footprint | Memory charged to a workload. Compressed pages can count at their original size. |
| Disk and network | Combined read/write and download/upload speeds. Click a graph to see each direction. Network rates use the last completed interval and take a few seconds to appear after launch or resume. |
| GPU | An estimate based on Metal activity on supported Apple silicon Macs. The whole-Mac graph is measured separately. |

A dash means a reading is unavailable. Zero means no activity was measured.

## Manage tasks

Right-click an eligible task and choose **End Task**. Try **Quit** first. **Force Quit** can lose unsaved changes. Critical macOS services are protected.

To stop one simulator, expand **iOS Simulators**, right-click the device and choose **Shut Down Simulator**. Check the device ID before confirming. This interrupts apps and tests on that device.

## Monitor from the menu bar

Click the menu bar readings for live graphs, memory pressure and a CPU-only compact mode. With MacManager active, press **Shift-Command-M** to toggle the panel. Closing the window keeps monitoring active. Choose **Quit** to stop it.

## Feedback

Open **Feedback** in the sidebar to report a bug, suggest a feature or share a comment. Enter a title and details, then choose **Review on GitHub**. Check the draft and select **Create issue** on GitHub to publish it. You can also [browse existing issues](https://github.com/daniaalnadir/MacManager/issues).

Issues are public. Leave out sensitive information. The app only includes version details if you opt in.

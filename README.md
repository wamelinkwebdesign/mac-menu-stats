# Menu Stats

<img src="packaging/icon/AppIcon.png" width="112" height="112" alt="Menu Stats app icon" />

A small native macOS app that puts CPU usage, memory usage, and free startup disk space in your menu bar. Click it to see which apps are using the most resources, quit an app normally, or force quit one that will not close.

<img src="docs/screenshots/overview.png" width="466" alt="Menu Stats 1.4.0 showing CPU, memory, free disk space, and the update settings gear" />

## Download and install

**[Download Menu Stats 1.4.0 for macOS](https://github.com/wamelinkwebdesign/mac-menu-stats/releases/download/v1.4.0/Menu-Stats-1.4.0-universal.dmg)**

The WAMELINK-branded disk image opens a drag-to-Applications installation window. A [ZIP download](https://github.com/wamelinkwebdesign/mac-menu-stats/releases/download/v1.4.0/Menu-Stats-1.4.0-universal.zip) is also available.

Requires macOS 13 or later. One universal download includes Apple silicon and Intel builds. No Xcode or Swift installation is needed to use it.

1. Download and open the DMG file.
2. Drag **Menu Stats** onto the **Applications** folder in the installation window. Quit an older copy before replacing it.
3. Eject the **Menu Stats** disk, then open **Menu Stats** from Applications. Its CPU, RAM, and disk readings appear in the menu bar.
4. To start it automatically, add the installed app under **System Settings > General > Login Items & Extensions > Open at Login**.

The app and DMG are signed with an Apple Developer ID certificate and **notarized by Apple**, with notarization tickets stapled to both. macOS may still ask you to confirm that you want to open an app downloaded from the internet.

![WAMELINK-branded Menu Stats installer with a drag-to-Applications layout](docs/screenshots/installer.jpg)

See [all releases](https://github.com/wamelinkwebdesign/mac-menu-stats/releases) for release notes and SHA-256 checksums. The current build was run on Apple silicon; the Intel slice is included and signature-checked, but has not been run on an Intel Mac.

## Features

- CPU, RAM, and free disk space at a glance, without a Dock icon.
- Short CPU and memory history graphs, memory pressure, and swap use.
- Network download and upload speed, and battery charge, health, cycle count, and temperature on Mac laptops.
- A live top-five list ranked by CPU or memory, with app icons and usage readings.
- Normal Quit and a separate, explicitly confirmed Force Quit action for desktop apps.
- Refresh every 1, 2, or 5 seconds, plus a manual refresh button and a shortcut to Activity Monitor.
- Native SwiftUI and AppKit controls with system light and dark appearance.
- In-app update checks, signed downloads, and installation with your approval.
- Local system APIs for metrics, no telemetry, and network access limited to software updates.

## Requirements

- **To run:** macOS 13 Ventura or later.
- **To build:** a Swift 6 or newer compiler and the macOS SDK, available through a compatible Xcode or Command Line Tools installation.

Building from source is optional. The commands below produce a locally signed debug app. The downloadable release above uses an optimized universal build signed with Developer ID.

## Build from source

Clone into a local development folder outside cloud-managed Documents folders, then build:

```sh
git clone https://github.com/wamelinkwebdesign/mac-menu-stats.git
cd mac-menu-stats
bash scripts/build-app.sh
```

The script creates `outputs/Menu Stats.app` and verifies its ad-hoc code signature. It finishes building before replacing an existing Menu Stats bundle in the output folder. To choose another output folder, pass its path as the first argument.

Open the output folder in Finder:

```sh
open outputs
```

Drag **Menu Stats.app** into **Applications**, then open the installed copy:

```sh
open "/Applications/Menu Stats.app"
```

The app appears in the menu bar. If the menu bar is crowded, macOS may hide its item until more space is available. When updating an installed copy, quit Menu Stats before replacing it in Applications.

### Start automatically at login

1. Install the app in Applications first.
2. Open **System Settings > General > Login Items & Extensions**. On some macOS versions, this page is named **Login Items**.
3. Under **Open at Login**, click **+** and select **Menu Stats** from Applications.

macOS will open that installed copy when you sign in. The app does not register itself automatically. Keep the app in Applications so the login item continues to point to the installed copy.

## Use the app

Click the CPU, RAM, and free disk text in the menu bar to open the panel. Choose **CPU** or **Memory** above the Top apps list to change its ranking. The default refresh interval is two seconds; your choice is saved locally.

CPU readings need two samples. The panel briefly shows a measuring state after opening, then updates the list. Detailed process sampling runs only while the panel is open.

### Install updates

Open the panel's gear menu and choose **Check for Updates…**. When a new version is available, review its notes and choose **Install Update**, then **Install and Relaunch**. Menu Stats downloads, verifies, replaces the installed app, and reopens it without a trip to GitHub.

<img src="docs/screenshots/updates-menu.png" width="657" alt="Menu Stats gear menu with Check for Updates and Automatically check for updates enabled" />

Automatic checks run approximately once a day. Turn **Automatically check for updates** off in the same menu if you prefer manual checks. Each installation requires your approval. When a background check finds an update, an arrow in the menu bar and a message in the panel let you open it when ready.

<img src="docs/screenshots/up-to-date.png" width="260" alt="Menu Stats confirming that version 1.4.0 is currently the newest version available" />

*Menu Stats 1.4.0 after checking the public update feed.*

**Already using 1.3.2 or earlier?** Install 1.4.0 once using the download above. Earlier versions do not contain the updater; future releases can be installed from within the app.

### Quit an app

Click **Quit** beside a desktop app and review its name before confirming. Normal Quit lets the app show a save dialog or decline to exit.

If normal Quit does not work, choose **Force Quit…** in the confirmation panel. A second confirmation warns that unsaved changes may be lost. Force Quit never runs automatically after a normal quit request fails.

<img src="docs/screenshots/force-quit.png" width="420" alt="Menu Stats showing the separate Force Quit confirmation and unsaved changes warning for a disposable test app" />

*The screenshot shows the separate Force Quit warning for a disposable test app. This preview was cancelled without confirming Force Quit.*

The selected app stays fixed while the live rankings change. Closing the panel or choosing Cancel dismisses a pending confirmation. Feedback reports a quit request, not a guaranteed completed exit.

Quit actions are disabled for background processes, apps without a verifiable running identity, and Menu Stats itself. Use **Quit Menu Stats** at the bottom to close this utility. App actions target the selected desktop app instances, so separately running helpers may remain in the statistics.

## What the readings mean

Menu Stats and Activity Monitor may show different values because they use different definitions and sampling intervals.

| Reading | Definition |
| --- | --- |
| System CPU | The change in user, system, and nice CPU ticks divided by the change in all ticks, including idle. Usage across all cores is shown on a 0 to 100% scale. |
| System memory | An estimate of physical memory used: anonymous resident pages minus purgeable pages, plus wired pages and the compressor's physical storage. File-backed cache is excluded. This percentage is not memory pressure. |
| Memory pressure | The level macOS reports in `kern.memorystatus_vm_pressure_level`: normal, elevated (warning), or high (critical). It matches the color of Activity Monitor's pressure graph and tints the memory bar. |
| Swap | Used and total swap space from `vm.swapusage`. Swap is disk space macOS uses when physical memory runs short. |
| History graphs | The last 60 system samples of CPU and memory on a fixed 0 to 100% scale. Failed samples leave a gap. The graphs restart when the refresh interval changes. |
| Free disk space | Space currently available to the user on `/System/Volumes/Data`, using `statfs.f_bavail` times the block size. Purgeable capacity that Finder may include is excluded. APFS volumes share container space. |
| Other disks | External or removable disks on real hardware, found through the kernel mount table and Disk Arbitration device properties, with the same free space definition read by `statfs`. Internal volumes, disk images, network shares, and Time Machine disks (APFS Backup role or a `Backups.backupdb` folder) are not listed. Disks are read apart from the other readings with a two second limit, so a slow disk cannot hold up CPU, memory, or network; a disk that does not answer shows Reading unavailable. A disk seen before that is not connected shows as Not connected until you choose Forget. Disks are remembered by volume UUID, saved locally. The list holds eight disks, or more while more are connected; over that, the disk not connected for longest is forgotten. Disks without a UUID are told apart by name only. |
| Network | Bytes received and sent per second since the previous sample, from 64-bit interface counters. Only Ethernet-type interfaces, which include Wi-Fi, are summed. Loopback, VPN tunnels, and bridges are excluded so the same traffic is not counted twice. |
| Battery | Charge and power state from the IOKit power source API. Health is the full-charge capacity divided by the design capacity, capped at 100%, and is an estimate that can differ from System Settings. Cycle count and temperature come from the battery's registry entry. The row only appears on Macs with an internal battery. |
| App CPU | Interval CPU time divided by elapsed time and the logical core count, using Mach absolute-time ticks. It uses the same whole-machine scale as the menu bar. Activity Monitor commonly uses 100% per core, so its percentages can be higher. |
| App memory | The physical footprint reported by `proc_pid_rusage`, including compressed memory. These figures do not sum directly to the system memory estimate. |

Memory uses binary GiB, where 1 GiB is 1,073,741,824 bytes. Total memory is the installed physical memory reported by macOS. Disk capacity uses decimal GB/TB, where 1 GB is 1,000,000,000 bytes; total capacity comes from the same startup data volume.

Helpers inside an app bundle are grouped under the outermost app. Standalone background processes are also listed. Unrelated processes are not merged simply because their names match.

Unavailable readings are shown as unknown, never as zero. Protected or exited processes may be unavailable, and the panel indicates partial coverage. A fresh app CPU baseline is collected whenever the panel opens, followed by a second sample after one second and then the chosen refresh interval.

## Privacy and app control

Resource collection stays on your Mac and uses system APIs rather than shell commands. Update checks contact a signed feed hosted on GitHub; approved updates download from GitHub Releases. GitHub receives ordinary request information such as IP address and app/version user agent. CPU, memory, disk, network, battery, and app-usage readings are never uploaded. Sparkle's system profiling is disabled.

[Sparkle](https://sparkle-project.org/) verifies the signed update feed and the archive before extraction, then handles installation and relaunch. The app asks for no additional monitoring permissions. macOS may request administrator approval if the installed app is not writable by your account.

Normal Quit and Force Quit use `NSRunningApplication`. Each request rechecks the originally selected application instance, including its identity and lifetime. It never substitutes a newly launched app or a process that reused the selected app's PID. There is no raw PID signaling, shell-based process killing, or elevated access.

## Development and verification

```sh
swift test
swift build
swift run MenuStatsProbe
swift run MenuStatsProbe --apps
swift run MenuStatsProbe --disks
bash scripts/build-app.sh
open "outputs/Menu Stats.app" --args --show
```

The probe prints two real samples as JSON, one second apart, without opening the UI. Its first CPU reading is absent while the sampler establishes a baseline. It exits with a failure status if the second sample has missing metrics or errors. `--apps` selects app/process readings and fails on enumeration errors or missing usable CPU readings.

For a native smoke check, confirm that menu bar values update, inspect both app rankings, close and reopen the panel, change the refresh interval, and open Activity Monitor. Validate Cancel, normal Quit, and Force Quit with a disposable test application that refuses normal termination. Do not use an app containing unsaved work for this check. The running app is the interactive preview; no browser or development server is needed.

| Component | Responsibility |
| --- | --- |
| `MenuStatsCore` | System and app sampling, grouping, and metric calculations. |
| `MenuStatsAppControl` | Verified normal and force quit requests. |
| `MenuStats` | Native menu bar interface and panel. |
| `MenuStatsProbe` | Command-line probes for live readings. |
| `CProcessStats` | C bridge to macOS process APIs. |

Generated app bundles, work files, and Swift build artifacts are kept out of git.

### Build a release bundle

```sh
CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" bash scripts/build-release.sh
```

This creates `outputs/release/Menu Stats.app` with optimized Apple silicon and Intel executables and validates its signature. Signing with Developer ID enables the hardened runtime and a secure timestamp. Without `CODE_SIGN_IDENTITY`, the script creates an explicitly ad-hoc signed local build. The script does not notarize or upload the app.

The build scripts embed the pinned Sparkle framework and its license, preserve its symlinks and helper entitlements, and sign nested code before the app. See [the update release guide](updates/README.md) for notarizing, generating the signed feed, testing an upgrade, and publishing future versions.

### Build the branded DMG

The DMG packages an already notarized and stapled release app. Its build tools run in a local environment under `work/`; they are not included in the application. With `uv` available, set them up once:

```sh
uv venv work/dmg-build-env --python 3.14
uv pip install --python work/dmg-build-env/bin/python -r packaging/dmg-requirements.txt
```

Build and sign the disk image:

```sh
CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
  bash scripts/build-dmg.sh "outputs/notarized-release/Menu Stats.app"
```

The script validates the app's signature and ticket, creates the WAMELINK Finder layout, verifies the Applications shortcut and copied app, and signs `outputs/dmg/Menu-Stats-<version>-universal.dmg`. It requires the Menu Stats developer team and preserves an earlier output if validation fails. Submit that final DMG to Apple's notary service and staple its ticket before publishing:

```sh
xcrun notarytool submit outputs/dmg/Menu-Stats-1.4.0-universal.dmg \
  --keychain-profile YOUR_NOTARY_PROFILE --wait
xcrun stapler staple outputs/dmg/Menu-Stats-1.4.0-universal.dmg
xcrun stapler validate outputs/dmg/Menu-Stats-1.4.0-universal.dmg
```

The editable background renderer, brand sources, and font license are documented in [packaging/dmg/README.md](packaging/dmg/README.md).

### App icon

The native app icon is included in both local and release bundles. Its editable renderer and all macOS sizes are documented in [packaging/icon/README.md](packaging/icon/README.md).

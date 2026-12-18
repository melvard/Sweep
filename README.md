<p align="center">
  <img src="docs/icon.png" width="128" alt="Sweep icon">
</p>

<h1 align="center">Sweep</h1>

<p align="center">
  A free, native Mac cleaner and speed monitor. Find the junk, see what slows the Mac down, and fix it in one click.<br>
  SwiftUI · macOS 14 Sonoma or later · Apple Silicon
</p>

<p align="center">
  <a href="../../releases/latest"><b>⬇︎ Download Sweep for Apple Silicon (.dmg)</b></a>
</p>

<p align="center">
  <img src="docs/social-preview.png" width="860" alt="Sweep: a cleaner, faster Mac. Free and open source.">
</p>

## Why

Paid Mac cleaners do two useful things: they show where your disk space went, and why the Mac is slow right now.
Sweep does both in a small, open-source app that lives in your menu bar. It removes nothing without asking, and you can
put back anything it moved to the Trash.

## Features

| | |
|---|---|
| **Smart Scan** | One button: junk, memory pressure, stuck processes and the folders that grew this week, in one summary. |
| **Cleanup** | App caches, logs, crash reports, installers, the Trash. Shows when you last cleaned each one and how fast it grows back. |
| **Developer** | Old iOS DeviceSupport versions, DerivedData per project, Xcode archives, unavailable simulators, old VS Code extension versions, Unity caches, `node_modules`/venv leftovers. |
| **Space Map** | A treemap of your home folder. Click a block to go inside. Sizes are remembered between visits. |
| **Large Files** | Big files with type filters (videos, disk images, archives), plus "Old downloads" left in Downloads for 30+ days. |
| **Duplicates** | Byte-identical files in Downloads, Desktop and Documents (size → partial hash → full SHA-256). The newest copy is always kept. |
| **Uninstaller** | Removes an app together with what it left in `~/Library`. Apps you haven't opened in 6+ months are listed first. |
| **Speed** | CPU, memory, swap and disk at a glance, 1-hour graphs, the busiest processes, battery health and temperature, and the apps using the most energy. |
| **Memory doctor** | Per-app memory with helper processes added up, browser tab counts, one-click Quit, and a tip to restart after long uptime. |
| **Runaway guard** | Notices background services stuck at high CPU (Siri, Shortcuts, Spotlight helpers…) and restarts them, or notifies you first. |
| **History** | "What grew" over the last 1–30 days, for the whole Mac or one folder (Library caches, Downloads, Documents, Projects… or any folder you add), and a log of every clean with **Put back**. |
| **Menu bar** | The icon turns green, yellow or red by health. The panel shows live gauges, the busiest processes and quick actions. |
| **Automatic** | Optional weekly clean and low-disk clean of the safe set only: browser caches, update downloads, package-manager caches, Xcode build data. |

<p align="center">
  <img src="docs/cleanup.png" width="49%" alt="Cleanup">
  <img src="docs/space-map.png" width="49%" alt="Space Map">
</p>
<p align="center">
  <img src="docs/speed.png" width="62%" alt="Speed">
  <img src="docs/menu-bar.png" width="30%" alt="Menu-bar panel">
</p>

## Install

1. Download `Sweep-1.0-arm64.dmg` from [Releases](../../releases/latest), open it and drag **Sweep** to **Applications**.
2. Sweep isn't notarized by Apple (that needs a paid developer account), so macOS blocks it the first time you open it:
   - Open Sweep once and click **Done** when macOS warns you.
   - Go to **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to "Sweep was blocked".

   Or, in Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Sweep.app
   ```
3. Optional: give Sweep **Full Disk Access** (System Settings → Privacy & Security → Full Disk Access) so it can see
   the Trash and Mail downloads. Settings (⌘,) has a button that opens that page.

Sweep keeps running in the menu bar when you close its window. Turn on **Open at login** in Settings.

## Safety

- Every rule about what may be removed is in [`Engine/Safety.swift`](Sources/Sweep/Engine/Safety.swift).
- System folders, iCloud Drive, Mail, Messages, Photos and iPhone backups are never removed.
- Caches and logs are deleted (apps rebuild them). Everything else goes to the **Trash**, and History can put it back.
- Personal files (documents, downloads, duplicates outside Downloads/Desktop) are never pre-selected.
- Every manual clean asks you first. Automatic cleaning only touches the safe cache list in `AutoClean.safePaths()`.
- Sweep makes no network connections and collects no data. Its own data lives in `~/Library/Application Support/Sweep/`.

## Build from source

You need Xcode 16 or later (Swift 6 toolchain).

```bash
git clone https://github.com/melvard/Sweep.git
cd Sweep
zsh scripts/build_app.sh   # builds and installs ~/Applications/Sweep.app
zsh scripts/make_dmg.sh    # also packs build/Sweep-<version>-arm64.dmg
```

It's a plain Swift package (`Package.swift`) with no dependencies, so `swift build` and `open Package.swift` in Xcode work too.

```
Sources/Sweep/
  Engine/   scanners, system stats, safety rules, clean log (no UI)
  Views/    SwiftUI screens
  AppState.swift, SweepApp.swift
```

## License

MIT. See [LICENSE](LICENSE).

Sweep is an independent project and isn't affiliated with any other Mac cleaner.

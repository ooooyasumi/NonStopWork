<div align="center">

<img src="./Brand/AppIcon.svg" alt="NonStopWork App Icon" width="96" height="96" />

# NonStopWork

**Keep your Mac awake with the lid closed.**<br />
A native macOS menu bar app built for long-running AI coding agents, local model inference, and background scripts.<br />
Website: <a href="https://ooooyasumi.com/products/nonstopwork/">ooooyasumi.com/products/nonstopwork</a>
&nbsp;·&nbsp;
<a href="https://github.com/ooooyasumi/NonStopWork/releases/latest/download/NonStopWork-macOS.dmg">Download DMG (v1.6.0)</a>

<p>
  <img src="https://img.shields.io/badge/macOS-13.0%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 13.0+" />
  <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20%7C%20Intel-555555?style=flat-square" alt="Universal Binary" />
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <a href="https://github.com/ooooyasumi/NonStopWork/releases/latest"><img src="https://img.shields.io/badge/Release-v1.6.0-6E63D6?style=flat-square" alt="Release v1.6.0" /></a>
  <a href="https://ooooyasumi.com/products/nonstopwork/"><img src="https://img.shields.io/badge/Website-nonstopwork-292827?style=flat-square" alt="Product Website" /></a>
</p>

<p>
  <strong>English</strong>
  &nbsp;|&nbsp;
  <a href="./README.zh-CN.md">简体中文</a>
</p>

<p>
  <a href="https://ooooyasumi.com/products/nonstopwork/">Product Page</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/ooooyasumi/NonStopWork/releases">Releases</a>
  &nbsp;·&nbsp;
  <a href="#features">Features</a>
  &nbsp;·&nbsp;
  <a href="#how-it-works">How It Works</a>
  &nbsp;·&nbsp;
  <a href="#build-and-test">Build &amp; Test</a>
  &nbsp;·&nbsp;
  <a href="./CHANGELOG.md">Changelog</a>
</p>

</div>

---

## Preview

<table>
  <tr>
    <td align="center" width="58%">
      <img src="./Website/assets/settings.webp" alt="NonStopWork Settings Window" width="420" />
      <br />
      <sub>Settings Window &amp; Live Timers</sub>
    </td>
    <td align="center" width="42%">
      <img src="./Website/assets/menu-bar.webp" alt="NonStopWork Menu Bar" width="280" />
      <br />
      <sub>Menu Bar Controls</sub>
    </td>
  </tr>
</table>

## Features

- **Closed-lid awake mode** — Prevents system sleep when you close your MacBook lid so AI agents, local models, builds, and scripts keep running uninterrupted.
- **Native display standby** — Automatically puts the built-in display (and optionally external displays) to sleep when the lid closes, and wakes them when you open it.
- **Live session & screen-off timers** — Tracks both **Since last enabled** and **Last screen-off duration** (`HH:MM:SS`), and flags **Interrupted by sleep** if macOS ever went to sleep during that interval.
- **One-time scoped authorization** — Installs a tightly restricted `sudoers.d` rule for only two fixed `pmset` commands, so you never have to enter your password again across toggles or reboots.
- **Lightweight menu bar citizen** — Lives quietly in the menu bar (`∞` when active, slashed `∞` when off), hides its Dock icon when the window is closed, and supports both **English** and **Simplified Chinese**.
- **Universal binary** — Native Swift app compiled for both Apple Silicon and Intel Macs running macOS 13 or later.

## Usage

- **Since last enabled** starts counting from the last time **Keep Mac awake** was successfully turned on. The timestamp persists across toggles or app restarts and resets on the next successful enable.
- **Screen off for / Last screen-off duration** starts when the lid closes or the display sleeps, and keeps the completed duration after the lid opens and the display wakes.
- Both timers display hours, minutes, and seconds. If system sleep occurred during either period, **Interrupted by sleep** appears underneath the affected timer. Turning **Keep Mac awake** off immediately displays `--:--:--` while preserving stored records.
- **MacBook only**: With **Keep Mac awake** and **Sleep display on lid close** enabled, closing the lid requests built-in display standby and opening the lid requests wake. Brightness remains managed by macOS.
- **With external displays**: Connecting an external display reveals **Sleep external displays on lid close** in both the settings window and right-click menu (off by default on first use, remembered afterward). When off, display standby is skipped so external monitors stay active while macOS handles the built-in panel. When all three toggles are on, closing the lid sleeps both built-in and external displays. Turning **Keep Mac awake** off disables both display toggles.
- **Menu bar & window**: Closing the window hides the Dock icon. Left-click the menu bar icon (`∞`) to open Settings; right-click to toggle features or quit.

## How It Works

### System Sleep & Authorization

When enabled, NonStopWork ensures the system setting `pmset -a disablesleep 1` is active and runs `caffeinate -i -w <PID>`. When turned off or quit, it only reverts the sleep setting change made by the current session.

The first time a sleep-setting change is needed, macOS prompts once for administrator approval. NonStopWork installs a per-user rule in `sudoers.d` allowing passwordless execution of only these two fixed commands (reused across toggles, relaunches, and restarts; note that other processes under the same user account can also invoke these two commands):

```sh
/usr/bin/pmset -a disablesleep 0
/usr/bin/pmset -a disablesleep 1
```

The authorization file is independent of the app bundle and remains if you delete the app. To revoke it, quit NonStopWork and run:

```sh
sudo /bin/rm "/private/etc/sudoers.d/nonstopwork-$(/usr/bin/id -u)"
```

If the process is force-quit, the previous sleep setting may temporarily remain in the session state; NonStopWork saves the original value beforehand and attempts to restore it on the next launch.

### Display Standby on Lid Close

Lid state is monitored through IOKit (`IOPMrootDomain`). Once lid closure stabilizes, NonStopWork inspects online displays via CoreGraphics. When the selected conditions match, it releases display-idle assertions and invokes `pmset displaysleepnow` to request native display standby while keeping `caffeinate -i` and `disablesleep 1` active. Manually waking the display during the same lid-closed session continues to work normally. (See [Apple's `pmset` manual](https://github.com/apple-oss-distributions/PowerManagement/blob/main/pmset/pmset.1).)

Opening the lid cancels any queued standby request. If standby was already submitted, NonStopWork calls `IOPMAssertionDeclareUserActivity` to wake the display (and retries once if the standby command returns after the lid opens). Display brightness and auto-brightness are always managed by macOS.

## Build and Test

Requires Xcode or Command Line Tools with Swift 6 and Swift Testing. From the repository root:

```sh
./Scripts/test.sh
./Scripts/build-app.sh
open build/NonStopWork.app
```

- **Universal `.app` build**: `./Scripts/build-app.sh` produces a locally signed Apple Silicon + Intel universal app. Tests run against an isolated defaults domain with mocked power and display hardware.
- **DMG installer**: `./Scripts/build-dmg.sh` builds a drag-to-install `build/NonStopWork-macOS.dmg` (first run requires Python 3.10+ and network access to install packaging tools into `build/dmg-tools/`).
- **Product website**: `./Scripts/build-site.sh` generates the product page in `build/website/` linked to the built DMG. Running `python3 Scripts/build-cos-site.py` generates COS-ready static assets in `build/website-cos/public/` along with `cos-objects.json` (paths and SHA-256 checksums) for [ooooyasumi.com/products/nonstopwork/](https://ooooyasumi.com/products/nonstopwork/).

> The MacBook Pro hero photograph on the product page originates from Apple's 2880 × 1520 product showcase image ([source](https://www.apple.com.cn/v/macbook-pro/liquid-retina-xdr-display/az/images/overview/product-viewer/pv-hero_endframe__gj2vkb4k0y6a_large_2x.jpg)), cropped via CSS mask while retaining the original JPG in the repository.

## Changelog

See [CHANGELOG.md](./CHANGELOG.md) for the full release history ([简体中文更新日志](./CHANGELOG.zh-CN.md)).

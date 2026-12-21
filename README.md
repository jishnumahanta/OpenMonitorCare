<p align="center">
  <img src="docs/icon.png" width="128" alt="OpenMonitorCare icon">
</p>

<h1 align="center">OpenMonitorCare</h1>

<p align="center">
  Brightness, picture modes and eye care for your external monitors, from the Mac menu bar.<br>
  Made for BenQ monitors, works with any monitor that speaks DDC/CI. Free and open source.
</p>

<p align="center">
  <a href="https://github.com/jishnumahanta/OpenMonitorCare/releases/latest"><img src="https://img.shields.io/github/v/release/jishnumahanta/OpenMonitorCare?color=F2701E&label=release" alt="Latest release"></a>
  <a href="https://github.com/jishnumahanta/OpenMonitorCare/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/jishnumahanta/OpenMonitorCare/ci.yml?branch=main&label=tests" alt="Tests"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B%20%C2%B7%20Apple%20silicon-555?logo=apple" alt="macOS 13 or later, Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-555" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/jishnumahanta/OpenMonitorCare/releases/latest/download/OpenMonitorCare.dmg"><img src="https://img.shields.io/badge/Download-OpenMonitorCare.dmg-F2701E?style=for-the-badge&logo=apple&logoColor=white" alt="Download OpenMonitorCare.dmg"></a>
</p>

<p align="center">
  <img src="docs/panel-light.png" width="300" alt="The OpenMonitorCare panel in light mode: a BenQ GW2491P with brightness, picture modes and Low Blue Light, and a GW2490 marked Dimming only">
  &nbsp;
  <img src="docs/panel-dark.png" width="300" alt="The same panel in dark mode">
</p>

> OpenMonitorCare is an independent project. It is not made, endorsed or supported by BenQ. "BenQ" and "Eye-CareU"
> are trademarks of BenQ Corporation.

## Contents

- [Why OpenMonitorCare](#why-openmonitorcare)
- [Features](#features)
- [Install](#install)
- [Using it](#using-it)
- [Supported monitors](#supported-monitors)
- [FAQ](#faq)
- [Troubleshooting](#troubleshooting)
- [Command-line tool](#command-line-tool)
- [Privacy and security](#privacy-and-security)
- [How it works](#how-it-works)
- [Build from source](#build-from-source)
- [Contributing](#contributing)
- [Roadmap](#roadmap)
- [Acknowledgements and license](#acknowledgements-and-license)

## Why OpenMonitorCare

### The problem with BenQ's Eye-CareU on a Mac

BenQ's own app for these settings is Eye-CareU. On the Mac this project started on (a Mac mini M4 with two BenQ
monitors), **Eye-CareU 1.5.7 never opened**. A sample of the hung process and Eye-CareU's own log showed why:

- It talks to every monitor over DDC/CI **on its main thread**, the thread that draws the window, while it builds its
  monitor list.
- One monitor sat behind a USB-C hub that doesn't pass DDC/CI, so it never answered. Eye-CareU waited about 6 s per
  try, gave up after 10 tries, then started over, about a minute per round, forever.
- So the window never appeared, and the monitor that did answer couldn't be controlled either.

A hub, a dock or an adapter that blocks DDC/CI is common on Macs. BenQ's own support pages advise avoiding docks and
adapters, and list Mac fixes for crashes and for M-series Macs that "cannot sync" with BenQ monitors. The full
diagnosis, with the evidence, is in [FINDINGS.md](FINDINGS.md).

### What OpenMonitorCare does differently

| | Eye-CareU 1.5.7 on this Mac | OpenMonitorCare |
|---|---|---|
| A monitor that doesn't answer DDC/CI | the app never opens | that monitor gets one ~6 s check on its own queue and is marked **Dimming only**; everything else works |
| Monitors without DDC/CI | not controllable | dimmed in software |
| Monitor brands | BenQ | BenQ with full profiles, plus any brand that speaks DDC/CI |
| Writes | | every write is read back; the app says so when a monitor doesn't confirm |
| Brightness across monitors | | sync all monitors, or only the ones you choose |
| Scripting | | the `openmonitorcare` command-line tool, with JSON output |
| Source code | closed | open source, MIT license |
| Price, account, tracking | free | free, no account, no analytics |

### And compared with MonitorControl, BetterDisplay or Lunar

They're good apps, and if one already does what you need, keep it. MonitorControl (free and open source) is a
general-purpose brightness and volume controller, and BetterDisplay and Lunar add many more display features, some in
paid tiers. Their focus is the standard controls every monitor shares.

OpenMonitorCare's focus is the controls BenQ monitors add on top: **picture modes** such as ePaper, Care Mode, Coding
and M-book, with their sub-modes, and **Low Blue Light** levels, mapped per model and checked against the monitor's
replies. It also covers the standard controls for any other monitor, so a mixed setup needs one app.

Running two DDC apps at once makes them compete for the same connection. Pick one; OpenMonitorCare points it out
when it sees another running.

## Features

- **One card per monitor** in the menu bar, styled like Control Center.
  - **Brightness**: the monitor's own backlight, then software dimming below its minimum.
  - **Picture modes**: one click; only the modes your model has.
  - **Low Blue Light**: from Off to the model's highest level.
  - **Contrast and sound**: volume and mute, under a disclosure.
- **Any brand.** A monitor without a built-in profile is asked once for its capabilities, and its card offers what
  the monitor lists.
- **Dimming only** for monitors that can't take DDC/CI commands through their connection: the brightness slider darkens
  the picture in software, and the setting is remembered.
- **Sync brightness** across all monitors, or only the ones you pick.
- **Brightness shortcuts**: ⌃⌥⌘↑ and ⌃⌥⌘↓ move every monitor by 10 %. No Accessibility permission needed.
- **Never freezes** on a silent monitor: each monitor has its own queue, and the window never waits on one.
- **Follows your setup**: finds monitors again when you plug or unplug one, and after the Mac wakes.
- **In-app updates** with the standard macOS update prompt, verified against the project's signing key.
- **Open at login**, a Settings window, light and dark appearance.
- **A command-line tool** for scripts, Shortcuts, Raycast or Hammerspoon.

## Install

Requirements: a Mac with **Apple silicon** (M1 or later), **macOS 13 Ventura or later**, and a monitor with
**DDC/CI turned on** in its own on-screen menu.

### Option 1: download the app

1. Download **[OpenMonitorCare.dmg](https://github.com/jishnumahanta/OpenMonitorCare/releases/latest/download/OpenMonitorCare.dmg)**.
2. Open it and drag **OpenMonitorCare** onto **Applications**.
3. Open OpenMonitorCare from Applications. Its icon (a small screen with a rising sun) appears in the menu bar.

**The first launch needs one approval.** OpenMonitorCare is signed, but not with a paid Apple Developer ID, so macOS
can't check it with Apple and stops the first launch:

- **macOS 15 Sequoia and later**: the first time, macOS says it could not verify OpenMonitorCare. Click **Done**.
  Open **System Settings › Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to the
  OpenMonitorCare message. Confirm with your password or Touch ID, then click **Open**.
- **macOS 13 Ventura and 14 Sonoma**: Control-click OpenMonitorCare in Applications, choose **Open**, then click
  **Open** in the dialog.

You only do this once. Later versions arrive through the in-app updater and open normally.

### Option 2: one-line install from Terminal

```bash
curl -fsSL https://raw.githubusercontent.com/jishnumahanta/OpenMonitorCare/main/scripts/install.sh | bash
```

The [script](scripts/install.sh) downloads the latest DMG, checks it against the release's SHA-256 checksum, copies
the app to Applications and opens it. Files downloaded with `curl` aren't marked as coming from the internet, so
there's no first-launch approval. To also put the command-line tool on your PATH:

```bash
curl -fsSL https://raw.githubusercontent.com/jishnumahanta/OpenMonitorCare/main/scripts/install.sh | bash -s -- --cli
```

Piping a script into `bash` runs it as you, so read it first if you prefer; it's short.

### Option 3: build it yourself

See [Build from source](#build-from-source).

### Updating

OpenMonitorCare checks GitHub Releases once a day. When there's a new version you get the standard macOS update
prompt with the release notes, and **Install Update**, **Remind Me Later** and **Skip This Version**. You can also
choose ⋯ › **Check for Updates…**, or turn automatic checks off in Settings › General.

### Uninstalling

Quit OpenMonitorCare (⋯ › **Quit OpenMonitorCare**) and move it from Applications to the Trash. If you turned on
Open at Login, turn it off first, or remove it in System Settings › General › Login Items. Settings live in
`~/Library/Preferences/io.github.jishnumahanta.OpenMonitorCare.plist`; delete that file to reset them. Quitting
restores any software dimming.

## Using it

Click the menu-bar icon for one card per monitor. Monitors that answer come first.

- **Brightness slider**: the upper half sets the monitor's own brightness. The lower half holds the monitor at its
  lowest brightness and darkens the picture further in software, down to 15 %. You can turn that off in Settings.
- **Picture modes**: the round buttons. BenQ monitors keep a separate brightness and contrast for each mode, so the
  sliders update after a switch.
- **Moon slider**: Low Blue Light, on models that have it.
- **Contrast & Sound**: contrast, volume and mute.
- **Dimming only**: the monitor didn't answer DDC/CI. ⓘ explains what to try; ↻ checks again.

The **⋯** menu has **Settings…** (⌘,), **Check for Updates…**, **Sync Brightness**, **Brightness Shortcuts**,
**Open at Login**, **Find Displays Again** and **Quit**.

### Sync brightness

With two or more monitors, ⋯ › **Sync Brightness** lists them: choose **All Displays**, or tick the ones that should
move together. Dragging any synced monitor's slider moves the others to the same position. A link symbol marks synced
cards. Settings › Displays has the same switches, and OpenMonitorCare remembers them per monitor, even after you
unplug and reconnect.

### Settings

<p align="center">
  <img src="docs/settings-general-light.png" width="420" alt="Settings, General tab: open at login, dim below the monitor's minimum, brightness shortcuts, automatic update checks">
  &nbsp;
  <img src="docs/settings-displays-light.png" width="420" alt="Settings, Displays tab: each monitor's connection, features and a Sync switch">
</p>

- **General**: Open at login; Dim below the monitor's minimum; Brightness shortcuts; automatic update checks and
  Check Now.
- **Displays**: what each monitor supports, how it's connected, and its Sync switch; Find Displays Again.
- **About**: version, links, and the license.

## Supported monitors

| Monitor | What works | Tested on hardware |
|---|---|---|
| **BenQ GW2491P** | brightness, contrast, picture modes (Standard, Cinema, Game, ePaper, Care Mode), Low Blue Light, volume, mute | brightness and every picture mode, with read-back; Low Blue Light |
| **BenQ GW2490** | everything the GW2491P has, plus Coding, M-book and User modes, Brightness Intelligence and the ambient-light sensor | dimming only so far: the test unit sits behind a hub that blocks DDC/CI |
| **Any other DDC/CI monitor** | brightness, contrast, volume, mute and picture modes, as far as the monitor lists them | depends on the monitor; please [report yours](https://github.com/jishnumahanta/OpenMonitorCare/issues/new/choose) |
| **Monitors without DDC/CI** (or behind a blocking hub) | software dimming | yes |

**How "any brand" works.** Monitors describe themselves in a *capabilities string* defined by the VESA MCCS
standard. For a monitor without a written profile, OpenMonitorCare reads that string once and turns on the standard
controls it lists. Picture modes get the standard MCCS names (Standard, Movie, Game, …) where the monitor uses
standard values, and "Mode 0x…" otherwise. Brand-specific features such as BenQ's Low Blue Light need a written
profile, because their codes aren't standard. [Adding a profile](CONTRIBUTING.md#adding-a-monitor-profile) takes a
few lines.

**What blocks DDC/CI.** Many USB-C hubs and docks, most DisplayPort-to-HDMI converters, some HDMI switches and KVMs,
and DisplayLink adapters. A direct cable from the Mac (HDMI, USB-C, or USB-C to DisplayPort) almost always works. Some
Macs' built-in HDMI ports have had DDC/CI problems on certain macOS versions; if a monitor is silent there, try USB-C.

## FAQ

**My monitor says "Dimming only". If I connect it differently, does it get its full controls back?**
Yes, automatically. When you plug a monitor in a different way, OpenMonitorCare finds the displays again and checks
DDC/CI on each one. If the monitor answers now, its card shows its full controls: for a BenQ GW2490, picture modes
including Coding and M-book, Low Blue Light, and so on. Software dimming ends by itself once the monitor's own
brightness is above zero. You can also click ↻ on the card. Make sure DDC/CI is turned on in the monitor's own menu.
(The GW2490 profile hasn't been tested on a directly connected GW2490 yet; reports are welcome.)

**Does it work on Intel Macs?** No. Intel Macs reach DDC/CI through a different system interface that isn't
implemented. Contributions are welcome.

**Does it control a MacBook's built-in screen or an Apple display?** No, and it doesn't need to: macOS controls
those directly. OpenMonitorCare is for external monitors.

**Why isn't it on the Mac App Store?** On Apple silicon there is no public API for DDC/CI. Every app that does this
uses a private macOS interface, which the App Store doesn't allow.

**Why does macOS warn me on the first launch?** Apple only skips that warning for apps signed with a paid Developer
ID and checked by Apple. OpenMonitorCare is signed for free; you approve it once (see [Install](#install)), and the
in-app updater verifies every update with the project's own signing key.

**Can it change my monitor's input, power or settings lock?** Not from the app. The command-line tool refuses input
switching, power, OSD lock and factory resets unless you pass `--unsafe`.

**Does it work together with MonitorControl, BetterDisplay or Lunar?** They share the monitor's DDC/CI connection,
so commands can collide, and MonitorControl can reset the software dimming. Use one at a time.

**Does software dimming save power?** No. It darkens the picture, not the backlight. On a monitor that answers
DDC/CI, the upper half of the slider changes the backlight itself.

**Does it need any permissions?** No. The brightness shortcuts use the system's hotkey registration, which needs no
Accessibility or Input Monitoring access.

## Troubleshooting

**A monitor shows "Dimming only" or "Not responding".**
1. Turn on **DDC/CI** in the monitor's on-screen menu (on BenQ monitors it's usually under System).
2. Connect it straight to the Mac, without a hub, dock or adapter.
3. Click ↻ on its card, or ⋯ › Find Displays Again.
4. Run `openmonitorcare list` in Terminal: `no reply` means nothing comes back from that monitor through this
   connection.

**The software dimming doesn't stick.** Another app is resetting the display colors: usually MonitorControl, sometimes
f.lux or a color-calibration tool. Quit it. The panel shows a note when MonitorControl is running and a monitor is
dimmed.

**A slider or mode button does nothing.** Some monitors ignore commands while their own on-screen menu is open, and
some picture modes lock certain settings. Close the monitor's menu and try again. OpenMonitorCare reads every value
back, so the slider settles on what the monitor actually accepted.

**macOS says the app is damaged.** That message means the download was changed or quarantined in a way macOS
couldn't check. Download it again, or use the [install script](#option-2-one-line-install-from-terminal). If you trust
the copy you have, this removes the quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/OpenMonitorCare.app
```

**Still stuck?** [Open an issue](https://github.com/jishnumahanta/OpenMonitorCare/issues/new/choose) with your Mac,
macOS version, monitor model, how it's connected, and the output of `openmonitorcare list`.

## Command-line tool

The app contains a command-line tool at
`/Applications/OpenMonitorCare.app/Contents/Helpers/openmonitorcare`. Link it onto your PATH:

```bash
ln -sf /Applications/OpenMonitorCare.app/Contents/Helpers/openmonitorcare /usr/local/bin/openmonitorcare
```

(Use `sudo` if `/usr/local/bin` isn't writable, or link it into `/opt/homebrew/bin` or `~/.local/bin` instead.)

```bash
openmonitorcare list                      # displays, DDC/CI status, profile
openmonitorcare status                    # every supported value
openmonitorcare brightness +10            # all displays that answer, read back to confirm
openmonitorcare brightness 40 -d gw2491p  # one display (number, name fragment or serial)
openmonitorcare mode epaper               # picture modes: standard, cinema, game, care, coding, epaper, m-book, user
openmonitorcare modes                     # modes available on each display
openmonitorcare volume -5
openmonitorcare mute toggle
openmonitorcare lowblue 2
openmonitorcare status --json             # for scripts, Shortcuts, Raycast, Hammerspoon…
openmonitorcare caps -d 1                 # the monitor's capabilities string
openmonitorcare vcp get 10 dc 19          # raw reads
openmonitorcare vcp set 10 50 -d 2        # raw write with read-back; input/power/OSD-lock codes need --unsafe
```

Every write is read back, and the tool prints `(verified)` only when the monitor confirms the new value. The exit
status is 0 on success, 1 when a targeted display failed, and 2 for usage errors. A display that doesn't answer is
skipped for 10 minutes; pass `--recheck` to try it again.

## Privacy and security

- **No analytics, no account, no tracking.** OpenMonitorCare's only network traffic is the update check: it fetches
  `appcast.xml` from this repository's latest GitHub release, and downloads an update only when you click Install.
  It sends no information about your Mac.
- **Verified updates.** Every update is signed with the project's private key (EdDSA), and the app checks that
  signature against the public key built into it before installing anything.
- **Built in the open.** Release builds are made by [GitHub Actions](.github/workflows/release.yml) from the tagged
  source, with SHA-256 checksums attached to every release.
- **Careful with your monitor.** The app only writes the controls it shows. The command-line tool refuses input
  switching, power, OSD lock and factory resets unless you pass `--unsafe`.
- **Private API.** On Apple silicon, DDC/CI goes through the undocumented `IOAVService` functions in macOS, the same
  ones MonitorControl, Lunar and m1ddc use. A future macOS update could change them.

Found a security problem? See [SECURITY.md](SECURITY.md).

## How it works

- **One queue per monitor.** All monitor I/O runs off the main thread, on a serial queue per display. Startup sends
  one VCP version request (`0xDF`) to each display. A silent one costs one ~6 s kernel timeout on its own queue; in
  measurements the main thread never stalled for more than 8 ms meanwhile.
- **Smooth sliders on a slow bus.** A DDC/CI write takes tens of milliseconds, so the app sends only the newest
  slider value, one write at a time, and confirms the value once you let go. A 25-step drag on the GW2491P became 3
  writes and ended on the exact value.
- **Timing per the VESA spec**: 50 ms before reading a reply, at least 50 ms between messages.
- **Features from profiles, not from luck.** Some monitors answer codes they don't implement by repeating their last
  reply (the GW2491P does this for `0xE1` and `0xE2`). So features come from a model profile or the monitor's
  capabilities string, never from "the read succeeded".
- **Brightness per picture mode.** BenQ monitors keep brightness and contrast per mode, and the GW2491P drops a
  brightness change if the mode switches within a fraction of a second. The app waits 1 s after the last slider write
  before switching modes, then reads the values again.
- **Software dimming** scales the display's gamma table, never below 15 %, and macOS restores it when the app quits.
- **Identity from EDID**: displays are matched by vendor, product and serial, so two identical monitors are told
  apart and keep their own settings.

The BenQ codes and values were worked out for interoperability, from the monitors' replies and from how BenQ's app
talks to them. This repository contains no BenQ code, resources or configuration files. [FINDINGS.md](FINDINGS.md) has
the full DDC/CI map.

## Build from source

You need Xcode 16 or later (Swift 6) on an Apple silicon Mac.

```bash
git clone https://github.com/jishnumahanta/OpenMonitorCare.git
```

```bash
cd OpenMonitorCare && scripts/build-app.sh
```

```bash
open build/OpenMonitorCare.app
```

`scripts/build-app.sh` builds the app with Sparkle and the command-line tool inside, ad-hoc signed. `swift test` runs
the unit tests. `scripts/make-dmg.sh` makes the DMG and update zip, and `swift scripts/make-icon.swift` redraws the
icon.

Developer modes (quit the menu-bar app first, so the two don't share the bus):

```bash
build/OpenMonitorCare.app/Contents/MacOS/OpenMonitorCare --snapshot docs
```

```bash
build/OpenMonitorCare.app/Contents/MacOS/OpenMonitorCare --self-test
```

`--snapshot` renders the panel and the Settings tabs, light and dark, into the folder you name. `--self-test` drags
brightness and switches picture mode on the first monitor that answers, checks each step against the monitor, and
restores both.

### Project layout

| Path | What's there |
|---|---|
| `Sources/DDC` | DDC/CI framing, reply, EDID and capabilities parsers, the per-display I/O channel, display discovery |
| `Sources/OpenMonitorCareKit` | features, model profiles, verified reads and writes, software dimming, the UI-facing display controller |
| `Sources/OpenMonitorCareApp` | the SwiftUI menu-bar app: panel, Settings window, updater, hotkeys |
| `Sources/openmonitorcare` | the command-line tool |
| `Support` | `Info.plist` and the app icon |
| `scripts` | build, DMG, appcast, icon and install scripts |
| `probe/ddcprobe.swift` | a standalone, read-only DDC/CI diagnostic |

## Contributing

Bug reports, monitor reports and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to
build, test, add a monitor profile and send a change. The most useful contribution is a **monitor report**: the
output of `openmonitorcare caps` and `openmonitorcare status` for a model that isn't listed yet.

## Roadmap

- Scheduled Low Blue Light (sunset to sunrise) and picture mode per app.
- Break reminders.
- More monitor profiles, from community reports.
- Intel Mac support, if someone with an Intel Mac and a DDC/CI monitor wants to help.
- Developer ID signing and notarization, if the project gets a sponsor for the Apple membership.

## Acknowledgements and license

OpenMonitorCare builds on what others figured out and shared: [MonitorControl](https://github.com/MonitorControl/MonitorControl)
and [m1ddc](https://github.com/waydabber/m1ddc) for DDC/CI on Apple silicon, [Sparkle](https://sparkle-project.org)
for updates, and the [eyecareu-linux](https://github.com/enn-dee/eyecareu-linux) project, whose GW2490 picture-mode
values matched the ones found here independently.

MIT License, see [LICENSE](LICENSE). Not affiliated with BenQ Corporation.

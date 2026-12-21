# BenQ Eye-CareU on macOS: diagnosis, DDC/CI map, and an open-source replacement plan

Date: 2026-12-17. Machine: Mac mini M4 (Mac16,10), macOS 27.0.1. Eye-CareU 1.5.7.0 (BenQ-signed, notarized, universal Qt 6.8 app).
Displays: BenQ GW2491P on the Mac mini's built-in HDMI port (`disp0`); BenQ GW2490 through a small USB-C hub with HDMI out (`dispext0`).

## 1. Why Eye-CareU never opens (verified)

Eye-CareU talks to every monitor over DDC/CI **on its main (UI) thread** while it builds its monitor list. When a monitor does not answer, the UI never appears.

Evidence:

- `sample` of the hung process: the main thread is in `MonitorModel::MonitorModel → MonitorModel::vcpTest() → getVCP → MacDDC::read → IOAVServiceReadI2C`, in state `U` (uninterruptible wait).
- Eye-CareU's own log (`~/Library/Application Support/BenQ/Eye-CareU/log/`):
  - GW2491P: `Test VCP success … DDC/CI version 2.2`, then it reads brightness, picture mode, volume and the rest normally.
  - GW2490: `IOAVServiceReadI2C failed` every ~6.2 s, 10 tries, then `No data after 10 tries!`, then `Test VCP failed, waiting for retry.`, and the loop starts again. That is one minute per attempt, forever.
- The independent probe in this repo (`probe/ddcprobe`) gets the same result: GW2491P answers in about 0.1 s; GW2490 gives `NO DDC/CI REPLY` after a 6.2 s kernel timeout.

The log's missing Accessibility/Input Monitoring permission is unrelated to the hang. Those permissions only matter for hotkeys.

## 2. Why the GW2490 can't be controlled: no DDC/CI command reaches it through the hub

- The GW2491P works over the built-in HDMI port. The IORegistry shows `disp0 → dptx-phy → Port-HDMI@1`, and the monitor reports its active input as `0x11` (HDMI-1).
- The GW2490 sits on `dispext0`, which drives the USB-C ports. In the path Mac → hub → HDMI, the hub's DP-to-HDMI converter chip has to bridge DDC/CI (I²C-over-AUX). Many small hubs don't do this. MonitorControl's docs and BenQ's own FAQ ("remove the docking or adapter") describe the same failure.
- **Measured (v0.2).** A timing test sent only Get VCP 0x10 *requests*, which change nothing, and timed the I²C write and the reply read separately:

  | | Request write | Reply read |
  |---|---|---|
  | GW2491P (HDMI) | OK in 2 ms | OK in 4 ms |
  | GW2490 (USB-C hub) | **OK in 2 ms** | fails with `0xE0114103` after ~6.05 s, whether the read comes 50, 200 or 600 ms after the write |

- A write the kernel accepts only shows that the hub took the I²C transaction. It doesn't show that the monitor received or acted on it.
- **OpenMonitorCare's one-way writes had no visible effect (user, by eye).** The app sent brightness 29 and then 38, and picture mode Standard. Each I²C write returned success, and the GW2490 did not change.
- **How MonitorControl 4.3.3 dims** (read from its source, `OtherDisplay.swift`, `Display.swift`, `Arm64DDC.swift`):
  - One slider value `v` (0–1) is split at 0.5, unless `disableCombinedBrightness` is set; by default it isn't.
  - Above 0.5: DDC brightness = (v − 0.5) × 2 × max, and software dimming stays off.
  - Below 0.5: DDC brightness = 0, and the gamma table is scaled by 0.15 + 0.85 × (v / 0.5). The floor is 15 %.
  - So its darkest setting is darker than the monitor's own minimum.
  - The gamma is written with `CGSetDisplayTransferByTable`. A 1×1 "Gamma Activity Enforcer" window (seen on screen, alpha 0.02) keeps it applied.
  - A failed DDC read does not make a display software-only. MonitorControl keeps sending DDC writes, and doesn't check them.
  - Each Set VCP is sent twice, 10 ms apart. An attempt whose last send fails is retried, up to 5 attempts. The bytes are identical to OpenMonitorCare's: `84 03 10 00 26 8E` for brightness 38.
  - Its saved GW2490 values (0.51–0.75) are all in the DDC half, and its gamma tables were flat when checked. So the saved prefs can't tell whether the GW2490 changed in the DDC half or only in the gamma half.
- **Settled by eye (user).** Nothing changed the GW2490 in any of these tests:
  - MonitorControl's slider, dragged only in its DDC half;
  - OpenMonitorCare's brightness slider, sending MonitorControl-style repeated writes;
  - OpenMonitorCare's ePaper button, which would turn the screen grey if it worked.

  So no DDC command reaches the monitor, and MonitorControl dims it only in its gamma half. Not told apart: whether the hub drops DDC/CI or the GW2490's own DDC/CI setting is off.
- **What OpenMonitorCare does now (v0.3).** The one-way mode is removed. A monitor without DDC/CI gets one brightness slider, labelled "Dimming only", that scales its gamma table.
  - The floor is 15 %, as in MonitorControl. The setting is remembered per monitor and applied again at launch, and after a wake or a display change, before the ~6 s DDC check. Launch is checked; wake and display change are implemented but not exercised yet.
  - The app doesn't read the table back. If something else resets it (a colour-profile change, another dimming app), the slider still shows the dimmed level until the next wake, display change or relaunch.
  - On a monitor with DDC/CI, the lower half of the slider holds the monitor at 0 and dims the picture further. A brightness above 0 read from the monitor (its buttons, or a picture mode with its own value) ends the software dimming.
  - A 1×1 window nudges the display after each gamma write, as MonitorControl's "gamma activity enforcer" does. The nudge itself hasn't been seen to matter here.
- **Checked from a separate process** while the app ran with the GW2490 set to 60 %:
  - the GW2490's table top read 0.60 within 4 s of launch, and the GW2491P's stayed at 1.0;
  - a headless `--snapshot` run left the dimming in place;
  - quitting the app restored both tables to 1.0;
  - gamma writes caused no display-change rediscovery.

  A one-off test also showed that macOS restores a table set by a process once that process exits.
- **Seen by eye (user).** The GW2490 dims from OpenMonitorCare's slider. MonitorControl 4.3.3 was running and left OpenMonitorCare's table at 0.75 for the 60 s it was watched. Its source can reset gamma tables it didn't set, so the panel says it *may* undo the dimming.
- **Not verified yet:** that the GW2491P reads back 0 after a write of 0. The lower half of its slider relies on it; a monitor that kept a higher value would end the dimming when the drag settles.
- Quick check that unblocks Eye-CareU today: unplug the GW2490 (or its hub HDMI cable), then launch Eye-CareU. It should open and control the GW2491P. (Expected from the log, not yet tried.)

Correction to earlier notes: MonitorControl keeps a `SwBrightness` entry for every display, the GW2491P included, so the entry's presence says nothing about DDC support. A value of 1.0 only means its slider was in the DDC half when last saved.

**Audio.** BenQ's spec pages list a headphone jack and no speakers for the GW2491P, and 2 W × 2 speakers plus a headphone jack for the GW2490. macOS lists both monitors as HDMI audio outputs, because the video link carries sound: on the GW2491P it goes to the headphone jack. The volume (`0x62`) and mute (`0x8D`) controls on the GW2491P therefore set the headphone output level. The GW2490's speakers work behind the hub, because audio travels inside the video signal, not over DDC.

## 3. What other people report

- No independent user reports of this exact Mac hang turned up. Reddit could not be searched with my tools, and Apple Community and DPReview threads covered BenQ connection problems, not Eye-CareU.
- BenQ's own pages acknowledge Mac problems:
  - Random crash and text-display fixes in Mac releases.
  - Autostart failing on some versions.
  - M-series Macs that "cannot sync" with BenQ monitors over some connections.
  - Advice to avoid docks/adapters and use USB-C or USB-C-to-DP.
- The community has built its own replacements, all for Linux and none native to macOS:
  - [eyecareu-linux](https://github.com/enn-dee/eyecareu-linux)
  - [benq-bridge](https://github.com/samir-dahal/benq-bridge)
  - [benq-gw2490p-pyscript](https://github.com/code-grafiki/benq-gw2490p-pyscript)
  - [benqctl](https://github.com/jasonthagerty/benqctl)

  eyecareu-linux's verified GW2490 picture-mode values (Cinema `0x32`, Care `0x0127`, Coding `0x0227`, ePaper `0x0427`) match the values derived independently below.

Sources:

- [BenQ FAQ: fix Eye-CareU not working](https://www.benq.com/en-us/support/downloads-faq/faq/product/application/monitor-faq-kn-00076.html)
- [Eye-CareU spec and release notes](https://www.benq.com/en-us/monitor/software/eye-careu/spec.html)
- [Mac release note PDF](https://esupportdownload.benq.com/esupport/WORK%20&%20ENTERTAINMENT%20DISPLAY/Software/BL2486TC/Eye-CareU%20Release%20Note_V1.2.13.0_Mac_250904160945.pdf)
- [BenQ: connecting M-series Macs](https://www.benq.com/en-us/knowledge-center/knowledge/how-do-i-connect-my-mac-m1-to-benq-monitor.html)
- [Display Pilot 2 FAQ (DDC/CI, HDMI on M-series)](https://www.benq.com/en-us/support/faq/0126017.html)
- [MonitorControl troubleshooting](https://github.com/MonitorControl/MonitorControl/wiki/Monitor-Troubleshooting)
- [MonitorControl M2 Pro/Max thread](https://github.com/MonitorControl/MonitorControl/discussions/1299)

## 4. BenQ DDC/CI control map

How the codes were derived: BenQ's own `MonitorModel` and feature modules (call sites of `setVCP`/`getVCP` and their constant arguments), the per-model feature tables embedded in the app, the GW2491P's MCCS capabilities string, and live reads.

**Status:** every code below was read from the GW2491P. Writes to `0x10` and `0xDC` are verified on hardware (see §4a). The other writable codes are still backed only by Eye-CareU's own use of them.

| VCP | Function (as used by Eye-CareU) | GW2491P live read | Notes |
|---|---|---|---|
| `0x10` | Brightness | 54 / 100 | MCCS standard |
| `0x12` | Contrast | 50 / 100 | MCCS standard |
| `0x19` | **Low Blue Light level** (`EcLowBlueLight::get/setLevel`) | 0 / 5 | BenQ private; level meanings unverified |
| `0x62` | Volume | 1 / 100 | MCCS standard |
| `0x8D` | Mute | 2 / 2 | MCCS standard (1 = mute, 2 = unmute) |
| `0x81` | **B.I.+ mode** (`EcBIPlus`) | 0 / 2 | BenQ private |
| `0xE2` | **B.I. (Brightness Intelligence) on/off** (`EcBISetting`) | stale echo | BenQ private; GW2490 only per profile |
| `0xE1` | Ambient light sensor value (`EcLowLightReminder`) | stale echo | read-only use |
| `0xAA` | Screen orientation / OSD pivot (`EcPivot`) | 1 / 3 | MCCS standard code |
| `0xCA` | OSD lock / OSD status / ErP / CEL locks | 2 / 4 | do not write casually |
| `0xDC` | **Picture mode**: low byte = mode, high byte = sub-mode (`setColorMode`: `value = code \| sh << 8`) | 0x32 (Cinema) | see table below |
| `0xF6` | Picture blank | 1 / 1 | do not write casually |
| `0xC9` | Firmware version | — | read-only |
| `0xDF` | VCP version (Eye-CareU's liveness test) | 2.2 | read-only |

Picture modes (`0xDC` 16-bit value) from BenQ's per-model profiles:

| Mode | Value | GW2491P | GW2490 |
|---|---|---|---|
| Standard | `0x0000` | yes | yes |
| Cinema | `0x0032` | yes | yes |
| Game | `0x0028` | yes | yes |
| Care Mode | `0x0127` | yes | yes |
| Coding | `0x0227` | — | yes |
| ePaper | `0x0427` | yes | yes |
| M-book | `0x000F` | — | yes |
| User | `0x0012` | — | yes |

Per-model extras (from BenQ's profile files):

- GW2491P: brightness, Low Blue Light **Plus**, volume (max 100). No B.I.
- GW2490: B.I. with sensor, brightness, Low Blue Light Plus, low-light reminder, volume (max 100).

The GW2491P also lists codes that no function above uses: `EE F0 F1 F6 F8 FD FE FF C1 C2 D2`. `F1 (00 1E 2D 3C)` and `F8 (00 0A 14 1E)` look like minute timers. Treat all of them as unknown until tested.

Lesson from the Linux port: the panel may ACK a write for an unsupported mode and then apply something else. Always read back after a write. Gate features on the model profile, not on whether a GET succeeded.

Confirmed on the GW2491P: `0xE1` and `0xE2` get a well-formed reply that repeats the **previous** reply's values. Reading `0x10` then `0xE1` gives `0xE1 = 57/100` (brightness). Reading `0x12` then `0xE1` gives `50/100` (contrast). Reading `0x8D` then `0xE2` gives `2/2` (mute). The `0/2` values the first probe showed for these codes were echoes too. The replies carry result code `0x00` ("supported"); a non-zero result code makes `openmonitorcare` report the code as unsupported, so this is the firmware echoing, not the reader ignoring an error.

The capability string can't be used to spot this. `0xE1` is listed in it and still echoes. `0x14` and `0xD6` are not listed, yet they return the same values (`5/11`, `1/5`) whatever was read before, so those are real. `openmonitorcare vcp get` therefore tests for echoes directly. For any code outside the monitor's profile, it reads the code after two different primer reads (`0xDF`, then `0x10`). If the code mirrors each primer, the read is reported as a stale echo.

## 4a. Write tests on the GW2491P (v0.1, 2026-12-17)

All writes went through `openmonitorcare`, which writes, then polls the code until the read-back equals the written value. The baseline was read first and restored at the end. Final state matched the baseline exactly: brightness 57, contrast 50, Standard mode, Low Blue Light 2, volume 1, unmuted.

| Command | Result | Wall time |
|---|---|---|
| `brightness 40` | 57 → 40, verified | 0.45 s |
| `brightness +5` / `-3` | 40 → 45 → 42, verified | 0.45 s each |
| `brightness 42` (no change) | no write sent | 0.23 s |
| `brightness 200` | refused: range is 0…100 | 0.23 s |
| `mode epaper` | Standard → ePaper (`0xDC` reads back 1063 = `0x0427`), verified | 0.58 s |
| `mode care`, `cinema`, `game`, `standard` | each verified | ~0.58 s each |
| `mode coding` | refused: not in the GW2491P profile | 0.24 s |
| `vcp set 60 17` | refused: protected code (input switching) | — |
| any command on the GW2490 | "no DDC/CI reply after 6.1s" once, then skipped from cache | 6.1 s, then 0 s |

Brightness is stored **per picture mode** (verified). ePaper read 39 on entry twice: once with Standard at 42, once with Standard at 57. So it is a stored value, not an offset from Standard. Setting ePaper to 32 left Standard at 57, and ePaper still read 32 on return. Both were restored afterwards (ePaper 39, Standard 57). So `brightness N` changes the current mode only. A future "sync all" or schedule feature has to decide whether to reapply brightness after a mode change.

**A brightness change is kept only if the picture mode stays put briefly afterwards.** Found while testing the menu-bar app (v0.2). We wrote brightness 32 in Standard and confirmed it by read-back. Then we switched to ePaper and back.

| Pause after the read-back confirmed 32 | Approx. time from the write to the mode write | Standard brightness after the round trip |
|---|---|---|
| none (single write, or a burst of 3) | ~0.3 s | the old value: the change was discarded |
| 300 ms | ~0.6 s | 32 (kept) |
| 1000 ms | ~1.3 s | 32 (kept) |

The pause was timed from the read-back, which returns roughly 0.1–0.2 s after the write. The mode change then reads the current mode before it writes, which adds about 0.1 s. That gives the middle column: an estimate, not a measurement. Back-to-back CLI commands kept the value in testing. The app waits until 1 s after its last slider write before it changes the picture mode, which is about twice the longest gap that lost a change. Its `--self-test` checks this: drag brightness, switch mode there and back, and the dragged value must still be there.

Low Blue Light (`0x19`): the GW2491P reported back the level set from the menu-bar panel. Not tested yet: B.I. (`0xE2`, GW2490 only), contrast, volume and mute writes. Nothing can be read back from the GW2490 behind its hub (see §2).

## 5. Plan: an open-source Eye-CareU replacement for macOS

**Is it feasible?** Yes. Everything Eye-CareU does on a Mac is either DDC/CI (mapped above) or plain macOS features: reminders, reports, resolution, Night Shift and ICC profiles. The private IOAVService API that Eye-CareU uses is the same one MonitorControl and m1ddc use.

Architecture (native Swift, MIT, macOS 13+):

- **DDC engine (the part BenQ got wrong).**
  - One serial dispatch queue per display, behind `async` calls, so I/O is serialized per display and never runs on the main thread. (Implemented in `Sources/DDC/DDCChannel.swift`.)
  - Startup does a single `0xDF` liveness probe per display, then marks the display "DDC unavailable on this connection" with a clear message and a backoff re-check. It never retries in a loop on the UI path.
  - Every write is read back.
  - Only whitelisted codes are writable. `0x60`, `0xCA`, `0xD6` and `0xF6` are never written by default.
  - The app warns if MonitorControl/BetterDisplay are running, since they share the bus.
- **Model profiles.** Our own Swift definitions (`Sources/OpenMonitorCareKit/ModelProfile.swift`), written from the facts in §4. BenQ's XML and binaries are not shipped. Profiles cover GW2490 and GW2491P first; other models are community-contributed, with the capabilities string as a fallback.
- **Menu-bar UI (SwiftUI).**
  - Per-monitor brightness/contrast, picture modes with sub-modes, Low Blue Light level, volume/mute, and B.I. toggle where supported.
  - ~~"Sync all monitors".~~ Done in v0.3.0: all monitors, or the ones you choose.
  - Keyboard shortcuts.
- **Eye-care layer (no DDC needed).**
  - Scheduled Low Blue Light (sunset/sunrise).
  - Picture mode switched per frontmost app.
  - Break reminders and screen-time report.
  - ~~Software dimming fallback (gamma table) for monitors without DDC.~~ Done in v0.3 (see §2).
- **CLI** (`openmonitorcare`) on the same core, for scripts and Shortcuts. Built in v0.1.

Milestones:

1. ~~Core plus CLI with read/write and read-back, tested on the GW2491P (writes limited to `0x10` and `0xDC`, each restored afterward).~~ Done in v0.1, see §4a.
2. ~~Menu-bar app with per-monitor controls.~~ Done in v0.2 (`Sources/OpenMonitorCareApp`).
3. Schedules, per-app modes and reminders.
4. ~~Release: DMG, in-app updates (Sparkle), builds on GitHub Actions.~~ Done in v0.3.0. Releases are ad-hoc signed;
   Developer ID signing and notarization need a paid Apple membership.

## 6. Tools in this repo

- `openmonitorcare` (Swift package, v0.1): the CLI. `swift build -c release`, then `.build/release/openmonitorcare help`. See README.md.

- `probe/ddcprobe.swift`: read-only DDC/CI probe. It lists external displays, reads VCP codes and the capabilities string, and never writes.
  - Build: `swiftc -O -o ddcprobe ddcprobe.swift -framework IOKit -framework CoreFoundation`
  - Run: `./ddcprobe`, or `./ddcprobe 0x10 0xdc` for specific codes.

# Changelog

All notable changes to OpenMonitorCare. Versions follow [Semantic Versioning](https://semver.org). The in-app update
prompt shows the section for the version it offers.

## [0.3.0] - 2026-12-22

The first public release.

### New

- **Any monitor that speaks DDC/CI, any brand.** A monitor without a built-in profile is asked once for its
  capabilities, and the panel offers what it lists: brightness, contrast, volume, mute and its picture modes.
- **Sync brightness** across all your displays, or only the ones you choose: ⋯ › Sync Brightness, or
  Settings › Displays.
- **A Settings window** (⌘,): open at login, dimming below the monitor's minimum, brightness shortcuts and update checks.
- **In-app updates.** OpenMonitorCare checks for a new version once a day. Every download is verified against the
  project's signing key before it's installed.
- **Software dimming** for monitors that don't answer DDC/CI, for example behind a USB-C hub, and below the
  monitor's own minimum for those that do.
- A new icon and menu-bar symbol.

### Included

- One card per monitor in the menu bar: brightness, picture modes, Low Blue Light, contrast and sound.
- BenQ profiles for the GW2491P and GW2490, with picture modes such as ePaper, Care Mode, Coding and M-book.
- Brightness shortcuts ⌃⌥⌘↑ and ⌃⌥⌘↓, with no Accessibility permission needed.
- The `openmonitorcare` command-line tool, inside the app.

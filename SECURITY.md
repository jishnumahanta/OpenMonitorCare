# Security policy

## Supported versions

Only the latest release gets fixes. The in-app updater offers it within a day of release.

## Reporting a vulnerability

Please don't open a public issue for a security problem. Report it privately through GitHub:
**[Report a vulnerability](https://github.com/jishnumahanta/OpenMonitorCare/security/advisories/new)**
(the repository's Security tab › Report a vulnerability).

Include what you found, how to reproduce it, and what an attacker could do with it. Reports are answered as soon as
possible. Once a fix is released, the advisory is published with credit to you, unless you'd rather stay anonymous.

## What matters most

- **The update path.** Updates are fetched from this repository's GitHub releases and must carry a valid EdDSA
  signature from the project's key, checked against the public key in the app before anything is installed. A way
  around that check is the most serious kind of report.
- **Monitor writes.** The app writes only the controls it shows; the command-line tool refuses input, power, OSD lock
  and factory-reset codes without `--unsafe`. A way to make either write something else matters too.
- **Release builds.** Releases are built by GitHub Actions from the tagged source. If a release's contents don't match
  its tag, report it.

OpenMonitorCare uses undocumented macOS functions (`IOAVService`) to talk to monitors. Problems in macOS itself
should go to Apple.

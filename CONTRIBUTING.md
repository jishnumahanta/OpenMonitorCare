# Contributing to OpenMonitorCare

Thanks for helping. Monitor reports, bug reports, fixes and new monitor profiles are all welcome.

## Report a monitor

The most useful contribution needs no code: tell us how OpenMonitorCare does with a monitor that isn't listed in the
README. Use the **Monitor report** issue form and paste the output of:

```bash
openmonitorcare list
```

```bash
openmonitorcare caps -d <number from list>
```

```bash
openmonitorcare status -d <number from list>
```

(See the README for how to put `openmonitorcare` on your PATH.) The last part of each ID in `list` is the monitor's
serial number; replace it with `XXXX` if you'd rather not share it.

## Build and test

You need an Apple silicon Mac with Xcode 16 or later (Swift 6). CI builds with the default Xcode on GitHub's
`macos-26` runners.

```bash
swift test
```

```bash
scripts/build-app.sh && open build/OpenMonitorCare.app
```

- Code is Swift 6 with strict concurrency. The build must stay free of warnings.
- Monitor I/O never runs on the main thread. UI state lives in `@MainActor` types; each display's I/O goes through its
  own `DDCChannel` queue.
- Every write is read back before it counts as done. Never treat "the read succeeded" as "the feature exists": some
  monitors echo their last reply for codes they don't implement.
- New logic gets a unit test. `Tests/OpenMonitorCareKitTests/ControllerTests.swift` has a `FakeMonitor` that behaves
  like a BenQ monitor (brightness per picture mode, slow writes), so controller behaviour can be tested without
  hardware.
- Quit the menu-bar app before `--self-test` or `--snapshot`, so the two don't share the bus.

## Adding a monitor profile

Monitors without a profile already get the standard controls their capabilities string lists. A profile adds what the
string can't say: brand-specific features (like BenQ's Low Blue Light), mode names, and which listed features actually
work.

1. Collect the facts with the commands in [Report a monitor](#report-a-monitor). Change a setting on the monitor's own
   menu, run `openmonitorcare status` again, and note which VCP value changed.
2. Add a profile in `Sources/OpenMonitorCareKit/ModelProfile.swift` and list it in `ModelProfiles.all`:

   ```swift
   public static let gw2790 = ModelProfile(
       model: "GW2790",                       // the last word of the monitor's EDID name, upper-case
       features: [.brightness, .contrast, .pictureMode, .lowBlueLight, .volume, .mute],
       pictureModes: [.standard, .cinema, .game, .ePaper, .careMode],
       lowBlueLightLevels: 5
   )
   ```

   New picture modes go in the `PictureMode` extension with their VCP `0xDC` value.
3. Add a test in `Tests/OpenMonitorCareKitTests` that the profile matches the EDID name and lists the right modes.
4. Confirm each write on the real monitor: `openmonitorcare mode <name>` and `openmonitorcare brightness <n>` print
   `(verified)` only when the monitor reports the new value back.
5. In the pull request, say which features you tested on hardware.

Write down facts (codes and values), never files copied from vendor software. This project contains no BenQ code,
resources or configuration files, and it has to stay that way.

## Send a change

1. Fork the repository and create a branch.
2. Make the change, with tests, and run `swift test`.
3. For user-facing changes, add a line under an **Unreleased** heading at the top of `CHANGELOG.md`.
4. Open a pull request and fill in the template.

By contributing you agree that your contribution is licensed under the MIT License, like the rest of the project.

## Releases (maintainers)

1. Rename **Unreleased** in `CHANGELOG.md` to the new version and date, for example `## [0.4.0] - 2027-01-15`. That
   section becomes the release notes and the text of the in-app update prompt.
2. Commit, then tag and push: `git tag v0.4.0 && git push origin v0.4.0`.
3. The **Release** workflow builds the app on GitHub's macOS runners, checks the bundle, makes the DMG and update zip,
   signs the update with the `SPARKLE_PRIVATE_KEY` secret, writes `appcast.xml` and publishes the GitHub release.
   Running apps see the update within a day.

The update signing key must never be lost or rotated: apps already installed only trust updates signed with it.

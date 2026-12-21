import AppKit
import OpenMonitorCareKit
import SwiftUI

/// Developer modes that run without the menu bar:
///   OpenMonitorCare --snapshot <folder>        renders the live panel and the Settings tabs, light and dark, as
///                                          panel-light.png, settings-general-dark.png, … in <folder>
///   OpenMonitorCare --self-test                drives the real controllers on the first display that answers:
///                                          brightness and picture mode only, restored at the end
@MainActor
enum Headless {
    static let commands: Set<String> = ["--snapshot", "--self-test"]

    static func run(_ args: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = HeadlessDelegate {
            switch args[0] {
            case "--snapshot": await snapshot(folder: args.count > 1 ? args[1] : ".")
            default: await selfTest()
            }
        }
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    // MARK: Snapshot

    static func snapshot(folder: String) async -> Int32 {
        let model = AppModel.shared
        model.dimmer = InMemoryDimmer()   // never touch the gamma tables of the running app
        await model.discover()
        model.panelOpened()
        Updater.shared.start()            // so the Updates section shows its real controls
        let views: [(String, AnyView)] = [
            ("panel", AnyView(PanelView(model: model).tint(Brand.accent))),
            ("settings-general", AnyView(GeneralSettings(model: model, updater: .shared).tint(Brand.accent))),
            ("settings-displays", AnyView(DisplaySettings(model: model).tint(Brand.accent))),
            ("settings-about", AnyView(AboutSettings(updater: .shared).tint(Brand.accent))),
        ]
        for (name, view) in views {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(suffix).png")
                do {
                    try render(view, appearance: appearance, to: url)
                    print("wrote \(url.path)")
                } catch {
                    print("snapshot failed: \(error)")
                    return 1
                }
            }
        }
        return 0
    }

    /// Renders through an NSHostingView in an offscreen window, so native controls (sliders, pickers) draw.
    static func render(_ view: some View, appearance: NSAppearance.Name, to url: URL) throws {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.appearance = NSAppearance(named: appearance)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Render at 2x, like a Retina display.
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2),
                                         pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0)
        else { throw CocoaError(.fileWriteUnknown) }
        rep.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url)
    }

    // MARK: Self-test

    static func selfTest() async -> Int32 {
        var failures = 0
        func check(_ ok: Bool, _ message: String) {
            print((ok ? "PASS  " : "FAIL  ") + message)
            if !ok { failures += 1 }
        }

        let model = AppModel.shared
        model.dimmer = InMemoryDimmer()   // never touch the gamma tables of the running app
        let heartbeat = Heartbeat()
        heartbeat.start()
        let started = ContinuousClock.now
        await model.discover()
        let discoveryTime = ContinuousClock.now - started
        heartbeat.stop()
        for display in model.displays { print("      \(display.name): \(display.status)") }
        check(heartbeat.maxGap < .milliseconds(100),
              "main thread never stalled more than 100 ms while finding and checking displays (worst \(ms(heartbeat.maxGap)), discovery took \(ms(discoveryTime)))")

        guard let display = model.readyDisplays.first(where: { $0.controls(.brightness) && $0.controls(.pictureMode) }),
              let originalMode = display.pictureMode,
              let originalBrightness = display.value(.brightness),
              let alternateMode = [PictureMode.ePaper, .standard].first(where: { $0 != originalMode && display.profile.pictureModes.contains($0) })
        else {
            print("No display that answers DDC/CI with brightness and a known picture mode; skipping hardware checks.")
            return failures == 0 ? 0 : 1
        }
        print("      testing on \(display.name): \(originalMode.name), brightness \(originalBrightness)")
        let monitor = display.monitor

        // 1. A slider drag: one tick per value, ~120 ticks/s, the way a fast drag arrives.
        let target = originalBrightness >= 25 ? originalBrightness - 25 : originalBrightness + 25
        let ramp = Array(stride(from: originalBrightness, through: target, by: target < originalBrightness ? -1 : 1).dropFirst())
        let dragBeat = Heartbeat()
        dragBeat.start()
        for value in ramp {
            display.set(.brightness, to: value)
            try? await Task.sleep(for: .milliseconds(8))
        }
        await display.waitUntilIdle()
        dragBeat.stop()
        let afterDrag = try? await monitor.read(.brightness)
        check(afterDrag?.current == UInt16(target), "after a \(ramp.count)-tick drag the monitor reads \(afterDrag.map { "\($0.current)" } ?? "nothing") (want \(target))")
        check(display.writeCount(.brightness) < ramp.count / 2, "the drag took \(display.writeCount(.brightness)) DDC writes for \(ramp.count) slider ticks")
        check(display.value(.brightness) == target && display.note == nil, "the slider shows \(display.value(.brightness) ?? -1) with no warning")
        check(dragBeat.maxGap < .milliseconds(100), "main thread stayed responsive during the drag (worst \(ms(dragBeat.maxGap)))")

        // 2. Switching mode re-reads brightness: each mode stores its own.
        display.setPictureMode(alternateMode)
        await display.waitUntilIdle()
        let modeNow = try? await monitor.read(.pictureMode)
        let brightnessNow = try? await monitor.read(.brightness)
        check(modeNow?.current == alternateMode.value, "switched to \(alternateMode.name)")
        check(display.value(.brightness) == brightnessNow.map { Int($0.current) },
              "after the switch the slider shows \(alternateMode.name)'s own brightness (\(display.value(.brightness) ?? -1), monitor \(brightnessNow.map { "\($0.current)" } ?? "?"))")

        // 3. Back to the original mode: it kept the dragged value.
        display.setPictureMode(originalMode)
        await display.waitUntilIdle()
        let backBrightness = try? await monitor.read(.brightness)
        check(display.pictureMode == originalMode && display.value(.brightness) == target,
              "back in \(originalMode.name), the slider shows the dragged value \(target) again (UI: \(display.pictureMode?.name ?? "?"), \(display.value(.brightness) ?? -1); monitor now: \(backBrightness.map { "\($0.current)" } ?? "?"))")

        // Restore.
        if display.pictureMode != originalMode {
            display.setPictureMode(originalMode)
            await display.waitUntilIdle()
        }
        display.set(.brightness, to: originalBrightness)
        await display.waitUntilIdle()
        let finalMode = try? await monitor.read(.pictureMode)
        let finalBrightness = try? await monitor.read(.brightness)
        check(finalMode?.current == originalMode.value && finalBrightness?.current == UInt16(originalBrightness),
              "restored \(originalMode.name), brightness \(originalBrightness) (monitor reads \(finalMode.map { String(format: "0x%04X", $0.current) } ?? "?"), \(finalBrightness.map { "\($0.current)" } ?? "?"))")

        print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
        return failures == 0 ? 0 : 1
    }

    static func ms(_ duration: Duration) -> String {
        let c = duration.components
        return String(format: "%.0f ms", Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15)
    }
}

/// Measures the longest gap between main-actor ticks: the "spinning beach ball" metric.
@MainActor
final class Heartbeat {
    private(set) var maxGap: Duration = .zero
    private var task: Task<Void, Never>?

    func start() {
        task = Task { @MainActor [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                let now = ContinuousClock.now
                if let self { self.maxGap = max(self.maxGap, now - last) }
                last = now
            }
        }
    }

    func stop() { task?.cancel() }
}

@MainActor
final class HeadlessDelegate: NSObject, NSApplicationDelegate {
    private let job: @MainActor () async -> Int32

    init(job: @escaping @MainActor () async -> Int32) {
        self.job = job
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            let code = await job()
            exit(code)
        }
    }
}

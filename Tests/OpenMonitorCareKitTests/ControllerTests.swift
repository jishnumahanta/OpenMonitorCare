import CoreGraphics
import DDC
@testable import OpenMonitorCareKit
import Foundation
import Testing

/// A monitor that behaves like the GW2491P where it matters: brightness and contrast are stored per picture
/// mode, writes take time, and a silent one never answers.
final class FakeMonitor: MonitorControlling, @unchecked Sendable {
    let name = "BenQ GW2491P"
    let identifier = "BNQ-33101-TEST"
    let isMain = true
    let profile = ModelProfiles.gw2491p

    private let lock = NSLock()
    private var mode: UInt16 = PictureMode.standard.value
    private var perMode: [UInt16: [Feature: UInt16]] = [
        PictureMode.standard.value: [.brightness: 57, .contrast: 50],
        PictureMode.ePaper.value: [.brightness: 39, .contrast: 50],
    ]
    private var shared: [Feature: UInt16] = [.lowBlueLight: 2, .volume: 1, .mute: MuteValue.unmuted, .orientation: 1]
    private(set) var log: [String] = []
    /// Like the GW2491P: a value written less than `commitWindow` before a mode switch is discarded.
    var commitWindow: Duration = .milliseconds(300)
    private var uncommitted: [Feature: (previous: UInt16, mode: UInt16, at: ContinuousClock.Instant)] = [:]
    let silent: Bool
    let displayID: CGDirectDisplayID?
    let writeDelay: Duration
    /// When set, the monitor accepts writes to this feature but keeps the old value (like an unsupported mode).
    var ignoresWrites: Feature?

    init(silent: Bool = false, displayID: CGDirectDisplayID? = nil, writeDelay: Duration = .milliseconds(20)) {
        self.silent = silent
        self.displayID = displayID
        self.writeDelay = writeDelay
    }

    var writes: [String] { lock.withLock { log.filter { $0.hasPrefix("write") } } }
    func stored(_ feature: Feature, mode m: UInt16? = nil) -> UInt16 {
        lock.withLock { value(feature, mode: m ?? mode) }
    }

    /// A change made with the monitor's own buttons.
    func pressButtons(_ feature: Feature, to v: UInt16) {
        lock.withLock { perMode[mode]?[feature] = v }
    }

    private func value(_ feature: Feature, mode m: UInt16) -> UInt16 {
        if feature == .pictureMode { return mode }
        return perMode[m]?[feature] ?? shared[feature] ?? 0
    }

    private func maximum(_ feature: Feature) -> UInt16 {
        switch feature {
        case .lowBlueLight: 5
        case .mute: 2
        case .pictureMode: 1064
        case .orientation: 3
        default: 100
        }
    }

    func ping() async -> String? {
        try? await Task.sleep(for: .milliseconds(5))
        return silent ? nil : "2.2"
    }

    func read(_ feature: Feature) async throws -> VCPReading {
        if silent { throw DDCError.noReply(code: feature.vcpCode) }
        try await Task.sleep(for: .milliseconds(5))
        return lock.withLock {
            log.append("read \(feature.rawValue)")
            return VCPReading(code: feature.vcpCode, isSupported: true, type: 0, maximum: maximum(feature),
                              current: value(feature, mode: mode))
        }
    }

    func writeFast(_ feature: Feature, value v: UInt16) async throws {
        try await Task.sleep(for: writeDelay)
        lock.withLock {
            log.append("write \(feature.rawValue)=\(v)")
            guard feature != ignoresWrites else { return }
            if feature == .pictureMode {
                let now = ContinuousClock.now
                for (f, pending) in uncommitted where now - pending.at < commitWindow {
                    perMode[pending.mode]?[f] = pending.previous
                    log.append("discarded \(f.rawValue)")
                }
                uncommitted.removeAll()
                mode = v
            } else if perMode[mode]?[feature] != nil {
                if uncommitted[feature] == nil {
                    uncommitted[feature] = (perMode[mode]![feature]!, mode, .now)
                } else {
                    uncommitted[feature]!.at = .now
                }
                perMode[mode]![feature] = v
            } else {
                shared[feature] = v
            }
        }
    }

    func confirm(_ feature: Feature, expected: UInt16) async throws -> VCPReading {
        let reading = try await read(feature)
        guard reading.current == expected else {
            throw DDCError.readBackMismatch(code: feature.vcpCode, expected: expected, actual: reading.current)
        }
        return reading
    }

    func setPictureMode(_ m: PictureMode) async throws {
        try await writeFast(.pictureMode, value: m.value)
    }
}

@MainActor
@Suite("Latest-value writer")
struct LatestValueWriterTests {
    final class Recorder { var values: [Int] = []; var settled: [Int] = [] }

    @Test("Values submitted before the writer runs collapse into one write")
    func coalescesBeforeStart() async {
        let rec = Recorder()
        let writer = LatestValueWriter<Int>(write: { v in rec.values.append(v) }, settle: { v in rec.settled.append(v) })
        for v in 1...50 { writer.submit(v) }
        await writer.waitUntilIdle()
        #expect(rec.values == [50])
        #expect(rec.settled == [50])
    }

    @Test("A burst during a slow write becomes the first plus the last write, then one settle")
    func coalescesDuringWrite() async throws {
        let rec = Recorder()
        let writer = LatestValueWriter<Int>(
            write: { v in try await Task.sleep(for: .milliseconds(50)); rec.values.append(v) },
            settle: { v in rec.settled.append(v) }
        )
        writer.submit(1)
        try await Task.sleep(for: .milliseconds(10))      // write of 1 is now on the bus
        for v in 2...50 { writer.submit(v) }
        await writer.waitUntilIdle()
        #expect(rec.values == [1, 50])
        #expect(rec.settled == [50])
        #expect(writer.writeCount == 2)
        #expect(!writer.isBusy)
    }

    @Test("A value submitted during settle is written and settled again")
    func submitDuringSettle() async {
        let rec = Recorder()
        var writerRef: LatestValueWriter<Int>?
        let writer = LatestValueWriter<Int>(
            write: { v in rec.values.append(v) },
            settle: { v in
                rec.settled.append(v)
                if v == 1 { writerRef?.submit(2) }
            }
        )
        writerRef = writer
        writer.submit(1)
        await writer.waitUntilIdle()
        #expect(rec.values == [1, 2])
        #expect(rec.settled == [1, 2])
    }

    @Test("cancelPending drops the queued value but lets the in-flight write finish")
    func cancel() async {
        let rec = Recorder()
        let writer = LatestValueWriter<Int>(write: { v in try await Task.sleep(for: .milliseconds(30)); rec.values.append(v) })
        writer.submit(1)
        await Task.yield()
        writer.submit(2)
        writer.cancelPending()
        await writer.waitUntilIdle()
        #expect(rec.values == [1])
    }

    @Test("Errors are reported and the writer keeps going")
    func errors() async {
        struct Boom: Error {}
        var errors = 0
        let rec = Recorder()
        let writer = LatestValueWriter<Int>(
            write: { v in if v == 1 { throw Boom() }; rec.values.append(v) },
            onError: { _ in errors += 1 }
        )
        writer.submit(1)
        await writer.waitUntilIdle()
        writer.submit(2)
        await writer.waitUntilIdle()
        #expect(errors == 1)
        #expect(rec.values == [2])
    }
}

@MainActor
@Suite("Display controller")
struct DisplayControllerTests {
    @Test("Probe reads every control; a silent display stays silent and ignores edits")
    func probe() async {
        let live = DisplayController(monitor: FakeMonitor())
        await live.probe()
        #expect(live.status == .ready(mccsVersion: "2.2"))
        #expect(live.value(.brightness) == 57)
        #expect(live.pictureMode == .standard)
        #expect(live.readings[.orientation] == nil)       // read-only: not a control

        let fake = FakeMonitor(silent: true)
        let silent = DisplayController(monitor: fake)
        await silent.probe()
        #expect(silent.status == .silent)
        silent.set(.brightness, to: 10)
        await silent.waitUntilIdle()
        #expect(fake.writes.isEmpty)
    }

    @Test("A simulated slider drag sends far fewer writes than ticks and ends on the last value")
    func drag() async throws {
        let writeDelay = Duration.milliseconds(40)
        let fake = FakeMonitor(writeDelay: writeDelay)
        let display = DisplayController(monitor: fake)
        await display.probe()
        let clock = ContinuousClock()
        let start = clock.now
        for v in stride(from: 57, through: 20, by: -1) {
            display.set(.brightness, to: v)
            #expect(display.value(.brightness) == v)       // UI follows the thumb immediately
            try await Task.sleep(for: .milliseconds(5))
        }
        await display.waitUntilIdle()
        let elapsed = clock.now - start
        #expect(fake.stored(.brightness) == 20)
        #expect(display.value(.brightness) == 20)
        // Writes never queue up: one on the bus, the latest value waiting. So no more writes than fit in the time the
        // drag took, however slow the machine's sleeps are, and far fewer than the 38 ticks.
        let fits = Int(elapsed / writeDelay) + 2
        #expect(display.writeCount(.brightness) <= fits)
        #expect(display.writeCount(.brightness) < 38)
        #expect(display.note == nil)
    }

    @Test("Values are clamped to the monitor's range")
    func clamps() async {
        let fake = FakeMonitor()
        let display = DisplayController(monitor: fake)
        await display.probe()
        display.set(.brightness, to: 250)
        display.set(.lowBlueLight, to: -3)
        await display.waitUntilIdle()
        #expect(fake.stored(.brightness) == 100)
        #expect(fake.stored(.lowBlueLight) == 0)
    }

    @Test("A refresh during an edit does not move the slider back")
    func refreshDuringEdit() async {
        let fake = FakeMonitor(writeDelay: .milliseconds(60))
        let display = DisplayController(monitor: fake)
        await display.probe()
        display.set(.brightness, to: 30)
        await display.refresh(force: true)
        #expect(display.value(.brightness) == 30)
        await display.waitUntilIdle()
        #expect(display.value(.brightness) == 30)
    }

    @Test("Changing mode drops unsent slider values and re-reads the new mode's brightness")
    func modeChange() async {
        let fake = FakeMonitor(writeDelay: .milliseconds(40))
        let display = DisplayController(monitor: fake)
        await display.probe()
        display.set(.brightness, to: 50)                  // goes on the bus at once
        await Task.yield()
        display.set(.brightness, to: 45)                  // queued behind it
        display.setPictureMode(.ePaper)
        #expect(display.isChangingMode)
        display.set(.brightness, to: 10)                  // ignored while switching
        await display.waitUntilIdle()

        #expect(fake.stored(.brightness, mode: PictureMode.standard.value) == 50)  // 45 never sent
        #expect(fake.stored(.brightness, mode: PictureMode.ePaper.value) == 39)    // untouched
        #expect(display.pictureMode == .ePaper)
        #expect(display.value(.brightness) == 39)         // UI shows ePaper's own brightness
        #expect(!fake.writes.contains("write brightness=45"))
        #expect(!fake.writes.contains("write brightness=10"))
    }

    @Test("A brightness change right before a mode switch survives: the controller lets the monitor keep it")
    func commitBeforeModeSwitch() async {
        let fake = FakeMonitor()
        let display = DisplayController(monitor: fake)
        await display.probe()
        display.set(.brightness, to: 30)
        await display.waitUntilIdle()
        display.setPictureMode(.ePaper)
        await display.waitUntilIdle()
        display.setPictureMode(.standard)
        await display.waitUntilIdle()
        #expect(!fake.log.contains("discarded brightness"))
        #expect(fake.stored(.brightness, mode: PictureMode.standard.value) == 30)
        #expect(display.value(.brightness) == 30)
    }

    @Test("Without the wait the fake monitor discards the change (the test double models the hardware)")
    func fakeDiscardsWithoutWait() async {
        let fake = FakeMonitor()
        let display = DisplayController(monitor: fake)
        display.commitDelay = .zero
        await display.probe()
        display.set(.brightness, to: 30)
        await display.waitUntilIdle()
        display.setPictureMode(.ePaper)
        await display.waitUntilIdle()
        display.setPictureMode(.standard)
        await display.waitUntilIdle()
        #expect(fake.log.contains("discarded brightness"))
        #expect(display.value(.brightness) == 57)          // the UI shows what the monitor kept
    }

    @Test("A write the monitor doesn't keep is reported with the value it kept")
    func mismatch() async {
        let fake = FakeMonitor()
        fake.ignoresWrites = .contrast
        let display = DisplayController(monitor: fake)
        await display.probe()
        display.set(.contrast, to: 70)
        await display.waitUntilIdle()
        #expect(display.value(.contrast) == 50)
        #expect(display.note == "Contrast: the monitor kept 50 instead of 70")
    }

    @Test("Mute toggles between MCCS 1 and 2")
    func mute() async {
        let fake = FakeMonitor()
        let display = DisplayController(monitor: fake)
        await display.probe()
        #expect(!display.isMuted)
        display.toggleMute()
        await display.waitUntilIdle()
        #expect(display.isMuted)
        #expect(fake.stored(.mute) == MuteValue.muted)
    }
}

@MainActor
@Suite("Software dimming")
struct SoftwareDimmingTests {
    let floor = DisplayController.dimmingFloor

    @Test("A monitor without DDC/CI gets a brightness slider that only dims in software, with no DDC traffic")
    func silentDimsInSoftware() async {
        let fake = FakeMonitor(silent: true, displayID: 7)
        let dimmer = InMemoryDimmer()
        let display = DisplayController(monitor: fake, dimmer: dimmer)
        await display.probe()
        #expect(display.status == .silent && display.hasBrightnessControl && display.brightnessLevel == 1)
        display.setBrightnessLevel(0.5)
        #expect(abs(display.dimming - (floor + (1 - floor) * 0.5)) < 1e-9)
        #expect(dimmer.applied[7] == display.dimming)
        display.setBrightnessLevel(-1)                                  // never darker than the floor
        #expect(display.dimming == floor && display.brightnessLevel == 0)
        #expect(fake.writes.isEmpty)

        let unmatched = DisplayController(monitor: FakeMonitor(silent: true), dimmer: InMemoryDimmer())
        await unmatched.probe()
        #expect(!unmatched.hasBrightnessControl && unmatched.brightnessLevel == nil)
    }

    @Test("With DDC, the lower half of the slider holds the monitor at 0 and dims the picture; the upper half is DDC")
    func extendsBelowMinimum() async {
        let fake = FakeMonitor(displayID: 7)
        let dimmer = InMemoryDimmer()
        let display = DisplayController(monitor: fake, dimmer: dimmer)
        await display.probe()
        #expect(display.brightnessLevel == 0.5 + 0.5 * 0.57)              // Standard's 57, no dimming

        display.setBrightnessLevel(0.25)
        await display.waitUntilIdle()
        #expect(fake.stored(.brightness) == 0)
        #expect(abs(display.dimming - (floor + (1 - floor) * 0.5)) < 1e-9 && dimmer.applied[7] == display.dimming)
        #expect(abs((display.brightnessLevel ?? -1) - 0.25) < 1e-9)

        display.setBrightnessLevel(0.75)
        await display.waitUntilIdle()
        #expect(fake.stored(.brightness) == 50 && display.dimming == 1 && dimmer.applied[7] == 1)
    }

    @Test("Without a matched macOS display, the slider is DDC brightness only, as before")
    func noDisplayIDNoDimming() async {
        let fake = FakeMonitor()
        let display = DisplayController(monitor: fake, dimmer: InMemoryDimmer())
        await display.probe()
        display.setBrightnessLevel(0.25)
        await display.waitUntilIdle()
        #expect(fake.stored(.brightness) == 25 && display.dimming == 1 && !display.canDimInSoftware)
    }

    @Test("Brightness above 0 from the monitor's buttons or another picture mode ends software dimming")
    func hardwareBrightnessEndsDimming() async {
        let fake = FakeMonitor(displayID: 7)
        let display = DisplayController(monitor: fake, dimmer: InMemoryDimmer())
        display.commitDelay = .milliseconds(400)
        await display.probe()
        display.setBrightnessLevel(0.2)
        await display.waitUntilIdle()
        #expect(display.dimming < 1)

        fake.pressButtons(.brightness, to: 40)
        await display.refresh(force: true)
        #expect(display.dimming == 1 && display.value(.brightness) == 40)

        display.setBrightnessLevel(0.2)                                   // dim again, then switch mode
        await display.waitUntilIdle()
        display.setPictureMode(.ePaper)                                   // ePaper keeps its own 39
        await display.waitUntilIdle()
        #expect(display.dimming == 1 && display.value(.brightness) == 39)
    }

    @Test("A rediscovered display gets its remembered dimming back before its DDC check")
    func remembersAcrossRediscovery() async {
        let dimmer = InMemoryDimmer()
        let first = DisplayController(monitor: FakeMonitor(silent: true, displayID: 7), dimmer: dimmer)
        await first.probe()
        first.setBrightnessLevel(0.3)
        let remembered = first.dimming

        let again = DisplayController(monitor: FakeMonitor(silent: true, displayID: 7), dimmer: dimmer)
        dimmer.setDimming(1, for: "unrelated", displayID: 9)
        again.applyRememberedDimming()
        #expect(again.status == .checking && again.dimming == remembered && dimmer.applied[7] == remembered)
    }
}

@MainActor
@Suite("Dimming below the minimum, switched off")
struct ExtendBelowMinimumTests {
    @Test("Off: the slider is DDC brightness only, and turning it off ends any dimming")
    func offMeansDDCOnly() async {
        let fake = FakeMonitor(displayID: 7)
        let dimmer = InMemoryDimmer()
        let display = DisplayController(monitor: fake, dimmer: dimmer)
        await display.probe()
        display.setBrightnessLevel(0.2)                                   // dims in software
        await display.waitUntilIdle()
        #expect(display.dimming < 1 && fake.stored(.brightness) == 0)

        display.extendsBelowMinimum = false
        #expect(display.dimming == 1 && dimmer.applied[7] == 1)
        display.setBrightnessLevel(0.25)
        await display.waitUntilIdle()
        #expect(fake.stored(.brightness) == 25 && display.dimming == 1)
        #expect(display.brightnessLevel == 0.25)
    }

    @Test("A monitor without DDC/CI still dims in software with the switch off")
    func silentStillDims() async {
        let display = DisplayController(monitor: FakeMonitor(silent: true, displayID: 7), dimmer: InMemoryDimmer())
        display.extendsBelowMinimum = false
        await display.probe()
        display.setBrightnessLevel(0)
        #expect(display.dimming == DisplayController.dimmingFloor)
    }
}

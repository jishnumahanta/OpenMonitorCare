import Combine
import CoreGraphics
import DDC
import Foundation

/// Live state and controls for one monitor, for a UI. All DDC I/O happens on the monitor's own queue;
/// this object only holds state and runs on the main actor, so the UI never waits on the bus.
@MainActor
public final class DisplayController: ObservableObject, Identifiable {
    public enum Status: Equatable, Sendable {
        case checking
        case ready(mccsVersion: String)
        /// The display did not answer the liveness check: no DDC/CI through this connection.
        case silent
    }

    public nonisolated let id: String
    public let monitor: any MonitorControlling

    @Published public private(set) var status: Status = .checking
    @Published public private(set) var readings: [Feature: VCPReading] = [:]
    @Published public private(set) var isChangingMode = false
    /// The last problem worth showing (a write the monitor didn't confirm, a failed mode change).
    @Published public private(set) var note: String?
    /// Software dimming of the picture: 1 is none, `dimmingFloor` the darkest. On a monitor with DDC brightness
    /// it is only below 1 while the monitor's own brightness is at 0.
    @Published public private(set) var dimming: Double = 1
    /// Whether the lower part of a DDC monitor's brightness slider dims in software below the monitor's minimum.
    /// Turning it off ends any such dimming. A monitor without DDC/CI always dims in software.
    @Published public var extendsBelowMinimum = true {
        didSet { if !extendsBelowMinimum, isReady, dimming < 1 { applyDimming(1) } }
    }

    private let dimmer: (any SoftwareDimming)?
    private var writers: [Feature: LatestValueWriter<UInt16>] = [:]
    /// Bumped on every user edit of a feature. A refresh that started before an edit must not overwrite it.
    private var editGeneration: [Feature: Int] = [:]
    /// Bumped on every picture-mode change. Brightness and contrast are stored per mode, so anything read
    /// or confirmed under the previous mode is stale.
    private var modeGeneration = 0
    private var lastRefresh: ContinuousClock.Instant?
    private var modeTask: Task<Void, Never>?

    /// Minimum time between automatic refreshes (panel opens can come in bursts).
    public var refreshInterval: Duration = .seconds(2)
    /// The GW2491P stores brightness per picture mode, but only keeps a change once the mode has stayed put for
    /// a moment: a mode switch about 0.3 s after the write discarded it, about 0.6 s after kept it. Mode changes
    /// wait until this long after the last write, about twice the longest gap that lost a change.
    public var commitDelay: Duration = .seconds(1)
    private var lastWrite: ContinuousClock.Instant?

    /// The darkest software dimming: the picture at 15 % of its normal level, MonitorControl's floor.
    public static let dimmingFloor = 0.15
    /// On a monitor with DDC brightness, this lower share of the brightness slider dims in software below the
    /// monitor's own minimum (the monitor stays at 0 there). Half, as in MonitorControl.
    public static let extraDimShare = 0.5

    public init(monitor: any MonitorControlling, dimmer: (any SoftwareDimming)? = nil) {
        self.monitor = monitor
        self.id = monitor.identifier
        self.dimmer = monitor.displayID == nil ? nil : dimmer
        dimming = self.dimmer?.dimming(for: monitor.identifier) ?? 1
    }

    public var name: String { monitor.name }
    public var isMain: Bool { monitor.isMain }
    public var profile: ModelProfile { monitor.profile }
    public var isReady: Bool { if case .ready = status { true } else { false } }
    /// The picture can be dimmed in software (the monitor was matched to a macOS display).
    public var canDimInSoftware: Bool { dimmer != nil }
    /// The DDC brightness slider continues into software dimming at the bottom.
    private var combinesDimming: Bool { canDimInSoftware && extendsBelowMinimum }

    /// Features this display offers as DDC controls.
    public func controls(_ feature: Feature) -> Bool {
        profile.supports(feature) && feature.isWritable
    }

    /// Whether there is a brightness slider: DDC brightness, or software dimming for a monitor without DDC/CI.
    public var hasBrightnessControl: Bool {
        (isReady && controls(.brightness)) || (status == .silent && canDimInSoftware)
    }

    public func value(_ feature: Feature) -> Int? { readings[feature].map { Int($0.current) } }
    public func maximum(_ feature: Feature) -> Int? { readings[feature].map { Int($0.maximum) } }
    public var isMuted: Bool { readings[.mute]?.current == MuteValue.muted }
    public var pictureMode: PictureMode? { readings[.pictureMode].flatMap { profile.mode(value: $0.current) } }
    public func writeCount(_ feature: Feature) -> Int { writers[feature]?.writeCount ?? 0 }

    // MARK: Brightness level (hardware and software together)

    /// The brightness slider's position, 0–1. With DDC: the lower `extraDimShare` is software dimming with the
    /// monitor at 0, the rest the monitor's own brightness. Without DDC: software dimming across the whole range.
    public var brightnessLevel: Double? {
        let share = Self.extraDimShare
        if isReady, controls(.brightness) {
            guard let value = value(.brightness), let maximum = maximum(.brightness), maximum > 0 else { return nil }
            let hardware = Double(min(max(value, 0), maximum)) / Double(maximum)
            guard combinesDimming else { return hardware }
            if dimming < 1, value == 0 { return share * dimmingFraction }
            return share + (1 - share) * hardware
        }
        return status == .silent && canDimInSoftware ? dimmingFraction : nil
    }

    /// Moves the brightness slider. Safe to call on every slider tick.
    public func setBrightnessLevel(_ level: Double) {
        let level = min(max(level, 0), 1)
        let share = Self.extraDimShare
        let floor = Self.dimmingFloor
        if isReady, controls(.brightness) {
            guard !isChangingMode, let maximum = maximum(.brightness) else { return }
            guard combinesDimming else {
                set(.brightness, to: Int((level * Double(maximum)).rounded()))
                return
            }
            if level < share {
                set(.brightness, to: 0)
                applyDimming(floor + (1 - floor) * level / share)
            } else {
                applyDimming(1)
                set(.brightness, to: Int(((level - share) / (1 - share) * Double(maximum)).rounded()))
            }
        } else if status == .silent, canDimInSoftware {
            applyDimming(floor + (1 - floor) * level)
        }
    }

    /// Applies the remembered dimming again: at discovery, so a monitor without DDC/CI is dim at once, and after
    /// a wake or display change, which reset the picture.
    public func applyRememberedDimming() {
        guard let dimmer, let displayID = monitor.displayID else { return }
        dimming = dimmer.dimming(for: id)
        if dimming < 1 { dimmer.setDimming(dimming, for: id, displayID: displayID) }
    }

    private var dimmingFraction: Double {
        min(max((dimming - Self.dimmingFloor) / (1 - Self.dimmingFloor), 0), 1)
    }

    private func applyDimming(_ level: Double) {
        guard let dimmer, let displayID = monitor.displayID else { return }
        var level = min(max(level, Self.dimmingFloor), 1)
        if level > 0.999 { level = 1 }
        guard level != dimming else { return }
        dimming = level
        dimmer.setDimming(level, for: id, displayID: displayID)
    }

    // MARK: Liveness and refresh

    /// One liveness check, then a full read. A silent display costs one kernel timeout (~6 s) on its own queue.
    public func probe() async {
        status = .checking
        note = nil
        if let version = await monitor.ping() {
            await monitor.loadProfileFromCapabilities()
            status = .ready(mccsVersion: version)
            if !extendsBelowMinimum, dimming < 1 { applyDimming(1) }
            await refresh(force: true)
        } else {
            status = .silent
        }
    }

    /// Re-reads every control from the monitor (values change from the monitor's buttons or other apps).
    /// Skips features the user is editing and anything made stale by a picture-mode change.
    public func refresh(force: Bool = false) async {
        guard isReady, !isChangingMode else { return }
        let now = ContinuousClock.now
        if !force, let last = lastRefresh, now - last < refreshInterval { return }
        lastRefresh = now
        let modeAtStart = modeGeneration
        for feature in Feature.allCases where controls(feature) {
            guard writers[feature]?.isBusy != true else { continue }
            let editAtStart = editGeneration[feature, default: 0]
            guard let reading = try? await monitor.read(feature) else { continue }
            guard modeGeneration == modeAtStart,
                  editGeneration[feature, default: 0] == editAtStart,
                  writers[feature]?.isBusy != true
            else { continue }
            store(reading, for: feature)
        }
    }

    /// Software dimming only ever sits below the monitor's minimum. A brightness above 0 (set with the monitor's
    /// buttons, or another picture mode's own value) ends it, so the slider and the screen agree.
    private func store(_ reading: VCPReading, for feature: Feature) {
        readings[feature] = reading
        if feature == .brightness, reading.current > 0, dimming < 1 { applyDimming(1) }
    }

    // MARK: Edits

    /// Sets a slider-style feature. Safe to call on every slider tick: the UI updates at once and the
    /// monitor gets the newest value as fast as the bus allows, confirmed once the drag settles.
    public func set(_ feature: Feature, to value: Int) {
        guard controls(feature), feature != .pictureMode, isReady, !isChangingMode,
              let reading = readings[feature] else { return }
        let target: UInt16
        if feature == .mute {
            guard value == Int(MuteValue.muted) || value == Int(MuteValue.unmuted) else { return }
            target = UInt16(value)
        } else {
            target = UInt16(clamping: min(max(value, 0), Int(reading.maximum)))
        }
        let busy = writers[feature]?.isBusy == true
        guard target != reading.current || busy else { return }
        editGeneration[feature, default: 0] += 1
        readings[feature] = reading.with(current: target)
        writer(for: feature).submit(target)
    }

    public func toggleMute() {
        set(.mute, to: Int(isMuted ? MuteValue.unmuted : MuteValue.muted))
    }

    /// Switches picture mode. Slider values not yet sent are dropped (they belong to the old mode); then every
    /// control is re-read, because each mode keeps its own brightness and contrast.
    public func setPictureMode(_ mode: PictureMode) {
        guard controls(.pictureMode), isReady, !isChangingMode, profile.pictureModes.contains(mode) else { return }
        let previous = readings[.pictureMode]
        guard previous?.current != mode.value else { return }
        for writer in writers.values { writer.cancelPending() }
        modeGeneration += 1
        isChangingMode = true
        if let previous { readings[.pictureMode] = previous.with(current: mode.value) }
        let inFlight = Array(writers.values)
        modeTask = Task {
            // Let a write already on the bus finish in the mode it was meant for, and give the monitor time to
            // keep it before the mode changes.
            for writer in inFlight { await writer.waitUntilIdle() }
            if let lastWrite {
                let elapsed = ContinuousClock.now - lastWrite
                if elapsed < commitDelay { try? await Task.sleep(for: commitDelay - elapsed) }
            }
            do {
                try await monitor.setPictureMode(mode)
                note = nil
            } catch {
                note = "Picture mode didn't change: \(error)"
                readings[.pictureMode] = previous
            }
            isChangingMode = false
            await refresh(force: true)
            modeTask = nil
        }
    }

    /// Waits for every pending write, confirmation and mode change (for tests and self-checks).
    public func waitUntilIdle() async {
        while true {
            if let modeTask { await modeTask.value; continue }
            let busy = writers.values.filter(\.isBusy)
            if busy.isEmpty { return }
            for writer in busy { await writer.waitUntilIdle() }
        }
    }

    // MARK: Internals

    private func writer(for feature: Feature) -> LatestValueWriter<UInt16> {
        if let existing = writers[feature] { return existing }
        let monitor = self.monitor
        let writer = LatestValueWriter<UInt16>(
            write: { [weak self] value in
                try await monitor.writeFast(feature, value: value)
                self?.lastWrite = .now
            },
            settle: { [weak self] value in await self?.confirm(feature, expected: value) },
            onError: { [weak self] error in self?.note = "\(feature.displayName): \(error)" }
        )
        writers[feature] = writer
        return writer
    }

    private func confirm(_ feature: Feature, expected: UInt16) async {
        let modeAtStart = modeGeneration
        let editAtStart = editGeneration[feature, default: 0]
        let result: Result<VCPReading, any Error>
        do {
            result = .success(try await monitor.confirm(feature, expected: expected))
        } catch {
            result = .failure(error)
        }
        // A newer edit or a mode change makes this confirmation irrelevant.
        guard modeGeneration == modeAtStart, editGeneration[feature, default: 0] == editAtStart else { return }
        switch result {
        case let .success(reading):
            store(reading, for: feature)
            if note?.hasPrefix(feature.displayName) == true { note = nil }
        case let .failure(DDCError.readBackMismatch(_, _, actual)):
            if let reading = readings[feature] { store(reading.with(current: actual), for: feature) }
            note = "\(feature.displayName): the monitor kept \(actual) instead of \(expected)"
        case let .failure(error):
            note = "\(feature.displayName): \(error)"
        }
    }
}

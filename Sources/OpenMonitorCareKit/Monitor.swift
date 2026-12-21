import CoreGraphics
import DDC
import Foundation
import os

public enum MonitorCareError: Error, CustomStringConvertible, Sendable {
    case unsupportedFeature(Feature, model: String)
    case readOnly(Feature)
    case unknownPictureMode(String, available: [String])
    case outOfRange(Feature, value: Int, maximum: Int)
    case invalidValue(Feature, hint: String)
    case protectedCode(UInt8)

    public var description: String {
        switch self {
        case let .invalidValue(feature, hint):
            return "invalid value for \(feature.displayName): \(hint)"
        case let .unsupportedFeature(feature, model):
            return "\(feature.displayName) is not available on \(model)"
        case let .readOnly(feature):
            return "\(feature.displayName) is read-only"
        case let .unknownPictureMode(name, available):
            return "unknown picture mode '\(name)'; available: \(available.joined(separator: ", "))"
        case let .outOfRange(feature, value, maximum):
            return "\(feature.displayName) must be 0…\(maximum) (got \(value))"
        case let .protectedCode(code):
            return String(format: "VCP 0x%02X can switch inputs, power, lock the OSD or reset the monitor; pass --unsafe to write it", code)
        }
    }
}

/// A DDC/CI monitor of any brand with verified reads and writes. Known models get a written profile; any other
/// starts with the MCCS-standard controls and switches to what its capabilities string lists once that is read.
public final class Monitor: MonitorControlling {
    public let display: ExternalDisplay
    public let hasKnownProfile: Bool
    private let baseProfile: ModelProfile
    private let learnedProfile = OSAllocatedUnfairLock<ModelProfile?>(initialState: nil)

    public init(display: ExternalDisplay) {
        self.display = display
        let known = ModelProfiles.profile(forDisplayName: display.name)
        self.baseProfile = known ?? ModelProfiles.generic
        self.hasKnownProfile = known != nil
    }

    public var profile: ModelProfile { learnedProfile.withLock { $0 } ?? baseProfile }

    /// "GW2491P", "U2723QE (from its capabilities)" or "generic MCCS".
    public var profileDescription: String {
        if hasKnownProfile { return profile.model }
        if learnedProfile.withLock({ $0 }) != nil { return "\(profile.model) (from its capabilities)" }
        return "generic MCCS"
    }

    /// For a monitor without a written profile, reads its capabilities string (several I²C round trips, about
    /// a second) and uses what it lists. Once per `Monitor`; a monitor that won't send one keeps the generic set.
    public func loadProfileFromCapabilities() async {
        guard !hasKnownProfile, learnedProfile.withLock({ $0 }) == nil,
              let caps = try? await capabilities().parsed else { return }
        let derived = ModelProfiles.fromCapabilities(caps, displayName: name)
        guard !derived.features.isEmpty else { return }
        learnedProfile.withLock { $0 = derived }
    }

    public var name: String { display.name }
    public var identifier: String { display.identifier }
    public var isMain: Bool { display.isMain }
    public var displayID: CGDirectDisplayID? { display.displayID }
    var channel: DDCChannel { display.channel }

    /// VCP codes that can reroute input, cut power, lock the OSD, blank the picture or factory-reset.
    public static let protectedCodes: Set<UInt8> = [0x04, 0x05, 0x06, 0x08, 0x60, 0xCA, 0xD6, 0xF6]

    /// Delays between read-back attempts after a write. Mode changes can take the panel ~1 s.
    static let readBackSchedule: [Duration] = [.milliseconds(100), .milliseconds(250), .milliseconds(500), .milliseconds(1000), .milliseconds(1500)]

    // MARK: Liveness

    /// One attempt at VCP 0xDF. Returns the MCCS version ("2.2"), or nil if the display does not answer.
    /// A silent display costs one kernel timeout (~6 s), never a retry loop.
    public func ping() async -> String? {
        guard let reading = try? await channel.read(0xDF, attempts: 1) else { return nil }
        return "\(reading.current >> 8).\(reading.current & 0xFF)"
    }

    // MARK: Features

    public func read(_ feature: Feature) async throws -> VCPReading {
        try requireSupport(feature)
        return try await channel.read(feature.vcpCode)
    }

    /// Sets a feature from an absolute or relative value, then reads it back.
    @discardableResult
    public func set(_ feature: Feature, to spec: ValueSpec) async throws -> (previous: VCPReading, current: VCPReading) {
        try requireSupport(feature)
        guard feature.isWritable else { throw MonitorCareError.readOnly(feature) }
        guard feature != .pictureMode else { throw MonitorCareError.invalidValue(feature, hint: "set picture modes by name") }

        let now = try await channel.read(feature.vcpCode)
        let maximum = Int(now.maximum)
        let target: Int
        if feature == .mute {
            guard case let .absolute(v) = spec, v == Int(MuteValue.muted) || v == Int(MuteValue.unmuted) else {
                throw MonitorCareError.invalidValue(feature, hint: "use 1 (muted) or 2 (unmuted)")
            }
            target = v
        } else {
            if case let .absolute(v) = spec, v > maximum { throw MonitorCareError.outOfRange(feature, value: v, maximum: maximum) }
            target = spec.resolve(current: Int(now.current), maximum: maximum)
        }
        if target == Int(now.current) { return (now, now) }
        return (now, try await writeVerified(feature.vcpCode, value: UInt16(target)))
    }

    /// Write without a pre-read or read-back, for slider drags where only the last value matters.
    /// Pair with `confirm(_:expected:)` once the value settles.
    public func writeFast(_ feature: Feature, value: UInt16) async throws {
        try requireSupport(feature)
        guard feature.isWritable else { throw MonitorCareError.readOnly(feature) }
        try await channel.write(feature.vcpCode, value: value)
    }

    /// Polls until the monitor reports `expected`, or throws `readBackMismatch` with what it reports instead.
    public func confirm(_ feature: Feature, expected: UInt16) async throws -> VCPReading {
        try requireSupport(feature)
        return try await pollReadBack(feature.vcpCode, expected: expected)
    }

    public func pictureMode() async throws -> (raw: UInt16, mode: PictureMode?) {
        let reading = try await read(.pictureMode)
        return (reading.current, profile.mode(value: reading.current))
    }

    @discardableResult
    public func setPictureMode(named name: String) async throws -> PictureMode {
        try requireSupport(.pictureMode)
        guard let mode = profile.mode(named: name) else {
            throw MonitorCareError.unknownPictureMode(name, available: profile.pictureModes.map(\.name))
        }
        try await setPictureMode(mode)
        return mode
    }

    public func setPictureMode(_ mode: PictureMode) async throws {
        try requireSupport(.pictureMode)
        let now = try await channel.read(Feature.pictureMode.vcpCode)
        if now.current == mode.value { return }
        _ = try await writeVerified(Feature.pictureMode.vcpCode, value: mode.value)
    }

    // MARK: Raw access

    public func readRaw(_ code: UInt8) async throws -> VCPReading {
        try await channel.read(code)
    }

    /// Raw write with read-back. Protected codes need `allowUnsafe`.
    public func writeRaw(_ code: UInt8, value: UInt16, allowUnsafe: Bool) async throws -> VCPReading {
        if Self.protectedCodes.contains(code), !allowUnsafe { throw MonitorCareError.protectedCode(code) }
        return try await writeVerified(code, value: value)
    }

    /// Some panels answer codes they don't implement with a well-formed reply that repeats the previous reply's
    /// values (the GW2491P does this for 0xE1 and 0xE2, even though it lists 0xE1 in its capabilities).
    /// Reads `code` after two different primer reads; if it mirrors each primer, it is an echo. ~0.5 s.
    public func isStaleEcho(_ code: UInt8) async -> Bool {
        let primers: (UInt8, UInt8) = (0xDF, 0x10)
        guard code != primers.0, code != primers.1,
              let a = try? await channel.read(primers.0, attempts: 2),
              let ra = try? await channel.read(code, attempts: 2),
              let b = try? await channel.read(primers.1, attempts: 2),
              let rb = try? await channel.read(code, attempts: 2)
        else { return false }
        return Self.looksLikeEcho(primers: (a, b), reads: (ra, rb))
    }

    static func looksLikeEcho(primers: (VCPReading, VCPReading), reads: (VCPReading, VCPReading)) -> Bool {
        func same(_ x: VCPReading, _ y: VCPReading) -> Bool {
            x.type == y.type && x.maximum == y.maximum && x.current == y.current
        }
        // Identical primers can't tell an echo from a real value.
        guard !same(primers.0, primers.1) else { return false }
        return same(reads.0, primers.0) && same(reads.1, primers.1)
    }

    public func capabilities() async throws -> (raw: String, parsed: MCCSCapabilities?) {
        let raw = try await channel.capabilitiesString()
        return (raw, MCCSCapabilities.parse(raw))
    }

    // MARK: Internals

    private func requireSupport(_ feature: Feature) throws {
        guard profile.supports(feature) else { throw MonitorCareError.unsupportedFeature(feature, model: profile.model) }
    }

    /// Write, then poll until the display reports the new value. Panels may ACK a value and apply another
    /// (seen with unsupported picture modes), so success means "read back equals written".
    private func writeVerified(_ code: UInt8, value: UInt16) async throws -> VCPReading {
        try await channel.write(code, value: value)
        return try await pollReadBack(code, expected: value)
    }

    private func pollReadBack(_ code: UInt8, expected value: UInt16) async throws -> VCPReading {
        var last: VCPReading?
        for delay in Self.readBackSchedule {
            try await Task.sleep(for: delay)
            guard let reading = try? await channel.read(code, attempts: 2) else { continue }
            last = reading
            if reading.current == value { return reading }
        }
        if let last { throw DDCError.readBackMismatch(code: code, expected: value, actual: last.current) }
        throw DDCError.noReply(code: code)
    }
}

import CoreGraphics
import DDC
import Foundation

/// What the app and controllers need from a monitor. `Monitor` talks to hardware; tests use a fake.
public protocol MonitorControlling: Sendable {
    var name: String { get }
    var identifier: String { get }
    var isMain: Bool { get }
    var profile: ModelProfile { get }
    /// The macOS display this monitor is, for software dimming. Nil when it couldn't be matched.
    var displayID: CGDirectDisplayID? { get }

    /// One liveness check. MCCS version string, or nil when the display doesn't answer DDC/CI.
    func ping() async -> String?
    /// For a monitor without a written profile: learn its controls from its capabilities string.
    func loadProfileFromCapabilities() async
    func read(_ feature: Feature) async throws -> VCPReading
    /// Write with no pre-read and no read-back.
    func writeFast(_ feature: Feature, value: UInt16) async throws
    /// Poll until the monitor reports `expected`; throws `DDCError.readBackMismatch` otherwise.
    func confirm(_ feature: Feature, expected: UInt16) async throws -> VCPReading
    /// Verified picture-mode change.
    func setPictureMode(_ mode: PictureMode) async throws
}

extension MonitorControlling {
    public func loadProfileFromCapabilities() async {}
}

extension VCPReading {
    /// The same reading with a different current value (used for optimistic UI updates).
    public func with(current: UInt16) -> VCPReading {
        VCPReading(code: code, isSupported: isSupported, type: type, maximum: maximum, current: current)
    }
}

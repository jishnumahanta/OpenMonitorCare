import CoreGraphics

/// Darkens a display's picture in software, below what its backlight can do (or instead of it, for a monitor
/// that doesn't take DDC/CI). One object for the app's lifetime: it keeps each monitor's dimming level, and the
/// implementation keeps each display's undimmed state, across rediscoveries.
///
/// A level is a factor on the picture: 1 is no dimming, `DisplayController.dimmingFloor` the darkest allowed.
@MainActor
public protocol SoftwareDimming: AnyObject {
    /// The remembered level for a monitor (by `MonitorControlling.identifier`), 1 if never dimmed.
    func dimming(for identifier: String) -> Double
    /// Applies and remembers a level.
    func setDimming(_ level: Double, for identifier: String, displayID: CGDirectDisplayID)
}

/// Keeps levels in memory and never touches the screen: for tests and headless runs.
@MainActor
public final class InMemoryDimmer: SoftwareDimming {
    public private(set) var applied: [CGDirectDisplayID: Double] = [:]
    private var levels: [String: Double]

    public init(levels: [String: Double] = [:]) {
        self.levels = levels
    }

    public func dimming(for identifier: String) -> Double { levels[identifier] ?? 1 }

    public func setDimming(_ level: Double, for identifier: String, displayID: CGDirectDisplayID) {
        levels[identifier] = level
        applied[displayID] = level
    }
}

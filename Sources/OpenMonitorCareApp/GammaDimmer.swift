import AppKit
import CoreGraphics
import OpenMonitorCareKit

/// Software dimming the way MonitorControl does it: the display's own gamma table, scaled toward black. It
/// darkens the picture, not the backlight. macOS puts the tables back when the app quits or crashes (checked:
/// a table set by a process reads back unchanged after that process exits), so a quit always undoes it.
@MainActor
final class GammaDimmer: SoftwareDimming {
    static let shared = GammaDimmer()

    private struct Table {
        var red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue]

        func scaled(by factor: CGGammaValue) -> Table {
            Table(red: red.map { $0 * factor }, green: green.map { $0 * factor }, blue: blue.map { $0 * factor })
        }
    }

    /// Each display's table from before this app first dimmed it, captured once for the app's lifetime. Display
    /// changes and wakes rebuild every controller; capturing again then could pick up an already-dimmed table.
    private var baselines: [CGDirectDisplayID: Table] = [:]
    private let defaults: UserDefaults
    /// MonitorControl's "gamma activity enforcer": a 1×1, nearly transparent window moved to the dimmed display
    /// and changed after each gamma write, so the display redraws and shows the new table at once.
    private var nudgeWindow: NSWindow?
    private var nudgeToggle = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func dimming(for identifier: String) -> Double {
        guard defaults.object(forKey: key(identifier)) != nil else { return 1 }
        return min(max(defaults.double(forKey: key(identifier)), DisplayController.dimmingFloor), 1)
    }

    func setDimming(_ level: Double, for identifier: String, displayID: CGDirectDisplayID) {
        let level = min(max(level, DisplayController.dimmingFloor), 1)
        if level < 1 {
            defaults.set(level, forKey: key(identifier))
        } else {
            defaults.removeObject(forKey: key(identifier))
            // Never dimmed here: leave the display's table alone.
            guard baselines[displayID] != nil else { return }
        }
        guard let baseline = baseline(for: displayID) else {
            log.error("no gamma table for display \(displayID, privacy: .public)")
            return
        }
        moveNudgeWindow(to: displayID)
        let table = baseline.scaled(by: CGGammaValue(level))
        let result = CGSetDisplayTransferByTable(displayID, UInt32(table.red.count), table.red, table.green, table.blue)
        if result != .success {
            log.error("gamma write failed on display \(displayID, privacy: .public): \(result.rawValue, privacy: .public)")
        }
        toggleNudgeWindow()
    }

    /// Puts back the tables of the displays dimmed here, and only those (another app may be using the others).
    func restoreAll() {
        for (displayID, table) in baselines {
            CGSetDisplayTransferByTable(displayID, UInt32(table.red.count), table.red, table.green, table.blue)
        }
    }

    private func key(_ identifier: String) -> String { "softwareDimming.\(identifier)" }

    private func baseline(for displayID: CGDirectDisplayID) -> Table? {
        if let table = baselines[displayID] { return table }
        let capacity = max(Int(CGDisplayGammaTableCapacity(displayID)), 2)
        var red = [CGGammaValue](repeating: 0, count: capacity), green = red, blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(displayID, UInt32(capacity), &red, &green, &blue, &count) == .success,
              count > 1 else { return nil }
        let table = Table(red: Array(red.prefix(Int(count))), green: Array(green.prefix(Int(count))),
                          blue: Array(blue.prefix(Int(count))))
        baselines[displayID] = table
        return table
    }

    private func moveNudgeWindow(to displayID: CGDirectDisplayID) {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == displayID })
        else { return }
        let window = nudgeWindow ?? makeNudgeWindow()
        window.setFrame(NSRect(x: screen.frame.minX, y: screen.frame.minY, width: 1, height: 1), display: false)
        window.orderFrontRegardless()
    }

    private func toggleNudgeWindow() {
        nudgeToggle.toggle()
        nudgeWindow?.alphaValue = nudgeToggle ? 0.02 : 0.01
    }

    private func makeNudgeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.hasShadow = false
        window.backgroundColor = .black
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.sharingType = .none
        nudgeWindow = window
        return window
    }
}

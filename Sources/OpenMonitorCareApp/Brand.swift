import AppKit
import SwiftUI

/// OpenMonitorCare's look: "Sunrise amber", warm like a screen with Low Blue Light on. The logo, "Sunrise screen",
/// is a white screen with a half sun rising from its lower edge; `scripts/make-icon.swift` draws the app icon.
enum Brand {
    static let name = "OpenMonitorCare"
    /// #F2701E: selected picture modes, switches that are on, links in Settings.
    static let accent = Color(.sRGB, red: 0xF2 / 255, green: 0x70 / 255, blue: 0x1E / 255)
    /// #FFC24B, the top of the icon's gradient.
    static let glow = Color(.sRGB, red: 0xFF / 255, green: 0xC2 / 255, blue: 0x4B / 255)

    static let repository = URL(string: "https://github.com/jishnumahanta/OpenMonitorCare")!
    static let newIssue = URL(string: "https://github.com/jishnumahanta/OpenMonitorCare/issues/new/choose")!
    static let releases = URL(string: "https://github.com/jishnumahanta/OpenMonitorCare/releases")!

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    /// The menu-bar glyph: the logo's screen in outline with its sun and horizon, as a template image so macOS
    /// tints it for the menu bar's appearance.
    static let menuBarImage: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: true) { _ in
            NSColor.black.set()
            let screen = NSBezierPath(roundedRect: NSRect(x: 1.25, y: 1.25, width: 15.5, height: 10.5), xRadius: 2.6, yRadius: 2.6)
            screen.lineWidth = 1.5
            screen.stroke()
            // A half sun above a horizon line.
            let sun = NSBezierPath()
            sun.move(to: NSPoint(x: 6, y: 8.2))
            sun.appendArc(withCenter: NSPoint(x: 9, y: 8.2), radius: 3, startAngle: 180, endAngle: 0, clockwise: false)
            sun.close()
            sun.fill()
            NSBezierPath(roundedRect: NSRect(x: 4.6, y: 8.9, width: 8.8, height: 1.2), xRadius: 0.6, yRadius: 0.6).fill()
            NSBezierPath(roundedRect: NSRect(x: 5.25, y: 13.75, width: 7.5, height: 1.5), xRadius: 0.75, yRadius: 0.75).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = name
        return image
    }()
}

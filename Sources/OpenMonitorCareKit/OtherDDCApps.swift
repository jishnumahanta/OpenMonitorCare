import AppKit

/// Other apps that send DDC/CI commands. They share the monitor's bus with us, so values can jump
/// or reads can fail while they run.
public enum OtherDDCApps {
    public static let openMonitorCareBundleID = "io.github.jishnumahanta.OpenMonitorCare"

    public static let known: [String: String] = [
        "app.monitorcontrol.MonitorControl": "MonitorControl",
        "pro.betterdisplay.BetterDisplay": "BetterDisplay",
        "fyi.lunar.Lunar": "Lunar",
        "com.benq.EyeCareU": "Eye-CareU",
        openMonitorCareBundleID: "OpenMonitorCare",
    ]

    /// Names of the known DDC apps that are running, excluding the calling app itself.
    public static func running(excluding ownBundleID: String? = Bundle.main.bundleIdentifier) -> [String] {
        known.compactMap { id, name in
            guard id != ownBundleID else { return nil }
            return NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty ? nil : name
        }.sorted()
    }
}

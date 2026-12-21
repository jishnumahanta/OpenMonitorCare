import AppKit
import Combine
import DDC
import OpenMonitorCareKit
import os
import ServiceManagement

let log = Logger(subsystem: OtherDDCApps.openMonitorCareBundleID, category: "app")

/// App-wide state: which displays exist, settings, hotkeys, login item.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var displays: [DisplayController] = []
    @Published private(set) var isDiscovering = false
    @Published private(set) var otherDDCApps: [String] = []

    /// Displays whose brightness moves together, by identifier (EDID vendor, product and serial, so a monitor
    /// keeps its setting across reconnects).
    @Published private(set) var syncedIDs: Set<String> {
        didSet { UserDefaults.standard.set(Array(syncedIDs).sorted(), forKey: "syncedDisplays") }
    }
    /// The lower half of a DDC monitor's brightness slider continues into software dimming.
    @Published var dimBelowMinimum: Bool {
        didSet {
            UserDefaults.standard.set(dimBelowMinimum, forKey: "dimBelowMinimum")
            for display in displays { display.extendsBelowMinimum = dimBelowMinimum }
        }
    }
    @Published var hotkeysEnabled: Bool {
        didSet {
            UserDefaults.standard.set(hotkeysEnabled, forKey: "hotkeysEnabled")
            applyHotkeys()
        }
    }
    @Published private(set) var hotkeyProblem: String?
    @Published private(set) var launchAtLogin = false
    @Published private(set) var loginItemProblem: String?

    /// Software dimming for every display. Headless runs swap in one that never touches the screen.
    var dimmer: any SoftwareDimming = GammaDimmer.shared

    private var discoveryGeneration = 0
    private var rediscoverTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    static let brightnessStep = 10   // percent per hotkey press

    init() {
        let defaults = UserDefaults.standard
        syncedIDs = Set(defaults.stringArray(forKey: "syncedDisplays") ?? [])
        dimBelowMinimum = defaults.object(forKey: "dimBelowMinimum") as? Bool ?? true
        hotkeysEnabled = UserDefaults.standard.bool(forKey: "hotkeysEnabled")
    }

    /// The login-item API needs a real .app bundle.
    var canLaunchAtLogin: Bool { Bundle.main.bundleURL.pathExtension == "app" }
    var readyDisplays: [DisplayController] { displays.filter(\.isReady) }
    /// Every display with a brightness slider (DDC, software dimming, or both): what linking and shortcuts drive.
    var brightnessDisplays: [DisplayController] { displays.filter(\.hasBrightnessControl) }

    /// MonitorControl resets gamma tables it didn't set, which undoes OpenMonitorCare's dimming.
    var dimmingConflict: String? {
        guard otherDDCApps.contains("MonitorControl"), displays.contains(where: { $0.dimming < 1 }) else { return nil }
        return "MonitorControl is running and may undo this dimming. If it doesn't stick, quit MonitorControl."
    }

    // MARK: Lifecycle

    func start() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppModel.shared.scheduleRediscovery(after: .seconds(1), reason: "display configuration changed") }
        })
        // DDC isn't ready the instant a Mac wakes; give the displays a moment.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppModel.shared.scheduleRediscovery(after: .seconds(3), reason: "wake") }
        })
        applyHotkeys()
        updateLoginItemStatus()
        Task { await discover() }
    }

    /// Finds external displays and checks each one in parallel. Discovery reads EDIDs, so it runs off the main
    /// actor; a display that doesn't answer costs ~6 s on its own queue and never blocks the UI.
    func discover() async {
        discoveryGeneration += 1
        let generation = discoveryGeneration
        isDiscovering = true
        let found = await Task.detached(priority: .userInitiated) { DisplayDiscovery.externalDisplays() }.value
        // A newer discovery (another hot-plug) supersedes this one; its service handles may already be stale.
        guard generation == discoveryGeneration else { return }
        let controllers = found.map { DisplayController(monitor: Monitor(display: $0), dimmer: dimmer) }
        for controller in controllers { controller.extendsBelowMinimum = dimBelowMinimum }
        // Before the ~6 s check of a display without DDC/CI, so it is dim again right away after a wake.
        for controller in controllers { controller.applyRememberedDimming() }
        displays = controllers
        isDiscovering = false
        log.notice("discovered \(controllers.count, privacy: .public) external display(s)")
        await withTaskGroup(of: Void.self) { group in
            for controller in controllers {
                group.addTask { await controller.probe() }
            }
        }
        for controller in controllers {
            log.notice("\(controller.name, privacy: .public): \(String(describing: controller.status), privacy: .public)")
        }
    }

    func scheduleRediscovery(after delay: Duration, reason: String) {
        log.notice("rediscovering displays: \(reason, privacy: .public)")
        rediscoverTask?.cancel()
        rediscoverTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await discover()
        }
    }

    /// The panel opened: pick up changes made with the monitor's buttons or by other apps.
    func panelOpened() {
        log.notice("panel opened")
        otherDDCApps = OtherDDCApps.running()
        updateLoginItemStatus()
        for display in displays where display.isReady {
            Task { await display.refresh() }
        }
    }

    func recheck(_ display: DisplayController) {
        Task { await display.probe() }
    }

    // MARK: Brightness across displays

    func isSynced(_ display: DisplayController) -> Bool { syncedIDs.contains(display.id) }

    func setSynced(_ display: DisplayController, _ on: Bool) {
        if on { syncedIDs.insert(display.id) } else { syncedIDs.remove(display.id) }
    }

    /// Synced displays that are here now and have a brightness slider. Syncing needs at least two.
    var syncedDisplays: [DisplayController] { brightnessDisplays.filter(isSynced) }

    var allSynced: Bool {
        get { brightnessDisplays.count > 1 && brightnessDisplays.allSatisfy(isSynced) }
        set { for display in brightnessDisplays { setSynced(display, newValue) } }
    }

    /// Brightness from one display's slider (0–1). If that display is synced, the other synced displays move to
    /// the same slider position.
    func setBrightness(_ level: Double, on source: DisplayController) {
        source.setBrightnessLevel(level)
        guard isSynced(source) else { return }
        for other in syncedDisplays where other !== source {
            other.setBrightnessLevel(level)
        }
    }

    func openSettings(_ tab: SettingsWindowController.Tab = .general) {
        SettingsWindowController.shared.show(tab)
    }

    /// Hotkey: every display's brightness slider moves by `percent` of its length, into software dimming at the
    /// bottom, like the brightness keys.
    func adjustBrightness(byPercent percent: Int) {
        for display in brightnessDisplays {
            guard let level = display.brightnessLevel else { continue }
            display.setBrightnessLevel(level + Double(percent) / 100)
        }
    }

    // MARK: Hotkeys

    private func applyHotkeys() {
        HotKeys.shared.unregisterAll()
        hotkeyProblem = nil
        guard hotkeysEnabled else { return }
        hotkeyProblem = HotKeys.shared.register([
            HotKeys.Binding(key: .up) { AppModel.shared.adjustBrightness(byPercent: AppModel.brightnessStep) },
            HotKeys.Binding(key: .down) { AppModel.shared.adjustBrightness(byPercent: -AppModel.brightnessStep) },
        ])
    }

    // MARK: Login item

    func setLaunchAtLogin(_ enabled: Bool) {
        loginItemProblem = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginItemProblem = error.localizedDescription
        }
        updateLoginItemStatus()
    }

    private func updateLoginItemStatus() {
        guard canLaunchAtLogin else { return }
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        if status == .requiresApproval {
            loginItemProblem = "Allow OpenMonitorCare in System Settings › General › Login Items."
        }
    }
}

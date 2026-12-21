import AppKit
import Sparkle

/// In-app updates with Sparkle's standard prompt ("A new version of OpenMonitorCare is available!", release notes,
/// Skip This Version / Remind Me Later / Install Update). Each download is checked against the EdDSA public key in
/// Info.plist before it is installed. The feed is `appcast.xml` on the latest GitHub release.
///
/// A menu-bar app has no Dock icon to bounce, so scheduled checks use Sparkle's gentle reminders: the prompt opens
/// behind other windows, and the panel shows "Update available" until it has been seen.
@MainActor
final class Updater: NSObject, ObservableObject {
    static let shared = Updater()

    @Published private(set) var availableVersion: String?
    private var controller: SPUStandardUpdaterController?

    /// Sparkle needs the bundle's feed URL and key; the bare binary in `.build` and headless runs have neither.
    var isAvailable: Bool { controller != nil }

    func start() {
        guard controller == nil,
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil,
              Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
    }

    /// User-initiated: always shows a result (an update, "You're up to date", or an error).
    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }

    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyChecksForUpdates = newValue
        }
    }

    var lastCheck: Date? { controller?.updater.lastUpdateCheckDate }
}

extension Updater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        guard !state.userInitiated else { return }
        availableVersion = update.displayVersionString
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        availableVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}

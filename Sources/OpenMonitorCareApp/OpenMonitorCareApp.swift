import AppKit
import SwiftUI

@main
struct Entry {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if let first = args.first, Headless.commands.contains(first) {
            Headless.run(args)
        } else {
            OpenMonitorCareApp.main()
        }
    }
}

struct OpenMonitorCareApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model)
                .tint(Brand.accent)
                .onAppear { model.panelOpened() }
                // onAppear isn't guaranteed on every open of a menu-bar window; the panel becoming key is.
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                    model.panelOpened()
                }
        } label: {
            Image(nsImage: Brand.menuBarImage)
                .accessibilityLabel(Brand.name)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // A bundled build sets LSUIElement; this covers running the bare binary from .build.
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
        Updater.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // macOS restores the tables on exit too; this makes it immediate and limited to the displays dimmed here.
        GammaDimmer.shared.restoreAll()
    }
}

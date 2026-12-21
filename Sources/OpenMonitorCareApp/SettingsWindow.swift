import AppKit
import OpenMonitorCareKit
import SwiftUI

/// The Settings window: General, Displays and About as toolbar tabs, like the system's own settings windows.
/// An AppKit window rather than SwiftUI's `Settings` scene, which a menu-bar-only app can't open reliably.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    enum Tab: Int { case general, displays, about }

    private var window: NSWindow?
    private var tabs: NSTabViewController?

    func show(_ tab: Tab = .general) {
        if window == nil { makeWindow() }
        tabs?.selectedTabViewItemIndex = tab.rawValue
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() {
        let model = AppModel.shared
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(item("General", "gearshape", GeneralSettings(model: model, updater: .shared)))
        tabs.addTabViewItem(item("Displays", "display.2", DisplaySettings(model: model)))
        tabs.addTabViewItem(item("About", "info.circle", AboutSettings(updater: .shared)))

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.tabs = tabs
        self.window = window
    }

    private func item(_ label: String, _ symbol: String, _ view: some View) -> NSTabViewItem {
        let host = NSHostingController(rootView: view.tint(Brand.accent))
        host.sizingOptions = [.preferredContentSize]
        let item = NSTabViewItem(viewController: host)
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        return item
    }
}

// MARK: - General

struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: Updater

    var body: some View {
        Form {
            Section {
                if model.canLaunchAtLogin {
                    Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                    if let problem = model.loginItemProblem {
                        Caption(problem)
                    }
                }
            }
            Section("Brightness") {
                Toggle("Dim below the monitor's minimum", isOn: $model.dimBelowMinimum)
                Caption("The lower half of a brightness slider holds the monitor at its lowest backlight and darkens the "
                    + "picture further in software, down to 15 %. Monitors without DDC/CI are always dimmed this way.")
                Toggle("Brightness shortcuts  \(HotKeys.modifierSymbols)↑  \(HotKeys.modifierSymbols)↓", isOn: $model.hotkeysEnabled)
                Caption("Move every monitor's brightness by 10 %. No Accessibility permission needed.")
                if let problem = model.hotkeyProblem {
                    Caption(problem)
                }
            }
            Section("Updates") {
                if updater.isAvailable {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { updater.automaticallyChecks }, set: { updater.automaticallyChecks = $0 }))
                    HStack {
                        Caption(updater.lastCheck.map { "Last checked \($0.formatted(.relative(presentation: .named)))." }
                            ?? "Not checked yet.")
                        Spacer()
                        Button("Check Now") { updater.checkForUpdates() }
                    }
                } else {
                    Caption("Updates are available in the app downloaded from GitHub Releases.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Displays

struct DisplaySettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                if model.displays.isEmpty {
                    Caption(model.isDiscovering ? "Looking for displays…" : "No external displays found.")
                }
                ForEach(model.displays) { display in
                    DisplayRow(display: display, model: model)
                }
            } header: {
                Text("External displays")
            } footer: {
                HStack {
                    Caption("Displays with Sync on move together: dragging one's brightness slider sets the others to "
                        + "the same position.")
                    Spacer()
                    Button("Find Displays Again") { Task { await model.discover() } }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct DisplayRow: View {
    @ObservedObject var display: DisplayController
    @ObservedObject var model: AppModel

    var body: some View {
        LabeledContent {
            if display.hasBrightnessControl {
                HStack(spacing: 8) {
                    Text("Sync").foregroundStyle(.secondary)
                    Toggle("Sync brightness", isOn: Binding(get: { model.isSynced(display) },
                                                            set: { model.setSynced(display, $0) }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                .help("Move this display's brightness together with the other synced displays")
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(display.name + (display.isMain ? "  (main)" : ""))
                Text(summary).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var summary: String {
        switch display.status {
        case .checking:
            return "Checking DDC/CI…"
        case .silent:
            return display.canDimInSoftware
                ? "No DDC/CI through this connection: dimming only."
                : "No DDC/CI through this connection, and not matched to a macOS display."
        case let .ready(version):
            let names = Feature.allCases.filter { display.controls($0) }.map(\.displayName)
            let source = display.profile.model == ModelProfiles.generic.model ? "Standard MCCS" : display.profile.model
            return "DDC/CI \(version) · \(source): " + ListFormatter.localizedString(byJoining: names)
        }
    }
}

// MARK: - About

struct AboutSettings: View {
    @ObservedObject var updater: Updater

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text(Brand.name).font(.title2.weight(.semibold))
            Text("Version \(Brand.version) (\(Brand.build))").foregroundStyle(.secondary)
            Text("Brightness, picture modes and eye care for external monitors, for every brand that speaks DDC/CI.")
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Link("GitHub", destination: Brand.repository)
                Text("·").foregroundStyle(.tertiary)
                Link("Report an Issue", destination: Brand.newIssue)
                if updater.isAvailable {
                    Text("·").foregroundStyle(.tertiary)
                    Button("Check for Updates…") { updater.checkForUpdates() }
                        .buttonStyle(.link)
                }
            }
            .padding(.top, 4)
            Text("Free and open source under the MIT License. Not affiliated with BenQ.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
        }
        .padding(24)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

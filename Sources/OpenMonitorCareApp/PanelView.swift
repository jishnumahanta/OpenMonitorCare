import AppKit
import OpenMonitorCareKit
import SwiftUI

let silentHint = "Turn on DDC/CI in the monitor's menu, or connect it without a hub or adapter."
let dimmingOnlyHint = "This monitor takes no DDC/CI commands through its connection, so OpenMonitorCare darkens the picture instead; the backlight stays as it is. Picture modes and Low Blue Light need DDC/CI: turn it on in the monitor's menu, or connect it without a hub or adapter."

/// The menu-bar panel in Control Center's visual language: light platters, knobbed capsule sliders with no
/// numbers, picture modes as round one-click buttons. Monitors that answer come first; one without DDC/CI gets
/// a brightness slider that dims in software, or a single quiet row if it can't be dimmed either.
struct PanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater = Updater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if model.displays.isEmpty, !model.isDiscovering {
                EmptyCard()
            }
            ForEach(orderedDisplays) { display in
                DisplayCard(display: display, model: model)
            }
            problems
        }
        .padding(12)
        .frame(width: 300)
    }

    /// Working monitors first, then ones still being checked, then silent ones; otherwise the discovery order.
    private var orderedDisplays: [DisplayController] {
        func rank(_ d: DisplayController) -> Int {
            switch d.status {
            case .ready: 0
            case .checking: 1
            case .silent: 2
            }
        }
        return model.displays.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Displays").font(.system(size: 13, weight: .semibold))
            Spacer()
            if model.isDiscovering {
                ProgressView().controlSize(.small)
            }
            SettingsMenu(model: model)
        }
        .padding(.horizontal, 4)
    }

    /// Only shown when something needs attention.
    @ViewBuilder private var problems: some View {
        if let version = updater.availableVersion {
            UpdateRow(version: version) { updater.checkForUpdates() }
        }
        if let conflict = model.dimmingConflict {
            Footnote(conflict)
        }
        if let problem = model.hotkeyProblem {
            Footnote(problem)
        }
        if let problem = model.loginItemProblem {
            Footnote(problem)
        }
    }
}

// MARK: - Cards

struct DisplayCard: View {
    @ObservedObject var display: DisplayController
    let model: AppModel
    @AppStorage("showMoreControls") private var showMore = false
    @State private var showHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            title
            if showHint, display.status == .silent {
                Text(display.canDimInSoftware ? dimmingOnlyHint : silentHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            if display.hasBrightnessControl {
                controls
            }
            if let note = display.note {
                Footnote(note)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, display.hasBrightnessControl ? 12 : 10)
        .background(Platter())
    }

    private var title: some View {
        HStack(spacing: 6) {
            Text(display.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(display.hasBrightnessControl ? .primary : .secondary)
                .lineLimit(1)
            if model.isSynced(display), model.syncedDisplays.count > 1, display.hasBrightnessControl {
                Image(systemName: "link")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .help("Brightness synced with other displays")
                    .accessibilityLabel("Brightness synced")
            }
            if display.isMain {
                Text("Main")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
            Spacer(minLength: 4)
            switch display.status {
            case .checking:
                ProgressView().controlSize(.mini)
            case .silent:
                Text(display.canDimInSoftware ? "Dimming only" : "Not responding").font(.caption).foregroundStyle(.secondary)
                IconButton(symbol: showHint ? "info.circle.fill" : "info.circle",
                           label: display.canDimInSoftware ? "Why only dimming?" : "Why isn't it responding?") {
                    withAnimation(.easeInOut(duration: 0.15)) { showHint.toggle() }
                }
                IconButton(symbol: "arrow.clockwise", label: "Try DDC/CI again") { model.recheck(display) }
            case .ready:
                if display.isChangingMode {
                    ProgressView().controlSize(.mini)
                }
            }
        }
    }

    @ViewBuilder private var controls: some View {
        let busy = display.isChangingMode
        LevelSlider(symbol: display.dimming < 1 ? "sun.min.fill" : "sun.max.fill", label: "Brightness",
                    fraction: display.brightnessLevel ?? 0, valueText: brightnessText, disabled: busy) {
            model.setBrightness($0, on: display)
        }
        if display.isReady {
            ddcControls(busy: busy)
        }
    }

    /// Tooltip and VoiceOver text for the brightness slider.
    private var brightnessText: String {
        let picture = "picture at \(Int((display.dimming * 100).rounded())) %"
        guard display.isReady else { return picture }
        if display.dimming < 1 { return "below the monitor's minimum, \(picture)" }
        return display.value(.brightness).map { "\($0)" } ?? "unknown"
    }

    @ViewBuilder private func ddcControls(busy: Bool) -> some View {
        if display.controls(.pictureMode), !display.profile.pictureModes.isEmpty {
            ModeGrid(display: display)
        }
        if display.controls(.lowBlueLight), let maximum = display.maximum(.lowBlueLight), (1...10).contains(maximum) {
            FeatureSlider(symbol: "moon.fill", label: "Low Blue Light", display: display, feature: .lowBlueLight, disabled: busy,
                        valueText: { $0 == 0 ? "Off" : "\($0)" }) {
                display.set(.lowBlueLight, to: $0)
            }
        }
        if display.controls(.contrast) || display.controls(.volume) {
            DisclosureRow(title: "Contrast & Sound", isExpanded: $showMore)
            if showMore {
                if display.controls(.contrast) {
                    FeatureSlider(symbol: "circle.lefthalf.filled", label: "Contrast", display: display, feature: .contrast,
                                disabled: busy) { display.set(.contrast, to: $0) }
                }
                if display.controls(.volume) {
                    HStack(spacing: 8) {
                        FeatureSlider(symbol: display.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: "Volume",
                                    display: display, feature: .volume, disabled: busy || display.isMuted) {
                            display.set(.volume, to: $0)
                        }
                        if display.controls(.mute) {
                            CircleToggle(symbol: display.isMuted ? "speaker.slash.fill" : "speaker.fill",
                                         isOn: display.isMuted, label: display.isMuted ? "Unmute" : "Mute") {
                                display.toggleMute()
                            }
                        }
                    }
                }
            }
        }
    }
}

struct EmptyCard: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "display").font(.system(size: 22)).foregroundStyle(.secondary)
            Text("No External Displays").font(.callout.weight(.medium))
            Text("Connect a monitor that supports DDC/CI.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .background(Platter())
    }
}

// MARK: - Controls

/// Control Center's slider: a capsule track, a white fill that ends in a round white knob, and the icon at the
/// start. No number: the value is in the tooltip and VoiceOver, the way macOS shows brightness and volume.
struct LevelSlider: View {
    let symbol: String
    let label: String
    /// Knob position, 0–1.
    let fraction: Double
    let valueText: String
    /// VoiceOver increments per full range.
    var steps = 20
    var height: CGFloat = 24
    var disabled = false
    let onChange: (Double) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let fraction = min(max(self.fraction, 0), 1)
        GeometryReader { geo in
            let knob = height
            let travel = max(geo.size.width - knob, 1)
            let offset = travel * CGFloat(fraction)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track(scheme))
                Capsule().fill(Color.white).frame(width: offset + knob)
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.28), radius: 1.5, y: 0.5)
                    .frame(width: knob, height: knob)
                    .offset(x: offset)
                Image(systemName: symbol)
                    .font(.system(size: height * 0.46, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.45))
                    .frame(width: knob, height: height)
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                onChange(Double(min(max((drag.location.x - knob / 2) / travel, 0), 1)))
            })
        }
        .frame(height: height)
        .opacity(disabled ? 0.45 : 1)
        .allowsHitTesting(!disabled)
        .help("\(label): \(valueText)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { direction in
            let step = 1 / Double(max(steps, 1))
            switch direction {
            case .increment: onChange(min(fraction + step, 1))
            case .decrement: onChange(max(fraction - step, 0))
            @unknown default: break
            }
        }
    }
}

/// A slider for one DDC feature, in the monitor's own units.
struct FeatureSlider: View {
    let symbol: String
    let label: String
    @ObservedObject var display: DisplayController
    let feature: Feature
    var disabled = false
    var valueText: (Int) -> String = { "\($0)" }
    let onChange: (Int) -> Void

    var body: some View {
        let maximum = max(display.maximum(feature) ?? 100, 1)
        let value = min(max(display.value(feature) ?? 0, 0), maximum)
        LevelSlider(symbol: symbol, label: label, fraction: Double(value) / Double(maximum), valueText: valueText(value),
                    steps: min(maximum, 20), disabled: disabled) {
            onChange(Int(($0 * Double(maximum)).rounded()))
        }
    }
}

/// Picture modes as round buttons, Control Center style. Wraps to a second row on models with many modes.
struct ModeGrid: View {
    @ObservedObject var display: DisplayController

    var body: some View {
        let modes = display.profile.pictureModes
        // Up to five in a row; more than that wraps into two even rows (the GW2490's eight become 4 + 4).
        let perRow = modes.count <= 5 ? max(modes.count, 1) : (modes.count + 1) / 2
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: perRow)
        LazyVGrid(columns: columns, alignment: .center, spacing: 10) {
            ForEach(modes, id: \.value) { mode in
                ModeButton(mode: mode, isSelected: display.pictureMode == mode, disabled: display.isChangingMode) {
                    display.setPictureMode(mode)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Picture mode")
    }
}

/// The circle shows the selection; every label looks the same, as in Control Center.
struct ModeButton: View {
    let mode: PictureMode
    let isSelected: Bool
    let disabled: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(isSelected ? Brand.accent : Palette.button(scheme, hovering: hovering)))
                Text(mode.shortName)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
        .help(mode.name)
        .accessibilityLabel(mode.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct DisclosureRow: View {
    let title: String
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}

struct CircleToggle: View {
    let symbol: String
    let isOn: Bool
    let label: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(isOn ? Brand.accent : Palette.button(scheme, hovering: false)))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A small borderless symbol button, for secondary actions in a title row.
struct IconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Settings

struct SettingsMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Menu {
            Button("Settings…") { model.openSettings() }
                .keyboardShortcut(",")
            if Updater.shared.isAvailable {
                Button("Check for Updates…") { Updater.shared.checkForUpdates() }
            }
            Divider()
            if model.brightnessDisplays.count > 1 {
                Menu("Sync Brightness") {
                    Toggle("All Displays", isOn: $model.allSynced)
                    Divider()
                    ForEach(model.brightnessDisplays) { display in
                        Toggle(display.name, isOn: Binding(get: { model.isSynced(display) },
                                                           set: { model.setSynced(display, $0) }))
                    }
                }
            }
            Toggle("Brightness Shortcuts  \(HotKeys.modifierSymbols)↑ \(HotKeys.modifierSymbols)↓", isOn: $model.hotkeysEnabled)
            if model.canLaunchAtLogin {
                Toggle("Open at Login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            }
            Divider()
            Button("Find Displays Again") { Task { await model.discover() } }
            if !model.otherDDCApps.isEmpty {
                Divider()
                Text("\(model.otherDDCApps.joined(separator: ", ")) also controls displays")
            }
            Divider()
            Text("\(Brand.name) \(Brand.version)")
            Button("Quit OpenMonitorCare") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(.secondary)   // neutral like Control Center's buttons, not the brand accent
        .fixedSize()
        .help("Settings")
        .accessibilityLabel("Settings")
    }
}

// MARK: - Small pieces

/// Fills tuned for the menu-bar window's translucent material, per appearance.
enum Palette {
    static func track(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.09)
    }

    static func button(_ scheme: ColorScheme, hovering: Bool) -> Color {
        scheme == .dark ? Color.white.opacity(hovering ? 0.22 : 0.13) : Color.black.opacity(hovering ? 0.12 : 0.07)
    }
}

/// A Control Center module platter: frosted white in light mode, a faint lift in dark mode.
struct Platter: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if scheme == .dark {
            shape.fill(Color.white.opacity(0.07))
                .overlay(shape.strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5))
        } else {
            shape.fill(Color.white.opacity(0.6))
                .overlay(shape.strokeBorder(Color.white.opacity(0.8), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.07), radius: 3, y: 1)
        }
    }
}

/// "Update available": a scheduled check found one; the prompt waits behind other windows until it's opened.
struct UpdateRow: View {
    let version: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text("\(Brand.name) \(version) is available").fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Brand.accent)
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .help("Show the update")
    }
}

struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

extension PictureMode {
    /// SF Symbols available on macOS 13, by name: BenQ's modes and the MCCS names other brands get.
    var symbol: String {
        switch name {
        case "Standard": "display"
        case "Cinema", "Movie": "film"
        case "Game": "gamecontroller"
        case "Care Mode": "eye"
        case "Coding": "chevron.left.forwardslash.chevron.right"
        case "ePaper": "doc.text"
        case "M-book": "book"
        case "User": "person"
        case "Productivity": "briefcase"
        case "Mixed": "square.split.2x1"
        case "Sports": "sportscourt"
        case "Professional": "slider.horizontal.3"
        case "Eco", "Low Power": "leaf"
        case "Demo": "sparkles"
        case "Dynamic Contrast": "circle.lefthalf.filled"
        default: "circle.dashed"
        }
    }

    var shortName: String {
        switch value {
        case PictureMode.careMode.value: "Care"
        default: name
        }
    }
}

/// A monitor function and the VCP code that drives it.
///
/// The BenQ-specific codes were identified from how BenQ's Eye-CareU calls its DDC layer (see FINDINGS.md).
public enum Feature: String, CaseIterable, Sendable, Codable {
    case brightness
    case contrast
    case pictureMode
    case lowBlueLight
    case volume
    case mute
    case brightnessIntelligence
    case ambientLight
    case orientation

    public var vcpCode: UInt8 {
        switch self {
        case .brightness: 0x10
        case .contrast: 0x12
        case .pictureMode: 0xDC
        case .lowBlueLight: 0x19
        case .volume: 0x62
        case .mute: 0x8D
        case .brightnessIntelligence: 0xE2
        case .ambientLight: 0xE1
        case .orientation: 0xAA
        }
    }

    public var displayName: String {
        switch self {
        case .brightness: "Brightness"
        case .contrast: "Contrast"
        case .pictureMode: "Picture mode"
        case .lowBlueLight: "Low Blue Light"
        case .volume: "Volume"
        case .mute: "Mute"
        case .brightnessIntelligence: "Brightness Intelligence"
        case .ambientLight: "Ambient light sensor"
        case .orientation: "Orientation"
        }
    }

    /// Sensor and orientation values are reported by the monitor, not set by us.
    public var isWritable: Bool {
        switch self {
        case .ambientLight, .orientation: false
        default: true
        }
    }

    /// Writes not yet confirmed on real hardware. The CLI labels these as experimental.
    public var isExperimental: Bool {
        switch self {
        case .lowBlueLight, .brightnessIntelligence: true
        default: false
        }
    }

    public static func forCode(_ code: UInt8) -> Feature? {
        allCases.first { $0.vcpCode == code }
    }
}

/// MCCS 0x8D values.
public enum MuteValue {
    public static let muted: UInt16 = 1
    public static let unmuted: UInt16 = 2
}

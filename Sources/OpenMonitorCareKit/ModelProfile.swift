import DDC
import Foundation

/// A picture mode: a value of VCP 0xDC. BenQ puts a sub-mode in the high byte (Care Mode, Coding and ePaper all
/// share mode 0x27); other brands use the MCCS "display application" values.
public struct PictureMode: Hashable, Sendable, Codable {
    public let name: String
    public let value: UInt16

    public init(_ name: String, _ value: UInt16) {
        self.name = name
        self.value = value
    }

    public static let standard = PictureMode("Standard", 0x0000)
    public static let cinema = PictureMode("Cinema", 0x0032)
    public static let game = PictureMode("Game", 0x0028)
    public static let careMode = PictureMode("Care Mode", 0x0127)
    public static let coding = PictureMode("Coding", 0x0227)
    public static let ePaper = PictureMode("ePaper", 0x0427)
    public static let mBook = PictureMode("M-book", 0x000F)
    public static let user = PictureMode("User", 0x0012)
}

/// What a given monitor model supports. Written from documented facts in FINDINGS.md, not copied from BenQ files.
public struct ModelProfile: Sendable {
    public let model: String
    public let features: Set<Feature>
    public let pictureModes: [PictureMode]
    /// Highest Low Blue Light level, when the feature is present.
    public let lowBlueLightLevels: Int

    public init(model: String, features: Set<Feature>, pictureModes: [PictureMode], lowBlueLightLevels: Int = 0) {
        self.model = model
        self.features = features
        self.pictureModes = pictureModes
        self.lowBlueLightLevels = lowBlueLightLevels
    }

    public func supports(_ feature: Feature) -> Bool { features.contains(feature) }

    public func mode(value: UInt16) -> PictureMode? {
        pictureModes.first { $0.value == value }
    }

    /// Case- and punctuation-insensitive lookup: "epaper", "e-paper", "care", "mbook" all work.
    /// A unique prefix is accepted; an ambiguous one returns nil.
    public func mode(named query: String) -> PictureMode? {
        let key = Self.normalize(query)
        guard !key.isEmpty else { return nil }
        if let exact = pictureModes.first(where: { Self.normalize($0.name) == key }) { return exact }
        let prefixed = pictureModes.filter { Self.normalize($0.name).hasPrefix(key) }
        return prefixed.count == 1 ? prefixed[0] : nil
    }

    static func normalize(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

public enum ModelProfiles {
    public static let gw2491p = ModelProfile(
        model: "GW2491P",
        features: [.brightness, .contrast, .pictureMode, .lowBlueLight, .volume, .mute, .orientation],
        pictureModes: [.standard, .cinema, .game, .ePaper, .careMode],
        lowBlueLightLevels: 5
    )

    public static let gw2490 = ModelProfile(
        model: "GW2490",
        features: [.brightness, .contrast, .pictureMode, .lowBlueLight, .volume, .mute,
                   .brightnessIntelligence, .ambientLight, .orientation],
        pictureModes: [.standard, .coding, .careMode, .mBook, .cinema, .game, .ePaper, .user],
        lowBlueLightLevels: 5
    )

    /// Any other DDC/CI monitor until its capabilities are read: MCCS-standard controls only.
    public static let generic = ModelProfile(
        model: "Generic MCCS",
        features: [.brightness, .contrast, .volume, .mute],
        pictureModes: []
    )

    public static let all: [ModelProfile] = [gw2491p, gw2490]

    /// MCCS 2.2 names for the VCP 0xDC ("display application") values, for monitors without a written profile.
    public static let mccsDisplayModes: [UInt8: String] = [
        0x00: "Standard", 0x01: "Productivity", 0x02: "Mixed", 0x03: "Movie", 0x04: "User", 0x05: "Game",
        0x06: "Sports", 0x07: "Professional", 0x08: "Eco", 0x09: "Low Power", 0x0A: "Demo", 0xF0: "Dynamic Contrast",
    ]

    /// A profile for any brand, from what the monitor's own capabilities string lists: the MCCS-standard
    /// controls it names, and its 0xDC picture modes when it lists at least two. Brand-specific features (BenQ's
    /// Low Blue Light, sub-modes) need a written profile.
    public static func fromCapabilities(_ caps: MCCSCapabilities, displayName: String) -> ModelProfile {
        let standard: [Feature] = [.brightness, .contrast, .volume, .mute]
        var features = Set(standard.filter { caps.supports($0.vcpCode) })
        var modes: [PictureMode] = []
        if let values = caps.vcp[Feature.pictureMode.vcpCode], Set(values).count >= 2 {
            var seen = Set<UInt8>()
            modes = values.filter { seen.insert($0).inserted }.map { value in
                PictureMode(mccsDisplayModes[value] ?? String(format: "Mode %02X", value), UInt16(value))
            }
            features.insert(.pictureMode)
        }
        let model = caps.model.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        return ModelProfile(model: model ?? displayName, features: features, pictureModes: modes)
    }

    /// Matches the EDID name ("BenQ GW2491P") to an exact model. "GW2491P" never matches the GW2491 profile.
    public static func profile(forDisplayName name: String) -> ModelProfile? {
        let model = name.split(separator: " ").last.map(String.init)?.uppercased() ?? ""
        return all.first { $0.model == model }
    }
}

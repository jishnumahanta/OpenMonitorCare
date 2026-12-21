import DDC
@testable import OpenMonitorCareKit
import Foundation
import Testing

@Suite("Model profiles")
struct ProfileTests {
    @Test("Exact model match: GW2491P is not the GW2490 or a GW2491")
    func exactMatch() {
        #expect(ModelProfiles.profile(forDisplayName: "BenQ GW2491P")?.model == "GW2491P")
        #expect(ModelProfiles.profile(forDisplayName: "BenQ GW2490")?.model == "GW2490")
        #expect(ModelProfiles.profile(forDisplayName: "BenQ GW2491") == nil)
        #expect(ModelProfiles.profile(forDisplayName: "DELL P2419H") == nil)
    }

    @Test("Picture-mode lookup ignores case, spaces and hyphens and accepts unique prefixes")
    func modeLookup() {
        let gw2490 = ModelProfiles.gw2490
        #expect(gw2490.mode(named: "epaper") == .ePaper)
        #expect(gw2490.mode(named: "E-Paper") == .ePaper)
        #expect(gw2490.mode(named: "care") == .careMode)
        #expect(gw2490.mode(named: "Care Mode") == .careMode)
        #expect(gw2490.mode(named: "mbook") == .mBook)
        #expect(gw2490.mode(named: "c") == nil)                 // Coding, Care Mode, Cinema: ambiguous
        #expect(gw2490.mode(named: "") == nil)
    }

    @Test("Each model only offers the modes it has")
    func perModelModes() {
        #expect(ModelProfiles.gw2491p.mode(named: "coding") == nil)
        #expect(ModelProfiles.gw2490.mode(named: "coding") == .coding)
        #expect(!ModelProfiles.gw2491p.supports(.brightnessIntelligence))
        #expect(ModelProfiles.gw2490.supports(.brightnessIntelligence))
    }

    @Test("Sub-modes live in the high byte of VCP 0xDC")
    func subModeEncoding() {
        #expect(PictureMode.careMode.value & 0xFF == 0x27)
        #expect(PictureMode.coding.value & 0xFF == 0x27)
        #expect(PictureMode.ePaper.value & 0xFF == 0x27)
        #expect(Set([PictureMode.careMode, .coding, .ePaper].map { $0.value >> 8 }) == [0x01, 0x02, 0x04])
        #expect(ModelProfiles.gw2491p.mode(value: 0x0032) == .cinema)
    }

    @Test("Mode values are unique within every profile")
    func uniqueValues() {
        for profile in ModelProfiles.all {
            #expect(Set(profile.pictureModes.map(\.value)).count == profile.pictureModes.count, "\(profile.model)")
        }
    }
}

@Suite("Features")
struct FeatureTests {
    @Test("VCP codes match the documented BenQ map")
    func codes() {
        #expect(Feature.brightness.vcpCode == 0x10)
        #expect(Feature.pictureMode.vcpCode == 0xDC)
        #expect(Feature.lowBlueLight.vcpCode == 0x19)
        #expect(Feature.brightnessIntelligence.vcpCode == 0xE2)
        #expect(Set(Feature.allCases.map(\.vcpCode)).count == Feature.allCases.count)
    }

    @Test("Writable features never overlap the protected codes")
    func protectedCodes() {
        for feature in Feature.allCases where feature.isWritable {
            #expect(!Monitor.protectedCodes.contains(feature.vcpCode), "\(feature)")
        }
        #expect(Monitor.protectedCodes.isSuperset(of: [0x60, 0xCA, 0xD6, 0xF6, 0x04]))
    }
}

@Suite("Stale-echo detection")
struct EchoTests {
    static func r(_ code: UInt8, _ current: UInt16, max: UInt16) -> VCPReading {
        VCPReading(code: code, isSupported: true, type: 0, maximum: max, current: current)
    }

    @Test("A code that mirrors both primers is an echo (GW2491P 0xE1 after 0xDF, then after brightness)")
    func echo() {
        let primers = (Self.r(0xDF, 0x0202, max: 0xFFFF), Self.r(0x10, 57, max: 100))
        #expect(Monitor.looksLikeEcho(primers: primers, reads: (Self.r(0xE1, 0x0202, max: 0xFFFF), Self.r(0xE1, 57, max: 100))))
    }

    @Test("A stable value is real even when it happens to match one primer (GW2491P 0x14)")
    func real() {
        let primers = (Self.r(0xDF, 0x0202, max: 0xFFFF), Self.r(0x10, 57, max: 100))
        #expect(!Monitor.looksLikeEcho(primers: primers, reads: (Self.r(0x14, 5, max: 11), Self.r(0x14, 5, max: 11))))
        #expect(!Monitor.looksLikeEcho(primers: primers, reads: (Self.r(0x14, 0x0202, max: 0xFFFF), Self.r(0x14, 0x0202, max: 0xFFFF))))
    }

    @Test("Identical primers prove nothing")
    func inconclusive() {
        let p = Self.r(0x10, 50, max: 100)
        #expect(!Monitor.looksLikeEcho(primers: (p, p), reads: (p, p)))
    }
}

@Suite("Values")
struct ValueSpecTests {
    @Test("Parses absolute and relative values", arguments: [
        ("40", ValueSpec.absolute(40)), ("+10", .relative(10)), ("-5", .relative(-5)), (" 7 ", .absolute(7)),
    ])
    func parses(text: String, expected: ValueSpec) {
        #expect(ValueSpec(text) == expected)
    }

    @Test("Rejects non-numbers", arguments: ["", "abc", "+", "1.5", "ten"])
    func rejects(text: String) {
        #expect(ValueSpec(text) == nil)
    }

    @Test("Resolves and clamps to the monitor's range")
    func resolves() {
        #expect(ValueSpec.relative(10).resolve(current: 95, maximum: 100) == 100)
        #expect(ValueSpec.relative(-10).resolve(current: 5, maximum: 100) == 0)
        #expect(ValueSpec.absolute(30).resolve(current: 5, maximum: 100) == 30)
    }
}

@Suite("Silent display cache")
struct SilentDisplayCacheTests {
    @Test("Entries expire after the TTL and clear on success")
    func expiry() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("openmonitorcare-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = SilentDisplayCache(url: url, ttl: 60)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        cache.record("BNQ-1-A", silent: true, now: t0)
        #expect(cache.isKnownSilent("BNQ-1-A", now: t0.addingTimeInterval(30)))
        #expect(!cache.isKnownSilent("BNQ-1-A", now: t0.addingTimeInterval(61)))
        cache.record("BNQ-1-A", silent: false, now: t0)
        #expect(!cache.isKnownSilent("BNQ-1-A", now: t0))
        #expect(!cache.isKnownSilent("other", now: t0))
    }
}

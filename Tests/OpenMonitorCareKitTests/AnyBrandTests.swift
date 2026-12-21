import DDC
@testable import OpenMonitorCareKit
import Testing

@Suite("Any brand: features from the capabilities string")
struct AnyBrandTests {
    /// Captured verbatim from a BenQ GW2491P.
    static let gw2491p = "(prot(monitor)type(lcd)model(GW2491P)cmds(01 02 03 07 0C E3 F3)vcp(02 04 10 12 19 52 60(0F 11 13) 62 72(50 64 77 78 8C A0) 81 (00 01 02) 87 8D (01 02) AA(01 02 03)C1 C2 C8 C9 D2 DC(00 32 28 04 01) DF E1 EE (00 01 02) F0 (00 01 02) F1(00 1E 2D 3C) F6(00 01) F8 (00 0A 14 1E) FD(00 03 04) FE FF)mswhql(1)mccs_ver(2.2))"

    @Test("The GW2491P's own list gives the same standard controls as its written profile")
    func matchesWrittenProfile() throws {
        let caps = try #require(MCCSCapabilities.parse(Self.gw2491p))
        let derived = ModelProfiles.fromCapabilities(caps, displayName: "BenQ GW2491P")
        let standard: Set<Feature> = [.brightness, .contrast, .volume, .mute]
        #expect(derived.features.intersection(standard) == ModelProfiles.gw2491p.features.intersection(standard))
        #expect(derived.model == "GW2491P")
        #expect(derived.supports(.pictureMode))
        #expect(derived.pictureModes.map(\.value) == [0x00, 0x32, 0x28, 0x04, 0x01])
        #expect(derived.pictureModes.first?.name == "Standard")
        #expect(derived.pictureModes[1].name == "Mode 32")     // BenQ's Cinema: not an MCCS value
        #expect(!derived.supports(.lowBlueLight))               // brand-specific: needs a written profile
    }

    @Test("Only what the monitor lists: no volume without 0x62, no modes from a single 0xDC value")
    func onlyListed() throws {
        let caps = try #require(MCCSCapabilities.parse("(prot(monitor)model(XY27)vcp(10 12 DC(00) 8D(01 02))mccs_ver(2.1))"))
        let derived = ModelProfiles.fromCapabilities(caps, displayName: "Acme XY27")
        #expect(derived.features == [.brightness, .contrast, .mute])
        #expect(derived.pictureModes.isEmpty)
    }

    @Test("Standard MCCS mode names for other brands")
    func mccsNames() throws {
        let caps = try #require(MCCSCapabilities.parse("(vcp(10 DC(00 03 05 0B)))"))
        let derived = ModelProfiles.fromCapabilities(caps, displayName: "Some Monitor")
        #expect(derived.pictureModes.map(\.name) == ["Standard", "Movie", "Game", "Mode 0B"])
        #expect(derived.model == "Some Monitor")
    }
}

@testable import DDC
import Testing

@Suite("DDC/CI framing")
struct PacketTests {
    @Test("Get VCP 0x10 matches the VESA DDC/CI example (6E 51 82 01 10 AC)")
    func getVCPBrightness() {
        #expect(DDCPacket.getVCP(0x10) == [0x82, 0x01, 0x10, 0xAC])
    }

    @Test("Set VCP 0x10 = 50 checksums over destination, source and payload")
    func setVCPBrightness() {
        // 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x10 ^ 0x00 ^ 0x32 = 0x9A
        #expect(DDCPacket.setVCP(0x10, value: 50) == [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A])
    }

    @Test("Set VCP carries BenQ's 16-bit picture-mode value big-endian")
    func setPictureModeSubcode() {
        let packet = DDCPacket.setVCP(0xDC, value: 0x0427)
        #expect(Array(packet[0..<5]) == [0x84, 0x03, 0xDC, 0x04, 0x27])
        #expect(packet[5] == packet[0..<5].reduce(0x6E ^ 0x51, ^))
    }

    @Test("Capabilities request encodes the fragment offset")
    func capabilitiesRequest() {
        let packet = DDCPacket.capabilitiesRequest(offset: 0x0120)
        #expect(Array(packet[0..<4]) == [0x83, 0xF3, 0x01, 0x20])
    }
}

@Suite("DDC/CI replies")
struct ReplyTests {
    /// Builds a well-formed display reply: [0x6E][0x80|len][payload][checksum seeded with 0x50].
    static func reply(_ payload: [UInt8]) -> [UInt8] {
        var raw: [UInt8] = [0x6E, 0x80 | UInt8(payload.count)] + payload
        raw.append(raw.reduce(0x50, ^))
        return raw
    }

    @Test("A VCP reply decodes current and maximum")
    func vcpReply() throws {
        let raw = Self.reply([0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x36])
        let parsed = try #require(DDCReply.parse(raw))
        let reading = try #require(VCPReading(reply: parsed, expecting: 0x10))
        #expect(reading == VCPReading(code: 0x10, isSupported: true, type: 0, maximum: 100, current: 54))
    }

    @Test("Result code 1 marks the code unsupported")
    func unsupported() throws {
        let raw = Self.reply([0x02, 0x01, 0x19, 0x00, 0x00, 0x00, 0x00, 0x00])
        let parsed = try #require(DDCReply.parse(raw))
        let reading = try #require(VCPReading(reply: parsed, expecting: 0x19))
        #expect(!reading.isSupported)
    }

    @Test("A reply for a different code is rejected")
    func wrongCode() throws {
        let raw = Self.reply([0x02, 0x00, 0x12, 0x00, 0x00, 0x64, 0x00, 0x32])
        let parsed = try #require(DDCReply.parse(raw))
        #expect(VCPReading(reply: parsed, expecting: 0x10) == nil)
    }

    @Test("A corrupted checksum is rejected")
    func badChecksum() {
        var raw = Self.reply([0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x36])
        raw[raw.count - 1] ^= 0xFF
        #expect(DDCReply.parse(raw) == nil)
    }

    @Test("The null message (6E 80 BE) means busy")
    func nullMessage() {
        #expect(DDCReply.parse([0x6E, 0x80, 0xBE]) == .null)
    }

    @Test("An all-zero buffer from a silent bus is rejected")
    func zeros() {
        #expect(DDCReply.parse([UInt8](repeating: 0, count: 11)) == nil)
    }
}

@Suite("EDID")
struct EDIDTests {
    static func edid(name: String, product: UInt16, serial: UInt32) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 128)
        bytes[0..<8] = [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]
        bytes[8] = 0x09; bytes[9] = 0xD1                         // "BNQ"
        bytes[10] = UInt8(product & 0xFF); bytes[11] = UInt8(product >> 8)
        for i in 0..<4 { bytes[12 + i] = UInt8((serial >> (8 * UInt32(i))) & 0xFF) }
        let descriptor: [UInt8] = [0, 0, 0, 0xFC, 0] + Array(name.utf8) + [0x0A]
        let padded = descriptor + [UInt8](repeating: 0x20, count: 18 - descriptor.count)
        bytes[72..<90] = padded[0..<18]
        return bytes
    }

    @Test("Decodes manufacturer, product, serial and name")
    func decodes() throws {
        let info = try #require(EDIDInfo(bytes: Self.edid(name: "BenQ GW2491P", product: 33101, serial: 0x0101_0202)))
        #expect(info.manufacturerID == "BNQ")
        #expect(info.vendorNumber == 2513)
        #expect(info.productCode == 33101)
        #expect(info.serialNumber == 0x0101_0202)
        #expect(info.name == "BenQ GW2491P")
    }

    @Test("Rejects data without the EDID header")
    func rejectsGarbage() {
        #expect(EDIDInfo(bytes: [UInt8](repeating: 0xAB, count: 128)) == nil)
        #expect(EDIDInfo(bytes: [0x00, 0xFF]) == nil)
    }
}

@Suite("MCCS capabilities")
struct CapabilitiesTests {
    /// Captured verbatim from a BenQ GW2491P (firmware reports MCCS 2.2).
    static let gw2491p = "(prot(monitor)type(lcd)model(GW2491P)cmds(01 02 03 07 0C E3 F3)vcp(02 04 10 12 19 52 60(0F 11 13) 62 72(50 64 77 78 8C A0) 81 (00 01 02) 87 8D (01 02) AA(01 02 03)C1 C2 C8 C9 D2 DC(00 32 28 04 01) DF E1 EE (00 01 02) F0 (00 01 02) F1(00 1E 2D 3C) F6(00 01) F8 (00 0A 14 1E) FD(00 03 04) FE FF)mswhql(1)mccs_ver(2.2))"

    @Test("Parses the real GW2491P string, including its spacing quirks")
    func parsesRealString() throws {
        let caps = try #require(MCCSCapabilities.parse(Self.gw2491p))
        #expect(caps.model == "GW2491P")
        #expect(caps.mccsVersion == "2.2")
        #expect(caps.commands == [0x01, 0x02, 0x03, 0x07, 0x0C, 0xE3, 0xF3])
        #expect(caps.vcp.count == 29)
        #expect(caps.vcp[0x60] == [0x0F, 0x11, 0x13])
        #expect(caps.vcp[0x81] == [0x00, 0x01, 0x02])          // "81 (00 01 02)": space before the list
        #expect(caps.vcp[0xAA] == [0x01, 0x02, 0x03])          // "AA(01 02 03)C1": no space after it
        #expect(caps.vcp[0xC1] == [])
        #expect(caps.vcp[0xDC] == [0x00, 0x32, 0x28, 0x04, 0x01])
        #expect(caps.supports(0x10))
        #expect(!caps.supports(0xE2))
    }

    @Test("Tolerates trailing NULs and garbage")
    func toleratesNoise() throws {
        let caps = try #require(MCCSCapabilities.parse("(vcp(10 12)model(X))\0\0\0"))
        #expect(caps.vcp.keys.sorted() == [0x10, 0x12])
        #expect(caps.model == "X")
    }

    @Test("Returns nil for text without fields")
    func rejectsEmpty() {
        #expect(MCCSCapabilities.parse("") == nil)
        #expect(MCCSCapabilities.parse("no parens") == nil)
    }
}

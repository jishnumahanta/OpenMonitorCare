/// DDC/CI framing (VESA DDC/CI 1.1). Pure functions, no I/O.
public enum DDCPacket {
    /// 7-bit I²C address of the display's DDC/CI endpoint (0x6E write / 0x6F read).
    public static let chipAddress: UInt32 = 0x37
    /// Host source address. The driver sends it as the "data address" byte ahead of the packet.
    public static let hostAddress: UInt8 = 0x51
    static let displayAddress: UInt8 = 0x6E
    /// Replies are checksummed against the virtual host address 0x50.
    static let replySeed: UInt8 = 0x50

    /// Get VCP Feature request (opcode 0x01).
    public static func getVCP(_ code: UInt8) -> [UInt8] {
        frame([0x01, code])
    }

    /// Set VCP Feature request (opcode 0x03), 16-bit big-endian value.
    public static func setVCP(_ code: UInt8, value: UInt16) -> [UInt8] {
        frame([0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    /// Capabilities Request (opcode 0xF3) for the fragment at `offset`.
    public static func capabilitiesRequest(offset: UInt16) -> [UInt8] {
        frame([0xF3, UInt8(offset >> 8), UInt8(offset & 0xFF)])
    }

    /// Length byte + payload + checksum. The checksum covers destination (0x6E), source (0x51) and every byte.
    public static func frame(_ payload: [UInt8]) -> [UInt8] {
        precondition(payload.count < 0x80, "DDC/CI payload too long")
        var packet: [UInt8] = [0x80 | UInt8(payload.count)] + payload
        packet.append(packet.reduce(displayAddress ^ hostAddress, ^))
        return packet
    }
}

/// A parsed reply from the display.
public enum DDCReply: Equatable, Sendable {
    /// "Null message": the display is busy or has nothing to say.
    case null
    case message(opcode: UInt8, data: [UInt8])

    /// Parses `[0x6E][0x80|len][opcode][data…][checksum]`. Returns nil on framing or checksum errors.
    public static func parse(_ raw: [UInt8]) -> DDCReply? {
        guard raw.count >= 3, raw[0] == DDCPacket.displayAddress, raw[1] & 0x80 != 0 else { return nil }
        let length = Int(raw[1] & 0x7F)
        guard raw.count >= length + 3 else { return nil }
        let checksum = raw[0..<(length + 2)].reduce(DDCPacket.replySeed, ^)
        guard checksum == raw[length + 2] else { return nil }
        if length == 0 { return .null }
        return .message(opcode: raw[2], data: Array(raw[3..<(length + 2)]))
    }
}

/// One VCP value as reported by Get VCP Feature Reply (opcode 0x02).
public struct VCPReading: Equatable, Sendable, Codable {
    public let code: UInt8
    public let isSupported: Bool
    /// 0 = set parameter, 1 = momentary.
    public let type: UInt8
    public let maximum: UInt16
    public let current: UInt16

    public init(code: UInt8, isSupported: Bool, type: UInt8, maximum: UInt16, current: UInt16) {
        self.code = code
        self.isSupported = isSupported
        self.type = type
        self.maximum = maximum
        self.current = current
    }

    /// Reply data after the opcode: `[result][code][type][max hi][max lo][cur hi][cur lo]`.
    public init?(reply: DDCReply, expecting code: UInt8) {
        guard case let .message(opcode, data) = reply, opcode == 0x02, data.count >= 7, data[1] == code else { return nil }
        self.init(
            code: code,
            isSupported: data[0] == 0x00,
            type: data[2],
            maximum: UInt16(data[3]) << 8 | UInt16(data[4]),
            current: UInt16(data[5]) << 8 | UInt16(data[6])
        )
    }
}

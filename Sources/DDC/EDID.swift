import Foundation

/// The identity fields of an EDID base block. Used to tell monitors apart (model + serial),
/// including two units of the same model.
public struct EDIDInfo: Equatable, Sendable, Codable {
    /// Three-letter PNP ID, e.g. "BNQ".
    public let manufacturerID: String
    /// Raw big-endian manufacturer word, as returned by `CGDisplayVendorNumber` (BenQ = 0x09D1).
    public let vendorNumber: UInt32
    /// Product code, as returned by `CGDisplayModelNumber`.
    public let productCode: UInt32
    /// Numeric serial, as returned by `CGDisplaySerialNumber` (0 if the panel leaves it blank).
    public let serialNumber: UInt32
    /// Monitor name descriptor (0xFC), e.g. "BenQ GW2491P".
    public let name: String?
    /// Serial string descriptor (0xFF).
    public let serialString: String?

    public init?(bytes: [UInt8]) {
        let header: [UInt8] = [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]
        guard bytes.count >= 128, Array(bytes[0..<8]) == header else { return nil }
        let vendor = UInt16(bytes[8]) << 8 | UInt16(bytes[9])
        vendorNumber = UInt32(vendor)
        manufacturerID = String(
            [(vendor >> 10) & 0x1F, (vendor >> 5) & 0x1F, vendor & 0x1F]
                .map { Character(Unicode.Scalar(UInt8($0) + 64)) }
        )
        productCode = UInt32(bytes[10]) | UInt32(bytes[11]) << 8
        serialNumber = UInt32(bytes[12]) | UInt32(bytes[13]) << 8 | UInt32(bytes[14]) << 16 | UInt32(bytes[15]) << 24

        var name: String?
        var serial: String?
        for start in stride(from: 54, through: 108, by: 18) {
            // Display descriptors start with 00 00 00 <tag> 00; text is 13 bytes, LF-terminated, space-padded.
            guard bytes[start] == 0, bytes[start + 1] == 0, bytes[start + 2] == 0 else { continue }
            let text = Self.descriptorText(bytes[(start + 5)..<(start + 18)])
            switch bytes[start + 3] {
            case 0xFC: name = text
            case 0xFF: serial = text
            default: break
            }
        }
        self.name = name
        self.serialString = serial
    }

    static func descriptorText(_ raw: ArraySlice<UInt8>) -> String {
        let chars = raw.prefix { $0 != 0x0A && $0 != 0x00 }
        return String(decoding: chars, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
}

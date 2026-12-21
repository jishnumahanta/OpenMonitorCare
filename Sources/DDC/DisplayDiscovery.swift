import CoreGraphics
import Foundation
import IOKit

/// An external display with a DDC/CI channel.
public struct ExternalDisplay: Sendable {
    public let edid: EDIDInfo
    /// The matching CoreGraphics display, if it is online.
    public let displayID: CGDirectDisplayID?
    public let isMain: Bool
    /// Left edge in global display coordinates; used to order displays left to right.
    public let originX: Double
    public let channel: DDCChannel

    public var name: String { edid.name ?? "\(edid.manufacturerID) \(edid.productCode)" }
    /// Stable identity across reboots and port changes: vendor, product and serial.
    public var identifier: String { "\(edid.manufacturerID)-\(edid.productCode)-\(edid.serialString ?? String(edid.serialNumber))" }
}

public enum DisplayDiscovery {
    /// External displays on Apple Silicon, ordered left to right as arranged in System Settings.
    ///
    /// Each `DCPAVServiceProxy` with `Location = External` is one display's DDC/CI endpoint. Its identity comes
    /// from the EDID that the display controller caches, so this function does no I²C traffic and is instant.
    public static func externalDisplays() -> [ExternalDisplay] {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        let online = onlineDisplays()
        var found: [ExternalDisplay] = []
        var seen = Set<String>()
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String
            guard location == "External",
                  let service = IOAVServiceCreateWithService(kCFAllocatorDefault, entry)?.takeRetainedValue()
            else { continue }
            let channel = DDCChannel(service: service, label: "\(entry)")
            guard let bytes = channel.edidSync(), let edid = EDIDInfo(bytes: bytes) else { continue }

            let match = matchDisplay(edid, in: online)
            let display = ExternalDisplay(
                edid: edid,
                displayID: match,
                isMain: match.map { CGDisplayIsMain($0) != 0 } ?? false,
                originX: match.map { Double(CGDisplayBounds($0).origin.x) } ?? .greatestFiniteMagnitude,
                channel: channel
            )
            guard seen.insert(display.identifier).inserted else { continue }
            found.append(display)
        }
        return found.sorted { ($0.originX, $0.identifier) < ($1.originX, $1.identifier) }
    }

    static func onlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    /// Match on vendor + product, and on serial when the panel provides one. Ambiguous matches return nil.
    static func matchDisplay(_ edid: EDIDInfo, in ids: [CGDirectDisplayID]) -> CGDirectDisplayID? {
        let candidates = ids.filter {
            CGDisplayIsBuiltin($0) == 0
                && CGDisplayVendorNumber($0) == edid.vendorNumber
                && CGDisplayModelNumber($0) == edid.productCode
        }
        if edid.serialNumber != 0, let exact = candidates.first(where: { CGDisplaySerialNumber($0) == edid.serialNumber }) {
            return exact
        }
        return candidates.count == 1 ? candidates[0] : nil
    }
}

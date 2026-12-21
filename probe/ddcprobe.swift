// ddcprobe — read-only DDC/CI probe for external displays on Apple Silicon.
// Reads VCP values and the MCCS capabilities string. Never writes a VCP value.
//
// Build:  swiftc -O -o ddcprobe ddcprobe.swift -framework IOKit -framework CoreFoundation
// Usage:  ./ddcprobe                 (all external displays, common VCP codes + capabilities)
//         ./ddcprobe 0x10 0xdc       (only these VCP codes)

import Foundation
import IOKit

// MARK: - Private IOKit IOAVService API (same API MonitorControl, m1ddc and Eye-CareU use)

typealias IOAVService = CFTypeRef
@_silgen_name("IOAVServiceCreateWithService")
func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<IOAVService>?
@_silgen_name("IOAVServiceReadI2C")
func IOAVServiceReadI2C(_ service: IOAVService, _ chipAddress: UInt32, _ offset: UInt32, _ outputBuffer: UnsafeMutableRawPointer, _ outputBufferSize: UInt32) -> IOReturn
@_silgen_name("IOAVServiceWriteI2C")
func IOAVServiceWriteI2C(_ service: IOAVService, _ chipAddress: UInt32, _ dataAddress: UInt32, _ inputBuffer: UnsafeMutableRawPointer, _ inputBufferSize: UInt32) -> IOReturn

let ddcChip: UInt32 = 0x37      // DDC/CI 7-bit address (0x6E write / 0x6F read)
let hostAddr: UInt32 = 0x51     // source address byte

// MARK: - Display discovery

struct ExternalDisplay {
    let name: String
    let serial: String
    let productID: Int
    let framebufferPath: String
    let service: IOAVService
}

func registryString(_ entry: io_registry_entry_t, _ key: String) -> CFTypeRef? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

/// Walk the IOService plane in order. Each framebuffer (IOMobileFramebufferShim / AppleCLCD2) carries
/// DisplayAttributes; the next external DCPAVServiceProxy below it is that display's DDC channel.
func discoverDisplays() -> [ExternalDisplay] {
    var result: [ExternalDisplay] = []
    var iterator = io_iterator_t()
    let root = IORegistryGetRootEntry(kIOMainPortDefault)
    guard IORegistryEntryCreateIterator(root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iterator) }

    var pendingName = "", pendingSerial = "", pendingPID = 0, pendingPath = ""
    while case let entry = IOIteratorNext(iterator), entry != 0 {
        defer { IOObjectRelease(entry) }
        var nameBuf = [CChar](repeating: 0, count: 128)
        IORegistryEntryGetName(entry, &nameBuf)
        let className = String(cString: nameBuf)
        if className.hasPrefix("IOMobileFramebufferShim") || className.hasPrefix("AppleCLCD2") {
            if let attrs = registryString(entry, "DisplayAttributes") as? [String: Any],
               let product = attrs["ProductAttributes"] as? [String: Any] {
                pendingName = product["ProductName"] as? String ?? "?"
                pendingSerial = product["AlphanumericSerialNumber"] as? String ?? ""
                pendingPID = product["ProductID"] as? Int ?? 0
                var pathBuf = [CChar](repeating: 0, count: 512)
                IORegistryEntryGetPath(entry, kIOServicePlane, &pathBuf)
                pendingPath = String(cString: pathBuf)
            }
        } else if className == "DCPAVServiceProxy" {
            guard (registryString(entry, "Location") as? String) == "External", !pendingName.isEmpty else { continue }
            if let svc = IOAVServiceCreateWithService(kCFAllocatorDefault, entry)?.takeRetainedValue() {
                result.append(ExternalDisplay(name: pendingName, serial: pendingSerial, productID: pendingPID,
                                              framebufferPath: pendingPath, service: svc))
            }
            pendingName = ""
        }
    }
    return result
}

// MARK: - DDC/CI transport

func checksum(_ seed: UInt8, _ bytes: ArraySlice<UInt8>) -> UInt8 { bytes.reduce(seed, ^) }

/// Send a DDC/CI request (payload = opcode + args) and read `replyLength` bytes.
/// Returns nil if the display never answers with a valid checksum.
func transact(_ svc: IOAVService, payload: [UInt8], replyLength: Int, attempts: Int, waitMicros: UInt32 = 50_000) -> [UInt8]? {
    var packet: [UInt8] = [0x80 | UInt8(payload.count)] + payload + [0]
    // DDC checksum = XOR of destination (0x6E), source (0x51) and every byte of the message.
    packet[packet.count - 1] = checksum(0x6E ^ UInt8(hostAddr), packet[0..<(packet.count - 1)])
    for _ in 0..<attempts {
        _ = packet.withUnsafeMutableBytes { IOAVServiceWriteI2C(svc, ddcChip, hostAddr, $0.baseAddress!, UInt32($0.count)) }
        usleep(waitMicros)
        var reply = [UInt8](repeating: 0, count: replyLength)
        let rc = reply.withUnsafeMutableBytes { IOAVServiceReadI2C(svc, ddcChip, 0, $0.baseAddress!, UInt32($0.count)) }
        if rc == kIOReturnSuccess {
            // Reply: [0x6E src][0x80|len][...data...][chk]; checksum seeded with virtual host address 0x50.
            let len = Int(reply[1] & 0x7F)
            if reply[0] == 0x6E, len + 3 <= replyLength, checksum(0x50, reply[0..<(len + 2)]) == reply[len + 2] {
                return Array(reply[0..<(len + 3)])
            }
        }
        usleep(40_000)
    }
    return nil
}

struct VCPReading { let code: UInt8; let supported: Bool; let type: UInt8; let max: Int; let current: Int }

func readVCP(_ svc: IOAVService, _ code: UInt8, attempts: Int) -> VCPReading? {
    // Get VCP Feature request: opcode 0x01, reply opcode 0x02
    guard let r = transact(svc, payload: [0x01, code], replyLength: 11, attempts: attempts),
          r.count >= 11, r[2] == 0x02, r[4] == code else { return nil }
    return VCPReading(code: code, supported: r[3] == 0x00, type: r[5],
                      max: Int(r[6]) << 8 | Int(r[7]), current: Int(r[8]) << 8 | Int(r[9]))
}

/// Capabilities Request (0xF3) / Reply (0xE3), read in fragments by offset until an empty fragment.
func readCapabilities(_ svc: IOAVService) -> String? {
    var data: [UInt8] = []
    var offset = 0
    while offset < 4096 {
        guard let r = transact(svc, payload: [0xF3, UInt8(offset >> 8), UInt8(offset & 0xFF)], replyLength: 38, attempts: 3, waitMicros: 60_000),
              r[2] == 0xE3 else { return data.isEmpty ? nil : String(decoding: data, as: UTF8.self) }
        let len = Int(r[1] & 0x7F)
        let fragment = r[5..<(len + 2)]          // skip src, len, opcode, offset hi/lo
        if fragment.isEmpty { break }
        data += fragment.filter { $0 != 0 }
        offset += fragment.count
    }
    return String(decoding: data, as: UTF8.self)
}

// MARK: - Main

let vcpNames: [UInt8: String] = [
    0x10: "Brightness", 0x12: "Contrast", 0x14: "Color preset", 0x16: "Red gain", 0x18: "Green gain",
    0x1A: "Blue gain", 0x60: "Input source", 0x62: "Audio volume", 0x87: "Sharpness", 0x8D: "Audio mute",
    0xC9: "Firmware version", 0xCA: "OSD", 0xCC: "OSD language", 0xD6: "Power mode", 0xDC: "Display mode (picture mode)",
    0xDF: "VCP version",
]
let defaultCodes: [UInt8] = [0xDF, 0x10, 0x12, 0x14, 0x16, 0x18, 0x1A, 0x60, 0x62, 0x87, 0x8D, 0xC9, 0xCC, 0xD6, 0xDC]

let args = CommandLine.arguments.dropFirst()
let codes: [UInt8] = args.isEmpty ? defaultCodes : args.compactMap { UInt8($0.replacingOccurrences(of: "0x", with: ""), radix: 16) }

let displays = discoverDisplays()
if displays.isEmpty { print("No external displays with a DDC channel found."); exit(1) }

for d in displays {
    print("=== \(d.name)  (product id \(d.productID), serial \(d.serial))")
    print("    framebuffer: \(d.framebufferPath.split(separator: "/").suffix(2).joined(separator: "/"))")
    let start = Date()
    // Liveness test first, with a single attempt, so a silent display costs seconds, not minutes.
    guard let version = readVCP(d.service, 0xDF, attempts: 1) else {
        print(String(format: "    NO DDC/CI REPLY (%.1fs). Display ignores DDC on this connection.\n", Date().timeIntervalSince(start)))
        continue
    }
    print("    DDC/CI OK, MCCS version \(version.current >> 8).\(version.current & 0xFF)")
    for code in codes where code != 0xDF {
        let label = vcpNames[code] ?? "VCP"
        if let v = readVCP(d.service, code, attempts: 2) {
            print(String(format: "    0x%02X %-28@ %@", code, label as NSString,
                         v.supported ? "current=\(v.current) max=\(v.max)" as NSString : "unsupported" as NSString))
        } else {
            print(String(format: "    0x%02X %-28@ no reply", code, label as NSString))
        }
    }
    if args.isEmpty {
        if let caps = readCapabilities(d.service) {
            print("    capabilities: \(caps)")
        } else {
            print("    capabilities: (no reply)")
        }
    }
    print("")
}

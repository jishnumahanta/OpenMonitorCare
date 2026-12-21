import Foundation
import IOKit

public enum DDCError: Error, Equatable, CustomStringConvertible, Sendable {
    /// The display never sent a valid reply (DDC/CI off in the OSD, or a hub/adapter that drops it).
    case noReply(code: UInt8)
    /// The display answered but says it does not implement this VCP code.
    case unsupported(code: UInt8)
    /// The I²C write itself failed.
    case writeFailed(code: UInt8, status: Int32)
    /// The value read back after a write is not what was written.
    case readBackMismatch(code: UInt8, expected: UInt16, actual: UInt16)

    public var description: String {
        switch self {
        case let .noReply(code):
            return String(format: "no DDC/CI reply for VCP 0x%02X", code)
        case let .unsupported(code):
            return String(format: "display reports VCP 0x%02X as unsupported", code)
        case let .writeFailed(code, status):
            return String(format: "I²C write for VCP 0x%02X failed (IOReturn 0x%08X)", code, UInt32(bitPattern: status))
        case let .readBackMismatch(code, expected, actual):
            return String(format: "VCP 0x%02X: wrote %d but the display reports %d", code, expected, actual)
        }
    }
}

/// One display's DDC/CI channel.
///
/// Every I²C transaction runs on a private serial queue: never the main thread, never Swift's cooperative pool.
/// A silent display blocks inside the kernel for ~6 s per read, which is what froze BenQ's app, so the
/// blocking work is isolated here and exposed through `async` methods.
public final class DDCChannel: @unchecked Sendable {
    // Confined to `queue`.
    private let service: CFTypeRef
    private let queue: DispatchQueue
    private var lastTransaction: UInt64 = 0

    /// VESA DDC/CI timing: ≥40 ms before reading a reply, ≥50 ms between messages.
    static let replyDelay: useconds_t = 50_000
    static let messageGapNanos: UInt64 = 50_000_000
    static let retryDelay: useconds_t = 40_000

    init(service: CFTypeRef, label: String) {
        self.service = service
        self.queue = DispatchQueue(label: "openmonitorcare.ddc.\(label)", qos: .userInitiated)
    }

    // MARK: Async API

    /// Get VCP Feature. `attempts` bounds the worst case: a silent display costs ~6 s per attempt.
    public func read(_ code: UInt8, attempts: Int = 3) async throws -> VCPReading {
        try await perform { try self.readSync(code, attempts: attempts) }
    }

    /// Set VCP Feature. No reply is defined for this command, so callers should verify with `read`.
    public func write(_ code: UInt8, value: UInt16) async throws {
        try await perform { try self.writeSync(code, value: value) }
    }

    /// The MCCS capabilities string, assembled from its fragments.
    public func capabilitiesString() async throws -> String {
        try await perform { try self.capabilitiesSync() }
    }

    /// EDID held by the display controller (no I²C traffic).
    public func edid() async -> [UInt8]? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.edidSync()) }
        }
    }

    // MARK: Blocking primitives (queue only)

    func edidSync() -> [UInt8]? {
        var out: Unmanaged<CFData>?
        guard IOAVServiceCopyEDID(service, &out) == kIOReturnSuccess, let data = out?.takeRetainedValue() else { return nil }
        return [UInt8](data as Data)
    }

    private func readSync(_ code: UInt8, attempts: Int) throws -> VCPReading {
        guard let reply = transact(DDCPacket.getVCP(code), replyLength: 11, attempts: attempts),
              let reading = VCPReading(reply: reply, expecting: code) else {
            throw DDCError.noReply(code: code)
        }
        guard reading.isSupported else { throw DDCError.unsupported(code: code) }
        return reading
    }

    private func writeSync(_ code: UInt8, value: UInt16) throws {
        let status = send(DDCPacket.setVCP(code, value: value))
        guard status == kIOReturnSuccess else { throw DDCError.writeFailed(code: code, status: status) }
    }

    private func capabilitiesSync() throws -> String {
        var bytes: [UInt8] = []
        var offset: UInt16 = 0
        while offset < 4096 {
            guard let reply = transact(DDCPacket.capabilitiesRequest(offset: offset), replyLength: 38, attempts: 3),
                  case let .message(opcode, data) = reply, opcode == 0xE3, data.count >= 2 else {
                if bytes.isEmpty { throw DDCError.noReply(code: 0xF3) }
                break
            }
            let fragment = data.dropFirst(2) // echoed offset
            if fragment.isEmpty { break }
            bytes += fragment
            offset += UInt16(fragment.count)
        }
        return String(decoding: bytes.filter { $0 != 0 }, as: UTF8.self)
    }

    /// Write a request, wait, read and validate the reply. Null messages (display busy) are retried.
    private func transact(_ packet: [UInt8], replyLength: Int, attempts: Int) -> DDCReply? {
        for attempt in 0..<max(1, attempts) {
            if attempt > 0 { usleep(Self.retryDelay) }
            _ = send(packet)
            usleep(Self.replyDelay)
            guard let raw = receive(replyLength), let reply = DDCReply.parse(raw) else { continue }
            if reply == .null { continue }
            return reply
        }
        return nil
    }

    private func send(_ packet: [UInt8]) -> IOReturn {
        respectMessageGap()
        var bytes = packet
        let status = bytes.withUnsafeMutableBytes {
            IOAVServiceWriteI2C(service, DDCPacket.chipAddress, UInt32(DDCPacket.hostAddress), $0.baseAddress!, UInt32($0.count))
        }
        lastTransaction = DispatchTime.now().uptimeNanoseconds
        return status
    }

    private func receive(_ length: Int) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: length)
        let status = buffer.withUnsafeMutableBytes {
            IOAVServiceReadI2C(service, DDCPacket.chipAddress, 0, $0.baseAddress!, UInt32($0.count))
        }
        lastTransaction = DispatchTime.now().uptimeNanoseconds
        return status == kIOReturnSuccess ? buffer : nil
    }

    private func respectMessageGap() {
        let earliest = lastTransaction + Self.messageGapNanos
        let now = DispatchTime.now().uptimeNanoseconds
        if now < earliest { usleep(useconds_t((earliest - now) / 1_000)) }
    }

    private func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }
}

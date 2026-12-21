import Foundation

/// Sends a stream of values (a slider drag) to a slow device: at most one write in flight, and only the newest
/// value is sent next. Values that arrive while a write is running replace each other, so a 60 Hz drag becomes
/// a handful of DDC writes. When the stream goes quiet, `settle` runs once with the last value written.
@MainActor
public final class LatestValueWriter<Value: Sendable & Equatable> {
    public typealias Write = @MainActor (Value) async throws -> Void
    public typealias Settle = @MainActor (Value) async -> Void

    private let write: Write
    private let settle: Settle?
    private let onError: (@MainActor (any Error) -> Void)?
    private var pending: Value?
    private var task: Task<Void, Never>?

    /// Writes actually sent to the device (for tests and diagnostics).
    public private(set) var writeCount = 0

    public init(write: @escaping Write, settle: Settle? = nil, onError: (@MainActor (any Error) -> Void)? = nil) {
        self.write = write
        self.settle = settle
        self.onError = onError
    }

    /// True while a write or the settle step is running, or a value is waiting.
    public var isBusy: Bool { task != nil }

    public func submit(_ value: Value) {
        pending = value
        if task == nil {
            task = Task { await self.run() }
        }
    }

    /// Drops a value that hasn't been sent yet. A write already in flight still completes.
    public func cancelPending() {
        pending = nil
    }

    public func waitUntilIdle() async {
        while let task { await task.value }
    }

    private func run() async {
        var lastWritten: Value?
        while true {
            while let value = pending {
                pending = nil
                do {
                    writeCount += 1
                    try await write(value)
                    lastWritten = value
                } catch {
                    onError?(error)
                }
            }
            if let value = lastWritten, let settle {
                lastWritten = nil
                await settle(value)
            }
            // A value may have arrived during settle; keep going until truly quiet.
            if pending == nil { break }
        }
        task = nil
    }
}

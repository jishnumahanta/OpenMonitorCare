import CoreFoundation
import IOKit

// Private IOKit symbols for DDC/CI on Apple Silicon. These are the same calls MonitorControl, m1ddc and
// BenQ's own Eye-CareU use. They are not public API, so a future macOS release could change them.

@_silgen_name("IOAVServiceCreateWithService")
func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?

@_silgen_name("IOAVServiceReadI2C")
func IOAVServiceReadI2C(
    _ service: CFTypeRef, _ chipAddress: UInt32, _ offset: UInt32,
    _ outputBuffer: UnsafeMutableRawPointer, _ outputBufferSize: UInt32
) -> IOReturn

@_silgen_name("IOAVServiceWriteI2C")
func IOAVServiceWriteI2C(
    _ service: CFTypeRef, _ chipAddress: UInt32, _ dataAddress: UInt32,
    _ inputBuffer: UnsafeMutableRawPointer, _ inputBufferSize: UInt32
) -> IOReturn

/// Returns the EDID the display controller already holds. No I²C traffic, so it is instant even for
/// displays that ignore DDC/CI.
@_silgen_name("IOAVServiceCopyEDID")
func IOAVServiceCopyEDID(_ service: CFTypeRef, _ edid: UnsafeMutablePointer<Unmanaged<CFData>?>) -> IOReturn

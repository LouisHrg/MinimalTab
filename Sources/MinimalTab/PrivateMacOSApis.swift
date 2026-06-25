import AppKit
import ApplicationServices
import Darwin

@_silgen_name("_AXUIElementGetWindow")
@discardableResult
func MTAXUIElementGetWindow(_ axUiElement: AXUIElement, _ wid: UnsafeMutablePointer<CGWindowID>) -> AXError

@_silgen_name("_AXUIElementCreateWithRemoteToken")
@discardableResult
func MTAXUIElementCreateWithRemoteToken(_ data: CFData) -> Unmanaged<AXUIElement>?

@_silgen_name("GetProcessForPID")
@discardableResult
func MTGetProcessForPID(_ pid: pid_t, _ psn: UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus

private typealias MTSetFrontProcessWithOptionsFunction = @convention(c) (
    UnsafeMutablePointer<ProcessSerialNumber>,
    CGWindowID,
    MTSetFrontProcessMode.RawValue
) -> CGError

private typealias MTPostEventRecordToFunction = @convention(c) (
    UnsafeMutablePointer<ProcessSerialNumber>,
    UnsafeMutablePointer<UInt8>
) -> CGError

enum MTSetFrontProcessMode: UInt32 {
    case userGenerated = 0x200
}

@discardableResult
func MTSetFrontProcessWithOptions(
    _ psn: UnsafeMutablePointer<ProcessSerialNumber>,
    _ wid: CGWindowID,
    _ mode: MTSetFrontProcessMode.RawValue
) -> CGError {
    guard let symbol = MTSkyLightSymbol("_SLPSSetFrontProcessWithOptions") else {
        return .failure
    }

    let function = unsafeBitCast(symbol, to: MTSetFrontProcessWithOptionsFunction.self)
    return function(psn, wid, mode)
}

@discardableResult
func MTPostEventRecordTo(_ psn: UnsafeMutablePointer<ProcessSerialNumber>, _ bytes: UnsafeMutablePointer<UInt8>) -> CGError {
    guard let symbol = MTSkyLightSymbol("SLPSPostEventRecordTo") else {
        return .failure
    }

    let function = unsafeBitCast(symbol, to: MTPostEventRecordToFunction.self)
    return function(psn, bytes)
}

private func MTSkyLightSymbol(_ name: String) -> UnsafeMutableRawPointer? {
    guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else {
        return nil
    }

    return dlsym(handle, name)
}

enum MTMakeKeyWindowEvent {
    static let bufferSize = 0x100
    static let lengthOffset = 0x04
    static let recordLength: UInt8 = 0xf8
    static let eventTypeOffset = 0x08
    static let leftMouseDown: UInt8 = 0x01
    static let leftMouseUp: UInt8 = 0x02
    static let windowLocationOffset = 0x20
    static let windowIdOffset = 0x3c
    static let unknownFlagOffset = 0x3a
    static let unknownFlagValue: UInt8 = 0x10
    static let offContentPoint = CGPoint(x: -1, y: -1)
}

func MTMakeKeyWindow(_ psn: inout ProcessSerialNumber, _ windowNumber: CGWindowID) {
    var windowNumber = windowNumber
    var point = MTMakeKeyWindowEvent.offContentPoint
    var bytes = [UInt8](repeating: 0, count: MTMakeKeyWindowEvent.bufferSize)
    bytes[MTMakeKeyWindowEvent.lengthOffset] = MTMakeKeyWindowEvent.recordLength
    bytes[MTMakeKeyWindowEvent.unknownFlagOffset] = MTMakeKeyWindowEvent.unknownFlagValue
    memcpy(&bytes[MTMakeKeyWindowEvent.windowIdOffset], &windowNumber, MemoryLayout<CGWindowID>.size)
    memcpy(&bytes[MTMakeKeyWindowEvent.windowLocationOffset], &point, MemoryLayout<CGPoint>.size)

    bytes[MTMakeKeyWindowEvent.eventTypeOffset] = MTMakeKeyWindowEvent.leftMouseDown
    MTPostEventRecordTo(&psn, &bytes)
    bytes[MTMakeKeyWindowEvent.eventTypeOffset] = MTMakeKeyWindowEvent.leftMouseUp
    MTPostEventRecordTo(&psn, &bytes)
}

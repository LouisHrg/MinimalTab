import CoreGraphics
import Darwin
import Foundation

final class WindowServerWindowResolver {
    private typealias MainConnectionFunction = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpacesFunction = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopyWindowsWithOptionsAndTagsFunction = @convention(c) (
        Int32,
        UInt32,
        CFArray,
        UInt32,
        UnsafeMutablePointer<UInt64>,
        UnsafeMutablePointer<UInt64>
    ) -> Unmanaged<CFArray>?

    let windowNumbers: Set<CGWindowID>

    private let handle: UnsafeMutableRawPointer?

    init() {
        handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

        guard let handle,
              let mainConnectionSymbol = dlsym(handle, "SLSMainConnectionID") ?? dlsym(handle, "CGSMainConnectionID"),
              let copyManagedDisplaySpacesSymbol = dlsym(handle, "SLSCopyManagedDisplaySpaces") ?? dlsym(handle, "CGSCopyManagedDisplaySpaces"),
              let copyWindowsSymbol = dlsym(handle, "SLSCopyWindowsWithOptionsAndTags") ?? dlsym(handle, "CGSCopyWindowsWithOptionsAndTags") else {
            windowNumbers = []
            return
        }

        let mainConnection = unsafeBitCast(
            mainConnectionSymbol,
            to: MainConnectionFunction.self
        )
        let copyManagedDisplaySpaces = unsafeBitCast(
            copyManagedDisplaySpacesSymbol,
            to: CopyManagedDisplaySpacesFunction.self
        )
        let copyWindows = unsafeBitCast(
            copyWindowsSymbol,
            to: CopyWindowsWithOptionsAndTagsFunction.self
        )

        let connectionID = mainConnection()
        windowNumbers = Self.windowNumbers(
            connectionID: connectionID,
            managedDisplaySpaces: copyManagedDisplaySpaces(connectionID)?.takeRetainedValue(),
            copyWindows: copyWindows
        )
    }

    deinit {
        if let handle {
            dlclose(handle)
        }
    }

    private static func windowNumbers(
        connectionID: Int32,
        managedDisplaySpaces: CFArray?,
        copyWindows: CopyWindowsWithOptionsAndTagsFunction
    ) -> Set<CGWindowID> {
        guard let displays = managedDisplaySpaces as? [[String: Any]] else {
            return []
        }

        return displays.reduce(into: Set<CGWindowID>()) { result, display in
            guard let spaces = display["Spaces"] as? [[String: Any]] else {
                return
            }

            for space in spaces {
                guard let spaceID = uint64(space["id64"]) ?? uint64(space["ManagedSpaceID"]) else {
                    continue
                }

                windows(
                    inSpaceID: spaceID,
                    connectionID: connectionID,
                    copyWindows: copyWindows
                ).forEach {
                    result.insert($0)
                }
            }
        }
    }

    private static func windows(
        inSpaceID spaceID: UInt64,
        connectionID: Int32,
        copyWindows: CopyWindowsWithOptionsAndTagsFunction
    ) -> [CGWindowID] {
        let spaces = [NSNumber(value: spaceID)] as CFArray
        var setTags: UInt64 = 0
        var clearTags: UInt64 = 0

        guard let windows = copyWindows(
            connectionID,
            0,
            spaces,
            0,
            &setTags,
            &clearTags
        )?.takeRetainedValue() as? [NSNumber] else {
            return []
        }

        return windows.map { $0.uint32Value }
    }

    private static func uint64(_ value: Any?) -> UInt64? {
        if let value = value as? UInt64 {
            return value
        }

        if let value = value as? UInt32 {
            return UInt64(value)
        }

        if let value = value as? Int {
            return UInt64(value)
        }

        if let value = value as? NSNumber {
            return value.uint64Value
        }

        return nil
    }
}

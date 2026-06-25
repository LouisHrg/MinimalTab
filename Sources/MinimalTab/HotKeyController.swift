import Carbon.HIToolbox
import Foundation

final class HotKeyController: @unchecked Sendable {
    enum Direction: Sendable {
        case forward
        case backward
    }

    var onHotKey: ((Direction) -> Void)?

    private var forwardHotKey: EventHotKeyRef?
    private var backwardHotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    deinit {
        if let forwardHotKey {
            UnregisterEventHotKey(forwardHotKey)
        }

        if let backwardHotKey {
            UnregisterEventHotKey(backwardHotKey)
        }

        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    func register() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: OSType(kEventHotKeyPressed)
        )

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let handler: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else {
                return noErr
            }

            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )

            guard status == noErr else {
                return status
            }

            let controller = Unmanaged<HotKeyController>.fromOpaque(userData).takeUnretainedValue()

            let direction: Direction?
            switch hotKeyID.id {
            case 1:
                direction = .forward
            case 2:
                direction = .backward
            default:
                direction = nil
            }

            if let direction {
                Task { @MainActor in
                    controller.onHotKey?(direction)
                }
            }

            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            selfPointer,
            &eventHandler
        )

        let forwardID = EventHotKeyID(signature: fourCharacterCode("MTAB"), id: 1)
        let backwardID = EventHotKeyID(signature: fourCharacterCode("MTAB"), id: 2)

        RegisterEventHotKey(
            UInt32(kVK_Tab),
            UInt32(optionKey),
            forwardID,
            GetApplicationEventTarget(),
            0,
            &forwardHotKey
        )

        RegisterEventHotKey(
            UInt32(kVK_Tab),
            UInt32(optionKey | shiftKey),
            backwardID,
            GetApplicationEventTarget(),
            0,
            &backwardHotKey
        )
    }

    private func fourCharacterCode(_ string: String) -> OSType {
        string.utf8.reduce(0) { result, character in
            (result << 8) + OSType(character)
        }
    }
}

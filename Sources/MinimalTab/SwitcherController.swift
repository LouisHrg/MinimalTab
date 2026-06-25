import AppKit
import Carbon.HIToolbox

@MainActor
final class SwitcherController {
    private let repository: AppRepository
    private let window: SwitcherWindow
    private let contentView = SwitcherContentView()

    private var candidates: [AppCandidate] = []
    private var selectedIndex = 0
    private var localMonitor: Any?

    init(repository: AppRepository) {
        self.repository = repository
        self.window = SwitcherWindow()
        self.window.contentView = contentView
    }

    var isVisible: Bool {
        window.isVisible
    }

    func handleHotKey(direction: HotKeyController.Direction) {
        if isVisible {
            moveSelection(direction)
        } else {
            open(direction: direction)
        }
    }

    private func open(direction: HotKeyController.Direction) {
        candidates = repository.candidates()

        guard !candidates.isEmpty else {
            return
        }

        selectedIndex = repository.suggestedInitialSelection(in: candidates)

        if direction == .backward {
            selectedIndex = candidates.index(beforeWrapping: selectedIndex)
        }

        render()

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        installLocalMonitor()
        pollForModifierRelease()
    }

    private func moveSelection(_ direction: HotKeyController.Direction) {
        guard !candidates.isEmpty else {
            return
        }

        switch direction {
        case .forward:
            selectedIndex = candidates.index(afterWrapping: selectedIndex)
        case .backward:
            selectedIndex = candidates.index(beforeWrapping: selectedIndex)
        }

        render()
    }

    private func render() {
        let shouldAnimateResize = window.isVisible
        contentView.update(candidates: candidates, selectedIndex: selectedIndex)
        updateWindowFrame(contentSize: contentView.fittingSize, animated: shouldAnimateResize)
    }

    private func updateWindowFrame(contentSize: NSSize, animated: Bool) {
        let targetFrame = centeredFrame(contentSize: contentSize)

        guard animated else {
            window.setFrame(targetFrame, display: true)
            return
        }

        guard window.frame.size != targetFrame.size else {
            window.setFrameOrigin(targetFrame.origin)
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.20
            context.allowsImplicitAnimation = true
            window.animator().setFrame(targetFrame, display: true)
        }
    }

    private func centeredFrame(contentSize: NSSize) -> NSRect {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            return NSRect(origin: window.frame.origin, size: contentSize)
        }

        let screenFrame = screen.visibleFrame
        let origin = NSPoint(
            x: screenFrame.midX - contentSize.width / 2,
            y: screenFrame.midY - contentSize.height / 2
        )

        return NSRect(origin: origin, size: contentSize)
    }

    private func commit() {
        guard candidates.indices.contains(selectedIndex) else {
            cancel()
            return
        }

        let candidate = candidates[selectedIndex]
        closeOverlay()

        candidate.activate()
    }

    private func cancel() {
        closeOverlay()
    }

    private func closeOverlay() {
        removeLocalMonitor()
        window.orderOut(nil)
        candidates = []
        selectedIndex = 0
    }

    private func installLocalMonitor() {
        removeLocalMonitor()

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.isVisible else {
                return event
            }

            return self.handle(event: event)
        }
    }

    private func removeLocalMonitor() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }

        localMonitor = nil
    }

    private func handle(event: NSEvent) -> NSEvent? {
        switch event.type {
        case .flagsChanged:
            if !event.modifierFlags.contains(.option) {
                commit()
            }
            return nil

        case .keyDown:
            switch Int(event.keyCode) {
            case kVK_Tab:
                let direction: HotKeyController.Direction = event.modifierFlags.contains(.shift) ? .backward : .forward
                moveSelection(direction)
                return nil
            case kVK_LeftArrow, kVK_UpArrow:
                moveSelection(.backward)
                return nil
            case kVK_RightArrow, kVK_DownArrow:
                moveSelection(.forward)
                return nil
            case kVK_Return, kVK_Space:
                commit()
                return nil
            case kVK_Escape:
                cancel()
                return nil
            default:
                return nil
            }

        default:
            return event
        }
    }

    private func pollForModifierRelease() {
        guard isVisible else {
            return
        }

        if !Self.isOptionKeyPressed() {
            commit()
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.pollForModifierRelease()
        }
    }

    private static func isOptionKeyPressed() -> Bool {
        CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Option)) ||
            CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_RightOption))
    }
}

private extension Array {
    func index(afterWrapping index: Int) -> Int {
        guard !isEmpty else {
            return 0
        }

        return (index + 1) % count
    }

    func index(beforeWrapping index: Int) -> Int {
        guard !isEmpty else {
            return 0
        }

        return (index - 1 + count) % count
    }
}

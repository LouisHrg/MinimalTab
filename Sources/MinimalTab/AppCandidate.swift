import AppKit
import ApplicationServices
import UniformTypeIdentifiers

struct AppCandidate: Identifiable {
    let id: String
    let app: NSRunningApplication
    let appName: String
    let windowTitle: String?
    let windowNumber: CGWindowID?
    let icon: NSImage
    let axApp: AXUIElement?
    let axWindow: AXUIElement?
    let isMinimized: Bool

    var title: String {
        windowTitle ?? appName
    }

    var subtitle: String? {
        windowTitle == nil ? nil : appName
    }

    init(
        app: NSRunningApplication,
        axApp: AXUIElement? = nil,
        axWindow: AXUIElement? = nil,
        windowTitle: String? = nil,
        windowNumber: CGWindowID? = nil,
        windowIndex: Int? = nil,
        isMinimized: Bool = false
    ) {
        let pid = app.processIdentifier
        self.id = windowNumber.map { "\(pid)-window-\($0)" } ?? windowIndex.map { "\(pid)-window-\($0)" } ?? "\(pid)-app"
        self.app = app
        self.appName = app.localizedName ?? "Application"
        self.windowTitle = windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.windowNumber = windowNumber
        self.icon = app.icon ?? NSWorkspace.shared.icon(for: .applicationBundle)
        self.axApp = axApp
        self.axWindow = axWindow
        self.isMinimized = isMinimized
    }

    @MainActor
    func activate() {
        if let windowNumber {
            var psn = ProcessSerialNumber()
            if MTGetProcessForPID(app.processIdentifier, &psn) == noErr {
                let focusResult = MTSetFrontProcessWithOptions(
                    &psn,
                    windowNumber,
                    MTSetFrontProcessMode.userGenerated.rawValue
                )

                if focusResult == .success {
                    MTMakeKeyWindow(&psn, windowNumber)
                } else {
                    app.activate(options: [.activateIgnoringOtherApps])
                }
            } else {
                app.activate(options: [.activateIgnoringOtherApps])
            }
        } else {
            app.activate(options: [.activateIgnoringOtherApps])
        }

        if let axWindow, let axApp {
            if isMinimized {
                AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }

            AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, axWindow)
            AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

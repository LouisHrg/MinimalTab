import AppKit
import ApplicationServices

@MainActor
final class AppRepository {
    private var activationHistory: [pid_t] = []
    private let ownBundleIdentifier = Bundle.main.bundleIdentifier
    private let minimumWindowSize: CGFloat = 80

    init() {
        seedActivationHistory()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(applicationDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    func candidates() -> [AppCandidate] {
        let windowInfos = cgWindowInfosByPID()

        return runningApps().flatMap { app in
            let windows = windowCandidates(for: app, cgWindowInfos: windowInfos[app.processIdentifier] ?? [])
            return windows.isEmpty ? [AppCandidate(app: app)] : windows
        }
    }

    func requestAccessibilityPermissionIfNeeded() {
        let options = [
            "AXTrustedCheckOptionPrompt": true
        ] as CFDictionary

        AXIsProcessTrustedWithOptions(options)
    }

    private func runningApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { app in
                app.activationPolicy == .regular &&
                    !app.isTerminated &&
                    app.bundleIdentifier != ownBundleIdentifier
            }
            .sorted { lhs, rhs in
            let lhsRank = activationHistory.firstIndex(of: lhs.processIdentifier) ?? Int.max
            let rhsRank = activationHistory.firstIndex(of: rhs.processIdentifier) ?? Int.max

            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }

            let lhsName = lhs.localizedName ?? ""
            let rhsName = rhs.localizedName ?? ""
            return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
        }
    }

    func suggestedInitialSelection(in candidates: [AppCandidate]) -> Int {
        guard !candidates.isEmpty else {
            return 0
        }

        return candidates.count > 1 ? 1 : 0
    }

    private func seedActivationHistory() {
        if let frontmostApp = NSWorkspace.shared.frontmostApplication {
            remember(frontmostApp)
        }
    }

    @objc private func applicationDidActivate(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }

        remember(app)
    }

    private func remember(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        activationHistory.removeAll { $0 == pid }
        activationHistory.insert(pid, at: 0)

        if activationHistory.count > 80 {
            activationHistory.removeLast(activationHistory.count - 80)
        }
    }

    private func windowCandidates(for app: NSRunningApplication, cgWindowInfos: [CGWindowInfo]) -> [AppCandidate] {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        let axWindows = axWindowInfos(for: axApp, app: app)

        if !axWindows.isEmpty {
            let candidates = axWindowCandidates(
                for: app,
                axApp: axApp,
                axWindows: axWindows,
                cgWindowInfos: cgWindowInfos
            )

            if !candidates.isEmpty {
                return candidates
            }
        }

        if !cgWindowInfos.isEmpty {
            var reusableAXWindows = axWindows

            return cgWindowInfos.enumerated().map { index, windowInfo in
                let axWindow = takeBestMatchingAXWindow(
                    for: windowInfo,
                    from: &reusableAXWindows
                )
                let title = axWindow?.title ?? windowInfo.title

                return AppCandidate(
                    app: app,
                    axApp: axWindow == nil ? nil : axApp,
                    axWindow: axWindow?.element,
                    windowTitle: title,
                    windowNumber: windowInfo.windowNumber,
                    windowIndex: index,
                    isMinimized: axWindow?.isMinimized ?? false
                )
            }
        }

        return axWindows.enumerated().map { index, windowInfo in
            AppCandidate(
                app: app,
                axApp: axApp,
                axWindow: windowInfo.element,
                windowTitle: windowInfo.title,
                windowIndex: index,
                isMinimized: windowInfo.isMinimized
            )
        }
    }

    private func axWindowCandidates(
        for app: NSRunningApplication,
        axApp: AXUIElement,
        axWindows: [AXWindowInfo],
        cgWindowInfos: [CGWindowInfo]
    ) -> [AppCandidate] {
        var reusableCGWindows = cgWindowInfos

        return axWindows.enumerated().compactMap { index, axWindow in
            guard isDisplayable(axWindow) else {
                return nil
            }

            let cgWindow = takeBestMatchingCGWindow(
                for: axWindow,
                from: &reusableCGWindows
            )

            if !cgWindowInfos.isEmpty && cgWindow == nil && !isOnAnyScreen(axWindow.frame) {
                return nil
            }

            return AppCandidate(
                app: app,
                axApp: axApp,
                axWindow: axWindow.element,
                windowTitle: axWindow.title ?? cgWindow?.title,
                windowNumber: cgWindow?.windowNumber,
                windowIndex: index,
                isMinimized: axWindow.isMinimized
            )
        }
    }

    private func cgWindowInfosByPID() -> [pid_t: [CGWindowInfo]] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawWindowInfos = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }

        return rawWindowInfos
            .compactMap(CGWindowInfo.init(rawValue:))
            .filter { $0.layer == 0 && $0.width >= minimumWindowSize && $0.height >= minimumWindowSize }
            .reduce(into: [pid_t: [CGWindowInfo]]()) { result, windowInfo in
                result[windowInfo.ownerPID, default: []].append(windowInfo)
            }
    }

    private func axWindowInfos(for axApp: AXUIElement, app: NSRunningApplication) -> [AXWindowInfo] {
        guard let windows = attribute(axApp, kAXWindowsAttribute) as? [AXUIElement] else {
            return []
        }

        return windows.map { window in
            AXWindowInfo(
                element: window,
                title: bestTitle(for: window, app: app),
                frame: frameAttribute(for: window),
                isMinimized: boolAttribute(window, kAXMinimizedAttribute)
            )
        }
    }

    private func takeBestMatchingAXWindow(for windowInfo: CGWindowInfo, from windows: inout [AXWindowInfo]) -> AXWindowInfo? {
        guard !windows.isEmpty else {
            return nil
        }

        let bestIndex = windows.indices.max { lhs, rhs in
            matchScore(candidate: windows[lhs], cgWindowInfo: windowInfo) <
                matchScore(candidate: windows[rhs], cgWindowInfo: windowInfo)
        }

        guard let bestIndex else {
            return nil
        }

        return windows.remove(at: bestIndex)
    }

    private func takeBestMatchingCGWindow(for axWindow: AXWindowInfo, from windows: inout [CGWindowInfo]) -> CGWindowInfo? {
        guard !windows.isEmpty else {
            return nil
        }

        let bestIndex = windows.indices.max { lhs, rhs in
            matchScore(candidate: axWindow, cgWindowInfo: windows[lhs]) <
                matchScore(candidate: axWindow, cgWindowInfo: windows[rhs])
        }

        guard let bestIndex else {
            return nil
        }

        return windows.remove(at: bestIndex)
    }

    private func matchScore(candidate: AXWindowInfo, cgWindowInfo: CGWindowInfo) -> CGFloat {
        var score: CGFloat = 0

        if let axTitle = candidate.title, let cgTitle = cgWindowInfo.title, axTitle == cgTitle {
            score += 1_000
        }

        guard let axFrame = candidate.frame else {
            return score
        }

        let intersection = axFrame.intersection(cgWindowInfo.frame)
        if !intersection.isNull && !intersection.isEmpty {
            let intersectionArea = intersection.width * intersection.height
            let smallerArea = min(axFrame.width * axFrame.height, cgWindowInfo.frame.width * cgWindowInfo.frame.height)
            if smallerArea > 0 {
                score += 500 * (intersectionArea / smallerArea)
            }
        }

        let sizeDelta = abs(axFrame.width - cgWindowInfo.frame.width) + abs(axFrame.height - cgWindowInfo.frame.height)
        let centerDelta = hypot(axFrame.midX - cgWindowInfo.frame.midX, axFrame.midY - cgWindowInfo.frame.midY)
        score -= min(sizeDelta, 1_000)
        score -= min(centerDelta / 4, 1_000)

        return score
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> Any? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)

        guard error == .success else {
            return nil
        }

        return value
    }

    private func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        (attribute(element, name) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    private func boolAttribute(_ element: AXUIElement, _ name: String) -> Bool {
        (attribute(element, name) as? Bool) ?? false
    }

    private func isDisplayable(_ window: AXWindowInfo) -> Bool {
        guard !window.isMinimized else {
            return false
        }

        guard let frame = window.frame else {
            return true
        }

        return frame.width >= minimumWindowSize && frame.height >= minimumWindowSize
    }

    private func isOnAnyScreen(_ frame: CGRect?) -> Bool {
        guard let frame else {
            return true
        }

        return NSScreen.screens.contains { screen in
            screen.frame.intersects(frame)
        }
    }

    private func bestTitle(for window: AXUIElement, app: NSRunningApplication) -> String? {
        let appName = app.localizedName ?? "Application"
        let axTitle = meaningfulWindowTitle(stringAttribute(window, kAXTitleAttribute), appName: appName)
        let documentTitle = titleFromDocumentAttribute(window)

        if app.bundleIdentifier == "com.apple.finder", let documentTitle {
            return documentTitle
        }

        return axTitle ??
            documentTitle ??
            stringAttribute(window, kAXDescriptionAttribute)
    }

    private func meaningfulWindowTitle(_ title: String?, appName: String) -> String? {
        guard let title else {
            return nil
        }

        if title == appName || title == "Window" {
            return nil
        }

        return title
    }

    private func titleFromDocumentAttribute(_ window: AXUIElement) -> String? {
        guard let document = stringAttribute(window, kAXDocumentAttribute) else {
            return nil
        }

        if let url = URL(string: document), !url.lastPathComponent.isEmpty {
            return url.deletingPathExtension().lastPathComponent.nilIfEmpty
        }

        return URL(fileURLWithPath: document).deletingPathExtension().lastPathComponent.nilIfEmpty
    }

    private func frameAttribute(for window: AXUIElement) -> CGRect? {
        guard let position = pointAttribute(window, kAXPositionAttribute),
              let size = sizeAttribute(window, kAXSizeAttribute) else {
            return nil
        }

        return CGRect(origin: position, size: size)
    }

    private func pointAttribute(_ element: AXUIElement, _ name: String) -> CGPoint? {
        guard let value = axValueAttribute(element, name) else {
            return nil
        }

        var point = CGPoint.zero
        guard AXValueGetValue(value, .cgPoint, &point) else {
            return nil
        }

        return point
    }

    private func sizeAttribute(_ element: AXUIElement, _ name: String) -> CGSize? {
        guard let value = axValueAttribute(element, name) else {
            return nil
        }

        var size = CGSize.zero
        guard AXValueGetValue(value, .cgSize, &size) else {
            return nil
        }

        return size
    }

    private func axValueAttribute(_ element: AXUIElement, _ name: String) -> AXValue? {
        guard let value = attribute(element, name) else {
            return nil
        }

        let cfValue = value as CFTypeRef
        guard CFGetTypeID(cfValue) == AXValueGetTypeID() else {
            return nil
        }

        return (value as! AXValue)
    }
}

private struct CGWindowInfo {
    let windowNumber: CGWindowID
    let ownerPID: pid_t
    let title: String?
    let layer: Int
    let frame: CGRect

    var width: CGFloat {
        frame.width
    }

    var height: CGFloat {
        frame.height
    }

    init?(rawValue: [String: Any]) {
        guard let windowNumberValue = rawValue["kCGWindowNumber"],
              let ownerPIDValue = rawValue["kCGWindowOwnerPID"],
              let layerValue = rawValue["kCGWindowLayer"],
              let bounds = rawValue["kCGWindowBounds"] as? [String: Any],
              let windowNumber = Self.uint32(windowNumberValue),
              let ownerPID = Self.pid(ownerPIDValue),
              let layer = Self.int(layerValue) else {
            return nil
        }

        self.windowNumber = windowNumber
        self.ownerPID = ownerPID
        self.title = (rawValue["kCGWindowName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.layer = layer
        self.frame = CGRect(
            x: Self.cgFloat(bounds["X"]) ?? 0,
            y: Self.cgFloat(bounds["Y"]) ?? 0,
            width: Self.cgFloat(bounds["Width"]) ?? 0,
            height: Self.cgFloat(bounds["Height"]) ?? 0
        )
    }

    private static func uint32(_ value: Any) -> UInt32? {
        if let value = value as? UInt32 {
            return value
        }

        if let value = value as? NSNumber {
            return value.uint32Value
        }

        return nil
    }

    private static func pid(_ value: Any) -> pid_t? {
        if let value = value as? pid_t {
            return value
        }

        if let value = value as? NSNumber {
            return value.int32Value
        }

        return nil
    }

    private static func int(_ value: Any) -> Int? {
        if let value = value as? Int {
            return value
        }

        if let value = value as? NSNumber {
            return value.intValue
        }

        return nil
    }

    private static func cgFloat(_ value: Any?) -> CGFloat? {
        if let value = value as? CGFloat {
            return value
        }

        if let value = value as? NSNumber {
            return CGFloat(value.doubleValue)
        }

        return nil
    }
}

private struct AXWindowInfo {
    let element: AXUIElement
    let title: String?
    let frame: CGRect?
    let isMinimized: Bool
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

import AppKit
import ApplicationServices

@MainActor
final class AppRepository {
    private var activationHistory: [pid_t] = []
    private var titleCacheByWindowNumber: [CGWindowID: String] = [:]
    private var titleCacheByFrameSignature: [String: String] = [:]
    private let ownBundleIdentifier = Bundle.main.bundleIdentifier
    private let minimumWindowSize: CGFloat = 80
    private let finderBundleIdentifier = "com.apple.finder"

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
        let userWindowNumbers = WindowServerWindowResolver().windowNumbers
        let windowInfos = cgWindowInfosByPID(userWindowNumbers: userWindowNumbers)

        return runningApps().flatMap { app in
            windowCandidates(
                for: app,
                cgWindowInfos: windowInfos[app.processIdentifier] ?? []
            )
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

    private func windowCandidates(
        for app: NSRunningApplication,
        cgWindowInfos: [CGWindowInfo]
    ) -> [AppCandidate] {
        let cgWindowInfos = titledWindowInfos(cgWindowInfos, for: app)
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        let axWindows = axWindowInfos(for: axApp, app: app)

        if app.bundleIdentifier == finderBundleIdentifier {
            return finderWindowCandidates(
                for: app,
                axApp: axApp,
                cgWindowInfos: cgWindowInfos,
                axWindows: axWindows
            )
        }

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
            return cgWindowCandidates(
                for: app,
                axApp: axApp,
                cgWindowInfos: cgWindowInfos,
                axWindows: axWindows
            )
        }

        return axWindows.enumerated().map { index, windowInfo in
            AppCandidate(
                app: app,
                axApp: axApp,
                axWindow: windowInfo.element,
                windowTitle: resolvedTitle(
                    windowInfo.title,
                    app: app,
                    windowNumber: nil,
                    frame: windowInfo.frame
                ),
                windowIndex: index,
                isMinimized: windowInfo.isMinimized
            )
        }
    }

    private func cgWindowCandidates(
        for app: NSRunningApplication,
        axApp: AXUIElement,
        cgWindowInfos: [CGWindowInfo],
        axWindows: [AXWindowInfo]
    ) -> [AppCandidate] {
        var reusableAXWindows = axWindows

        return cgWindowInfos.enumerated().map { index, windowInfo in
            let axWindow = takeBestMatchingAXWindow(
                for: windowInfo,
                from: &reusableAXWindows
            )
            let title = resolvedTitle(
                axWindow?.title ?? windowInfo.title,
                app: app,
                windowNumber: windowInfo.windowNumber,
                frame: windowInfo.frame
            )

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

    private func finderWindowCandidates(
        for app: NSRunningApplication,
        axApp: AXUIElement,
        cgWindowInfos: [CGWindowInfo],
        axWindows: [AXWindowInfo]
    ) -> [AppCandidate] {
        let axCandidates = axWindowCandidates(
            for: app,
            axApp: axApp,
            axWindows: axWindows,
            cgWindowInfos: cgWindowInfos,
            requiresCGMatch: false
        )
        let axWindowNumbers = Set(axCandidates.compactMap(\.windowNumber))
        let missingCGWindowInfos = cgWindowInfos.filter { windowInfo in
            !axWindowNumbers.contains(windowInfo.windowNumber)
        }

        return axCandidates + cgWindowCandidates(
            for: app,
            axApp: axApp,
            cgWindowInfos: missingCGWindowInfos,
            axWindows: []
        )
    }

    private func axWindowCandidates(
        for app: NSRunningApplication,
        axApp: AXUIElement,
        axWindows: [AXWindowInfo],
        cgWindowInfos: [CGWindowInfo],
        requiresCGMatch: Bool = true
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

            if requiresCGMatch && !cgWindowInfos.isEmpty && cgWindow == nil {
                return nil
            }
            let windowNumber = cgWindow?.windowNumber ?? axWindow.windowNumber

            return AppCandidate(
                app: app,
                axApp: axApp,
                axWindow: axWindow.element,
                windowTitle: resolvedTitle(
                    axWindow.title ?? cgWindow?.title,
                    app: app,
                    windowNumber: windowNumber,
                    frame: axWindow.frame ?? cgWindow?.frame
                ),
                windowNumber: windowNumber,
                windowIndex: index,
                isMinimized: axWindow.isMinimized
            )
        }
    }

    private func cgWindowInfosByPID(userWindowNumbers: Set<CGWindowID>) -> [pid_t: [CGWindowInfo]] {
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let rawWindowInfos = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }

        return rawWindowInfos
            .compactMap(CGWindowInfo.init(rawValue:))
            .filter { isUsableCGWindow($0, userWindowNumbers: userWindowNumbers) }
            .reduce(into: [pid_t: [CGWindowInfo]]()) { result, windowInfo in
                result[windowInfo.ownerPID, default: []].append(windowInfo)
            }
    }

    private func titledWindowInfos(_ windowInfos: [CGWindowInfo], for app: NSRunningApplication) -> [CGWindowInfo] {
        guard app.bundleIdentifier == finderBundleIdentifier else {
            return windowInfos
        }

        var finderWindows = FinderWindowTitleProvider().windows()

        return windowInfos.map { windowInfo in
            guard windowInfo.title == nil,
                  let title = takeBestMatchingFinderTitle(for: windowInfo, from: &finderWindows) else {
                return windowInfo
            }

            return windowInfo.replacingTitle(title)
        }
    }

    private func takeBestMatchingFinderTitle(
        for windowInfo: CGWindowInfo,
        from finderWindows: inout [FinderWindowTitleProvider.Window]
    ) -> String? {
        guard !finderWindows.isEmpty else {
            return nil
        }

        let scores = finderWindows.indices.map { index in
            (index: index, score: frameMatchScore(windowInfo.frame, finderWindows[index].frame))
        }

        guard let bestMatch = scores.max(by: { $0.score < $1.score }),
              bestMatch.score >= 100 else {
            return nil
        }

        return finderWindows.remove(at: bestMatch.index).title
    }

    private func frameMatchScore(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let intersection = lhs.intersection(rhs)
        var score: CGFloat = 0

        if !intersection.isNull && !intersection.isEmpty {
            let intersectionArea = intersection.width * intersection.height
            let smallerArea = min(lhs.width * lhs.height, rhs.width * rhs.height)
            if smallerArea > 0 {
                score += 500 * (intersectionArea / smallerArea)
            }
        }

        let sizeDelta = abs(lhs.width - rhs.width) + abs(lhs.height - rhs.height)
        let centerDelta = hypot(lhs.midX - rhs.midX, lhs.midY - rhs.midY)
        score -= min(sizeDelta, 1_000)
        score -= min(centerDelta / 4, 1_000)

        return score
    }

    private func resolvedTitle(
        _ rawTitle: String?,
        app: NSRunningApplication,
        windowNumber: CGWindowID?,
        frame: CGRect?
    ) -> String? {
        let appName = app.localizedName ?? "Application"
        let title = meaningfulWindowTitle(
            rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            appName: appName
        )
        let frameSignature = frame.map { titleCacheKey(app: app, frame: $0) }

        if let title {
            if let windowNumber {
                titleCacheByWindowNumber[windowNumber] = title
            }

            if let frameSignature {
                titleCacheByFrameSignature[frameSignature] = title
            }

            return title
        }

        if let windowNumber,
           let cachedTitle = titleCacheByWindowNumber[windowNumber] {
            return cachedTitle
        }

        if let frameSignature,
           let cachedTitle = titleCacheByFrameSignature[frameSignature] {
            return cachedTitle
        }

        return nil
    }

    private func titleCacheKey(app: NSRunningApplication, frame: CGRect) -> String {
        let appID = app.bundleIdentifier ?? String(app.processIdentifier)

        return [
            appID,
            String(Int((frame.origin.x / 8).rounded())),
            String(Int((frame.origin.y / 8).rounded())),
            String(Int((frame.width / 8).rounded())),
            String(Int((frame.height / 8).rounded()))
        ].joined(separator: "|")
    }

    private func axWindowInfos(for axApp: AXUIElement, app: NSRunningApplication) -> [AXWindowInfo] {
        let windows = axWindowElements(for: axApp, app: app)
        let windowInfos = windows.map { window in
            AXWindowInfo(
                element: window,
                windowNumber: windowNumber(for: window),
                title: bestTitle(for: window, app: app),
                subrole: stringAttribute(window, kAXSubroleAttribute),
                frame: frameAttribute(for: window),
                isMinimized: boolAttribute(window, kAXMinimizedAttribute)
            )
        }

        return deduplicated(windowInfos)
    }

    private func axWindowElements(for axApp: AXUIElement, app: NSRunningApplication) -> [AXUIElement] {
        var windows = (attribute(axApp, kAXWindowsAttribute) as? [AXUIElement]) ?? []

        if app.bundleIdentifier == finderBundleIdentifier {
            windows.append(contentsOf: bruteForceAXWindows(for: app.processIdentifier))
        }

        return deduplicatedAXElements(windows)
    }

    private func bruteForceAXWindows(for pid: pid_t) -> [AXUIElement] {
        typealias AXUIElementID = UInt64

        var remoteToken = Data(count: 20)
        remoteToken.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        remoteToken.replaceSubrange(4..<8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
        remoteToken.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636f636f)) { Data($0) })

        var windows: [AXUIElement] = []
        let startedAt = CFAbsoluteTimeGetCurrent()

        for elementID: AXUIElementID in 0..<10_000 {
            remoteToken.replaceSubrange(12..<20, with: withUnsafeBytes(of: elementID) { Data($0) })

            guard let window = MTAXUIElementCreateWithRemoteToken(remoteToken as CFData)?.takeRetainedValue(),
                  let subrole = stringAttribute(window, kAXSubroleAttribute),
                  ["AXStandardWindow", "AXDialog"].contains(subrole) else {
                if CFAbsoluteTimeGetCurrent() - startedAt > 0.20 {
                    break
                }
                continue
            }

            windows.append(window)

            if CFAbsoluteTimeGetCurrent() - startedAt > 0.20 {
                break
            }
        }

        return windows
    }

    private func deduplicatedAXElements(_ windows: [AXUIElement]) -> [AXUIElement] {
        var seenWindowNumbers = Set<CGWindowID>()
        var seenElements: [AXUIElement] = []

        return windows.filter { window in
            if let windowNumber = windowNumber(for: window), windowNumber != 0 {
                guard !seenWindowNumbers.contains(windowNumber) else {
                    return false
                }

                seenWindowNumbers.insert(windowNumber)
                return true
            }

            guard !seenElements.contains(where: { CFEqual($0, window) }) else {
                return false
            }

            seenElements.append(window)
            return true
        }
    }

    private func windowNumber(for window: AXUIElement) -> CGWindowID? {
        var windowNumber = CGWindowID(0)
        guard MTAXUIElementGetWindow(window, &windowNumber) == .success,
              windowNumber != 0 else {
            return nil
        }

        return windowNumber
    }

    private func takeBestMatchingAXWindow(for windowInfo: CGWindowInfo, from windows: inout [AXWindowInfo]) -> AXWindowInfo? {
        guard !windows.isEmpty else {
            return nil
        }

        if let exactIndex = windows.firstIndex(where: { $0.windowNumber == windowInfo.windowNumber }) {
            return windows.remove(at: exactIndex)
        }

        let scores = windows.indices.map { index in
            (index: index, score: matchScore(candidate: windows[index], cgWindowInfo: windowInfo))
        }

        guard let bestMatch = scores.max(by: { $0.score < $1.score }),
              bestMatch.score >= 100 else {
            return nil
        }

        return windows.remove(at: bestMatch.index)
    }

    private func takeBestMatchingCGWindow(for axWindow: AXWindowInfo, from windows: inout [CGWindowInfo]) -> CGWindowInfo? {
        guard !windows.isEmpty else {
            return nil
        }

        if let windowNumber = axWindow.windowNumber,
           let exactIndex = windows.firstIndex(where: { $0.windowNumber == windowNumber }) {
            return windows.remove(at: exactIndex)
        }

        let scores = windows.indices.map { index in
            (index: index, score: matchScore(candidate: axWindow, cgWindowInfo: windows[index]))
        }

        guard let bestMatch = scores.max(by: { $0.score < $1.score }),
              bestMatch.score >= 100 else {
            return nil
        }

        return windows.remove(at: bestMatch.index)
    }

    private func matchScore(candidate: AXWindowInfo, cgWindowInfo: CGWindowInfo) -> CGFloat {
        var score: CGFloat = 0

        if candidate.windowNumber == cgWindowInfo.windowNumber {
            score += 2_000
        }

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

        if let subrole = window.subrole,
           !["AXStandardWindow", "AXDialog"].contains(subrole) {
            return false
        }

        guard let frame = window.frame else {
            return true
        }

        return frame.width >= minimumWindowSize && frame.height >= minimumWindowSize
    }

    private func isUsableCGWindow(_ window: CGWindowInfo, userWindowNumbers: Set<CGWindowID>) -> Bool {
        guard window.layer == 0,
              window.width >= minimumWindowSize,
              window.height >= minimumWindowSize else {
            return false
        }

        if !userWindowNumbers.isEmpty {
            return userWindowNumbers.contains(window.windowNumber)
        }

        if window.title != nil || window.isOnscreen {
            return true
        }

        if window.height <= 120 {
            return false
        }

        if Int(window.width) == 500,
           Int(window.height) == 500,
           Int(window.frame.origin.x) == 0 {
            return false
        }

        return window.area >= 300_000
    }

    private func deduplicated(_ windows: [AXWindowInfo]) -> [AXWindowInfo] {
        var seenKeys = Set<String>()

        return windows.filter { window in
            let key = duplicateKey(for: window)
            guard !seenKeys.contains(key) else {
                return false
            }

            seenKeys.insert(key)
            return true
        }
    }

    private func duplicateKey(for window: AXWindowInfo) -> String {
        if let windowNumber = window.windowNumber {
            return "window-\(windowNumber)"
        }

        guard let frame = window.frame else {
            return [
                window.subrole ?? "",
                window.title ?? ""
            ].joined(separator: "|")
        }

        return [
            window.subrole ?? "",
            window.title ?? "",
            String(Int((frame.origin.x / 8).rounded())),
            String(Int((frame.origin.y / 8).rounded())),
            String(Int((frame.width / 8).rounded())),
            String(Int((frame.height / 8).rounded()))
        ].joined(separator: "|")
    }

    private func bestTitle(for window: AXUIElement, app: NSRunningApplication) -> String? {
        let appName = app.localizedName ?? "Application"
        let axTitle = meaningfulWindowTitle(stringAttribute(window, kAXTitleAttribute), appName: appName)
        let documentTitle = titleFromDocumentAttribute(window)

        if app.bundleIdentifier == finderBundleIdentifier, let documentTitle {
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
    let isOnscreen: Bool
    let layer: Int
    let frame: CGRect

    var width: CGFloat {
        frame.width
    }

    var height: CGFloat {
        frame.height
    }

    var area: CGFloat {
        width * height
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
        self.isOnscreen = Self.bool(rawValue["kCGWindowIsOnscreen"])
        self.layer = layer
        self.frame = CGRect(
            x: Self.cgFloat(bounds["X"]) ?? 0,
            y: Self.cgFloat(bounds["Y"]) ?? 0,
            width: Self.cgFloat(bounds["Width"]) ?? 0,
            height: Self.cgFloat(bounds["Height"]) ?? 0
        )
    }

    func replacingTitle(_ title: String) -> CGWindowInfo {
        CGWindowInfo(
            windowNumber: windowNumber,
            ownerPID: ownerPID,
            title: title,
            isOnscreen: isOnscreen,
            layer: layer,
            frame: frame
        )
    }

    private init(
        windowNumber: CGWindowID,
        ownerPID: pid_t,
        title: String?,
        isOnscreen: Bool,
        layer: Int,
        frame: CGRect
    ) {
        self.windowNumber = windowNumber
        self.ownerPID = ownerPID
        self.title = title
        self.isOnscreen = isOnscreen
        self.layer = layer
        self.frame = frame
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

    private static func bool(_ value: Any?) -> Bool {
        if let value = value as? Bool {
            return value
        }

        if let value = value as? NSNumber {
            return value.boolValue
        }

        return false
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
    let windowNumber: CGWindowID?
    let title: String?
    let subrole: String?
    let frame: CGRect?
    let isMinimized: Bool
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

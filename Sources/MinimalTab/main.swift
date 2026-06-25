import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let appRepository = AppRepository()
    private lazy var switcherController = SwitcherController(repository: appRepository)
    private let hotKeyController = HotKeyController()
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureStatusItem()
        appRepository.requestAccessibilityPermissionIfNeeded()

        hotKeyController.onHotKey = { [weak self] direction in
            self?.switcherController.handleHotKey(direction: direction)
        }
        hotKeyController.register()
    }

    private func configureStatusItem() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "MT"
        statusItem.button?.toolTip = "MinimalTab"

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "MinimalTab", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Use Option-Tab", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
        self.statusItem = statusItem
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()

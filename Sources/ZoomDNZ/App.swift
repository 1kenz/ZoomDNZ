import AppKit
import Carbon.HIToolbox

@main
struct ZoomDNZApp {
    @MainActor static func main() {
        #if DEBUG
        if CommandLine.arguments.contains("--self-test") { exit(SelfTest.run()) }
        #endif

        // Single instance: quit silently if an up-to-date copy is already running.⁠​‍⁠‍⁠⁠‍‍‍‍‍⁠⁠⁠​⁠‌‌⁠‍​‌⁠⁠​​⁠⁠‍​​‌‌‍⁠⁠‌​​​‍‍​⁠‌​​‍‍‌⁠‌‍​​‌‍​‌‍​⁠⁠⁠‍​⁠
        // A copy that started before this build was made is stale (typical after ./build.sh): replace it,
        // otherwise `open` would keep the old version alive and the new build would never appear.
        let bundleID = Bundle.main.bundleIdentifier ?? "com.dnz.ZoomDNZ"
        let myPID = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != myPID }
        if !others.isEmpty {
            var builtAt = Date.distantFuture
            if let url = Bundle.main.executableURL,
               let d = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                builtAt = d
            }
            let stale = others.filter { ($0.launchDate ?? .distantFuture) < builtAt }
            if stale.count != others.count { exit(0) }          // an up-to-date copy is running
            stale.forEach { $0.terminate() }
            let deadline = Date().addingTimeInterval(3)
            while stale.contains(where: { !$0.isTerminated }) && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            stale.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

private struct HotKeySpec {
    let keyCode: Int
    let label: String
    let action: @MainActor () -> Void
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var loginItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "ZoomDNZ")
        icon?.isTemplate = true
        statusItem.button?.image = icon

        let menu = NSMenu()
        let capture = NSMenuItem(title: L("Capture Area"), action: #selector(captureArea), keyEquivalent: "a")
        capture.keyEquivalentModifierMask = [.control, .option]
        capture.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: nil)
        menu.addItem(capture)
        let zoom = NSMenuItem(title: L("Zoom (Still)"), action: #selector(startZoom), keyEquivalent: "z")
        zoom.keyEquivalentModifierMask = [.control, .option]
        zoom.image = NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: nil)
        menu.addItem(zoom)
        let draw = NSMenuItem(title: L("Draw on Screen"), action: #selector(startDraw), keyEquivalent: "d")
        draw.keyEquivalentModifierMask = [.control, .option]
        draw.image = NSImage(systemSymbolName: "pencil.tip.crop.circle", accessibilityDescription: nil)
        menu.addItem(draw)
        menu.addItem(.separator())

        let folder = NSMenuItem(title: L("Open Captures Folder"), action: #selector(openFolder), keyEquivalent: "")
        folder.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        menu.addItem(folder)
        let keys = NSMenuItem(title: L("Shortcuts…"), action: #selector(showShortcuts), keyEquivalent: "")
        keys.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)
        menu.addItem(keys)
        let perm = NSMenuItem(title: L("Screen Recording Permission…"), action: #selector(openPermission), keyEquivalent: "")
        perm.image = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil)
        menu.addItem(perm)
        menu.addItem(.separator())
        loginItem = NSMenuItem(title: L("Launch at Login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        loginItem.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let about = NSMenuItem(title: String(format: L("About %@"), "ZoomDNZ"), action: #selector(showAbout), keyEquivalent: "")
        about.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        menu.addItem(about)
        menu.addItem(NSMenuItem(title: L("Quit ZoomDNZ"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.delegate = self
        statusItem.menu = menu

        // Show the shortcut list once on first launch.
        if !UserDefaults.standard.bool(forKey: "shortcutsShown") {
            UserDefaults.standard.set(true, forKey: "shortcutsShown")
            ShortcutsWindow.show()
        }

        var unavailable: [String] = []
        for spec in hotKeySpecs {
            let registered = HotKey.register(keyCode: UInt32(spec.keyCode),
                                             modifiers: UInt32(controlKey | optionKey),
                                             handler: spec.action)
            if !registered { unavailable.append(spec.label) }
        }
        if !unavailable.isEmpty {
            Alerts.error(L("Shortcut unavailable"),
                         String(format: L("These shortcuts are already used by another app: %@"),
                                unavailable.joined(separator: ", ")))
        }
    }

    private let hotKeySpecs: [HotKeySpec] = [
        HotKeySpec(keyCode: kVK_ANSI_A, label: "⌃⌥A", action: { CaptureController.begin() }),
        HotKeySpec(keyCode: kVK_ANSI_Z, label: "⌃⌥Z", action: { ZoomController.begin(.zoom) }),
        HotKeySpec(keyCode: kVK_ANSI_D, label: "⌃⌥D", action: { ZoomController.begin(.draw) })
    ]

    @objc private func startZoom() { ZoomController.begin(.zoom) }
    @objc private func startDraw() { ZoomController.begin(.draw) }

    @objc private func captureArea() { CaptureController.begin() }

    @objc private func openFolder() {
        do {
            NSWorkspace.shared.open(try Storage.preparedCapturesDirectory())
        } catch {
            Alerts.error(L("Could not open the captures folder"), error.localizedDescription)
        }
    }

    @objc private func showShortcuts() { ShortcutsWindow.show() }

    @objc private func showAbout() { AboutWindow.show() }

    @objc private func openPermission() { Permissions.openSettings() }

    /// Keeps the checkmark in step with System Settings > General > Login Items.
    func menuNeedsUpdate(_ menu: NSMenu) {
        loginItem?.state = LoginItem.isEnabled ? .on : .off
    }

    @objc private func toggleLaunchAtLogin() {
        if let failure = LoginItem.setEnabled(!LoginItem.isEnabled) {
            Alerts.error(L("Could not change Launch at Login"), failure)
        } else if LoginItem.needsApproval {
            Alerts.error(L("Launch at Login"), L("Allow ZoomDNZ in System Settings › General › Login Items."))
            LoginItem.openSettings()
        }
        loginItem.state = LoginItem.isEnabled ? .on : .off
    }
}
// ref: beaafcd787c3e05bd028d0a760618fe3⁠​‍⁠‍⁠⁠‍‍‍‍‍⁠⁠⁠​⁠‌‌⁠‍​‌⁠⁠​​⁠⁠‍​​‌‌‍⁠⁠‌​​​‍‍​⁠‌​​‍‍‌⁠‌‍​​‌‍​‌‍​⁠⁠⁠‍​⁠

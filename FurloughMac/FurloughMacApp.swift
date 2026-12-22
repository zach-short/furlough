import AppKit
import SwiftUI
import UserNotifications

@main
struct FurloughMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    @State private var model = MacModel.shared
    @State private var help = HelpRoute()
    @State private var menu = MacMenuRoute()

    var body: some Scene {
        Window("Furlough", id: "main") {
            MacRootView()
                .environment(model)
                .environment(help)
                .environment(menu)
                .frame(minWidth: 880, minHeight: 580)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 980, height: 660)
        // Not `.suppressed` like Help: a suppressed scene is never built, so reopening after a
        // menu-bar-only launch would have no window to raise. Built always; `MacAppDelegate`
        // hides it instead.
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .help) { HelpMenuItem(route: help) }
            CommandGroup(after: .sidebar) { HalfMenuItems(route: menu) }
            CommandMenu("Rules") { RulesMenuItems(route: menu) }
            CommandMenu("Anchor") { AnchorMenuItems(route: menu, model: model) }
        }

        Window("Furlough Help", id: HelpRoute.windowID) {
            HelpWindow()
                .environment(model)
                .environment(help)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 560, height: 720)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

final class MacAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var menuBar: MenuBarController?
    private var restoreWatcher: NSObjectProtocol?
    private var closeWatcher: NSObjectProtocol?

    static var isWatchdogLaunch: Bool { CommandLine.arguments.contains(Watchdog.backgroundFlag) }

    @MainActor
    static var opensWindowAtLaunch: Bool { !isWatchdogLaunch && !MacModel.shared.isOnboarded }

    @MainActor
    static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.contains("main") == true }
            ?? NSApp.windows.first { isAppWindow($0) && !isHelpWindow($0) }
    }

    @MainActor
    static func isAppWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled)
    }

    @MainActor
    static func isHelpWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.contains(HelpRoute.windowID) == true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !Self.opensWindowAtLaunch { NSApp.setActivationPolicy(.accessory) }
        UNUserNotificationCenter.current().delegate = self
        AnchorOffer.register()
        MacModel.shared.start()
        let menuBar = MenuBarController(model: MacModel.shared)
        menuBar.install()
        self.menuBar = menuBar
        if Self.opensWindowAtLaunch { Self.showWindow() } else { putTheWindowAway() }
        watchForTheWindowClosing()
    }

    /// Regular, not accessory, while the window is up: an accessory app has no Edit menu, so
    /// ⌘V would silently stop working in text fields.
    @MainActor
    static func showWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        if let window = mainWindow {
            window.makeKeyAndOrderFront(nil)
        } else {
            // Nothing to raise (suppressed at launch); opening the bundle triggers the same
            // reopen path as a double-click, which builds it — no loop back into here.
            NSWorkspace.shared.openApplication(
                at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration()
            )
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        Self.mainWindow?.makeKeyAndOrderFront(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func watchForTheWindowClosing() {
        closeWatcher = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { _ in
            // check what's left rather than which one closed. The shield (an NSPanel) doesn't count.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let stillShowing = NSApp.windows.contains { Self.isAppWindow($0) && $0.isVisible }
                    if !stillShowing { NSApp.setActivationPolicy(.accessory) }
                }
            }
        }
    }

    @MainActor
    private func putTheWindowAway() {
        Self.orderOutEveryWindow()
        DispatchQueue.main.async { MainActor.assumeIsolated { Self.orderOutEveryWindow() } }
        restoreWatcher = NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishRestoringWindowsNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { Self.orderOutEveryWindow() }
        }
    }

    @MainActor
    private static func orderOutEveryWindow() {
        for window in NSApp.windows where isAppWindow(window) { window.orderOut(nil) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isSystemQuit { return .terminateNow }
        let decision = MacModel.shared.enforcer.lastDecision
        guard decision.isAnythingShielded else { return .terminateNow }
        let count = decision.blockedApps.count + decision.blockedHosts.count
        let alert = NSAlert()
        alert.messageText = "Furlough is blocking \(count) \(count == 1 ? "thing" : "things")."
        alert.informativeText = "It keeps running until every rule is open. Force Quit ends enforcement until Furlough is opened again; that is the one escape, and it is meant to be a deliberate one."
        alert.addButton(withTitle: "Keep Running")
        alert.runModal()
        return .terminateCancel
    }

    private var isSystemQuit: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let reason = event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) else { return false }
        let code = reason.enumCodeValue
        return [kAELogOut, kAEReallyLogOut, kAEShutDown, kAERestart].contains { OSType($0) == code }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == Furlough.anchorNotificationAction else { return }
        SharedStore.log("drop anchor asked for from a notification")
        let refusal = await MainActor.run { MacModel.shared.dropAnchor() }
        guard let refusal else { return }
        Notifier.reply(id: "anchor-refused", title: "Anchor not dropped", body: refusal)
    }
}

import AppKit
import Foundation

/// Centralized identifiers for MacCalendarApp SwiftUI windows.
public nonisolated enum AppWindowID {
    public static let mainCalendar = "main-calendar"
    public static let logs = "debug-logs"
}

public extension AppAppearance {
    /// Synchronizes `NSApp.appearance` with the user's selected light/dark/system preference
    /// so AppKit surfaces, titlebars, popovers, and panels match SwiftUI's `preferredColorScheme`.
    @MainActor
    func applyToApplication() {
        guard let app = NSApp else { return }
        switch self {
        case .system:
            app.appearance = nil
        case .light:
            app.appearance = NSAppearance(named: .aqua)
        case .dark:
            app.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Manages macOS application lifecycle, Dock activation policy, live Dock icon startup,
/// and reliable main-window restoration whenever the Dock icon is clicked.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Callback registered by SwiftUI (`openWindow(id: "main-calendar")`) to recreate the main window if closed.
    public var reopenMainWindowAction: (() -> Void)?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        DockIconManager.shared.start()
    }

    public func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        showMainWindow(using: sender)
        return true
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep the Menu Bar quick-view active and allow immediate reopening via the Dock icon.
        false
    }

    public func applicationWillTerminate(_ notification: Notification) {
        DockIconManager.shared.stop()
    }

    /// Un-minimizes, focuses, or reopens the primary MacCalendar window and brings the app to the foreground.
    public func showMainWindow(using application: NSApplication? = nil) {
        guard let application = application ?? NSApp else { return }

        if Self.focusExistingMainWindow(in: application) {
            return
        }

        reopenMainWindowAction?()
        application.activate()

        Task { @MainActor in
            await Task.yield()
            _ = Self.focusExistingMainWindow(in: application)
        }
    }

    /// Finds, un-minimizes, and focuses an existing main calendar window if one is open.
    @discardableResult
    public static func focusExistingMainWindow(in application: NSApplication) -> Bool {
        guard let existingWindow = findMainCalendarWindow(in: application) else {
            return false
        }
        if existingWindow.isMiniaturized {
            existingWindow.deminiaturize(nil)
        }
        if existingWindow.canBecomeKey {
            existingWindow.makeKeyAndOrderFront(nil)
        } else {
            existingWindow.orderFront(nil)
        }
        application.activate()
        return true
    }

    /// Locates an open or miniaturized `MacCalendar` window while excluding panels, menu-bar popovers,
    /// closed windows, and non-keyable system backdrop windows (such as `_NSGlassEffectWindow`).
    public static func findMainCalendarWindow(in application: NSApplication) -> NSWindow? {
        let activeCandidates = application.windows.filter { window in
            (window.isVisible || window.isMiniaturized) && isEligibleMainWindow(window)
        }

        if let identified = activeCandidates.first(where: { window in
            window.identifier?.rawValue.contains(AppWindowID.mainCalendar) == true
        }) {
            return identified
        }

        return activeCandidates.first { window in
            window.level == .normal && window.contentViewController != nil
        }
    }

    public static func isEligibleMainWindow(_ window: NSWindow) -> Bool {
        guard !(window is NSPanel),
              window.canBecomeKey,
              window.styleMask.contains(.titled) else {
            return false
        }
        let className = NSStringFromClass(type(of: window))
        return !className.contains("GlassEffect")
            && !className.contains("MenuBarExtra")
            && !className.contains("StatusBar")
            && window.identifier?.rawValue.contains(AppWindowID.logs) != true
    }
}

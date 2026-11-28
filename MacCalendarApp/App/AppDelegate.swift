import AppKit
import Foundation

/// Centralized identifiers for MacCalendarApp SwiftUI windows.
public nonisolated enum AppWindowID {
    public static let mainCalendar = "main-calendar"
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
    public func showMainWindow(using application: NSApplication = NSApp) {
        if let existingWindow = findMainCalendarWindow(in: application) {
            if existingWindow.isMiniaturized {
                existingWindow.deminiaturize(nil)
            }
            existingWindow.makeKeyAndOrderFront(nil)
            application.activate(ignoringOtherApps: true)
            return
        }

        reopenMainWindowAction?()
        application.activate(ignoringOtherApps: true)

        Task { @MainActor [weak self] in
            await Task.yield()
            if let createdWindow = self?.findMainCalendarWindow(in: application) {
                if createdWindow.isMiniaturized {
                    createdWindow.deminiaturize(nil)
                }
                createdWindow.makeKeyAndOrderFront(nil)
            }
            application.activate(ignoringOtherApps: true)
        }
    }

    private func findMainCalendarWindow(in application: NSApplication) -> NSWindow? {
        if let identified = application.windows.first(where: { window in
            guard !(window is NSPanel), window.canBecomeMain else { return false }
            let identifier = window.identifier?.rawValue ?? ""
            return identifier.contains(AppWindowID.mainCalendar)
        }) {
            return identified
        }

        return application.windows.first { window in
            !(window is NSPanel)
                && window.canBecomeMain
                && window.level == .normal
                && window.contentViewController != nil
        }
    }
}

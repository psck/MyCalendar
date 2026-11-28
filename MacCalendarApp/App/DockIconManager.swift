import AppKit
import Foundation
import Observation

/// Dynamically renders and maintains the macOS Dock tile icon showing the current month and day,
/// refreshing automatically at midnight and upon system wake.
@Observable
@MainActor
public final class DockIconManager {
    public static let shared = DockIconManager()

    /// Current calendar day number (1...31), kept up to date for both the Dock icon and Menu Bar label.
    public private(set) var currentDayNumber: Int

    /// Timestamp of the most recent Dock icon refresh.
    public private(set) var lastUpdatedDate: Date?

    @ObservationIgnored private var dayChangeTask: Task<Void, Never>?
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    @ObservationIgnored private var midnightTimerTask: Task<Void, Never>?
    @ObservationIgnored private var isStarted: Bool = false

    public init() {
        let calendar = BilingualDateFormatter.makeMondayFirstCalendar()
        self.currentDayNumber = calendar.component(.day, from: Date())
    }

    /// Starts rendering the live Dock icon and subscribes to day-change, wake, and midnight rollover events.
    public func start() {
        updateIcon(for: Date())
        guard !isStarted else { return }
        isStarted = true

        dayChangeTask = Task { [weak self] in
            let notifications = NotificationCenter.default.notifications(named: .NSCalendarDayChanged)
            for await _ in notifications {
                guard let self, !Task.isCancelled else { break }
                self.updateIcon(for: Date())
            }
        }

        wakeTask = Task { [weak self] in
            let notifications = NSWorkspace.shared.notificationCenter.notifications(
                named: NSWorkspace.didWakeNotification
            )
            for await _ in notifications {
                guard let self, !Task.isCancelled else { break }
                self.updateIcon(for: Date())
            }
        }

        midnightTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                let delay = Self.secondsUntilNextMidnight(from: Date())
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    break
                }
                guard let self, !Task.isCancelled else { break }
                self.updateIcon(for: Date())
            }
        }
    }

    /// Cancels all scheduled Dock icon refresh observers and timers.
    public func stop() {
        dayChangeTask?.cancel()
        dayChangeTask = nil
        wakeTask?.cancel()
        wakeTask = nil
        midnightTimerTask?.cancel()
        midnightTimerTask = nil
        isStarted = false
    }

    /// Renders the calendar icon for `date` and applies it to `NSApplication.shared.applicationIconImage`.
    public func updateIcon(for date: Date = Date()) {
        let calendar = BilingualDateFormatter.makeMondayFirstCalendar()
        currentDayNumber = calendar.component(.day, from: date)
        lastUpdatedDate = date

        let renderedImage = renderCalendarIcon(for: date)
        NSApplication.shared.applicationIconImage = renderedImage
    }

    /// Renders a crisp Retina (1024x1024 @2x) minimalist macOS calendar icon showing
    /// the uppercase month header and current day number.
    public func renderCalendarIcon(for date: Date = Date()) -> NSImage {
        let pointDimension: CGFloat = 512
        let pixelDimension = 1024
        let canvasSize = NSSize(width: pointDimension, height: pointDimension)

        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelDimension,
            pixelsHigh: pixelDimension,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: canvasSize)
        }

        bitmapRep.size = canvasSize

        guard let graphicsContext = NSGraphicsContext(bitmapImageRep: bitmapRep) else {
            return NSImage(size: canvasSize)
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        let cgContext = graphicsContext.cgContext
        cgContext.setAllowsAntialiasing(true)
        cgContext.setShouldAntialias(true)
        cgContext.interpolationQuality = .high

        let iconRect = NSRect(x: 48, y: 48, width: 416, height: 416)
        let cornerRadius: CGFloat = 92
        let squirclePath = NSBezierPath(
            roundedRect: iconRect,
            xRadius: cornerRadius,
            yRadius: cornerRadius
        )

        // Subtle ambient shadow beneath the icon tile.
        cgContext.saveGState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.shadowBlurRadius = 14
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.16)
        shadow.set()
        NSColor.white.setFill()
        squirclePath.fill()
        cgContext.restoreGState()

        // Clipped minimalist calendar surface.
        cgContext.saveGState()
        squirclePath.addClip()

        // Clean ceramic-white lower surface.
        let bodyGradient = NSGradient(
            starting: NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0),
            ending: NSColor(srgbRed: 0.953, green: 0.957, blue: 0.969, alpha: 1.0)
        )
        bodyGradient?.draw(in: iconRect, angle: -90)

        // Slim matte Swiss Vermilion top header matching the static AppIcon.
        let headerHeight: CGFloat = 104
        let headerRect = NSRect(
            x: iconRect.minX,
            y: iconRect.maxY - headerHeight,
            width: iconRect.width,
            height: headerHeight
        )
        let headerGradient = NSGradient(
            starting: NSColor(srgbRed: 0.922, green: 0.298, blue: 0.259, alpha: 1.0),
            ending: NSColor(srgbRed: 0.863, green: 0.239, blue: 0.204, alpha: 1.0)
        )
        headerGradient?.draw(in: headerRect, angle: -90)

        // Whisper-thin hairline edge beneath the header.
        NSColor.black.withAlphaComponent(0.05).setFill()
        NSRect(x: headerRect.minX, y: headerRect.minY, width: headerRect.width, height: 1).fill()

        // Tracked uppercase month label centered cleanly in the header.
        let monthText = BilingualDateFormatter.dockMonthAbbreviation(for: date)
        let monthFont = NSFont.systemFont(ofSize: 48, weight: .semibold)
        let monthAttributes: [NSAttributedString.Key: Any] = [
            .font: monthFont,
            .foregroundColor: NSColor.white,
            .kern: 4.5
        ]
        let monthAttributed = NSAttributedString(string: monthText, attributes: monthAttributes)
        let monthSize = monthAttributed.size()
        let monthOrigin = NSPoint(
            x: headerRect.midX - monthSize.width / 2.0,
            y: headerRect.midY - (abs(monthFont.descender) + monthFont.capHeight / 2.0) - 1.0
        )
        monthAttributed.draw(at: monthOrigin)

        // Refined editorial day numeral centered in the lower ceramic body.
        let calendar = BilingualDateFormatter.makeMondayFirstCalendar()
        let dayString = String(calendar.component(.day, from: date))
        let bodyRect = NSRect(
            x: iconRect.minX,
            y: iconRect.minY,
            width: iconRect.width,
            height: iconRect.height - headerHeight
        )
        let dayFont = NSFont.systemFont(ofSize: 204, weight: .medium)
        let dayColor = NSColor(srgbRed: 0.094, green: 0.094, blue: 0.106, alpha: 1.0)
        let dayAttributes: [NSAttributedString.Key: Any] = [
            .font: dayFont,
            .foregroundColor: dayColor,
            .kern: dayString.count > 1 ? -6.0 : 0.0
        ]
        let dayAttributed = NSAttributedString(string: dayString, attributes: dayAttributes)
        let daySize = dayAttributed.size()
        let dayOrigin = NSPoint(
            x: bodyRect.midX - daySize.width / 2.0,
            y: bodyRect.midY - (abs(dayFont.descender) + dayFont.capHeight / 2.0) + 2.0
        )
        dayAttributed.draw(at: dayOrigin)

        cgContext.restoreGState()

        // Delicate hairline border for crisp definition on both Light and Dark Docks.
        squirclePath.lineWidth = 1.5
        NSColor.black.withAlphaComponent(0.08).setStroke()
        squirclePath.stroke()

        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: canvasSize)
        image.addRepresentation(bitmapRep)
        return image
    }

    // MARK: - Helpers

    private static func secondsUntilNextMidnight(from now: Date) -> TimeInterval {
        let calendar = BilingualDateFormatter.makeMondayFirstCalendar()
        let startOfToday = calendar.startOfDay(for: now)
        let nextMidnight = calendar.date(byAdding: .day, value: 1, to: startOfToday)
            ?? now.addingTimeInterval(24 * 60 * 60)
        // Add a 1-second margin past midnight so date components have definitively rolled over.
        return max(nextMidnight.timeIntervalSince(now) + 1.0, 5.0)
    }
}

# AGENTS.md — Contributor & AI Agent Guide

This document defines the architectural rules, invariants, coding conventions, and verification workflow for contributors and AI agents working on **MacCalendarApp**.

---

## Product Principle: A Lookup Tool, Not a Scheduling Tool

MacCalendarApp exists to let its user quickly **see** what is going on and **discover potential conflicts**. It is not a scheduling tool. Every change is judged against this first.

- Viewing comes first: the views must be easy to read at a glance and easy to scroll.
- Prefer fewer functions, each perfected, over many functions.
- Do not add switches, settings or options for edge cases. Pick one good behavior.
- Do not add scheduling or event-management features unless the owner explicitly asks for them.
- The menu bar item is a plain calendar icon (no day number), and its popover shows no day agenda.

---

## Core Architectural Rules

1. **SwiftUI + Observation (`@Observable`) + Swift Concurrency Only**
   - Use `@Observable` (Observation framework) for observable state models such as `CalendarStore` and `AppPreferences`.
   - Use structured Swift Concurrency (`async`/`await`, `Task`, actors where needed) for file I/O, network fetches, subscription polling, and debounced saves.
   - **NO Combine**: Do not import `Combine` or use `ObservableObject`, `@Published`, `@StateObject`, `@ObservedObject`, `PassthroughSubject`, or `AnyCancellable`.
   - Keep UI state mutations isolated to `@MainActor`.

2. **Zero System Privileges & Strict Sandboxing**
   - `ENABLE_APP_SANDBOX = YES` must remain enabled at all times.
   - Allowed sandbox capabilities are strictly limited to:
     - `ENABLE_USER_SELECTED_FILES = readwrite` (`.ics` import, and writing logs to a user-chosen folder)
     - `com.apple.security.files.bookmarks.app-scope` (remembering that log folder; in `MacCalendarApp.entitlements`)
     - `ENABLE_OUTGOING_NETWORK_CONNECTIONS = YES` (for `https://` / `webcal://` iCal feed subscriptions)
   - **NO EventKit**: Never import `EventKit` or request Calendar, Reminders, Contacts, Location, or Full Disk Access permissions.
   - Store all local application data inside the app's own `Application Support/MacCalendarApp/` (`calendar-store.json`, `Logs/`).
   - Subscription secrets go to the Keychain through `CredentialStore`; never into JSON or logs. Log URLs only through `AppLog.redact(url:)`.
   - `NSAllowsArbitraryLoads` exists only for per-subscription opt-ins; `SubscriptionService` must keep upgrading `http://` to `https://` otherwise.

3. **Bilingual English / Polish Month & ISO-8601 Week Invariant**
   - Always format months through `BilingualDateFormatter` — never scatter ad-hoc `DateFormatter` month strings across views.
   - Every month header must display both English and Polish nominative names in the exact canonical form:
     - `January / Styczeń`, `February / Luty`, `March / Marzec`, `April / Kwiecień`, `May / Maj`, `June / Czerwiec`, `July / Lipiec`, `August / Sierpień`, `September / Wrzesień`, `October / Październik`, `November / Listopad`, `December / Grudzień`.
   - Full month-year headers use the format `November / Listopad 2026`.
   - All calendar grids and week calculations must use **Monday as the first day of the week** (ISO-8601, `firstWeekday = 2`) with English weekday abbreviations (`MON`–`SUN`)
   - Exception (owner decision): the Week view opens and jumps to Monday-first weeks, but scrolling sideways moves it one day at a time, so the 7 visible days may start on any weekday.

4. **Pure-Swift RFC 5545 Parsing & Recurrence Expansion**
   - Keep `ICalParser` and `RecurrenceExpander` pure, deterministic, and independent of SwiftUI/AppKit so they are fast and trivial to unit test.
   - Preserve full UTF-8 / Polish diacritic support (`ą ć ę ł ń ó ś ź ż`), RFC 5545 line unfolding (CRLF/LF followed by space or horizontal tab), `VALUE=DATE` all-day dates, `DURATION`, UTC/IANA/Windows timezone mapping, `RRULE` (`DAILY`, `WEEKLY`, `MONTHLY`, `YEARLY`, `COUNT`, `UNTIL`, `BYDAY`, `BYMONTHDAY`, `BYMONTH`), and `EXDATE`.
   - Always deduplicate imported/refreshed events by `UID` within the target calendar.

5. **Single-Window & Live Dock Icon Invariant**
   - Keep the primary calendar scene as a single-instance `Window("MacCalendar", id: "main-calendar")` (not `WindowGroup`).
   - Preserve `AppDelegate.applicationShouldHandleReopen(_:hasVisibleWindows:)` so clicking the Dock icon reliably shows and focuses the main calendar window even after it has been closed.
   - Keep `DockIconManager` refreshing the live calendar Dock tile at midnight and upon system wake (`NSWorkspace.didWakeNotification`).

6. **Fixed Layout Invariant**
   - Exactly three layouts, `LayoutDensity` `compact` (default), `normal`, `large`. No free zoom, and no layout buttons in the main window.
   - All four calendar views (**Day**, **Week**, **Month**, **Year**) must react cleanly to `CalendarStore.layoutDensity` without clipping or overlapping text.

7. **Dark Mode & Light Mode Support**
   - Use semantic SwiftUI/AppKit colors (`Color.primary`, `Color.secondary`, `.background`, `.separator`, adaptive materials) so both Dark Mode and Light Mode look native.
   - Respect the in-app appearance preference (`System`, `Light`, `Dark`).

---

## Directory Map

| Path | Responsibility |
| :--- | :--- |
| `MacCalendarApp/App/MyApp.swift` | `@main` entry point, `Window("MacCalendar", id: "main-calendar")`, `MenuBarExtra`, menu bar `Commands` & keyboard shortcuts |
| `MacCalendarApp/App/AppDelegate.swift` | `NSApplicationDelegate` handling Dock reopen, app launch, and wake-from-sleep notifications |
| `MacCalendarApp/App/DockIconManager.swift` | Renders dynamic month/day macOS Dock icon and schedules midnight updates |
| `MacCalendarApp/Models/Models.swift` | Core data types: `CalendarModel`, `CalendarEvent`, `EventOccurrence`, `CalendarViewMode`, `RefreshInterval` |
| `MacCalendarApp/Models/RecurrenceRule.swift` | RFC 5545 `RRULE` representation, frequency, weekday ordinals, `COUNT`/`UNTIL` |
| `MacCalendarApp/Models/AppPreferences.swift` | `@Observable` user preferences (layout density, hour line interval, appearance `System`/`Light`/`Dark`, persisted via `UserDefaults`) |
| `MacCalendarApp/Services/CalendarStore.swift` | `@Observable` `@MainActor` source of truth managing calendars, events, filtering, search, imports, and persistence |
| `MacCalendarApp/Services/PersistenceManager.swift` | Atomic JSON read/write to `Application Support/MacCalendarApp/calendar-store.json` |
| `MacCalendarApp/Services/ICalParser.swift` | Pure-Swift RFC 5545 `.ics` lexer & parser with UTF-8, timezone, `DURATION`, `RRULE`, and `EXDATE` support |
| `MacCalendarApp/Services/RecurrenceExpander.swift` | Expands recurring events into concrete `EventOccurrence` instances within a requested date window |
| `MacCalendarApp/Services/SubscriptionService.swift` | Remote `.ics` / `webcal://` request building, URL normalization, parsing and errors |
| `MacCalendarApp/Services/FeedLoader.swift` | `URLSession` loader: per-subscription proxy, authentication, certificate trust and redirect rules |
| `MacCalendarApp/Services/CredentialStore.swift` | Keychain storage of subscription secrets |
| `MacCalendarApp/Services/AppLog.swift` | In-app rotating log with URL redaction |
| `MacCalendarApp/Models/SubscriptionConnection.swift` | Non-secret per-subscription connection settings |
| `MacCalendarApp/Views/Logs/LogsView.swift` | Log viewer window (`⌥⌘L`) |
| `MacCalendarApp/Services/BilingualDateFormatter.swift` | Single source of truth for EN/PL month names and ISO-8601 Monday-first calendar math |
| `MacCalendarApp/Views/Main/ContentView.swift` | `NavigationSplitView`, native toolbar, search field, `.ics` drag-and-drop |
| `MacCalendarApp/Views/Sidebar/SidebarView.swift` | Mini-month container plus Local & Subscribed calendar toggles, context menus, and refresh badges |
| `MacCalendarApp/Views/Sidebar/MiniMonthView.swift` | Compact Monday-first bilingual month grid for quick date jumping |
| `MacCalendarApp/Views/Calendar/MonthView.swift` | Monthly grid with layout-scaled cells, event chips, and overflow handling |
| `MacCalendarApp/Views/Calendar/WeekView.swift` | 7-day Monday-first timeline, all-day header strip, and overlap-packed event blocks |
| `MacCalendarApp/Views/Calendar/DayView.swift` | Single-day hourly timeline with current-time red indicator and overlap-packed event blocks |
| `MacCalendarApp/Views/Calendar/YearView.swift` | 12-month bilingual year overview with layout-scaled density |
| `MacCalendarApp/Views/Calendar/DayStrip.swift` | Day/week scroll numbering, the snapping lazy scroll view shared by Month, Week and Day, and the headers that follow it |
| `MacCalendarApp/Views/Calendar/TimelineLayoutHelper.swift` | Pure sweep-line / cluster-packing algorithm for overlapping timed events |
| `MacCalendarApp/Views/Sheets/EventEditSheet.swift` | Create/edit event modal with all-day toggle, calendar selector, and recurrence editor |
| `MacCalendarApp/Views/Sheets/EventDetailPopover.swift` | Lightweight inspector popover with quick edit/delete and subscription read-only state |
| `MacCalendarApp/Views/Sheets/CalendarEditSheet.swift` | Create/edit local calendar name and color swatch (read-only mode is on by default) |
| `MacCalendarApp/Views/Sheets/ICalImportSheet.swift` | Preview parsed `.ics` events, pick or create destination calendar, report added/updated counts |
| `MacCalendarApp/Views/Sheets/SubscribeCalendarSheet.swift` | Add/edit a subscription: refresh cadence, authentication, proxy, certificate trust, connection test |
| `MacCalendarApp/Views/MenuBar/MenuBarCalendarView.swift` | Menu Bar popover showing bilingual mini-month and "Open Calendar" trigger |
| `MacCalendarAppTests/` | Swift Testing (`import Testing`) unit tests covering formatting, parsing, recurrence, layout, and store |

---

## Testing Conventions

- Use **Swift Testing** (`import Testing`, `@Suite`, `@Test`, `#expect`, `#require`) for all unit tests. Do not add new `XCTestCase` classes unless testing a specific UI/AppKit lifecycle hook that requires XCTest.
- Every pure service (`BilingualDateFormatter`, `ICalParser`, `RecurrenceExpander`, `TimelineLayoutHelper`, `CalendarStore`) must have dedicated unit tests covering:
  - Happy paths and boundary conditions (leap years, Dec→Jan year rollovers, midnight-spanning events, DST transitions).
  - Polish UTF-8 characters and RFC 5545 folded lines.
  - Timezone normalization (`Z`, IANA `TZID=Europe/Warsaw`, Windows timezone names like `Central European Standard Time`).
  - `RRULE` limits (`COUNT`, `UNTIL`, `BYDAY`, `BYMONTHDAY`, `BYMONTH`) and `EXDATE` exclusions.
  - Overlapping event cluster column allocation and deterministic ordering.
  - `UID` deduplication on repeated `.ics` imports and JSON persistence round-trips.

---

## Xcode MCP Build & Test Workflow

When working inside an Xcode-connected agent session, prefer the **xcode-tools** MCP tools over raw shell commands so Xcode stays synchronized with file changes and build diagnostics:

1. **Discover project structure**: Use `XcodeLS`, `XcodeGlob`, `XcodeGrep`, and `XcodeRead` (or workspace file tools) to inspect existing targets, schemes, and source files.
2. **Edit & create files**: Use `XcodeWrite` / `XcodeUpdate` / `XcodeMakeDir` (or client file tools) when adding Swift files so they register cleanly with the Xcode project/synchronized groups.
3. **Check diagnostics**: Use `XcodeRefreshCodeIssuesInFile` and `XcodeListNavigatorIssues` to catch compiler warnings/errors early.
4. **Build**: Run `BuildProject` and inspect failures with `GetBuildLog`.
5. **Test**: Run `RunAllTests` (or `RunSomeTests` for targeted iteration) and verify every Swift Testing suite passes with zero failures.
6. **Preview / Run**: Use `RenderPreview` for isolated SwiftUI view verification and `RunProject` / `StopProject` when validating runtime behavior.

### Definition of Done for Any Change

- Zero compiler errors and no new Swift concurrency or deprecation warnings.
- Zero references to `Combine` or `EventKit`.
- `ENABLE_APP_SANDBOX = YES` preserved with no unauthorized entitlements added.
- All bilingual month strings and Monday-first week calculations routed through `BilingualDateFormatter`.
- Full `MacCalendarAppTests` Swift Testing suite builds and passes cleanly.

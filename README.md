# MacCalendarApp

A native macOS Calendar application built with **SwiftUI**, the **Observation** framework (`@Observable`), and **Swift Concurrency** (`async`/`await`, zero Combine). Designed with full English / Polish bilingual month headers, pure-Swift RFC 5545 iCalendar (`.ics`) import & remote feed subscriptions, three view layouts, a live calendar Dock icon, and zero system privilege prompts.

---

## Purpose

This is a **lookup tool, not a scheduling tool**. It is for quickly **seeing** what is going on and **discovering potential conflicts**. It favors a few functions that are perfected and easy to view and scroll over many switches for edge cases.

---

## Features

- **Native macOS Calendar Layout**
  - Collapsible sidebar with an interactive mini-month navigator and grouped **Local** and **Subscribed** calendar lists.
  - Native macOS toolbar with view switcher, date navigation, and live search.
  - Four complete calendar views: **Day**, **Week**, **Month**, and **Year**.
  - Scroll through time: Month flows up and down week by week, Week slides sideways day by day, Day moves sideways one day at a time, and Year scrolls across years. Arrows, **Today** and date selection jump; Week then shows a Monday-first week.
  - Quick event inspector popover. With editing turned on, an event creation and editing sheet with recurrence rules. Deleting an event or calendar, or unsubscribing, asks for confirmation.
  - **Conflicts are marked:** timed events that overlap get an orange outline and warning sign in Day and Week (and the Day Agenda), and an orange dot on the day in Month. Back-to-back events do not count.
  - Event links are clickable only for `http`, `https`, `mailto`, `tel`, `msteams`, and `zoommtg` addresses; anything else is shown as plain text.
  - **Menu Bar** calendar icon that opens a mini-month popover, running alongside the standard Dock icon.
- **Bilingual English / Polish Month Names**
  - Every month header consistently displays both the English and Polish nominative month names (e.g., `November / Listopad 2026`) across the toolbar, Month, Week (including cross-month ranges), Day, Year, Sidebar mini-month, and Menu Bar views.
  - Uses English weekday abbreviations (`MON`–`SUN`) with **Monday** as the first day of the week (ISO-8601).
- **iCal (`.ics`) Import & Remote Subscriptions**
  - Pure-Swift RFC 5545 parser (`ICalParser`) supporting folded lines, full Polish/UTF-8 text, UTC / IANA / Windows timezones, `VALUE=DATE` all-day events, `DURATION`, `RRULE` expansion (`DAILY`, `WEEKLY`, `MONTHLY`, `YEARLY`, `COUNT`, `UNTIL`, `BYDAY`, `BYMONTHDAY`, `BYMONTH`, `BYSETPOS`), and `EXDATE` exclusions.
  - Recurring events repeat at the wall-clock time of their own time zone (including custom `VTIMEZONE` definitions); all-day events keep their calendar days.
  - Import local `.ics` files via **File > Import iCal File…** (`⌘I`) or drag-and-drop onto the main window, choosing an existing calendar or creating a new one with automatic `UID` deduplication.
  - Subscribe to remote `https://` or `webcal://` feeds (`⌥⌘S`) with configurable refresh intervals (**Manual**, **15 min**, **Hourly**, **Daily**) and on-demand refresh (`⌘R`).
- **Subscriptions on Restricted Networks** (per subscription)
  - Authentication: username and password (Basic, Digest, NTLM), bearer token, or a custom header. Secrets are kept in the Keychain; `user:password@` is moved out of pasted URLs. OAuth sign-in flows are not supported.
  - Proxy: system settings (default, including PAC), none, or a manual HTTP, HTTPS or SOCKS proxy with optional credentials. A manual proxy never falls back to a direct connection, except that macOS reaches local-network addresses directly. Plain `http://` feeds are tunneled with `CONNECT`.
  - Certificates: corporate CAs installed in macOS just work. If verification fails, **Test Connection** shows the certificate and lets you trust that exact SHA-256 fingerprint.
  - Plain `http://` is upgraded to `https://` unless **Allow insecure http** is on; insecure and manually trusted feeds show an open-lock badge.
  - Redirects to another server never receive your credentials.
- **Logs** (**Window ▸ Logs**, `⌥⌘L`)
  - Filter by level or calendar, search, copy, and reveal the file. Stored in `Application Support/MacCalendarApp/Logs` (5 MB, two files) or a folder chosen in Settings; if neither is writable, logs stay in memory.
  - Credentials, header values, URL query values and token-like path segments are not logged.
- **Compact / Normal / Large Layouts**
  - Choose a layout in **Settings** or the **Calendar** menu (`⌘-`, `⌘0`, `⌘+`). **Compact** is the default (smaller text). Compact and Normal show six month rows in the window; Large uses taller rows.
  - The day number size follows the layout. Settings also sets which Day/Week hour lines are emphasized (every 2 hours by default, or off).
  - The Day view agenda panel is off by default; turn it on in Settings (it appears when the window is wide enough).
- **Dynamic Dock Icon & Single-Window Lifecycle**
  - Live calendar Dock icon (`DockIconManager`) displaying the current month and day. It and the "Today" highlight refresh when the calendar day changes and upon waking from sleep.
  - Single-instance primary window (`Window("MacCalendar", id: "main-calendar")`) backed by `AppDelegate.applicationShouldHandleReopen(_:hasVisibleWindows:)` so clicking the Dock icon always restores, reveals, and focuses the main calendar window.
- **Read-Only Mode**
  - On by default: **Settings > Editing > Read-Only Mode** blocks creating, editing, deleting, and importing events and invites, and changing local calendars. Show/hide and managing subscriptions remain available.
- **Dark Mode & Light Mode**
  - Semantic macOS colors that adapt automatically to Light and Dark appearances, plus a **System** / **Light** / **Dark** appearance setting.
- **Zero System Privileges & Strict Privacy**
  - Runs fully inside the macOS App Sandbox (`ENABLE_APP_SANDBOX = YES`).
  - Zero EventKit, Contacts, Location, or Privacy/TCC permission prompts.
  - Uses only user-selected file access (`ENABLE_USER_SELECTED_FILES = readwrite`, plus an app-scoped bookmark for the chosen log folder) and outgoing network access (`ENABLE_OUTGOING_NETWORK_CONNECTIONS = YES`).
  - All user calendars, events, and metadata are persisted locally in `~/Library/Application Support/MacCalendarApp/calendar-store.json` (within the app's sandbox container). If that file cannot be read, it is kept as `calendar-store.unreadable-<UUID>.json` before anything new is saved.

---

## Bilingual Month Reference

All dates follow ISO-8601 week numbering (Monday first: `MON`, `TUE`, `WED`, `THU`, `FRI`, `SAT`, `SUN`) and display the canonical English / Polish nominative month pair:

| Month # | English | Polish (Nominative) | Combined Display |
| :--- | :--- | :--- | :--- |
| 1 | January | Styczeń | `January / Styczeń` |
| 2 | February | Luty | `February / Luty` |
| 3 | March | Marzec | `March / Marzec` |
| 4 | April | Kwiecień | `April / Kwiecień` |
| 5 | May | Maj | `May / Maj` |
| 6 | June | Czerwiec | `June / Czerwiec` |
| 7 | July | Lipiec | `July / Lipiec` |
| 8 | August | Sierpień | `August / Sierpień` |
| 9 | September | Wrzesień | `September / Wrzesień` |
| 10 | October | Październik | `October / Październik` |
| 11 | November | Listopad | `November / Listopad` |
| 12 | December | Grudzień | `December / Grudzień` |

Example toolbar header format: `November / Listopad 2026`. Cross-month week ranges display both bilingual month labels cleanly (e.g., `October / Październik – November / Listopad 2026`).

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘N` | New Event |
| `⌥⌘N` | New Local Calendar |
| `⌘I` | Import iCal (`.ics`) File… |
| `⌥⌘S` | Subscribe to Remote Calendar URL… |
| `⌘R` | Refresh All Subscribed Calendars |
| `⌥⌘L` | Show Logs |
| `⌘1` | Switch to Day View |
| `⌘2` | Switch to Week View |
| `⌘3` | Switch to Month View |
| `⌘4` | Switch to Year View |
| `⌘T` | Jump to Today |
| `⌘←` | Previous Period (Day / Week / Month / Year) |
| `⌘→` | Next Period (Day / Week / Month / Year) |
| `⌘-` | Compact Layout |
| `⌘0` | Normal Layout |
| `⌘+` | Large Layout |

---

## Project Structure

```text
MacCalendarApp/
├── README.md
├── AGENTS.md
├── docs/
│   └── ARCHITECTURE.md
├── MacCalendarApp.xcodeproj/
├── MacCalendarApp/
│   ├── App/
│   │   ├── MyApp.swift                    # @main SwiftUI App, Window, MenuBarExtra, Commands
│   │   ├── AppDelegate.swift              # NSApplicationDelegate for launch & Dock reopen
│   │   └── DockIconManager.swift          # Live-date Dock tile renderer & observable current day
│   ├── Models/
│   │   ├── Models.swift                   # Calendar, CalendarEvent, EventOccurrence, ViewMode
│   │   ├── RecurrenceRule.swift           # RFC 5545 RRULE model & parser
│   │   ├── AppPreferences.swift           # Layout, appearance mode, UI preferences
│   │   └── SubscriptionConnection.swift   # Per-subscription auth, proxy and trust settings
│   ├── Services/
│   │   ├── CalendarStore.swift            # @Observable central source of truth & async actions
│   │   ├── PersistenceManager.swift       # Atomic JSON persistence in Application Support
│   │   ├── ICalParser.swift               # Pure-Swift RFC 5545 (.ics) parser
│   │   ├── RecurrenceExpander.swift       # RRULE + EXDATE occurrence expansion engine
│   │   ├── SubscriptionService.swift      # Request building, URL normalization, parsing & errors
│   │   ├── FeedLoader.swift               # URLSession proxy, authentication, trust & redirects
│   │   ├── CredentialStore.swift          # Keychain storage for subscription secrets
│   │   ├── AppLog.swift                   # In-app rotating log with redaction
│   │   └── BilingualDateFormatter.swift   # ISO-8601 Monday-first & EN/PL month formatter
│   └── Views/
│       ├── Main/
│       │   └── ContentView.swift          # NavigationSplitView shell, toolbar, search, drop target
│       ├── Sidebar/
│       │   ├── SidebarView.swift          # Collapsible sidebar with Local & Subscribed lists
│       │   └── MiniMonthView.swift        # Compact bilingual Monday-first month navigator
│       ├── Calendar/
│       │   ├── MonthView.swift            # Monthly grid with overflow popovers
│       │   ├── WeekView.swift             # 7-day Monday-first timeline + all-day strip
│       │   ├── DayView.swift              # Single-day hourly timeline + current-time indicator
│       │   ├── YearView.swift             # 12-month bilingual overview with dynamic density
│       │   ├── DayStrip.swift             # Scroll numbering & snapping scroll for Month/Week/Day
│       │   └── TimelineLayoutHelper.swift # Pure overlap column-packing layout calculator
│       ├── Sheets/
│       │   ├── EventEditSheet.swift       # Create/edit event form with recurrence configuration
│       │   ├── EventDetailPopover.swift   # Quick inspector popover for viewing/editing/deleting
│       │   ├── CalendarEditSheet.swift    # Create/edit local calendar name & color
│       │   ├── ICalImportSheet.swift      # .ics import preview, target calendar picker & dedup
│       │   └── SubscribeCalendarSheet.swift # Remote https:// or webcal:// subscription setup
│       ├── Logs/
│       │   └── LogsView.swift             # Log viewer window
│       └── MenuBar/
│           └── MenuBarCalendarView.swift  # MenuBarExtra mini-month popover
└── MacCalendarAppTests/
    ├── BilingualDateFormatterTests.swift  # Bilingual month names, ISO-8601 week boundaries
    ├── ICalParserTests.swift              # Folding, UTF-8/Polish, timezones, DURATION, RRULE
    ├── RecurrenceExpanderTests.swift      # DAILY/WEEKLY/MONTHLY/YEARLY, COUNT, UNTIL, EXDATE
    ├── TimelineLayoutHelperTests.swift    # Overlap clustering & side-by-side column geometry
    ├── CalendarStoreTests.swift           # CRUD, UID dedup import, persistence round-trips
    ├── EmbeddedHolidaysProviderTests.swift # Built-in holiday calendars
    ├── ScrollIndexTests.swift             # Day/week numbering, range titles, scroll vs. jump
    ├── SubscriptionServiceTests.swift     # Auth, proxy, trust, redirects, logging
    ├── EngineAuditTests.swift             # Time zones, BYSETPOS, all-day days, parser limits
    └── UIAuditTests.swift                 # Series editing, deletion, links, day bucketing & rollover
```

---

## Building & Testing

### Requirements

- **Xcode** (macOS SDK matching the project deployment target)
- **macOS** (native AppKit + SwiftUI)
- No third-party package dependencies (100% Apple frameworks + pure Swift)

### Build & Run in Xcode

1. Open `MacCalendarApp.xcodeproj` in Xcode.
2. Select the **MacCalendarApp** scheme and **My Mac** run destination.
3. Press `⌘R` to build and run, or `⌘U` to run the Swift Testing suite.

### Command Line

```bash
# Build the app
xcodebuild -project MacCalendarApp.xcodeproj -scheme MacCalendarApp -configuration Debug build

# Run unit tests (Swift Testing)
xcodebuild -project MacCalendarApp.xcodeproj -scheme MacCalendarApp -destination 'platform=macOS' test
```

---

## Privacy & Sandbox Entitlements

MacCalendarApp is intentionally designed to require **zero system privacy permissions**:

| Entitlement / Build Setting | Value | Purpose |
| :--- | :--- | :--- |
| `ENABLE_APP_SANDBOX` | `YES` | Standard macOS App Sandbox isolation |
| `ENABLE_USER_SELECTED_FILES` | `readwrite` | Reading `.ics` files; writing logs to a chosen folder |
| `files.bookmarks.app-scope` | `true` | Remembering the chosen log folder |
| `NSAllowsArbitraryLoads` | `true` | Opted-in `http://` feeds and approved certificates (app code enforces https otherwise) |
| `ENABLE_OUTGOING_NETWORK_CONNECTIONS` | `YES` | Fetching remote `https://` and `webcal://` calendar subscriptions |
| EventKit / Contacts / Location | **Not used** | Zero TCC prompts or system calendar database coupling |

---

## Documentation

- [Architecture & Design Guide](docs/ARCHITECTURE.md) — State flow, RFC 5545 parsing & recurrence expansion pipeline, JSON persistence schema, Dock icon lifecycle, and timeline overlap layout algorithm.
- [Agent & Contributor Guide](AGENTS.md) — Strict engineering invariants, concurrency guidelines, testing conventions, and Xcode workflow.

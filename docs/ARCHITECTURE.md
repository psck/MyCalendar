# MacCalendarApp Architecture

This document describes the internal architecture of **MacCalendarApp**, including state management, data flow, RFC 5545 `.ics` parsing and recurrence expansion, JSON persistence, Dock icon & window lifecycle, and the timeline overlap layout algorithm.

---

## 1. High-Level Architecture & State Flow

MacCalendarApp uses a unidirectional, SwiftUI-native state architecture powered by the **Observation** framework (`@Observable`) and **Swift Concurrency** (`async`/`await`). There is zero Combine usage and zero EventKit coupling.

```mermaid
flowchart TD
    subgraph UI["SwiftUI Views (@MainActor)"]
        CV["ContentView (Toolbar, Search, Drop Target)"]
        SB["SidebarView & MiniMonthView"]
        CAL["Calendar Views (Day / Week / Month / Year)"]
        SH["Sheets & Popovers (Event, Calendar, Import, Subscribe)"]
        MB["MenuBarCalendarView (MenuBarExtra)"]
    end

    subgraph State["Observable State (@Observable)"]
        STORE["CalendarStore (@MainActor)"]
        PREFS["AppPreferences (Zoom 60%-200%, Appearance)"]
    end

    subgraph Services["Pure Swift & Async Services"]
        FMT["BilingualDateFormatter (EN/PL, ISO-8601)"]
        EXP["RecurrenceExpander (RRULE + EXDATE)"]
        LAY["TimelineLayoutHelper (Column Packing)"]
        ICS["ICalParser (RFC 5545)"]
        SUB["SubscriptionService (URLSession + Refresh Timer)"]
        PER["PersistenceManager (Atomic JSON I/O)"]
    end

    subgraph Storage["Local Sandbox & Network"]
        JSON["Application Support/MacCalendarApp/calendar-store.json"]
        UD["UserDefaults (AppPreferences)"]
        NET["Remote https:// or webcal:// Feeds"]
    end

    CV & SB & CAL & SH & MB --> STORE
    CV & CAL & SH --> PREFS
    CAL & SB & MB --> FMT
    CAL --> LAY

    STORE --> EXP
    STORE --> ICS
    STORE --> SUB
    STORE --> PER

    SUB --> ICS
    SUB --> NET
    PER --> JSON
    PREFS --> UD
```

### Key Responsibilities

| Layer | Component | Role |
| :--- | :--- | :--- |
| **State** | `CalendarStore` | Single source of truth for calendars, events, selected date, active view mode, search query, and occurrence queries. Coordinates async saves and subscription refreshes. |
| **State** | `AppPreferences` | Stores local zoom scale (`0.60...2.00`), appearance override (`System` / `Light` / `Dark`), and sidebar visibility, backed by `UserDefaults`. |
| **Formatting** | `BilingualDateFormatter` | Enforces ISO-8601 Monday-first calendar math (`firstWeekday = 2`) and canonical `English / Polish` nominative month titles across every view. |
| **Parsing** | `ICalParser` | Pure-Swift RFC 5545 parser converting raw `.ics` strings into typed `ParsedICalEvent` records. |
| **Recurrence** | `RecurrenceExpander` | Expands stored `CalendarEvent` records with `RecurrenceRule` and `exceptionDates` into concrete `EventOccurrence` values for any visible date range. |
| **Layout** | `TimelineLayoutHelper` | Pure geometry calculator assigning column indices and widths to overlapping timed events in Day and Week timelines. |
| **Networking** | `SubscriptionService` | Fetches remote `https://` and `webcal://` (normalized to `https://`) feeds via `URLSession` and runs structured concurrency refresh loops per calendar interval. |
| **Persistence** | `PersistenceManager` | Performs atomic JSON encoding/decoding of the entire calendar database inside the sandboxed Application Support directory. |

---

## 2. RFC 5545 Parsing & Recurrence Expansion Pipeline

Both local `.ics` file imports (`⌘I` or drag-and-drop) and remote feed subscriptions (`⌥⌘S` / `⌘R`) flow through the exact same pure-Swift parsing, deduplication, and recurrence expansion pipeline.

```mermaid
flowchart TD
    SRC1["Local .ics File (Open Panel / Drag & Drop)"]
    SRC2["Remote Feed (https:// or webcal:// via SubscriptionService)"]

    DEC["UTF-8 Decode (Preserve Polish Diacritics)"]
    UNF["RFC 5545 Line Unfolding (CRLF/LF + Space or Tab)"]
    LEX["Content Line Parser (Name, Parameters, Unescaped Value)"]
    VEV["Extract VEVENT Blocks"]
    TZ["Timezone Resolution (UTC Z / IANA TZID / Windows TZ Map)"]
    DT["Date & Duration Normalization (VALUE=DATE, DTSTART, DTEND, DURATION)"]
    RR["Parse RRULE & EXDATE (FREQ, INTERVAL, COUNT, UNTIL, BYDAY, BYMONTHDAY, BYMONTH)"]
    DEDUP["CalendarStore UID Deduplication (Upsert by Calendar + UID)"]
    PERSIST["PersistenceManager Atomic Save (calendar-store.json)"]
    EXPAND["RecurrenceExpander (Windowed Expansion for Visible Range)"]
    OCC["Concrete EventOccurrence List for Active View"]

    SRC1 --> DEC
    SRC2 --> DEC
    DEC --> UNF --> LEX --> VEV --> TZ --> DT --> RR --> DEDUP --> PERSIST
    DEDUP --> EXPAND --> OCC
```

### Supported RFC 5545 Constructs

| Construct | Handling Details |
| :--- | :--- |
| **Line Unfolding** | Joins continuation lines starting with a single space (`0x20`) or horizontal tab (`0x09`) per RFC 5545 Section 3.1. |
| **Text Escaping & UTF-8** | Unescapes `\n`, `\N`, `\,`, `\;`, and `\\`; preserves all Polish UTF-8 characters (`ą ć ę ł ń ó ś ź ż`, uppercase equivalents, emoji). |
| **Dates & All-Day Events** | Supports `VALUE=DATE` (`YYYYMMDD`), floating local `YYYYMMDDTHHMMSS`, UTC `YYYYMMDDTHHMMSSZ`, and parameterized `TZID=...`. All-day end dates follow RFC 5545 exclusive-end semantics. |
| **Duration** | Parses ISO-8601 `DURATION` strings (e.g., `PT1H30M`, `P1D`, `P2W`) when `DTEND` is omitted. |
| **Timezones** | Resolves `Z` as UTC, IANA identifiers directly via `TimeZone(identifier:)`, and maps common Microsoft Exchange/Windows timezone names (e.g., `Central European Standard Time` → `Europe/Warsaw`, `Eastern Standard Time` → `America/New_York`) to IANA equivalents. |
| **Recurrence (`RRULE`)** | Expands `DAILY`, `WEEKLY`, `MONTHLY`, and `YEARLY` frequencies with `INTERVAL`, `COUNT`, `UNTIL`, `BYDAY` (including ordinals like `2MO` or `-1FR`), `BYMONTHDAY`, and `BYMONTH`. |
| **Exceptions (`EXDATE`)** | Filters out any generated occurrence matching an excluded date/timestamp. |
| **Deduplication (`UID`)** | Uses `(calendarID, uid)` as the merge key so re-importing an `.ics` file or refreshing a subscription updates existing events without creating duplicates. |

---

## 3. Persistence Format & Local Storage

MacCalendarApp stores all data locally without EventKit or Core Data migration complexity, using a versioned, human-inspectable JSON file written atomically via `Data.write(to:options:.atomic)`.

- **Location**: `<Sandbox Container>/Library/Application Support/MacCalendarApp/calendar-store.json`
- **Atomicity**: Writes to a temporary file and renames into place to prevent corruption on crash or power loss.
- **Preferences**: Lightweight UI preferences (`zoomScale`, `appearanceMode`, `isSidebarVisible`) live in `UserDefaults` via `AppPreferences`.

### JSON Schema (`CalendarStoreSnapshot`)

```json
{
  "schemaVersion": 1,
  "calendars": [
    {
      "id": "UUID",
      "name": "Personal",
      "colorHex": "#0A84FF",
      "isVisible": true,
      "kind": "local",
      "subscriptionURL": null,
      "refreshInterval": "manual",
      "lastRefreshedAt": null
    },
    {
      "id": "UUID",
      "name": "Polish Holidays",
      "colorHex": "#FF3B30",
      "isVisible": true,
      "kind": "subscribed",
      "subscriptionURL": "https://example.com/holidays.ics",
      "refreshInterval": "daily",
      "lastRefreshedAt": "2026-11-28T11:00:00Z"
    }
  ],
  "events": [
    {
      "id": "UUID",
      "uid": "event-uid-123@example.com",
      "calendarID": "UUID",
      "title": "Team Sync",
      "location": "Conference Room A",
      "notes": "Weekly engineering review",
      "url": "https://meet.example.com/sync",
      "startDate": "2026-11-28T09:00:00Z",
      "endDate": "2026-11-28T10:00:00Z",
      "isAllDay": false,
      "timeZoneIdentifier": "Europe/Warsaw",
      "recurrenceRule": {
        "frequency": "weekly",
        "interval": 1,
        "count": null,
        "until": null,
        "byDay": ["MO", "WE", "FR"],
        "byMonthDay": [],
        "byMonth": []
      },
      "exceptionDates": []
    }
  ]
}
```

### Data Separation

| Store | Backing Medium | Contents |
| :--- | :--- | :--- |
| `PersistenceManager` | `calendar-store.json` | Calendars (local & subscribed), events, recurrence rules, exception dates, subscription metadata |
| `AppPreferences` | `UserDefaults` | Zoom scale (`0.60`–`2.00`), appearance mode (`system` / `light` / `dark`), view state |

---

## 4. Dock Icon & Single-Window Lifecycle

macOS users expect a native calendar app to show today's date live on the Dock icon and reliably bring the main calendar window forward when clicking the Dock icon — even if the user closed the window earlier while keeping the Menu Bar helper active.

```mermaid
sequenceDiagram
    participant OS as macOS / NSWorkspace
    participant AD as AppDelegate
    participant DIM as DockIconManager
    participant APP as MyApp (SwiftUI Scene)

    OS->>AD: applicationDidFinishLaunching
    AD->>DIM: start()
    DIM->>DIM: Render live Month + Day NSImage
    DIM->>OS: NSApp.applicationIconImage = renderedIcon
    DIM->>DIM: Schedule midnight Task timer

    Note over DIM,OS: Automatic Date Updates
    OS-->>DIM: NSWorkspace.didWakeNotification
    DIM->>DIM: Check current date & re-render Dock icon
    DIM-->>DIM: Midnight timer fires
    DIM->>DIM: Re-render Dock icon & schedule next midnight

    Note over OS,APP: Dock Click Reopen Flow
    OS->>AD: applicationShouldHandleReopen(hasVisibleWindows: false)
    AD->>APP: Trigger openWindow(id: "main-calendar") & NSApp.activate()
    APP->>OS: Restore & focus single primary calendar window
```

### Lifecycle Safeguards

1. **Single-Instance Primary Window**: Declared via `Window("MacCalendar", id: "main-calendar")` rather than `WindowGroup`, preventing accidental duplicate main windows.
2. **Reliable Dock Reopen**: `AppDelegate` implements `applicationShouldHandleReopen(_:hasVisibleWindows:)`. When no primary window is visible, it invokes the registered SwiftUI `openWindow(id: "main-calendar")` handler (or deminiaturizes and orders front an existing hidden/minimized window) and calls `NSApp.activate(ignoringOtherApps: true)`.
3. **Midnight & Wake Reliability**: `DockIconManager` computes the exact interval until the next local midnight (`Calendar.current.nextDate(after:matching:)`), sleeps asynchronously in a cancellable `Task`, and also listens to `NSWorkspace.didWakeNotification` and `NSSystemClockDidChange` so the Dock icon never displays a stale date after overnight sleep or timezone travel.

---

## 5. Timeline Overlap Layout Algorithm (`TimelineLayoutHelper`)

In **Day** and **Week** views, simultaneous timed events must sit side-by-side in clean columns without obscuring one another. `TimelineLayoutHelper` implements a deterministic two-phase cluster-and-column algorithm.

```mermaid
flowchart TD
    IN["Timed EventOccurrences for a Single Day"]
    NORM["Clamp Events to Day Bounds (00:00 - 24:00) & Enforce Minimum Visual Duration"]
    SORT["Sort by Start Time ASC, then Duration DESC, then Title ASC"]
    CLUST["Group into Connected Overlap Clusters (Sweep Line)"]
    PACK["Greedy Column Packing per Cluster (Assign Lowest Free Column Index)"]
    SPAN["Expand Column Span (Stretch Event Across Adjacent Free Columns)"]
    OUT["Emit TimelineEventFrame (yOffset, height, columnIndex, columnCount, columnSpan)"]

    IN --> NORM --> SORT --> CLUST --> PACK --> SPAN --> OUT
```

### Algorithm Details

1. **Normalization & Sorting**:
   - All timed occurrences for a day are clamped to `[00:00, 24:00]` of that day.
   - Events shorter than a minimum visual threshold (e.g., 15 minutes) use their visual floor during overlap detection so labels remain readable and tappable.
   - Events are sorted deterministically by `startDate` ascending, then longer `duration` first, then `title` ascending.
2. **Connected Overlap Clustering**:
   - A sweep-line tracks `clusterMaxEnd`. Whenever the next event's `startDate` is `< clusterMaxEnd`, it joins the active cluster and extends `clusterMaxEnd = max(clusterMaxEnd, event.endDate)`.
   - When `event.startDate >= clusterMaxEnd`, the current cluster closes and a new independent cluster begins.
3. **Greedy Column Packing**:
   - Within each cluster, each event is placed into the leftmost column `c` whose last assigned event ends at or before `event.startDate`. If no existing column is free, a new column is appended.
   - `columnCount` for every event in the cluster equals the total number of columns used by that cluster.
4. **Horizontal Width Expansion**:
   - Each event optionally expands `columnSpan` rightward into immediately adjacent columns that have no overlapping events during its time range, maximizing horizontal readability.
5. **Zoom Scaling**:
   - Vertical coordinates are computed as `yOffset = minutesFromMidnight * (baseHourHeight * zoomScale / 60.0)` and `height = max(minHeight, durationMinutes * (baseHourHeight * zoomScale / 60.0))`, keeping all timeline geometry smooth across the full `60%`–`200%` zoom range.

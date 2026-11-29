# MacCalendarApp Architecture

This document describes the internal architecture of **MacCalendarApp**, including state management, data flow, RFC 5545 `.ics` parsing and recurrence expansion, JSON persistence, Dock icon & window lifecycle, and the timeline overlap layout algorithm.

---

**Product principle:** this is a lookup tool, not a scheduling tool. Design for quickly seeing what is going on and spotting potential conflicts, with fewer, well-finished functions instead of edge-case switches (see [AGENTS.md](../AGENTS.md)).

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
        PREFS["AppPreferences (Layout, Appearance)"]
    end

    subgraph Services["Pure Swift & Async Services"]
        FMT["BilingualDateFormatter (EN/PL, ISO-8601)"]
        EXP["RecurrenceExpander (RRULE + EXDATE)"]
        LAY["TimelineLayoutHelper (Column Packing)"]
        ICS["ICalParser (RFC 5545)"]
        SUB["SubscriptionService (URLSession Fetch)"]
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
| **State** | `AppPreferences` | Stores the layout (compact/normal/large), appearance, view mode, hour lines, holiday country and read-only mode (on by default), backed by `UserDefaults`. |
| **Formatting** | `BilingualDateFormatter` | Enforces ISO-8601 Monday-first calendar math (`firstWeekday = 2`) and canonical `English / Polish` nominative month titles across every view. |
| **Parsing** | `ICalParser` | Pure-Swift RFC 5545 parser converting raw `.ics` data into a `ParsedICalendar` of `CalendarEvent` records. |
| **Recurrence** | `RecurrenceExpander` | Expands stored `CalendarEvent` records with `RecurrenceRule` and `exceptionDates` into concrete `EventOccurrence` values for any visible date range. |
| **Layout** | `TimelineLayoutHelper` | Pure geometry calculator assigning column indices and widths to overlapping timed events in Day and Week timelines. |
| **Networking** | `SubscriptionService`, `FeedLoader` | Fetches and parses remote feeds off the main actor, one ephemeral `URLSession` per fetch with the subscription's proxy, authentication, pinned certificates and redirect rules. `webcal://`, `webcals://` and (unless allowed) `http://` are rewritten to `https://`. `CalendarStore` runs the periodic refresh loop and waits a full interval after a failed attempt. |
| **Secrets** | `CredentialStore` | Passwords, tokens and proxy passwords in the Keychain; `SubscriptionConnection` in the JSON holds only non-secret settings. |
| **Diagnostics** | `AppLog`, `LogsView` | Redacted, rotating in-app log with an in-memory fallback. |
| **Persistence** | `PersistenceManager` | Performs atomic JSON encoding/decoding of the entire calendar database inside the sandboxed Application Support directory. |

---

## 2. RFC 5545 Parsing & Recurrence Expansion Pipeline

Both local `.ics` file imports (`⌘I` or drag-and-drop) and remote feed subscriptions (`⌥⌘S` / `⌘R`) flow through the exact same pure-Swift parsing, deduplication, and recurrence expansion pipeline.

```mermaid
flowchart TD
    SRC1["Local .ics File (Open Panel / Drag & Drop)"]
    SRC2["Remote Feed (https:// or webcal:// via SubscriptionService)"]

    UNF["RFC 5545 Line Unfolding on Raw Bytes (CRLF/LF + Space or Tab)"]
    DEC["UTF-8 Decode (Preserve Polish Diacritics)"]
    LEX["Content Line Parser (Name, Parameters, Unescaped Value)"]
    VEV["Extract VEVENT Blocks"]
    TZ["Timezone Resolution (UTC Z / IANA TZID / Windows TZ Map / VTIMEZONE)"]
    DT["Date & Duration Normalization (VALUE=DATE, DTSTART, DTEND, DURATION)"]
    RR["Parse RRULE & EXDATE (FREQ, INTERVAL, COUNT, UNTIL, BYDAY, BYMONTHDAY, BYMONTH, BYSETPOS)"]
    DEDUP["UID Deduplication (Parser per Payload, CalendarStore per Calendar)"]
    PERSIST["PersistenceManager Atomic Save (calendar-store.json)"]
    EXPAND["RecurrenceExpander (Windowed Expansion for Visible Range)"]
    OCC["Concrete EventOccurrence List for Active View"]

    SRC1 --> UNF
    SRC2 --> UNF
    UNF --> DEC --> LEX --> VEV --> TZ --> DT --> RR --> DEDUP --> PERSIST
    DEDUP --> EXPAND --> OCC
```

### Supported RFC 5545 Constructs

| Construct | Handling Details |
| :--- | :--- |
| **Line Unfolding** | Joins continuation lines starting with a single space (`0x20`) or horizontal tab (`0x09`) per RFC 5545 Section 3.1, on raw bytes so a UTF-8 character split by a fold survives. |
| **Text Escaping & UTF-8** | Unescapes `\n`, `\N`, `\,`, `\;`, and `\\`; preserves all Polish UTF-8 characters (`ą ć ę ł ń ó ś ź ż`, uppercase equivalents, emoji). |
| **Dates & All-Day Events** | Supports `VALUE=DATE` (`YYYYMMDD`), floating local `YYYYMMDDTHHMMSS`, UTC `YYYYMMDDTHHMMSSZ`, and parameterized `TZID=...`. All-day end dates follow RFC 5545 exclusive-end semantics. |
| **Duration** | Parses ISO-8601 `DURATION` strings (e.g., `PT1H30M`, `P1D`, `P2W`) when `DTEND` is omitted. |
| **Timezones** | Resolves `Z` as UTC, IANA identifiers directly via `TimeZone(identifier:)`, and maps common Microsoft Exchange/Windows timezone names (e.g., `Central European Standard Time` → `Europe/Warsaw`, `Eastern Standard Time` → `America/New_York`) to IANA equivalents. A custom `VTIMEZONE` with daylight saving is matched to a system zone with the same offsets, or else gets the offset in force on the event date. |
| **Event Time Zones** | Timed events keep `timeZoneIdentifier` (`GMT` for `Z`, none for floating times) and recur at that zone's wall-clock time. All-day events have no zone and persist their calendar days. Making a one-off event recurring in the editor drops its zone; the editor judges day changes and the series end date in the event's zone. |
| **Recurrence (`RRULE`)** | Expands `DAILY`, `WEEKLY`, `MONTHLY`, and `YEARLY` frequencies with `INTERVAL` (capped at 1000), `COUNT`, `UNTIL`, `BYDAY` (including ordinals like `2MO` or `-1FR`), `BYMONTHDAY`, `BYMONTH`, and `BYSETPOS`. |
| **Exceptions (`EXDATE`)** | Filters out any generated occurrence matching an excluded date/timestamp. |
| **Deduplication (`UID`)** | The parser keeps the last event of each `UID` in a payload (`RECURRENCE-ID` overrides stay separate). Re-importing a file upserts by `(calendarId, uid)`; refreshing a subscription replaces its events, whose ids are derived from calendar and `UID` so they stay stable. |

---

## 3. Persistence Format & Local Storage

MacCalendarApp stores all data locally without EventKit or Core Data migration complexity, using a versioned, human-inspectable JSON file written atomically via `Data.write(to:options:.atomic)`.

- **Location**: `<Sandbox Container>/Library/Application Support/MacCalendarApp/calendar-store.json`
- **Atomicity**: Writes to a temporary file and renames into place to prevent corruption on crash or power loss.
- **Unreadable File**: If the file cannot be loaded, it is moved to `calendar-store.unreadable-<UUID>.json` and the user is told. If it cannot be moved, nothing is saved over it.
- **Preferences**: Lightweight UI preferences live in `UserDefaults` via `AppPreferences`.

### JSON Schema (`CalendarStoreSnapshot`)

```json
{
  "schemaVersion": 2,
  "calendars": [
    {
      "id": "UUID",
      "name": "Personal",
      "hexColor": "#0A84FF",
      "isVisible": true,
      "refreshInterval": "hourly"
    },
    {
      "id": "UUID",
      "name": "Team Feed",
      "hexColor": "#FF453A",
      "isVisible": true,
      "subscriptionURL": "https://example.com/team.ics",
      "refreshInterval": "daily",
      "lastSyncedAt": "2026-11-28T11:00:00Z"
    }
  ],
  "events": [
    {
      "id": "UUID",
      "uid": "event-uid-123@example.com",
      "calendarId": "UUID",
      "title": "Team Sync",
      "location": "Conference Room A",
      "notes": "Weekly engineering review",
      "urlString": "https://meet.example.com/sync",
      "startDate": "2026-11-30T09:00:00Z",
      "endDate": "2026-11-30T10:00:00Z",
      "isAllDay": false,
      "isReadOnly": false,
      "timeZoneIdentifier": "Europe/Warsaw",
      "recurrenceRule": {
        "frequency": "WEEKLY",
        "interval": 1,
        "byDay": [{ "weekday": "MO" }, { "weekday": "WE" }],
        "byMonthDay": [],
        "byMonth": [],
        "weekStart": "MO"
      },
      "exceptionDates": []
    }
  ]
}
```

Absent optional keys mean "no value". `bySetPos` appears in a rule only when set. All-day events additionally store `startDay`, `endDay`, `exceptionDays`, and `untilDay` as `[year, month, day]`, from which their instants are rebuilt in the current time zone on load.

### Data Separation

| Store | Backing Medium | Contents |
| :--- | :--- | :--- |
| `PersistenceManager` | `calendar-store.json` | Calendars (local & subscribed), events, recurrence rules, exception dates, subscription metadata |
| `AppPreferences` | `UserDefaults` | Layout, appearance, view state |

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
    DIM->>DIM: Observe day-change & wake notifications

    Note over DIM,OS: Automatic Date Updates
    OS-->>DIM: NSCalendarDayChanged
    DIM->>DIM: Update observable `today` & re-render Dock icon
    OS-->>DIM: NSWorkspace.didWakeNotification
    DIM->>DIM: Update observable `today` & re-render Dock icon

    Note over OS,APP: Dock Click Reopen Flow
    OS->>AD: applicationShouldHandleReopen(hasVisibleWindows: false)
    AD->>APP: Trigger openWindow(id: "main-calendar") & NSApp.activate()
    APP->>OS: Restore & focus single primary calendar window
```

### Lifecycle Safeguards

1. **Single-Instance Primary Window**: Declared via `Window("MacCalendar", id: "main-calendar")` rather than `WindowGroup`, preventing accidental duplicate main windows.
2. **Reliable Dock Reopen**: `AppDelegate` implements `applicationShouldHandleReopen(_:hasVisibleWindows:)`. When no primary window is visible, it invokes the registered SwiftUI `openWindow(id: "main-calendar")` handler (or deminiaturizes and orders front an existing hidden/minimized window) and calls `NSApp.activate()`.
3. **Day Change & Wake**: `DockIconManager` listens for `NSCalendarDayChanged` and `NSWorkspace.didWakeNotification`. Its observable `today` drives the Dock icon and the "Today" highlight in every calendar view.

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
   - All timed occurrences for a day are clamped to `[00:00, 24:00]` of that day and positioned by wall-clock hour and minute, so DST transition days line up with the hour grid.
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
   - Vertical coordinates are computed as `yOffset = wallClockMinutes * (baseHourHeight * zoomScale / 60.0)` and `height = max(minHeight, durationMinutes * (baseHourHeight * zoomScale / 60.0))`, keeping all timeline geometry smooth across the full `60%`–`200%` zoom range.

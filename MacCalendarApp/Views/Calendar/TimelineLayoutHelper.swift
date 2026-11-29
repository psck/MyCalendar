import Foundation

/// Positioned layout geometry for a single timed event occurrence within a 24-hour day timeline.
public nonisolated struct TimelineEventLayout: Identifiable, Hashable, Sendable {
    public let id: String
    public let occurrence: EventOccurrence
    public let column: Int
    public let totalColumns: Int
    public let startMinutes: Double
    public let durationMinutes: Double

    public init(
        id: String,
        occurrence: EventOccurrence,
        column: Int,
        totalColumns: Int,
        startMinutes: Double,
        durationMinutes: Double
    ) {
        self.id = id
        self.occurrence = occurrence
        self.column = column
        self.totalColumns = totalColumns
        self.startMinutes = startMinutes
        self.durationMinutes = durationMinutes
    }
}

/// Computes non-overlapping side-by-side column tracks for timed events on a given calendar day.
public nonisolated enum TimelineLayoutHelper {
    private static let minutesPerDay: Double = 1440.0

    /// IDs of timed occurrences whose real time ranges overlap another one; back-to-back is not a clash.
    public static func conflictingIDs(_ occurrences: [EventOccurrence]) -> Set<String> {
        let timed = occurrences.filter { !$0.isAllDay }.sorted {
            $0.startDate != $1.startDate ? $0.startDate < $1.startDate : $0.endDate > $1.endDate
        }
        var result: Set<String> = []
        var latest: EventOccurrence?
        for item in timed {
            if let latest, item.startDate < latest.endDate {
                result.insert(latest.id)
                result.insert(item.id)
            }
            if item.endDate > (latest?.endDate ?? .distantPast) {
                latest = item
            }
        }
        return result
    }

    private struct ClampedItem: Sendable {
        let occurrence: EventOccurrence
        let startMinutes: Double
        let durationMinutes: Double

        var endMinutes: Double {
            startMinutes + durationMinutes
        }
    }

    /// Lays out timed `occurrences` intersecting `date` into horizontal column tracks within `[0, 1440]` minutes.
    ///
    /// - Parameters:
    ///   - occurrences: Candidate event occurrences (all-day occurrences are automatically ignored).
    ///   - date: The calendar day whose 24-hour timeline is being laid out.
    ///   - calendar: Monday-first calendar used to resolve start of day.
    ///   - minimumDurationMinutes: Minimum visual duration (in minutes) used for short/zero-duration events.
    /// - Returns: Non-overlapping `TimelineEventLayout` items sorted chronologically and by column track.
    public static func layout(
        occurrences: [EventOccurrence],
        on date: Date,
        calendar: Calendar = BilingualDateFormatter.makeMondayFirstCalendar(),
        minimumDurationMinutes: Double = 30
    ) -> [TimelineEventLayout] {
        let dayStart = calendar.startOfDay(for: date)
        guard let nextDayStart = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let minDuration = max(1.0, minimumDurationMinutes)

        // Wall-clock position: time elapsed since midnight is off by an hour on DST transition days.
        func wallMinutes(_ instant: Date) -> Double {
            if instant < dayStart { return 0.0 }
            if instant >= nextDayStart { return minutesPerDay }
            let parts = calendar.dateComponents([.hour, .minute, .second], from: instant)
            return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60.0
        }

        let items: [ClampedItem] = occurrences.compactMap { occurrence in
            guard !occurrence.isAllDay else { return nil }

            let start = occurrence.startDate
            let end = occurrence.endDate

            // Exclude events completely before or after this day.
            guard start < nextDayStart, end == start ? start >= dayStart : end > dayStart else { return nil }

            let clampedStart = wallMinutes(start)
            let clampedEnd = max(wallMinutes(end), clampedStart)
            let actualDuration = max(0.0, clampedEnd - clampedStart)
            let availableMinutes = max(1.0, minutesPerDay - clampedStart)
            let effectiveDuration = min(max(actualDuration, minDuration), availableMinutes)

            return ClampedItem(
                occurrence: occurrence,
                startMinutes: clampedStart,
                durationMinutes: effectiveDuration
            )
        }

        guard !items.isEmpty else { return [] }

        let sortedItems = items.sorted { lhs, rhs in
            if lhs.startMinutes != rhs.startMinutes {
                return lhs.startMinutes < rhs.startMinutes
            }
            if lhs.endMinutes != rhs.endMinutes {
                return lhs.endMinutes > rhs.endMinutes
            }
            let titleOrder = lhs.occurrence.title.localizedCaseInsensitiveCompare(rhs.occurrence.title)
            if titleOrder != .orderedSame {
                return titleOrder == .orderedAscending
            }
            return lhs.occurrence.id < rhs.occurrence.id
        }

        // Sweep-line pass to partition sorted items into connected overlap clusters.
        var clusters: [[ClampedItem]] = []
        var currentCluster: [ClampedItem] = []
        var clusterMaxEnd: Double = -Double.infinity

        for item in sortedItems {
            if currentCluster.isEmpty {
                currentCluster = [item]
                clusterMaxEnd = item.endMinutes
            } else if item.startMinutes < clusterMaxEnd {
                currentCluster.append(item)
                clusterMaxEnd = max(clusterMaxEnd, item.endMinutes)
            } else {
                clusters.append(currentCluster)
                currentCluster = [item]
                clusterMaxEnd = item.endMinutes
            }
        }
        if !currentCluster.isEmpty {
            clusters.append(currentCluster)
        }

        // Greedy column assignment within each overlap cluster.
        var layouts: [TimelineEventLayout] = []
        layouts.reserveCapacity(sortedItems.count)

        for cluster in clusters {
            var columnEndTimes: [Double] = []
            var placements: [(item: ClampedItem, column: Int)] = []
            placements.reserveCapacity(cluster.count)

            for item in cluster {
                if let reusableColumn = columnEndTimes.firstIndex(where: { $0 <= item.startMinutes }) {
                    columnEndTimes[reusableColumn] = item.endMinutes
                    placements.append((item: item, column: reusableColumn))
                } else {
                    let newColumn = columnEndTimes.count
                    columnEndTimes.append(item.endMinutes)
                    placements.append((item: item, column: newColumn))
                }
            }

            let totalColumns = max(1, columnEndTimes.count)
            for placement in placements {
                layouts.append(
                    TimelineEventLayout(
                        id: placement.item.occurrence.id,
                        occurrence: placement.item.occurrence,
                        column: placement.column,
                        totalColumns: totalColumns,
                        startMinutes: placement.item.startMinutes,
                        durationMinutes: placement.item.durationMinutes
                    )
                )
            }
        }

        return layouts.sorted { lhs, rhs in
            if lhs.startMinutes != rhs.startMinutes {
                return lhs.startMinutes < rhs.startMinutes
            }
            if lhs.column != rhs.column {
                return lhs.column < rhs.column
            }
            return lhs.id < rhs.id
        }
    }
}

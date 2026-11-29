import Foundation

/// Expands `CalendarEvent` instances (both single and recurring RFC 5545 `RRULE`) into
/// concrete `EventOccurrence` values within a requested `DateInterval`.
public nonisolated struct RecurrenceExpander: Sendable {
    private static let maxIterations = 10_000
    // shortcut: INTERVAL is capped so date arithmetic cannot overflow; raise it if a real feed needs more.
    private static let maxInterval = 1_000

    public init() {}

    /// Computes all materialized occurrences of `event` overlapping `range`.
    public func occurrences(
        of event: CalendarEvent,
        in range: DateInterval,
        calendar: Calendar
    ) -> [EventOccurrence] {
        guard range.end > range.start else { return [] }

        guard let rule = event.recurrenceRule else {
            return intersects(start: event.startDate, end: event.endDate, range: range)
                ? [EventOccurrence(event: event, startDate: event.startDate, endDate: event.endDate, isRecurringInstance: false)]
                : []
        }

        if event.startDate >= range.end {
            return []
        }
        if let until = rule.until, until < event.startDate {
            return []
        }

        let duration = max(0, event.endDate.timeIntervalSince(event.startDate))
        // Repeat at the event's own wall-clock time; all-day events always follow the viewer's zone.
        var calendar = calendar
        if !event.isAllDay, let zone = event.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) {
            calendar.timeZone = zone
        }
        let timeComponents = calendar.dateComponents([.hour, .minute, .second], from: event.startDate)
        let hour = timeComponents.hour ?? 0
        let minute = timeComponents.minute ?? 0
        let second = timeComponents.second ?? 0

        switch rule.frequency {
        case .daily:
            return expandDaily(
                event: event,
                rule: rule,
                range: range,
                duration: duration,
                hour: hour,
                minute: minute,
                second: second,
                calendar: calendar
            )
        case .weekly:
            return expandWeekly(
                event: event,
                rule: rule,
                range: range,
                duration: duration,
                hour: hour,
                minute: minute,
                second: second,
                calendar: calendar
            )
        case .monthly:
            return expandMonthly(
                event: event,
                rule: rule,
                range: range,
                duration: duration,
                hour: hour,
                minute: minute,
                second: second,
                calendar: calendar
            )
        case .yearly:
            return expandYearly(
                event: event,
                rule: rule,
                range: range,
                duration: duration,
                hour: hour,
                minute: minute,
                second: second,
                calendar: calendar
            )
        }
    }

    // MARK: - Frequency Expanders

    private func expandDaily(
        event: CalendarEvent,
        rule: RecurrenceRule,
        range: DateInterval,
        duration: TimeInterval,
        hour: Int,
        minute: Int,
        second: Int,
        calendar: Calendar
    ) -> [EventOccurrence] {
        let interval = min(max(1, rule.interval), Self.maxInterval)
        let anchorDay = calendar.startOfDay(for: event.startDate)

        var step = 0
        if rule.count == nil {
            let earliestNeeded = range.start.addingTimeInterval(-duration)
            let earliestDay = calendar.startOfDay(for: earliestNeeded)
            if let dayDelta = calendar.dateComponents([.day], from: anchorDay, to: earliestDay).day, dayDelta > 0 {
                step = max(0, (dayDelta / interval) - 1)
            }
        }

        var results: [EventOccurrence] = []
        var generatedCount = 0
        var iterations = 0

        while iterations < Self.maxIterations {
            iterations += 1
            guard let dayDate = calendar.date(byAdding: .day, value: step * interval, to: anchorDay),
                  let candidateStart = dateWithTime(dayDate, hour: hour, minute: minute, second: second, calendar: calendar) else {
                break
            }
            step += 1

            if candidateStart < event.startDate {
                continue
            }
            if let until = rule.until, candidateStart > until {
                break
            }
            if candidateStart >= range.end {
                break
            }

            if !matchesFilters(candidateStart, rule: rule, calendar: calendar) {
                continue
            }

            generatedCount += 1
            appendIfVisible(
                candidateStart: candidateStart,
                duration: duration,
                event: event,
                range: range,
                calendar: calendar,
                results: &results
            )

            if let count = rule.count, generatedCount >= count {
                break
            }
        }

        return results
    }

    private func expandWeekly(
        event: CalendarEvent,
        rule: RecurrenceRule,
        range: DateInterval,
        duration: TimeInterval,
        hour: Int,
        minute: Int,
        second: Int,
        calendar: Calendar
    ) -> [EventOccurrence] {
        let interval = min(max(1, rule.interval), Self.maxInterval)
        let weekStartWeekday = rule.weekStart.calendarWeekday

        let eventStartDay = calendar.startOfDay(for: event.startDate)
        let eventWeekday = calendar.component(.weekday, from: eventStartDay)
        let offsetFromWeekStart = (eventWeekday - weekStartWeekday + 7) % 7
        guard let anchorWeekStart = calendar.date(byAdding: .day, value: -offsetFromWeekStart, to: eventStartDay) else {
            return []
        }

        let targetOffsets: [Int]
        if rule.byDay.isEmpty {
            targetOffsets = [offsetFromWeekStart]
        } else {
            let uniqueOffsets = Set(rule.byDay.map { ($0.weekday.calendarWeekday - weekStartWeekday + 7) % 7 })
            targetOffsets = uniqueOffsets.sorted()
        }

        var weekStep = 0
        if rule.count == nil {
            let earliestNeeded = range.start.addingTimeInterval(-duration)
            let earliestDay = calendar.startOfDay(for: earliestNeeded)
            if let dayDelta = calendar.dateComponents([.day], from: anchorWeekStart, to: earliestDay).day, dayDelta > 0 {
                let weeksApart = dayDelta / 7
                weekStep = max(0, (weeksApart / interval) - 1)
            }
        }

        var results: [EventOccurrence] = []
        var generatedCount = 0
        var iterations = 0

        while iterations < Self.maxIterations {
            guard let weekStart = calendar.date(byAdding: .day, value: weekStep * interval * 7, to: anchorWeekStart) else {
                break
            }
            weekStep += 1

            if weekStart >= range.end {
                break
            }
            if let until = rule.until, weekStart > until {
                break
            }

            iterations += targetOffsets.count
            if iterations > Self.maxIterations { break }

            // BYMONTH is applied first: BYSETPOS counts within the week's surviving candidates.
            let weekCandidates = targetOffsets.compactMap { dayOffset -> Date? in
                guard let dayDate = calendar.date(byAdding: .day, value: dayOffset, to: weekStart),
                      let candidateStart = dateWithTime(dayDate, hour: hour, minute: minute, second: second, calendar: calendar),
                      rule.byMonth.isEmpty || rule.byMonth.contains(calendar.component(.month, from: candidateStart)) else {
                    return nil
                }
                return candidateStart
            }

            for candidateStart in applyingSetPos(rule.bySetPos, to: weekCandidates) {
                if candidateStart < event.startDate {
                    continue
                }
                if let until = rule.until, candidateStart > until {
                    return results
                }
                if candidateStart >= range.end {
                    return results
                }

                generatedCount += 1
                appendIfVisible(
                    candidateStart: candidateStart,
                    duration: duration,
                    event: event,
                    range: range,
                    calendar: calendar,
                    results: &results
                )

                if let count = rule.count, generatedCount >= count {
                    return results
                }
            }
        }

        return results
    }

    private func expandMonthly(
        event: CalendarEvent,
        rule: RecurrenceRule,
        range: DateInterval,
        duration: TimeInterval,
        hour: Int,
        minute: Int,
        second: Int,
        calendar: Calendar
    ) -> [EventOccurrence] {
        let interval = min(max(1, rule.interval), Self.maxInterval)
        let startComps = calendar.dateComponents([.year, .month, .day], from: event.startDate)
        guard let anchorYear = startComps.year,
              let anchorMonth = startComps.month,
              let anchorDay = startComps.day,
              let anchorMonthStart = calendar.date(from: DateComponents(year: anchorYear, month: anchorMonth, day: 1)) else {
            return []
        }

        var monthStep = 0
        if rule.count == nil {
            let earliestNeeded = range.start.addingTimeInterval(-duration)
            let earliestComps = calendar.dateComponents([.year, .month], from: earliestNeeded)
            if let ey = earliestComps.year, let em = earliestComps.month {
                let monthsApart = (ey - anchorYear) * 12 + (em - anchorMonth)
                if monthsApart > 0 {
                    monthStep = max(0, (monthsApart / interval) - 1)
                }
            }
        }

        var results: [EventOccurrence] = []
        var generatedCount = 0
        var iterations = 0

        while iterations < Self.maxIterations {
            iterations += 1
            guard let monthStart = calendar.date(byAdding: .month, value: monthStep * interval, to: anchorMonthStart) else {
                break
            }
            monthStep += 1

            if monthStart >= range.end {
                break
            }
            if let until = rule.until, monthStart > until {
                break
            }

            let comps = calendar.dateComponents([.year, .month], from: monthStart)
            guard let year = comps.year, let month = comps.month else { continue }

            if !rule.byMonth.isEmpty && !rule.byMonth.contains(month) {
                continue
            }

            let candidateDays = resolveDaysInMonth(
                year: year,
                month: month,
                defaultDay: anchorDay,
                byDay: rule.byDay,
                byMonthDay: rule.byMonthDay,
                calendar: calendar
            )

            for day in applyingSetPos(rule.bySetPos, to: candidateDays) {
                guard let dayDate = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                      let candidateStart = dateWithTime(dayDate, hour: hour, minute: minute, second: second, calendar: calendar) else {
                    continue
                }

                if candidateStart < event.startDate {
                    continue
                }
                if let until = rule.until, candidateStart > until {
                    return results
                }
                if candidateStart >= range.end {
                    return results
                }

                generatedCount += 1
                appendIfVisible(
                    candidateStart: candidateStart,
                    duration: duration,
                    event: event,
                    range: range,
                    calendar: calendar,
                    results: &results
                )

                if let count = rule.count, generatedCount >= count {
                    return results
                }
            }
        }

        return results
    }

    private func expandYearly(
        event: CalendarEvent,
        rule: RecurrenceRule,
        range: DateInterval,
        duration: TimeInterval,
        hour: Int,
        minute: Int,
        second: Int,
        calendar: Calendar
    ) -> [EventOccurrence] {
        let interval = min(max(1, rule.interval), Self.maxInterval)
        let startComps = calendar.dateComponents([.year, .month, .day], from: event.startDate)
        guard let anchorYear = startComps.year,
              let anchorMonth = startComps.month,
              let anchorDay = startComps.day else {
            return []
        }

        var yearStep = 0
        if rule.count == nil {
            let earliestNeeded = range.start.addingTimeInterval(-duration)
            let earliestYear = calendar.component(.year, from: earliestNeeded)
            let yearsApart = earliestYear - anchorYear
            if yearsApart > 0 {
                yearStep = max(0, (yearsApart / interval) - 1)
            }
        }

        let targetMonths = rule.byMonth.isEmpty ? [anchorMonth] : Array(Set(rule.byMonth)).sorted()

        var results: [EventOccurrence] = []
        var generatedCount = 0
        var iterations = 0

        while iterations < Self.maxIterations {
            iterations += 1
            let year = anchorYear + yearStep * interval
            yearStep += 1

            guard let yearStart = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else {
                break
            }
            if yearStart >= range.end {
                break
            }
            if let until = rule.until, yearStart > until {
                break
            }

            var candidateDates: [Date] = []
            // Without BYMONTH, large ordinals and BYSETPOS count across the whole year.
            if rule.byMonth.isEmpty && !rule.byDay.isEmpty
                && (rule.byDay.contains(where: { ($0.ordinal ?? 0).magnitude > 5 })
                    || (rule.bySetPos != nil && rule.byMonthDay.isEmpty)) {
                candidateDates = resolveYearlyByDay(year: year, byDay: rule.byDay, calendar: calendar)
            } else {
                for month in targetMonths {
                    let days = resolveDaysInMonth(
                        year: year,
                        month: month,
                        defaultDay: anchorDay,
                        byDay: rule.byDay,
                        byMonthDay: rule.byMonthDay,
                        calendar: calendar
                    )
                    for day in days {
                        if let d = calendar.date(from: DateComponents(year: year, month: month, day: day)) {
                            candidateDates.append(d)
                        }
                    }
                }
            }

            let sortedUniqueDates = Array(Set(candidateDates)).sorted()
            for dayDate in applyingSetPos(rule.bySetPos, to: sortedUniqueDates) {
                guard let candidateStart = dateWithTime(dayDate, hour: hour, minute: minute, second: second, calendar: calendar) else {
                    continue
                }

                if candidateStart < event.startDate {
                    continue
                }
                if let until = rule.until, candidateStart > until {
                    return results
                }
                if candidateStart >= range.end {
                    return results
                }

                generatedCount += 1
                appendIfVisible(
                    candidateStart: candidateStart,
                    duration: duration,
                    event: event,
                    range: range,
                    calendar: calendar,
                    results: &results
                )

                if let count = rule.count, generatedCount >= count {
                    return results
                }
            }
        }

        return results
    }

    // MARK: - Helpers

    /// Keeps the 1-based (negative: from the end) `BYSETPOS` positions of one period's ordered candidates.
    private func applyingSetPos<Element>(_ positions: [Int]?, to candidates: [Element]) -> [Element] {
        guard let positions, !positions.isEmpty else { return candidates }
        let indices = Set(positions.map { $0 > 0 ? $0 - 1 : candidates.count + $0 })
        return indices.filter(candidates.indices.contains).sorted().map { candidates[$0] }
    }

    private func resolveDaysInMonth(
        year: Int,
        month: Int,
        defaultDay: Int,
        byDay: [ByDayRule],
        byMonthDay: [Int],
        calendar: Calendar
    ) -> [Int] {
        guard let monthStart = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let dayRange = calendar.range(of: .day, in: .month, for: monthStart) else {
            return []
        }
        let daysInMonth = dayRange.count

        if !byDay.isEmpty {
            var matchedDays = Set<Int>()
            for rule in byDay {
                var weekdayDates: [Int] = []
                for day in 1...daysInMonth {
                    if let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                       calendar.component(.weekday, from: date) == rule.weekday.calendarWeekday {
                        weekdayDates.append(day)
                    }
                }

                if let ordinal = rule.ordinal {
                    if ordinal > 0 {
                        let idx = ordinal - 1
                        if weekdayDates.indices.contains(idx) {
                            matchedDays.insert(weekdayDates[idx])
                        }
                    } else if ordinal < 0 {
                        let idx = weekdayDates.count + ordinal
                        if weekdayDates.indices.contains(idx) {
                            matchedDays.insert(weekdayDates[idx])
                        }
                    }
                } else {
                    matchedDays.formUnion(weekdayDates)
                }
            }

            if !byMonthDay.isEmpty {
                let allowedMonthDays = Set(resolveMonthDayNumbers(byMonthDay, daysInMonth: daysInMonth))
                matchedDays.formIntersection(allowedMonthDays)
            }

            return matchedDays.sorted()
        }

        if !byMonthDay.isEmpty {
            return Array(Set(resolveMonthDayNumbers(byMonthDay, daysInMonth: daysInMonth))).sorted()
        }

        return (1...daysInMonth).contains(defaultDay) ? [defaultDay] : []
    }

    private func resolveMonthDayNumbers(_ byMonthDay: [Int], daysInMonth: Int) -> [Int] {
        byMonthDay.compactMap { rawDay in
            if rawDay > 0 {
                return rawDay <= daysInMonth ? rawDay : nil
            } else if rawDay < 0 {
                let resolved = daysInMonth + 1 + rawDay
                return (1...daysInMonth).contains(resolved) ? resolved : nil
            }
            return nil
        }
    }

    private func resolveYearlyByDay(year: Int, byDay: [ByDayRule], calendar: Calendar) -> [Date] {
        guard let yearStart = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let dayRange = calendar.range(of: .day, in: .year, for: yearStart) else {
            return []
        }

        var matched: [Date] = []
        for rule in byDay {
            var weekdayDates: [Date] = []
            for offset in 0..<dayRange.count {
                if let d = calendar.date(byAdding: .day, value: offset, to: yearStart),
                   calendar.component(.weekday, from: d) == rule.weekday.calendarWeekday {
                    weekdayDates.append(d)
                }
            }

            if let ordinal = rule.ordinal {
                if ordinal > 0 {
                    let idx = ordinal - 1
                    if weekdayDates.indices.contains(idx) {
                        matched.append(weekdayDates[idx])
                    }
                } else if ordinal < 0 {
                    let idx = weekdayDates.count + ordinal
                    if weekdayDates.indices.contains(idx) {
                        matched.append(weekdayDates[idx])
                    }
                }
            } else {
                matched.append(contentsOf: weekdayDates)
            }
        }
        return matched
    }

    private func matchesFilters(_ date: Date, rule: RecurrenceRule, calendar: Calendar) -> Bool {
        if !rule.byMonth.isEmpty {
            let month = calendar.component(.month, from: date)
            if !rule.byMonth.contains(month) { return false }
        }
        if !rule.byMonthDay.isEmpty {
            let day = calendar.component(.day, from: date)
            let daysInMonth = calendar.range(of: .day, in: .month, for: date)?.count ?? 31
            let resolved = resolveMonthDayNumbers(rule.byMonthDay, daysInMonth: daysInMonth)
            if !resolved.contains(day) { return false }
        }
        if !rule.byDay.isEmpty {
            let weekday = calendar.component(.weekday, from: date)
            let allowedWeekdays = Set(rule.byDay.map(\.weekday.calendarWeekday))
            if !allowedWeekdays.contains(weekday) { return false }
        }
        return true
    }

    private func dateWithTime(
        _ dayDate: Date,
        hour: Int,
        minute: Int,
        second: Int,
        calendar: Calendar
    ) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: dayDate)
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components)
    }

    private func isExcluded(_ candidateStart: Date, event: CalendarEvent, calendar: Calendar) -> Bool {
        guard !event.exceptionDates.isEmpty else { return false }
        if event.isAllDay {
            return event.exceptionDates.contains { calendar.isDate($0, inSameDayAs: candidateStart) }
        }
        return event.exceptionDates.contains { abs($0.timeIntervalSince(candidateStart)) <= 60 }
    }

    private func intersects(start: Date, end: Date, range: DateInterval) -> Bool {
        if start == end {
            return start >= range.start && start < range.end
        }
        return start < range.end && end > range.start
    }

    private func appendIfVisible(
        candidateStart: Date,
        duration: TimeInterval,
        event: CalendarEvent,
        range: DateInterval,
        calendar: Calendar,
        results: inout [EventOccurrence]
    ) {
        guard !isExcluded(candidateStart, event: event, calendar: calendar) else { return }
        let candidateEnd = candidateStart.addingTimeInterval(duration)
        if intersects(start: candidateStart, end: candidateEnd, range: range) {
            results.append(
                EventOccurrence(
                    event: event,
                    startDate: candidateStart,
                    endDate: candidateEnd,
                    isRecurringInstance: true
                )
            )
        }
    }
}

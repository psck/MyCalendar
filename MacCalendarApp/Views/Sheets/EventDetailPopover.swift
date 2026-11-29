import SwiftUI

/// Compact Apple Calendar-style inspector popover showing details and quick actions for an event occurrence.
public struct EventDetailPopover: View {
    @Environment(\.dismiss) private var dismiss

    private let store: CalendarStore
    private let occurrence: EventOccurrence
    private let onDismiss: (() -> Void)?

    public init(
        store: CalendarStore,
        occurrence: EventOccurrence,
        onDismiss: (() -> Void)? = nil
    ) {
        self.store = store
        self.occurrence = occurrence
        self.onDismiss = onDismiss
    }

    private var calendarItem: CalendarItem? {
        store.calendarItem(for: occurrence.calendarId)
    }

    private var calendarColor: Color {
        calendarItem?.color ?? store.color(forCalendarId: occurrence.calendarId)
    }

    private var calendarName: String {
        calendarItem?.name ?? "Calendar"
    }

    private var isEmbeddedHoliday: Bool {
        calendarItem?.isEmbedded == true
    }

    private var isSubscribedReadOnly: Bool {
        occurrence.isReadOnly || (calendarItem?.isSubscribed == true) || isEmbeddedHoliday
    }

    private var trimmedLocation: String {
        occurrence.location.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedNotes: String {
        occurrence.notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedURL: String {
        occurrence.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Event links come from outside files, so only web, mail, phone and meeting schemes are clickable.
    nonisolated static func linkURL(from raw: String) -> URL? {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto", "tel", "msteams", "zoommtg"].contains(scheme) else {
            return nil
        }
        return url
    }

    private var spansMultipleDays: Bool {
        !store.calendar.isDate(occurrence.startDate, inSameDayAs: occurrence.endDate)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            Text(occurrence.title.isEmpty ? "Untitled Event" : occurrence.title)
                .font(.headline)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            scheduleSection

            if let rule = occurrence.event.recurrenceRule {
                detailRow(systemImage: "repeat") {
                    Text(rule.summaryText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !trimmedLocation.isEmpty {
                detailRow(systemImage: "mappin.and.ellipse") {
                    Text(trimmedLocation)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !trimmedURL.isEmpty {
                detailRow(systemImage: "link") {
                    if let url = Self.linkURL(from: trimmedURL) {
                        Link(destination: url) {
                            Text(url.absoluteString)
                                .font(.subheadline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    } else {
                        Text(trimmedURL)
                            .font(.subheadline)
                            .textSelection(.enabled)
                            .lineLimit(3)
                            .truncationMode(.middle)
                    }
                }
            }

            if !trimmedNotes.isEmpty {
                notesSection
            }

            Divider()

            footerSection
        }
        .padding(16)
        .frame(width: 310)
    }

    private var headerSection: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(calendarColor)
                .frame(width: 10, height: 10)

            Text(calendarName)
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if isSubscribedReadOnly {
                HStack(spacing: 4) {
                    Image(systemName: isEmbeddedHoliday ? "globe" : "lock.fill")
                        .font(.caption2)
                    Text(isEmbeddedHoliday ? "Built-in Holiday" : "Subscribed (Read-Only)")
                        .font(.caption2)
                        .fontWeight(.medium)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.35))
                )
            }
        }
    }

    private var scheduleSection: some View {
        detailRow(systemImage: "clock") {
            VStack(alignment: .leading, spacing: 2) {
                Text(BilingualDateFormatter.bilingualDayTitle(for: occurrence.startDate))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if spansMultipleDays {
                    Text("to \(BilingualDateFormatter.bilingualDayTitle(for: occurrence.endDate))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(
                    BilingualDateFormatter.timeRangeString(
                        start: occurrence.startDate,
                        end: occurrence.endDate,
                        isAllDay: occurrence.isAllDay
                    )
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "note.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Notes")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                Text(trimmedNotes)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: 110)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
            )
        }
    }

    private var footerSection: some View {
        HStack {
            if !occurrence.isReadOnly && !store.isReadOnly {
                Button(role: .destructive) {
                    store.pendingDeletion = .event(occurrence.event)
                    closePopover()
                } label: {
                    Label("Delete…", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .controlSize(.small)

                Spacer()

                Button {
                    store.editingEvent = occurrence.event
                    closePopover()
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                if occurrence.isReadOnly {
                    Label(
                        isEmbeddedHoliday ? "Read-only built-in holiday" : "Read-only subscribed event",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Close") {
                    closePopover()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func detailRow<Content: View>(
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .center)
                .padding(.top, 1)

            content()
        }
    }

    private func closePopover() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }
}

import SwiftUI

/// Sheet for subscribing to a remote read-only `https://` or `webcal://` iCalendar feed.
public struct SubscribeCalendarSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let store: CalendarStore

    @State private var urlString: String = ""
    @State private var customName: String = ""
    @State private var selectedHexColor: String = CalendarItem.colorPalette.first?.hex ?? "#0A84FF"
    @State private var refreshInterval: CalendarRefreshInterval = .hourly
    @State private var isSubscribing: Bool = false
    @State private var errorMessage: String?
    @State private var subscribeTask: Task<Void, Never>?

    public init(store: CalendarStore) {
        self.store = store
    }

    private var trimmedURL: String {
        urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubscribe: Bool {
        !isSubscribing && !trimmedURL.isEmpty
    }

    private var selectedColorName: String {
        CalendarItem.colorPalette.first(where: {
            $0.hex.caseInsensitiveCompare(selectedHexColor) == .orderedSame
        })?.name ?? "Custom"
    }

    public var body: some View {
        NavigationStack {
            Form {
                feedSection
                appearanceAndSyncSection

                if isSubscribing {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Downloading and parsing calendar feed…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }

                if let errorMessage, !errorMessage.isEmpty {
                    Section {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                                .padding(.top, 1)

                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Subscribe to Calendar")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        subscribeTask?.cancel()
                        subscribeTask = nil
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Subscribe") {
                        startSubscription()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubscribe)
                }
            }
        }
        .frame(minWidth: 440, idealWidth: 480, minHeight: 410, idealHeight: 460)
        .onDisappear {
            subscribeTask?.cancel()
            subscribeTask = nil
        }
    }

    private var feedSection: some View {
        Section {
            TextField(
                "Calendar URL",
                text: $urlString,
                prompt: Text("https://... or webcal://...")
            )
            .autocorrectionDisabled()
            .disabled(isSubscribing)
            .onChange(of: urlString) { _, _ in
                if errorMessage != nil {
                    errorMessage = nil
                }
            }

            TextField(
                "Name",
                text: $customName,
                prompt: Text("Optional (uses feed title if empty)")
            )
            .disabled(isSubscribing)

            DisclosureGroup("Where to find your Outlook 365 or Google Calendar URL") {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Corporate Outlook 365 (Published ICS)")
                            .font(.caption.weight(.semibold))
                        Text("Open outlook.office.com → Settings (⚙️) → Calendar → Shared calendars → Publish a calendar → choose 'Can view all details' → copy the ICS link.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Google Calendar (Secret iCal Address)")
                            .font(.caption.weight(.semibold))
                        Text("Open calendar.google.com → Settings → select your calendar → Integrate calendar → copy 'Secret address in iCal format'.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            }
            .font(.callout)
        } header: {
            Text("iCalendar Feed")
        } footer: {
            Text("Subscribed calendars are read-only and update automatically on the selected schedule. Leave Name blank to use the feed's X-WR-CALNAME.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var appearanceAndSyncSection: some View {
        Section("Appearance & Sync") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Color")
                    Spacer()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color(hex: selectedHexColor))
                            .frame(width: 10, height: 10)
                        Text(selectedColorName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                colorSwatchGrid
            }
            .padding(.vertical, 4)
            .disabled(isSubscribing)

            Picker("Auto-Refresh", selection: $refreshInterval) {
                ForEach(CalendarRefreshInterval.allCases) { interval in
                    Text(interval.displayName).tag(interval)
                }
            }
            .disabled(isSubscribing)
        }
    }

    private var colorSwatchGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 6)

        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(CalendarItem.colorPalette, id: \.hex) { swatch in
                let isSelected = selectedHexColor.caseInsensitiveCompare(swatch.hex) == .orderedSame
                Button {
                    selectedHexColor = swatch.hex
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color(hex: swatch.hex))
                            .frame(width: 26, height: 26)

                        if isSelected {
                            Circle()
                                .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2)
                                .frame(width: 22, height: 22)
                            Image(systemName: "checkmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(3)
                    .overlay(
                        Circle()
                            .strokeBorder(isSelected ? Color(hex: swatch.hex) : .clear, lineWidth: 2)
                    )
                }
                .buttonStyle(.plain)
                .help(swatch.name)
                .accessibilityLabel(swatch.name)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
    }

    private func startSubscription() {
        guard canSubscribe else { return }

        errorMessage = nil

        // Validate URL format synchronously before starting the network request.
        do {
            _ = try SubscriptionService.normalizedURL(from: trimmedURL)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        let nameToUse = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName: String? = nameToUse.isEmpty ? nil : nameToUse
        let targetURL = trimmedURL
        let colorHex = selectedHexColor
        let interval = refreshInterval

        isSubscribing = true
        subscribeTask?.cancel()
        subscribeTask = Task {
            do {
                try await store.subscribeToCalendar(
                    urlString: targetURL,
                    name: resolvedName,
                    hexColor: colorHex,
                    refreshInterval: interval
                )
                guard !Task.isCancelled else { return }
                isSubscribing = false
                subscribeTask = nil
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                isSubscribing = false
                subscribeTask = nil
                errorMessage = error.localizedDescription
            }
        }
    }
}

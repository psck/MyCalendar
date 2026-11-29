import SwiftUI

/// Sheet for adding or editing a remote read-only iCalendar subscription, including authentication,
/// proxy, certificate trust and a connection test.
public struct SubscribeCalendarSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    private let store: CalendarStore
    private let calendarToEdit: CalendarItem?

    @State private var calendarId: String
    @State private var urlString: String
    @State private var customName: String
    @State private var selectedHexColor: String
    @State private var refreshInterval: CalendarRefreshInterval
    @State private var connection: SubscriptionConnection
    @State private var secrets = SubscriptionSecrets()
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var testSummary: String?
    @State private var logLines: [LogEntry] = []
    @State private var certificateToReview: CertificateInfo?
    @State private var retryAfterTrust: Action = .test
    @State private var task: Task<Void, Never>?

    private enum Action { case test, subscribe }

    public init(store: CalendarStore, calendarToEdit: CalendarItem? = nil) {
        self.store = store
        self.calendarToEdit = calendarToEdit
        _calendarId = State(initialValue: calendarToEdit?.id ?? UUID().uuidString)
        _urlString = State(initialValue: calendarToEdit?.subscriptionURL ?? "")
        _customName = State(initialValue: calendarToEdit?.name ?? "")
        _selectedHexColor = State(
            initialValue: calendarToEdit?.hexColor ?? CalendarItem.colorPalette.first?.hex ?? "#0A84FF"
        )
        _refreshInterval = State(initialValue: calendarToEdit?.refreshInterval ?? .hourly)
        _connection = State(initialValue: calendarToEdit?.connection ?? SubscriptionConnection())
    }

    private var isEditing: Bool { calendarToEdit != nil }

    private var trimmedURL: String {
        urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        !isBusy && !trimmedURL.isEmpty
    }

    private var selectedColorName: String {
        CalendarItem.colorPalette.first(where: {
            $0.hex.caseInsensitiveCompare(selectedHexColor) == .orderedSame
        })?.name ?? "Custom"
    }

    public var body: some View {
        NavigationStack {
            Form {
                Group {
                    feedSection
                    appearanceAndSyncSection
                    authenticationSection
                    proxySection
                    securitySection
                }
                .disabled(isBusy)

                testSection
            }
            .formStyle(.grouped)
            .navigationTitle(isEditing ? "Edit Subscription" : "Subscribe to Calendar")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        task?.cancel()
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "Save" : "Subscribe") {
                        run(.subscribe)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
                }
            }
        }
        .frame(minWidth: 480, idealWidth: 520, minHeight: 520, idealHeight: 640)
        .onAppear {
            if isEditing {
                secrets = store.subscriptionSecrets(for: calendarId)
            }
        }
        .onDisappear {
            task?.cancel()
        }
        .alert(
            "Certificate Not Trusted",
            isPresented: Binding(
                get: { certificateToReview != nil },
                set: { if !$0 { certificateToReview = nil } }
            ),
            presenting: certificateToReview
        ) { certificate in
            Button("Trust This Certificate", role: .destructive) {
                connection.trustedCertificateSHA256.append(certificate.sha256)
                run(retryAfterTrust)
            }
            Button("Cancel", role: .cancel) {}
        } message: { certificate in
            Text(certificateDescription(certificate))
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
            .onChange(of: urlString) { _, _ in
                errorMessage = nil
                testSummary = nil
            }

            TextField(
                "Name",
                text: $customName,
                prompt: Text("Optional (uses feed title if empty)")
            )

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
            Text("Subscribed calendars are read-only and update automatically on the selected schedule.")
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

                ColorSwatchGrid(selection: $selectedHexColor)
            }
            .padding(.vertical, 4)

            Picker("Auto-Refresh", selection: $refreshInterval) {
                ForEach(CalendarRefreshInterval.allCases) { interval in
                    Text(interval.displayName).tag(interval)
                }
            }

            if let item = store.calendarItem(for: calendarId) {
                if let error = item.lastSyncError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if let synced = item.lastSyncedAt {
                    LabeledContent("Last Synced", value: synced.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
    }

    private var authenticationSection: some View {
        Section("Authentication") {
            Picker("Method", selection: Binding(
                get: { connection.auth },
                set: { newValue in
                    // A secret typed for one method must not be sent as another.
                    if newValue != connection.auth { secrets.auth = "" }
                    connection.auth = newValue
                }
            )) {
                ForEach(SubscriptionConnection.Auth.allCases, id: \.self) { auth in
                    Text(auth.displayName).tag(auth)
                }
            }

            switch connection.auth {
            case .none:
                EmptyView()
            case .password:
                TextField("Username", text: $connection.username)
                    .autocorrectionDisabled()
                SecureField("Password", text: $secrets.auth)
            case .bearer:
                SecureField("Token", text: $secrets.auth)
            case .header:
                TextField("Header Name", text: $connection.headerName, prompt: Text("e.g. X-API-Key"))
                    .autocorrectionDisabled()
                SecureField("Header Value", text: $secrets.auth)
            }
        }
    }

    private var proxySection: some View {
        Section("Proxy") {
            Picker("Proxy", selection: $connection.proxy) {
                ForEach(SubscriptionConnection.Proxy.allCases, id: \.self) { proxy in
                    Text(proxy.displayName).tag(proxy)
                }
            }

            if connection.proxy.isManual {
                TextField("Host", text: $connection.proxyHost, prompt: Text("proxy.example.com"))
                    .autocorrectionDisabled()
                TextField("Port", value: $connection.proxyPort, format: .number.grouping(.never))
            }

            if connection.proxy != .none {
                TextField("Proxy Username", text: $connection.proxyUsername, prompt: Text("Optional"))
                    .autocorrectionDisabled()
                SecureField("Proxy Password", text: $secrets.proxyPassword)
            }
        }
    }

    private var securitySection: some View {
        Section("Security") {
            Toggle("Allow insecure http", isOn: $connection.allowInsecureHTTP)
            if connection.allowInsecureHTTP {
                Label(
                    "http:// feeds and their credentials travel unencrypted and can be read or changed on the network.",
                    systemImage: "lock.open"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }

            ForEach(connection.trustedCertificateSHA256, id: \.self) { fingerprint in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Trusted certificate (SHA-256)")
                            .font(.caption.weight(.semibold))
                        Text(fingerprint)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("Remove") {
                        connection.trustedCertificateSHA256.removeAll { $0 == fingerprint }
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var testSection: some View {
        Section {
            HStack {
                Button("Test Connection") {
                    run(.test)
                }
                .disabled(!canSubmit)

                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                    Text("Connecting…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Show Logs") {
                    openWindow(id: AppWindowID.logs)
                }
            }

            if let testSummary {
                Label(testSummary, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if !logLines.isEmpty {
                Text(logLines.map(\.line).joined(separator: "\n"))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func certificateDescription(_ certificate: CertificateInfo) -> String {
        func day(_ date: Date?) -> String {
            date?.formatted(date: .abbreviated, time: .omitted) ?? "unknown"
        }
        return """
        \(certificate.reason)

        Server: \(certificate.host)
        Subject: \(certificate.subject)
        Issuer: \(certificate.issuer)
        Valid: \(day(certificate.notBefore)) – \(day(certificate.notAfter))
        SHA-256: \(certificate.sha256)

        Trust it only if you can confirm this fingerprint with the server's owner.
        """
    }

    private func run(_ action: Action) {
        guard canSubmit else { return }
        errorMessage = nil
        testSummary = nil
        logLines = []

        // Saving an edit needs no network; the refresh that follows reports its own result.
        if action == .subscribe, isEditing {
            do {
                try store.updateSubscription(
                    calendarId: calendarId, urlString: trimmedURL, name: customName, hexColor: selectedHexColor,
                    refreshInterval: refreshInterval, connection: connection, secrets: secrets
                )
                let store = store
                let id = calendarId
                Task { await store.refreshSubscription(calendarId: id) }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }

        isBusy = true
        task = Task {
            do {
                switch action {
                case .test:
                    let result = try await store.testSubscription(
                        calendarId: calendarId, urlString: trimmedURL, connection: connection, secrets: secrets
                    )
                    let status = result.statusCode.map { "HTTP \($0) · " } ?? ""
                    let size = result.byteCount.formatted(.byteCount(style: .file))
                    testSummary = "\(status)\(size) · \(result.calendar.events.count) events"
                case .subscribe:
                    try await store.subscribeToCalendar(
                        urlString: trimmedURL, name: customName, hexColor: selectedHexColor,
                        refreshInterval: refreshInterval, connection: connection, secrets: secrets,
                        calendarId: calendarId
                    )
                    dismiss()
                }
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                logLines = Array(await AppLog.shared.entries().filter { $0.calendarId == calendarId }.suffix(8))
                if case SubscriptionError.untrustedCertificate(let certificate) = error {
                    retryAfterTrust = action
                    certificateToReview = certificate
                }
            }
            isBusy = false
        }
    }
}

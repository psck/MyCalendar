import AppKit
import SwiftUI

/// Auxiliary window showing the in-app log for debugging imports and subscriptions.
struct LogsView: View {
    let store: CalendarStore

    @State private var entries: [LogEntry] = []
    @State private var folderError: String?
    @State private var minimumLevel = LogLevel.debug
    @State private var calendarId: String?
    @State private var query = ""

    private var visible: [LogEntry] {
        entries.filter { entry in
            entry.level >= minimumLevel
                && (calendarId == nil || entry.calendarId == calendarId)
                && (query.isEmpty || entry.line.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        let visible = visible

        VStack(spacing: 0) {
            HStack {
                Picker("Level", selection: $minimumLevel) {
                    ForEach(LogLevel.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .fixedSize()

                Picker("Calendar", selection: $calendarId) {
                    Text("All").tag(String?.none)
                    ForEach(store.subscribedCalendars) { Text($0.name).tag(String?.some($0.id)) }
                }
                .fixedSize()

                TextField("Search", text: $query)
                    .textFieldStyle(.roundedBorder)

                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(visible.map(\.line).joined(separator: "\n"), forType: .string)
                }
                .disabled(visible.isEmpty)

                Button("Reveal in Finder") {
                    Task {
                        let folder = await AppLog.shared.folder
                        NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent(AppLog.fileName)])
                    }
                }

                Button("Clear") {
                    Task {
                        await AppLog.shared.clear()
                        entries = []
                    }
                }
            }
            .padding(10)

            if let folderError {
                Label(folderError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(visible) { entry in
                        Text(entry.line)
                            .font(.caption.monospaced())
                            .foregroundStyle(color(for: entry.level))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
            }
            .defaultScrollAnchor(.bottom)
        }
        .frame(minWidth: 700, minHeight: 320)
        .task {
            while !Task.isCancelled {
                let latest = await AppLog.shared.entries()
                if latest.last?.id != entries.last?.id { entries = latest }
                folderError = await AppLog.shared.folderError
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .primary
        case .warning: return .orange
        case .error: return .red
        }
    }
}

import SwiftUI

struct ScheduleView: View {
    @EnvironmentObject private var manager: LaunchAgentManager

    @State private var editingConfig = ScheduleConfig()
    @State private var saveError: String?
    @State private var showDeleteConfirm = false
    @State private var saveSuccess = false

    private let weekdayNames = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]

    var body: some View {
        Form {
            // Status-Banner
            Section {
                HStack(spacing: 10) {
                    Image(systemName: manager.isLoaded ? "checkmark.circle.fill" : "clock.badge.xmark")
                        .foregroundStyle(manager.isLoaded ? .green : .secondary)
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(manager.isLoaded ? "Zeitplan aktiv" : "Kein aktiver Zeitplan")
                            .fontWeight(.semibold)
                        if manager.isLoaded {
                            Text(manager.nextRunDescription)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if manager.isLoaded {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label("Zeitplan löschen", systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 4)
            }

            // Zeitplan-Typ
            Section("Zeitplan-Typ") {
                Picker("Typ", selection: $editingConfig.type) {
                    ForEach(ScheduleType.allCases, id: \.self) { type in
                        Text(type.rawValue).tag(type)
                    }
                }
                .pickerStyle(.segmented)
            }

            // Zeitplan-Details je nach Typ
            Section("Zeitplan") {
                switch editingConfig.type {
                case .daily:
                    TimeRow(label: "Uhrzeit", hour: $editingConfig.hour, minute: $editingConfig.minute)

                case .weekly:
                    Picker("Wochentag", selection: $editingConfig.weekday) {
                        ForEach(1...7, id: \.self) { idx in
                            Text(weekdayNames[idx - 1]).tag(idx)
                        }
                    }
                    TimeRow(label: "Uhrzeit", hour: $editingConfig.hour, minute: $editingConfig.minute)

                case .interval:
                    HStack {
                        Text("Alle")
                        Spacer()
                        Stepper("\(editingConfig.intervalHours) Stunde(n)",
                                value: $editingConfig.intervalHours,
                                in: 1...168)
                            .fixedSize()
                    }
                }
            }

            // Script-Pfad
            Section("Script-Pfad") {
                VStack(alignment: .leading, spacing: 4) {
                    Text(editingConfig.scriptPath)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    HStack {
                        Button("Standardpfad wiederherstellen") {
                            editingConfig.scriptPath = ScheduleConfig.defaultScriptPath
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.blue)
                        Spacer()
                        Button("Auswählen…") {
                            chooseScript()
                        }
                        .font(.caption)
                    }
                }
            }

            // Speichern
            Section {
                HStack {
                    if let err = saveError {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                    if saveSuccess {
                        Label("Zeitplan gespeichert.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                            .transition(.opacity)
                    }
                    Spacer()
                    Button("Zeitplan speichern") {
                        persistSchedule()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Zeitplan")
        .padding()
        .onAppear {
            if let existing = manager.currentSchedule {
                editingConfig = existing
            }
        }
        .confirmationDialog("Zeitplan wirklich löschen?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                manager.delete()
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Der automatische Backup-Zeitplan wird deaktiviert und der LaunchAgent entfernt.")
        }
    }

    private func persistSchedule() {
        do {
            try manager.installScript()
            try manager.save(config: editingConfig)
            saveError = nil
            withAnimation { saveSuccess = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                withAnimation { saveSuccess = false }
            }
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func chooseScript() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "AppleScript auswählen"
        if panel.runModal() == .OK, let url = panel.url {
            editingConfig.scriptPath = url.path
        }
    }
}

// MARK: - Hilfselement: Stunden/Minuten-Auswahl
private struct TimeRow: View {
    let label: String
    @Binding var hour: Int
    @Binding var minute: Int

    private var timeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(from: DateComponents(hour: hour, minute: minute)) ?? Date()
            },
            set: { newDate in
                let components = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                hour = components.hour ?? 0
                minute = components.minute ?? 0
            }
        )
    }

    var body: some View {
        DatePicker(label, selection: timeBinding, displayedComponents: .hourAndMinute)
    }
}

#Preview {
    ScheduleView()
        .environmentObject(LaunchAgentManager())
        .frame(width: 600)
}

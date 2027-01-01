import SwiftUI
import AppKit

struct BackupsView: View {
    @EnvironmentObject private var config: BackupConfig
    @ObservedObject var runner: BackupRunner
    @StateObject private var library = BackupLibrary()
    @State private var expanded: Set<String> = []
    @State private var pendingDelete: BackupSet?
    @State private var pendingExportDelete: BackupSet?

    /// Während eines Laufs (auch eines geplanten) wird am Ziel nichts gelöscht.
    private var backupRunning: Bool {
        if case .running = runner.state { return true }
        guard let status = BackupStatus.load(), status.zustand == "laeuft",
              let start = ISO8601DateFormatter().date(from: status.beginn) else { return false }
        return Date().timeIntervalSince(start) < 12 * 3600
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(summary).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if library.isLoading { ProgressView().controlSize(.small) }
                Button { library.load(config.backupPath) } label: {
                    Label("Aktualisieren", systemImage: "arrow.clockwise")
                }
                .disabled(library.isLoading)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            Divider()

            if library.sets.isEmpty {
                ContentUnavailableView(
                    library.isLoading ? "Lese Backups…" : "Keine Backups gefunden",
                    systemImage: "externaldrive",
                    description: Text(library.error ?? config.backupPath))
            } else {
                List(library.sets) { set in
                    DisclosureGroup(isExpanded: Binding(
                        get: { expanded.contains(set.id) },
                        set: { if $0 { expanded.insert(set.id) } else { expanded.remove(set.id) } })) {
                        details(set)
                    } label: {
                        row(set)
                    }
                }
            }
        }
        .navigationTitle("Backups")
        .onAppear { library.load(config.backupPath) }
        .confirmationDialog(
            "Stand vom \(pendingDelete?.date ?? "") löschen?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible, presenting: pendingDelete) { set in
            Button("Löschen", role: .destructive) { library.delete(set, path: config.backupPath) }
            Button("Abbrechen", role: .cancel) {}
        } message: { set in
            Text("\(set.databases.count) Datenbank(en), \(bytes(set.size)). Das lässt sich in DTBackup nicht rückgängig machen.")
        }
        .confirmationDialog(
            "Dateiexport vom \(pendingExportDelete?.date ?? "") löschen?",
            isPresented: Binding(get: { pendingExportDelete != nil }, set: { if !$0 { pendingExportDelete = nil } }),
            titleVisibility: .visible, presenting: pendingExportDelete) { set in
            Button("Export löschen", role: .destructive) { library.deleteExports(set, path: config.backupPath) }
            Button("Abbrechen", role: .cancel) {}
        } message: { set in
            Text("\(set.exports.count) Export-Archiv(e) werden gelöscht. Die Datenbank-Archive bleiben erhalten.")
        }
        .alert("Das hat nicht geklappt", isPresented: Binding(
            get: { library.actionError != nil }, set: { if !$0 { library.actionError = nil } })) {
            Button("OK") {}
        } message: {
            Text(library.actionError ?? "")
        }
    }

    private var summary: String {
        guard !library.sets.isEmpty else { return "" }
        return "\(library.sets.count) Stände · \(bytes(library.sets.map(\.size).reduce(0, +)))"
    }

    private func row(_ set: BackupSet) -> some View {
        let state = state(of: set)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(set.date).fontWeight(.semibold).monospacedDigit()
                Label(state.text, systemImage: state.symbol)
                    .font(.caption)
                    .foregroundStyle(state.color)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(set.databases.count) Datenbank(en) · \(bytes(set.size))")
                Text([set.exports.isEmpty ? "ohne Dateiexport" : "mit Dateiexport",
                      set.settings ? "mit Einstellungen" : "ohne Einstellungen"].joined(separator: " · "))
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            Button { library.toggleLock(set, path: config.backupPath) } label: {
                Image(systemName: set.locked ? "lock.fill" : "lock.open")
                    .foregroundStyle(set.locked ? Color.orange : .secondary)
            }
            .help(set.locked ? "Gesperrt: wird nicht automatisch gelöscht" : "Stand behalten (sperren)")
            Menu {
                Button("Im Finder zeigen") { NSWorkspace.shared.open(set.folder) }
                Divider()
                Button("Dateiexport löschen…") { pendingExportDelete = set }
                    .disabled(set.exports.isEmpty || set.locked || backupRunning)
                Button("Stand löschen…", role: .destructive) { pendingDelete = set }
                    .disabled(set.locked || backupRunning)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }

    private func details(_ set: BackupSet) -> some View {
        ForEach(set.databases) { database in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(database.name)
                    if database.check == "fehler" {
                        Label("Prüffehler", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    } else if database.check == "übersprungen" {
                        Label("übersprungen", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    Spacer()
                    Text(bytes(database.size)).foregroundStyle(.secondary).monospacedDigit()
                }
                Text(describe(database)).foregroundStyle(.secondary)
            }
            .font(.caption)
            .padding(.vertical, 2)
        }
    }

    private func describe(_ database: BackupSet.Database) -> String {
        var parts = [database.archive != nil ? "Datenbank" : "ohne Datenbank-Archiv"]
        if database.export != nil { parts.append("Dateiexport") }
        if let files = database.files { parts.append("\(files) Dateien") }
        if let records = database.records {
            parts.append("\(records) Einträge, davon \(database.withTags ?? 0) mit Tags, "
                + "\(database.withComment ?? 0) mit Kommentar, \(database.withFields ?? 0) mit eigenen Metadaten")
        }
        return parts.joined(separator: " · ")
    }

    private func state(of set: BackupSet) -> (text: String, symbol: String, color: Color) {
        if set.errors > 0 { return ("mit Fehlern", "exclamationmark.triangle.fill", .orange) }
        switch set.complete {
        case .some(true):  return set.verified
            ? ("vollständig und geprüft", "checkmark.seal.fill", .green)
            : ("vollständig", "checkmark.circle.fill", .green)
        case .some(false): return ("Teilsicherung", "circle.lefthalf.filled", .secondary)
        case .none:
            // Ältere Stände ohne Inhaltsverzeichnis: Es zählt, was an Archiven da ist
            let archives = set.databases.filter { $0.archive != nil && $0.size > 0 }.count
            return archives > 0
                ? ("gesichert", "checkmark.circle.fill", .green)
                : ("ohne Datenbank-Archiv", "exclamationmark.triangle.fill", .orange)
        }
    }

    private func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

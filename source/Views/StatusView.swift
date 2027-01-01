import SwiftUI
import Combine
import AppKit

struct StatusView: View {
    @EnvironmentObject private var config: BackupConfig
    @EnvironmentObject private var launchAgentManager: LaunchAgentManager
    @ObservedObject var runner: BackupRunner
    @StateObject private var volumes = VolumeMonitor()
    @State private var status = BackupStatus.load()

    /// Wird alle 2 Sekunden gefeuert, um automatische Backups zu erkennen
    private let autoCheckTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    @State private var externalRunning: Bool = false
    @State private var externalPhase: String = ""
    @State private var forceExportThisRun: Bool = false
    @State private var exportOnlyThisRun: Bool = false

    @State private var availableDatabases: [DatabaseEntry] = []
    @State private var selectedDatabasePaths: Set<String> = []
    @State private var isLoadingDatabases: Bool = false
    @State private var databaseListDiagnostic: String?

    private let logURL = BackupRunner.logURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {

                // --- Volume-Status ---
                GroupBox("Volumes") {
                    HStack(spacing: 16) {
                        VolumeIndicator(label: "Backup-Volume", path: config.backupPath, monitor: volumes)
                        Divider()
                        VolumeIndicator(label: "Temp-Volume", path: config.tempPath, monitor: volumes)
                    }
                    .padding(.vertical, 4)
                }

                // --- Zeitplan-Status ---
                GroupBox("Zeitplan") {
                    HStack {
                        Image(systemName: launchAgentManager.isLoaded
                              ? "checkmark.circle.fill" : "clock.badge.xmark")
                            .foregroundStyle(launchAgentManager.isLoaded ? .green : .secondary)
                        Text(launchAgentManager.isLoaded
                             ? launchAgentManager.nextRunDescription
                             : "Kein Zeitplan konfiguriert")
                            .foregroundStyle(launchAgentManager.isLoaded ? .primary : .secondary)
                        Spacer()
                        Button("Aktualisieren") { launchAgentManager.refresh() }
                            .buttonStyle(.plain)
                            .foregroundStyle(.blue)
                            .font(.caption)
                    }
                    .padding(.vertical, 4)
                }

                // --- Letzter Backup (nur im Ruhezustand anzeigen) ---
                if isResting, !externalRunning {
                    GroupBox("Letzter Backup") {
                        HStack {
                            Image(systemName: statusSymbol).foregroundStyle(statusColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(status?.summary ?? "Noch kein Ergebnis vorhanden.")
                                if let status {
                                    Text(status.lastSuccessText).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                        if status?.zustand == "fehler" {
                            ErrorList()
                        }
                        if let date = status?.resumableDate {
                            HStack {
                                Button {
                                    resumeBackup(date)
                                } label: {
                                    Label("Fortsetzen – nur Fehlendes nachholen", systemImage: "arrow.clockwise")
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(!volumesMounted)
                                Text("Was vom Stand \(date) schon gesichert ist, bleibt und wird nicht neu erstellt.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                        }
                    }
                }

                // --- Automatisches Backup (nur sichtbar wenn vom LaunchAgent gestartet) ---
                if case .idle = runner.state, externalRunning {
                    GroupBox("Automatisches Backup") {
                        BackupProgressContent(phase: externalPhase, onCancel: nil)
                            .padding(.vertical, 4)
                    }
                }

                // --- Manueller Backup ---
                GroupBox("Manueller Backup") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            switch runner.state {
                            case .idle:
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Button {
                                            startBackup()
                                        } label: {
                                            Label("Backup jetzt starten", systemImage: "play.fill")
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(!volumesMounted || !canStartWithCurrentSelection)

                                        if !volumesMounted {
                                            Label("Volumes nicht verfügbar", systemImage: "externaldrive.badge.xmark")
                                                .foregroundStyle(.orange)
                                                .font(.caption)
                                        } else if !canStartWithCurrentSelection {
                                            Label("Keine Datenbank ausgewählt", systemImage: "exclamationmark.triangle")
                                                .foregroundStyle(.orange)
                                                .font(.caption)
                                        }
                                    }

                                    Toggle("Ordnerstruktur-Export für diesen Backup", isOn: $forceExportThisRun)
                                        .toggleStyle(.checkbox)
                                        .font(.caption)
                                        .disabled(exportOnlyThisRun)

                                    Toggle("Nur Ordnerstruktur-Export (Datenbanken nicht archivieren)", isOn: $exportOnlyThisRun)
                                        .toggleStyle(.checkbox)
                                        .font(.caption)

                                    DatabaseSelectionView(
                                        availableDatabases: availableDatabases,
                                        selectedDatabasePaths: $selectedDatabasePaths,
                                        isLoading: isLoadingDatabases,
                                        diagnostic: databaseListDiagnostic,
                                        onRefresh: { refreshDatabaseList() }
                                    )
                                }
                                .task { refreshDatabaseList() }

                            case .running:
                                BackupProgressContent(
                                    phase: runner.currentPhase,
                                    progress: runner.progress,
                                    completed: runner.completedDatabases,
                                    total: runner.totalDatabases,
                                    currentDatabaseName: runner.currentDatabaseName,
                                    currentDatabaseStage: runner.currentDatabaseStage,
                                    currentDatabaseProgress: runner.currentDatabaseProgress,
                                    currentExportName: runner.currentExportName,
                                    currentExportStage: runner.currentExportStage,
                                    currentExportProgress: runner.currentExportProgress,
                                    isExporting: runner.isExporting,
                                    completedEntries: runner.completedEntries,
                                    databaseOrder: runner.databaseOrder,
                                    databaseWeightsKB: runner.databaseWeightsKB,
                                    databaseProgressByName: runner.databaseProgressByName,
                                    isMovingToDestination: runner.isMovingToDestination,
                                    moveToDestinationTotal: runner.moveToDestinationTotal,
                                    moveToDestinationDone: runner.moveToDestinationDone,
                                    onCancel: { runner.cancel(tempPath: config.tempPath) }
                                )

                            case .finished(let code):
                                if runner.criticalErrors > 0 {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.red)
                                        .font(.title3)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Backup mit \(runner.criticalErrors) Fehler(n)")
                                            .fontWeight(.semibold)
                                            .foregroundStyle(.red)
                                        Text("Die Sicherung ist unvollständig. Ursachen siehe unten.")
                                            .font(.caption)
                                            .foregroundStyle(.red)
                                    }
                                } else if code == 0 && !runner.isGenuineSuccess {
                                    // Exit-Code 0 allein beweist nichts: Das Skript kann sofort ohne echte
                                    // Sicherung beendet worden sein (z.B. Volume nicht gemountet, oder eine
                                    // Datenbank-Auswahl, die auf keine Datenbank passte). Nur wenn tatsächlich
                                    // etwas archiviert wurde, gilt das Backup als erfolgreich.
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.red)
                                        .font(.title3)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Kein Backup durchgeführt!")
                                            .fontWeight(.semibold)
                                            .foregroundStyle(.red)
                                        Text(runner.exportOnlyMode
                                             ? "Es wurde nichts exportiert (0 Ordnerstrukturen exportiert). Bitte Protokoll prüfen."
                                             : "Es wurde nichts gesichert (0 Datenbanken archiviert). Bitte Protokoll prüfen.")
                                            .font(.caption)
                                            .foregroundStyle(.red)
                                    }
                                } else {
                                    Image(systemName: code == 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundStyle(code == 0 ? .green : .red)
                                    Text(code == 0
                                         ? "Backup erfolgreich abgeschlossen."
                                         : "Backup beendet mit Fehlercode \(code).")
                                }
                                Spacer()
                                Button("Neu starten") { runner.reset() }
                                    .buttonStyle(.bordered)

                            case .failed(let msg):
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                                Text(msg)
                                Spacer()
                                Button("Zurücksetzen") { runner.reset() }
                                    .buttonStyle(.bordered)
                            }
                        }

                        switch runner.state {
                        case .finished where runner.criticalErrors > 0, .failed:
                            ErrorList()
                        default:
                            EmptyView()
                        }

                        if !runner.lastOutput.isEmpty {
                            Divider()
                            ScrollView {
                                Text(runner.lastOutput)
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 120)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding()
        }
        .navigationTitle("Status")
        .onReceive(autoCheckTimer) { _ in
            // Nur prüfen wenn kein manuelles Backup läuft
            status = BackupStatus.load()
            if case .idle = runner.state { checkExternalBackup() }
        }
    }

    // MARK: - Hilfsmethoden

    private var volumesMounted: Bool {
        VolumeMonitor.isAvailable(config.backupPath) && VolumeMonitor.isAvailable(config.tempPath)
    }

    /// Kein eigener Lauf aktiv – auch direkt nach einem Fehlschlag.
    private var isResting: Bool {
        if case .running = runner.state { return false }
        return true
    }

    private var statusSymbol: String {
        switch status?.zustand {
        case "ok":      return "checkmark.circle.fill"
        case "warnung": return "exclamationmark.triangle.fill"
        case "fehler":  return "xmark.circle.fill"
        default:        return "calendar.badge.clock"
        }
    }

    private var statusColor: Color {
        switch status?.zustand {
        case "ok":      return .green
        case "warnung": return .orange
        case "fehler":  return .red
        default:        return .secondary
        }
    }

    /// Ob mindestens eine Datenbank gesichert würde. Ist die Liste (noch) nicht geladen,
    /// wird nicht blockiert – dann sichert das AppleScript ohne Filter wie gewohnt alles.
    private var canStartWithCurrentSelection: Bool {
        availableDatabases.isEmpty || !selectedDatabasePaths.isEmpty
    }

    /// `nil` = kein Filter (alle Datenbanken sichern). Wird nur gesetzt, wenn die Liste
    /// tatsächlich geladen ist und der Nutzer etwas abgewählt hat – so verhindert ein
    /// fehlgeschlagener mdfind-Abruf nie versehentlich ein leeres/eingeschränktes Backup.
    /// Gefiltert wird über den eindeutigen Datenbank-Pfad, nicht den Namen – der in DEVONthink
    /// angezeigte Name kann vom Dateinamen abweichen (z.B. nach einer Umbenennung).
    private var databaseFilterForStart: Set<String>? {
        guard !availableDatabases.isEmpty, selectedDatabasePaths.count < availableDatabases.count else { return nil }
        return selectedDatabasePaths
    }

    private func resumeBackup(_ date: String) {
        try? launchAgentManager.installScript()
        UserDefaults(suiteName: BackupConfig.domain)?.synchronize()
        runner.reset()
        runner.start(scriptPath: ScheduleConfig.defaultScriptPath, resume: date)
    }

    private func startBackup() {
        try? launchAgentManager.installScript()
        UserDefaults(suiteName: BackupConfig.domain)?.synchronize()
        let scriptPath = launchAgentManager.currentSchedule?.scriptPath ?? ScheduleConfig.defaultScriptPath
        let filter = databaseFilterForStart
        if let filter {
            DatabaseLister.debugLog("startBackup(): Filter mit \(filter.count) Pfad(en) gesetzt: \(filter.sorted())")
        } else {
            DatabaseLister.debugLog("startBackup(): kein Filter (nil) – availableDatabases=\(availableDatabases.count), selected=\(selectedDatabasePaths.count).")
        }
        runner.start(scriptPath: scriptPath, forceExport: forceExportThisRun, exportOnly: exportOnlyThisRun, selectedDatabases: filter)
        forceExportThisRun = false
        exportOnlyThisRun = false
    }

    /// Ermittelt die aktuell in DEVONthink offenen Datenbanken neu (im Hintergrund, über das
    /// Backup-Skript selbst – siehe DatabaseLister) und aktualisiert die Auswahl: neu gefundene
    /// Datenbanken werden standardmäßig ausgewählt, entfernte automatisch aus der Auswahl
    /// genommen. Bestehende Auswahl bleibt sonst erhalten. Kann bis zu ~60s dauern, falls
    /// DEVONthink dafür erst gestartet werden muss.
    private func refreshDatabaseList() {
        isLoadingDatabases = true
        databaseListDiagnostic = nil
        DatabaseLister.debugLog("StatusView.refreshDatabaseList() gestartet.")
        try? launchAgentManager.installScript()
        let scriptPath = launchAgentManager.currentSchedule?.scriptPath ?? ScheduleConfig.defaultScriptPath
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                DatabaseLister.findDatabases(scriptPath: scriptPath)
            }.value

            DatabaseLister.debugLog("StatusView: Ergebnis von findDatabases() erhalten (\(result.entries.count) Eintrag/Einträge), aktualisiere UI…")

            await MainActor.run {
                let previouslyKnownPaths = Set(availableDatabases.map(\.path))
                availableDatabases = result.entries
                databaseListDiagnostic = result.diagnostic
                let currentPaths = Set(result.entries.map(\.path))
                if previouslyKnownPaths.isEmpty {
                    selectedDatabasePaths = currentPaths
                } else {
                    selectedDatabasePaths.formIntersection(currentPaths)
                    selectedDatabasePaths.formUnion(currentPaths.subtracting(previouslyKnownPaths))
                }
                isLoadingDatabases = false
                DatabaseLister.debugLog("StatusView: UI aktualisiert, isLoadingDatabases=false, availableDatabases=\(availableDatabases.count).")
            }
        }
    }

    /// Erkennt automatische Backups (per LaunchAgent gestartet) anhand der Log-Datei.
    private func checkExternalBackup() {
        // Schnellcheck: Log-Datei muss kürzlich verändert worden sein
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
              let modDate = attrs[.modificationDate] as? Date,
              Date().timeIntervalSince(modDate) < 120 else {
            externalRunning = false
            return
        }

        // Letzten 4 KB der Log-Datei lesen (reicht für relevante Einträge)
        guard let handle = try? FileHandle(forReadingFrom: logURL) else {
            externalRunning = false
            return
        }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        let readFrom = fileSize > 4096 ? fileSize - 4096 : 0
        try? handle.seek(toOffset: readFrom)
        let data = handle.readDataToEndOfFile()

        guard let text = String(data: data, encoding: .utf8) else {
            externalRunning = false
            return
        }

        let lines = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        // Letztes "gestartet" vs. letztes "abgeschlossen" vergleichen
        var lastStartedIdx = -1
        var lastFinishedIdx = -1
        for (i, line) in lines.enumerated() {
            if line.contains("=== Backup gestartet ===") { lastStartedIdx = i }
            if line.contains("=== Backup abgeschlossen ===")
                || line.contains("=== Backup fehlgeschlagen ===")
                || line.contains("=== Backup abgebrochen ===") { lastFinishedIdx = i }
        }

        externalRunning = lastStartedIdx > lastFinishedIdx

        if externalRunning, let lastLine = lines.last {
            externalPhase = BackupRunner.formatPhase(from: lastLine)
        }
    }
}

/// Was beim letzten Lauf schiefging, im Wortlaut des Protokolls.
private struct ErrorList: View {
    private let errors = BackupStatus.lastErrors()

    var body: some View {
        if !errors.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                        Text("• " + error).textSelection(.enabled)
                    }
                }
                .font(.caption)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 110)
        }
    }
}

// MARK: - Wiederverwendbare Fortschrittsanzeige

private struct BackupProgressContent: View {
    let phase: String
    var progress: Double = -1.0   // -1 = unbekannt (unbestimmt), sonst 0.0–1.0, nach DB-Größe gewichtet
    var completed: Int = 0
    var total: Int = 0

    var currentDatabaseName: String = ""
    var currentDatabaseStage: String = ""
    var currentDatabaseProgress: Double = 0

    var currentExportName: String = ""
    var currentExportStage: String = ""
    var currentExportProgress: Double = 0
    var isExporting: Bool = false

    var completedEntries: [BackupCompletedEntry] = []

    /// Reihenfolge, Gewichte und Fortschritt je Datenbank – Grundlage der Einfärbung.
    var databaseOrder: [String] = []
    var databaseWeightsKB: [String: Int64] = [:]
    var databaseProgressByName: [String: Double] = [:]

    var isMovingToDestination: Bool = false
    var moveToDestinationTotal: Int = 0
    var moveToDestinationDone: Int = 0

    let onCancel: (() -> Void)?

    /// Segmente für den Gesamtbalken: ein farbiges Segment je Datenbank, Breite nach Größe.
    private var segments: [DatabaseSegment] {
        let totalWeight = databaseWeightsKB.values.reduce(0, +)
        guard totalWeight > 0 else { return [] }
        return databaseOrder.enumerated().map { index, name in
            let weight = databaseWeightsKB[name] ?? 0
            return DatabaseSegment(
                name: name,
                weightFraction: Double(weight) / Double(totalWeight),
                progress: databaseProgressByName[name] ?? 0,
                color: DatabaseColorPalette.color(forIndex: index)
            )
        }
    }

    private var currentDatabaseColor: Color {
        DatabaseColorPalette.color(for: currentDatabaseName, order: databaseOrder)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                // Spinner nur solange kein Datenbankzähler bekannt ist
                if total == 0 {
                    ProgressView().scaleEffect(0.75)
                }

                VStack(alignment: .leading, spacing: 2) {
                    if !phase.isEmpty {
                        Text(phase)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .animation(.easeInOut, value: phase)
                    }
                    if total > 0 {
                        Text("\(completed) von \(total) Datenbanken abgeschlossen")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if let cancel = onCancel {
                    Button("Abbrechen", action: cancel)
                        .buttonStyle(.bordered)
                }
            }

            // Gesamt-Fortschritt (nach DB-Größe gewichtet, pro Datenbank eingefärbt sobald bekannt)
            if total > 0 {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Gesamt")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if progress >= 0 {
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    if segments.isEmpty {
                        ProgressView(value: max(0, progress))
                    } else {
                        SegmentedProgressBar(segments: segments)
                    }
                }
                .animation(.easeInOut, value: progress)
            } else {
                // Unbestimmter Balken bis Gesamtzahl bekannt ist
                ProgressView()
                    .progressViewStyle(.linear)
            }

            // Aktuelle Datenbank – eingefärbt in ihrer festen Farbe (siehe Segmentbalken oben)
            if !currentDatabaseName.isEmpty {
                ProgressRow(
                    label: "Datenbank: \(currentDatabaseName)",
                    fraction: currentDatabaseProgress,
                    percentText: "\(Int((currentDatabaseProgress * 100).rounded()))%",
                    detail: currentDatabaseStage,
                    tint: currentDatabaseColor,
                    dotColor: currentDatabaseColor
                )
                .animation(.easeInOut, value: currentDatabaseProgress)
            }

            // Aktueller Ordnerstruktur-Export (nur während er läuft)
            if isExporting && !currentExportName.isEmpty {
                ProgressRow(
                    label: "Export: \(currentExportName)",
                    fraction: currentExportProgress,
                    percentText: "\(Int((currentExportProgress * 100).rounded()))%",
                    detail: currentExportStage,
                    tint: .orange
                )
                .animation(.easeInOut, value: currentExportProgress)
            }

            // Verschieben von Temp zum Zielordner (nur während dieser Phase)
            if isMovingToDestination && moveToDestinationTotal > 0 {
                ProgressRow(
                    label: "Verschiebe zum Ziel",
                    fraction: Double(moveToDestinationDone) / Double(moveToDestinationTotal),
                    percentText: "\(moveToDestinationDone) von \(moveToDestinationTotal)",
                    tint: .accentColor
                )
                .animation(.easeInOut, value: moveToDestinationDone)
            }

            // Verlauf abgeschlossener Datenbanken/Exporte
            if !completedEntries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Abgeschlossen (\(completedEntries.count))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(completedEntries) { entry in
                                Text(entry.text)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 90)
                }
            }
        }
    }
}

/// Einzelne Fortschrittszeile mit Bezeichnung, Prozentanzeige und optionalem Stufentext.
private struct ProgressRow: View {
    let label: String
    let fraction: Double
    let percentText: String?
    var detail: String = ""
    var tint: Color = .accentColor
    var dotColor: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                if let dotColor {
                    Circle().fill(dotColor).frame(width: 7, height: 7)
                }
                Text(label)
                    .font(.caption)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Spacer()
                if let percentText {
                    Text(percentText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            ProgressView(value: fraction)
                .tint(tint)
            if !detail.isEmpty {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Eingefärbter Gesamtbalken (ein Segment je Datenbank)

private struct DatabaseSegment: Identifiable {
    let name: String
    let weightFraction: Double  // Anteil an der Gesamtgröße, 0.0–1.0
    let progress: Double        // Archivier-Fortschritt dieser Datenbank, 0.0–1.0
    let color: Color
    var id: String { name }
}

/// Gesamtbalken als Aneinanderreihung farbiger Segmente – ein Segment je Datenbank,
/// Breite proportional zur Datenbankgröße, Füllstand nach ihrem eigenen Fortschritt.
private struct SegmentedProgressBar: View {
    let segments: [DatabaseSegment]

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(segments) { segment in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(segment.color.opacity(0.22))
                        GeometryReader { segGeo in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(segment.color)
                                .frame(width: segGeo.size.width * max(0, min(1, segment.progress)))
                        }
                    }
                    .frame(width: max(3, geo.size.width * segment.weightFraction))
                    .help(segment.name)
                }
            }
        }
        .frame(height: 10)
    }
}

/// Feste, kategoriale Farbzuordnung je Datenbank – validierte Palette (siehe dataviz-Skill),
/// als dynamische Light-/Dark-Mode-Farben. Reihenfolge ist fix und wird nicht neu sortiert,
/// damit eine Datenbank während des ganzen Laufs stets dieselbe Farbe behält.
private enum DatabaseColorPalette {
    private static let entries: [Color] = [
        Color(light: "#2a78d6", dark: "#3987e5"), // blau
        Color(light: "#1baf7a", dark: "#199e70"), // türkis
        Color(light: "#eda100", dark: "#c98500"), // gelb
        Color(light: "#008300", dark: "#008300"), // grün
        Color(light: "#4a3aa7", dark: "#9085e9"), // violett
        Color(light: "#e34948", dark: "#e66767"), // rot
        Color(light: "#e87ba4", dark: "#d55181"), // magenta
        Color(light: "#eb6834", dark: "#d95926"), // orange
    ]

    static func color(forIndex index: Int) -> Color {
        entries[((index % entries.count) + entries.count) % entries.count]
    }

    /// Farbe für eine Datenbank an ihrer Position in `order`. Ist sie (noch) nicht enthalten
    /// (z.B. bevor die Pre-Scan-Zeile geloggt wurde), dient ein stabiler Hash als Fallback.
    static func color(for name: String, order: [String]) -> Color {
        if let index = order.firstIndex(of: name) {
            return color(forIndex: index)
        }
        return color(forIndex: abs(name.hashValue))
    }
}

private extension Color {
    /// Dynamische Farbe aus Hex-Werten für Hell-/Dunkelmodus (macOS).
    init(light: String, dark: String) {
        self.init(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(Color(hex: isDark ? dark : light))
        }))
    }

    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var value: UInt64 = 0
        Scanner(string: s).scanHexInt64(&value)
        let r = Double((value & 0xFF0000) >> 16) / 255.0
        let g = Double((value & 0x00FF00) >> 8) / 255.0
        let b = Double(value & 0x0000FF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Datenbank-Auswahl für den manuellen Backup

private struct DatabaseSelectionView: View {
    let availableDatabases: [DatabaseEntry]
    @Binding var selectedDatabasePaths: Set<String>
    let isLoading: Bool
    var diagnostic: String? = nil
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Datenbanken (\(selectedDatabasePaths.count) von \(availableDatabases.count))")
                    .font(.caption)
                    .fontWeight(.medium)

                if isLoading {
                    ProgressView().scaleEffect(0.6).frame(width: 12, height: 12)
                }

                Spacer()

                Button("Alle") { selectedDatabasePaths = Set(availableDatabases.map(\.path)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.blue)
                    .font(.caption2)
                    .disabled(availableDatabases.isEmpty)

                Button("Keine") { selectedDatabasePaths.removeAll() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.blue)
                    .font(.caption2)
                    .disabled(availableDatabases.isEmpty)

                Button {
                    onRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
                .font(.caption2)
            }

            if availableDatabases.isEmpty {
                if isLoading {
                    Text("Suche Datenbanken…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if let diagnostic {
                    Text("Abfrage fehlgeschlagen: \(diagnostic)")
                        .font(.caption2)
                        .foregroundStyle(.red)
                } else {
                    Text("Keine Datenbanken gefunden – DEVONthink läuft? Aktualisieren mit ↻.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(availableDatabases) { entry in
                            Toggle(entry.name, isOn: Binding(
                                get: { selectedDatabasePaths.contains(entry.path) },
                                set: { isOn in
                                    if isOn { selectedDatabasePaths.insert(entry.path) }
                                    else { selectedDatabasePaths.remove(entry.path) }
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
            }
        }
    }
}

// MARK: - Volume-Anzeige

private struct VolumeIndicator: View {
    let label: String
    let path: String
    @ObservedObject var monitor: VolumeMonitor

    private var isMounted: Bool { VolumeMonitor.isAvailable(path) }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isMounted ? "externaldrive.fill" : "externaldrive.badge.xmark")
                .foregroundStyle(isMounted ? .green : .red)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.caption).fontWeight(.medium)
                Text(isMounted ? "Verfügbar" : "Nicht gemountet")
                    .font(.caption2)
                    .foregroundStyle(isMounted ? Color.secondary : .red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    StatusView(runner: BackupRunner())
        .environmentObject(BackupConfig())
        .environmentObject(LaunchAgentManager())
        .frame(width: 600)
}

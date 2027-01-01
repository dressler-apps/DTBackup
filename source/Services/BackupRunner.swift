import Foundation
import Combine

/// Ein abgeschlossener Schritt (Datenbank oder Export) für die Verlaufsliste.
struct BackupCompletedEntry: Identifiable {
    let id = UUID()
    let text: String
}

class BackupRunner: ObservableObject {
    enum State {
        case idle
        case running
        case finished(exitCode: Int32)
        case failed(String)
    }

    @Published var state: State = .idle
    @Published var lastOutput: String = ""
    @Published var currentPhase: String = ""
    /// Anzahl Datenbanken gesamt (für Textanzeige "N von M").
    @Published var totalDatabases: Int = 0
    /// Anzahl abgeschlossener Datenbanken.
    @Published var completedDatabases: Int = 0
    /// Anzahl kritischer Fehler (fehlende Dateien am Ziel).
    @Published var criticalErrors: Int = 0

    /// Name der aktuell verarbeiteten Datenbank (Verifizieren/Optimieren/Archivieren).
    @Published var currentDatabaseName: String = ""
    /// Lesbare Stufenbezeichnung innerhalb der aktuellen Datenbank.
    @Published var currentDatabaseStage: String = ""
    /// Grober Fortschritt 0.0–1.0 innerhalb der aktuellen Datenbank (Stufen-basiert, DEVONthink liefert keine feineren Werte).
    @Published var currentDatabaseProgress: Double = 0

    /// Name der Datenbank, deren Ordnerstruktur gerade exportiert wird.
    @Published var currentExportName: String = ""
    /// Lesbare Stufenbezeichnung innerhalb des aktuellen Exports.
    @Published var currentExportStage: String = ""
    /// Grober Fortschritt 0.0–1.0 innerhalb des aktuellen Exports.
    @Published var currentExportProgress: Double = 0
    /// Ob gerade ein Ordnerstruktur-Export läuft (steuert die Sichtbarkeit der Export-Anzeige).
    @Published var isExporting: Bool = false

    /// Verlauf bereits abgeschlossener Datenbanken/Exporte, in Reihenfolge des Auftretens.
    @Published var completedEntries: [BackupCompletedEntry] = []

    /// Anzahl tatsächlich erfolgreich archivierter Datenbanken ("Archiviert:"-Zeilen).
    /// Getrennt von `completedDatabases`, das auch übersprungene/fehlgeschlagene DBs mitzählt –
    /// nur dieser Wert belegt, dass wirklich etwas gesichert wurde.
    @Published var archivedCount: Int = 0

    /// Anzahl tatsächlich erstellter Ordnerstruktur-Exporte ("Export erstellt:"-Zeilen).
    /// Im Nur-Export-Modus (siehe `exportOnlyMode`) der einzige Beleg, dass wirklich etwas
    /// gesichert wurde, da dort keine Datenbank archiviert wird.
    @Published var exportedCount: Int = 0

    /// Ob dieser Lauf im "Nur Ordnerstruktur-Export"-Modus gestartet wurde (siehe `start()`).
    @Published var exportOnlyMode: Bool = false

    /// Datenbanknamen in der Reihenfolge ihres ersten Auftretens im Log (Pre-Scan-Phase).
    /// Bestimmt die stabile Farbzuordnung pro Datenbank in der Fortschrittsanzeige.
    @Published var databaseOrder: [String] = []
    /// Größe je Datenbank in KB, für die Segmentbreiten des Gesamtbalkens.
    @Published var databaseWeightsKB: [String: Int64] = [:]
    /// Archivier-Fortschritt 0.0–1.0 je Datenbank (unabhängig davon, welche gerade "aktuell" ist).
    @Published var databaseProgressByName: [String: Double] = [:]

    /// Ob gerade Dateien von Temp in den Zielordner verschoben werden (Phase 3b).
    @Published var isMovingToDestination: Bool = false
    /// Anzahl der insgesamt zu verschiebenden Dateien (Archiv- + Export-Zips).
    @Published var moveToDestinationTotal: Int = 0
    /// Anzahl bereits verschobener Dateien.
    @Published var moveToDestinationDone: Int = 0

    /// Fortschritt 0.0–1.0, gewichtet nach DB-Größe; -1.0 solange unbekannt.
    var progress: Double {
        if totalWeightKB > 0 {
            return min(1.0, Double(completedWeightKB) / Double(totalWeightKB))
        } else if totalDatabases > 0 {
            return min(1.0, Double(completedDatabases) / Double(totalDatabases))
        }
        return -1.0
    }

    /// Ob das Backup laut geloggten Fakten TATSÄCHLICH erfolgreich war – unabhängig vom reinen
    /// Exit-Code des AppleScripts. Ein Exit-Code 0 bedeutet nur, dass osascript sauber beendet
    /// wurde; er sagt nichts darüber aus, ob überhaupt etwas gesichert wurde (z.B. wenn ein
    /// Volume zu Beginn nicht gemountet war und das Skript sofort per "return" endet, oder wenn
    /// eine fehlerhafte Datenbank-Auswahl dazu führt, dass nichts zum Sichern übrig bleibt).
    var isGenuineSuccess: Bool {
        guard criticalErrors == 0, totalDatabases > 0 else { return false }
        return exportOnlyMode ? exportedCount > 0 : archivedCount > 0
    }

    // Gewichtete Fortschrittsdaten (intern)
    private var totalWeightKB: Int64 = 0
    private var completedWeightKB: Int64 = 0
    private var dbSizesKB: [String: Int64] = [:]

    private var process: Process?
    private var logReadOffset: UInt64 = 0
    private var logTimer: DispatchSourceTimer?
    private var isCancelling = false
    private var pendingCleanupTempDayFolder: String?

    static let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DTBackup/backup.log")

    /// - Parameter forceExport: Erzwingt den Ordnerstruktur-Export für diesen einen Lauf,
    ///   unabhängig von der in den Einstellungen konfigurierten exportInterval-Option.
    /// - Parameter exportOnly: Führt für die ausgewählten Datenbanken NUR den Ordnerstruktur-
    ///   Export durch (Verifizieren/Optimieren/Archivieren wird übersprungen). Impliziert
    ///   `forceExport`-Verhalten im AppleScript, unabhängig vom Zustand dieses Parameters.
    /// - Parameter selectedDatabases: Falls gesetzt, werden nur diese Datenbanken gesichert.
    ///   `nil` bedeutet kein Filter (alle gefundenen Datenbanken, Standardverhalten).
    func start(scriptPath: String, forceExport: Bool = false, exportOnly: Bool = false, selectedDatabases: Set<String>? = nil, resume: String? = nil) {
        guard case .idle = state else { return }

        state = .running
        lastOutput = ""
        currentPhase = "Backup wird gestartet…"
        totalDatabases = 0
        completedDatabases = 0
        criticalErrors = 0
        totalWeightKB = 0
        completedWeightKB = 0
        dbSizesKB = [:]
        currentDatabaseName = ""
        currentDatabaseStage = ""
        currentDatabaseProgress = 0
        currentExportName = ""
        currentExportStage = ""
        currentExportProgress = 0
        isExporting = false
        completedEntries = []
        archivedCount = 0
        exportedCount = 0
        exportOnlyMode = exportOnly
        databaseOrder = []
        databaseWeightsKB = [:]
        databaseProgressByName = [:]
        isMovingToDestination = false
        moveToDestinationTotal = 0
        moveToDestinationDone = 0

        logReadOffset = (try? FileManager.default
            .attributesOfItem(atPath: Self.logURL.path)[.size] as? UInt64) ?? 0
        startLogTailing()

        let task = Process()
        // Über caffeinate gestartet: verhindert, dass macOS externe Volumes (Backup-/Temp-Platte)
        // während eines langen Backup-Laufs in den Idle-Sleep schickt, was sie sonst vom Bus trennen kann.
        task.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        task.arguments = ["-i", "-m", "-s", "/usr/bin/osascript", scriptPath]

        // BackupRunner.start() wird ausschließlich für manuelle Läufe aufgerufen (geplante
        // Backups starten direkt über den LaunchAgent, ohne diese Klasse) – daher wird
        // DTBACKUP_MANUAL_RUN immer gesetzt. Das Skript nutzt das, um den Export bei einem
        // manuellen Lauf OHNE aktiviertes "Export erzwingen"-Häkchen bewusst zu überspringen,
        // statt auf das automatische Export-Intervall aus den Einstellungen zurückzufallen.
        var env = ProcessInfo.processInfo.environment
        env["DTBACKUP_MANUAL_RUN"] = "1"
        if forceExport { env["DTBACKUP_FORCE_EXPORT"] = "1" }
        if exportOnly { env["DTBACKUP_EXPORT_ONLY"] = "1" }
        if let resume {
            env["DTBACKUP_RESUME"] = resume
            env["DTBACKUP_FORCE_EXPORT"] = nil
        }
        if let selectedDatabases {
            let joined = selectedDatabases.sorted().joined(separator: "\n")
            env["DTBACKUP_SELECTED_DATABASES"] = joined
            DatabaseLister.debugLog("start(): DTBACKUP_SELECTED_DATABASES roh (Länge \(joined.utf8.count)) = \(joined.debugDescription)")
        }
        task.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError  = errPipe

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.lastOutput += text }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.lastOutput += text }
        }

        task.terminationHandler = { [weak self] t in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            self?.stopLogTailing()
            DispatchQueue.main.async {
                if case .running = self?.state {
                    self?.state = .finished(exitCode: t.terminationStatus)
                }
                self?.process = nil
            }
            // Bei einem manuellen Abbruch (cancel()) beendet sich der Prozess erst hier
            // tatsächlich (interrupt() wirkt asynchron) – die Temp-Aufräumung darf erst
            // jetzt starten, sonst würde noch aktiv Geschriebenes gelöscht/neu angelegt.
            if self?.isCancelling == true, let folder = self?.pendingCleanupTempDayFolder {
                self?.isCancelling = false
                self?.pendingCleanupTempDayFolder = nil
                self?.cleanUpTempDayFolder(folder)
            }
        }

        do {
            try task.run()
            process = task
        } catch {
            stopLogTailing()
            state = .failed(error.localizedDescription)
        }
    }

    /// - Parameter tempPath: Das konfigurierte Temp-Volume (z.B. `config.tempPath`). Wird
    ///   benötigt, um den Tagesordner dieses Laufs (`<tempPath>/devonthink-backup-<Datum>`)
    ///   nach dem Abbruch zu löschen – abgebrochene Läufe dürfen keine Reste hinterlassen.
    func cancel(tempPath: String) {
        isCancelling = true
        pendingCleanupTempDayFolder = "\(tempPath)/devonthink-backup-\(Self.todayDateString())"
        stopLogTailing()
        process?.interrupt()
        process = nil
        DatabaseLister.debugLog("=== Backup abgebrochen ===")
        BackupStatus.markCancelled()
        state = .idle
        currentPhase = ""
        totalDatabases = 0
        completedDatabases = 0
        criticalErrors = 0
        totalWeightKB = 0
        completedWeightKB = 0
        dbSizesKB = [:]
        currentDatabaseName = ""
        currentDatabaseStage = ""
        currentDatabaseProgress = 0
        currentExportName = ""
        currentExportStage = ""
        currentExportProgress = 0
        isExporting = false
        completedEntries = []
        archivedCount = 0
        exportedCount = 0
        databaseOrder = []
        databaseWeightsKB = [:]
        databaseProgressByName = [:]
        isMovingToDestination = false
        moveToDestinationTotal = 0
        moveToDestinationDone = 0
    }

    private static func todayDateString() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    /// Löscht den Temp-Tagesordner eines abgebrochenen Laufs, mit Retry (Datei kann kurz nach
    /// dem Abbruch noch durch DEVONthink/Spotlight gesperrt sein). Schlägt es endgültig fehl,
    /// wird das im Output-Protokoll sichtbar vermerkt statt es stillschweigend liegen zu lassen.
    private func cleanUpTempDayFolder(_ folderPath: String) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard FileManager.default.fileExists(atPath: folderPath) else { return }
            for attempt in 1...3 {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/bin/rm")
                task.arguments = ["-rf", folderPath]
                if (try? task.run()) != nil {
                    task.waitUntilExit()
                }
                if !FileManager.default.fileExists(atPath: folderPath) {
                    DispatchQueue.main.async {
                        self?.lastOutput += "\n✓ Temp-Ordner nach Abbruch entfernt: \(folderPath)\n"
                    }
                    return
                }
                if attempt < 3 { Thread.sleep(forTimeInterval: 2) }
            }
            DispatchQueue.main.async {
                self?.lastOutput += "\n⚠ Temp-Ordner konnte nach Abbruch nicht vollständig gelöscht werden: \(folderPath) – bitte manuell prüfen.\n"
            }
        }
    }

    func reset() {
        state = .idle
        lastOutput = ""
        currentPhase = ""
        totalDatabases = 0
        completedDatabases = 0
        criticalErrors = 0
        totalWeightKB = 0
        completedWeightKB = 0
        dbSizesKB = [:]
        currentDatabaseName = ""
        currentDatabaseStage = ""
        currentDatabaseProgress = 0
        currentExportName = ""
        currentExportStage = ""
        currentExportProgress = 0
        isExporting = false
        completedEntries = []
        archivedCount = 0
        exportedCount = 0
        databaseOrder = []
        databaseWeightsKB = [:]
        databaseProgressByName = [:]
        isMovingToDestination = false
        moveToDestinationTotal = 0
        moveToDestinationDone = 0
    }

    // MARK: - Log-Tailing

    private func startLogTailing() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in self?.readNewLogEntries() }
        timer.resume()
        logTimer = timer
    }

    private func stopLogTailing() {
        logTimer?.cancel()
        logTimer = nil
        readNewLogEntries()
    }

    private func readNewLogEntries() {
        guard let handle = try? FileHandle(forReadingFrom: Self.logURL) else { return }
        defer { try? handle.close() }
        try? handle.seek(toOffset: logReadOffset)
        let data = handle.readDataToEndOfFile()
        guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
        logReadOffset += UInt64(data.count)

        let lines = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard let lastLine = lines.last else { return }
        let phase = Self.formatPhase(from: lastLine)

        // Alle Werte in diesem Batch sammeln (Reihenfolge wichtig: Größen vor Archiviert)
        var newTotalDatabases = 0
        var newSizes: [String: Int64] = [:]   // in diesem Batch neu entdeckte Größen
        var newSizeOrder: [String] = []       // Reihenfolge des ersten Auftretens (für Farbzuordnung)
        var progressUpdates: [String: Double] = [:]  // Fortschritt je Datenbank in diesem Batch
        var completedNames: [String] = []     // Namen abgeschlossener DBs für Gewichtssuche
        var additionalCompleted = 0
        var additionalArchived = 0
        var additionalExported = 0
        var additionalCritical = 0
        var forceComplete = false
        var failureMessage: String? = nil

        // Feingranularer Fortschritt: nur der letzte Stand pro Batch ist relevant
        var dbUpdate: (name: String, stage: String, progress: Double)?
        var exportUpdate: (name: String, stage: String, progress: Double, active: Bool)?
        var newEntries: [BackupCompletedEntry] = []
        var moveTotalUpdate: Int?
        var additionalMoved = 0
        var moveFinished = false

        for line in lines {
            let msg = line.count > 21 ? String(line.dropFirst(21)) : line

            if msg.hasPrefix("Datenbanken gefunden:"),
               let n = msg.components(separatedBy: ":").last
                   .flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) {
                newTotalDatabases = n
            }

            // "DB-Größe: Name = 12345 KB" → Größen-Map aufbauen
            if msg.hasPrefix("DB-Größe:") {
                let rest = String(msg.dropFirst("DB-Größe:".count)).trimmingCharacters(in: .whitespaces)
                if let eqRange = rest.range(of: " = "),
                   let kbRange = rest.range(of: " KB", options: .backwards) {
                    let name    = String(rest[rest.startIndex..<eqRange.lowerBound])
                    let sizeStr = String(rest[eqRange.upperBound..<kbRange.lowerBound])
                    if let size = Int64(sizeStr) {
                        if newSizes[name] == nil { newSizeOrder.append(name) }
                        newSizes[name] = size
                    }
                }
            }

            // Erfolgreiche Archive: Name merken, Gewicht im main-Block nachschlagen
            if msg.hasPrefix("Archiviert:") {
                let name = String(msg.dropFirst("Archiviert:".count)).trimmingCharacters(in: .whitespaces)
                additionalCompleted += 1
                additionalArchived += 1
                completedNames.append(name)
            }

            // Übersprungen oder Fehler: nur Zähler, Gewicht folgt via forceComplete.
            // "Nicht für dieses Backup ausgewählt" zählt NICHT mit – abgewählte Datenbanken
            // liegen außerhalb des Umfangs dieses Laufs und stecken auch nicht in
            // "Datenbanken gefunden" (dem Gesamt-Zähler), sonst würde "X von Y" nicht passen.
            if (msg.hasPrefix("ÜBERSPRUNGEN:") && !msg.contains("Nicht für dieses Backup ausgewählt")) ||
               msg.contains("Verifikation fehlgeschlagen") ||
               msg.contains("Archivierung fehlgeschlagen") {
                additionalCompleted += 1
            }

            if msg.hasPrefix("Backups verschoben nach:") {
                forceComplete = true
                moveFinished = true
            }

            // --- Feingranularer Fortschritt: Verschieben von Temp zum Zielordner ---
            // "Verschiebe N Backup-Datei(en) zum Zielordner..." (Gesamtzahl) vs.
            // "Verschiebe Datei: X" (einzelne Datei) – unterschiedliche Präfixe, nicht verwechseln.
            if msg.hasPrefix("Verschiebe "), msg.contains("Backup-Datei(en) zum Zielordner"),
               let n = msg.dropFirst("Verschiebe ".count).components(separatedBy: " ").first,
               let count = Int(n) {
                moveTotalUpdate = count
            }
            if msg.hasPrefix("Verschoben:") {
                additionalMoved += 1
            }

            // --- Feingranularer Fortschritt pro Datenbank ---
            if msg.hasPrefix("Verifiziere:") {
                let name = String(msg.dropFirst("Verifiziere:".count)).trimmingCharacters(in: .whitespaces)
                dbUpdate = (name, "Verifiziere", 0.15)
                progressUpdates[name] = 0.15
            }
            if msg.hasPrefix("Optimiere:") {
                let name = String(msg.dropFirst("Optimiere:".count)).trimmingCharacters(in: .whitespaces)
                dbUpdate = (name, "Optimiere", 0.45)
                progressUpdates[name] = 0.45
            }
            if msg.hasPrefix("Archiviere:") {
                let name = String(msg.dropFirst("Archiviere:".count)).trimmingCharacters(in: .whitespaces)
                dbUpdate = (name, "Archiviere", 0.80)
                progressUpdates[name] = 0.80
            }
            if msg.hasPrefix("Archiviert:") {
                let name = String(msg.dropFirst("Archiviert:".count)).trimmingCharacters(in: .whitespaces)
                dbUpdate = (name, "Archiviert", 1.0)
                progressUpdates[name] = 1.0
                newEntries.append(BackupCompletedEntry(text: "✓ " + name))
            }
            if msg.hasPrefix("ÜBERSPRUNGEN:"), let range = msg.range(of: ": ", options: .backwards) {
                let name = String(msg[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                let isDeselected = msg.contains("Nicht für dieses Backup ausgewählt")
                dbUpdate = (name, isDeselected ? "Nicht ausgewählt" : "Übersprungen", 1.0)
                // Nur "echte" Skips (z.B. verschlüsselt ohne Passwort) zählen zum Fortschritt –
                // bewusst deselektierte Datenbanken liegen außerhalb des Laufumfangs.
                if !isDeselected { progressUpdates[name] = 1.0 }
                newEntries.append(BackupCompletedEntry(
                    text: isDeselected ? "○ \(name) (nicht ausgewählt)" : "⚠ \(name) (übersprungen)"
                ))
            }
            if msg.contains("Verifikation fehlgeschlagen"),
               let openParen = msg.range(of: "("), let comma = msg.range(of: ", Code") {
                let name = String(msg[openParen.upperBound..<comma.lowerBound])
                dbUpdate = (name, "Fehlgeschlagen", 1.0)
                progressUpdates[name] = 1.0
                newEntries.append(BackupCompletedEntry(text: "✗ \(name) (Verifikation fehlgeschlagen)"))
            }
            if msg.contains("Archivierung fehlgeschlagen"),
               let range = msg.range(of: "Archivierung fehlgeschlagen:") {
                let name = String(msg[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                dbUpdate = (name, "Fehlgeschlagen", 1.0)
                progressUpdates[name] = 1.0
                newEntries.append(BackupCompletedEntry(text: "✗ \(name) (Archivierung fehlgeschlagen)"))
            }

            // --- Feingranularer Fortschritt pro Ordnerstruktur-Export ---
            if msg.hasPrefix("Exportiere Ordnerstruktur:") {
                let name = String(msg.dropFirst("Exportiere Ordnerstruktur:".count)).trimmingCharacters(in: .whitespaces)
                exportUpdate = (name, "Exportiere Ordnerstruktur", 0.2, true)
            }
            if msg.hasPrefix("Zippe Export:") {
                let name = String(msg.dropFirst("Zippe Export:".count)).trimmingCharacters(in: .whitespaces)
                exportUpdate = (name, "Zippe Export", 0.7, true)
            }
            if msg.hasPrefix("Export erstellt:") {
                let name = String(msg.dropFirst("Export erstellt:".count)).trimmingCharacters(in: .whitespaces)
                exportUpdate = (name, "Erstellt", 1.0, false)
                additionalExported += 1
                newEntries.append(BackupCompletedEntry(text: "✓ Export: \(name)"))
            }
            if msg.contains("Export fehlgeschlagen"), let range = msg.range(of: "für ") {
                let rest = String(msg[range.upperBound...])
                let name = rest.components(separatedBy: ":").first?.trimmingCharacters(in: .whitespaces) ?? rest
                exportUpdate = (name, "Fehlgeschlagen", 1.0, false)
                newEntries.append(BackupCompletedEntry(text: "✗ Export: \(name)"))
            }

            // Temp-Ordner konnte trotz Retry nicht gelöscht werden – Daten (Zip) sind sicher,
            // aber der Nutzer soll den verwaisten Ordner manuell aufräumen.
            if msg.hasPrefix("WARNUNG: Temporärer Export-Ordner konnte nicht gelöscht werden"),
               let openParen = msg.range(of: "("), let closeParen = msg.range(of: ")") {
                let name = String(msg[openParen.upperBound..<closeParen.lowerBound])
                newEntries.append(BackupCompletedEntry(text: "⚠ Temp-Ordner nicht gelöscht: \(name) – bitte manuell entfernen"))
            }

            // Jeder "KRITISCHER FEHLER:"-Fall zählt (fehlende/leere Zieldatei, fehlgeschlagenes
            // Verschieben, o.ä.) – bewusst breit gefasst statt einzelne Meldungstexte aufzuzählen,
            // damit ein Backup nur dann als vollständig gilt, wenn WIRKLICH nichts schiefging.
            if msg.hasPrefix("KRITISCHER FEHLER:") { additionalCritical += 1 }

            if msg.hasPrefix("=== Backup fehlgeschlagen ===") {
                failureMessage = "Backup fehlgeschlagen – Protokoll prüfen"
            }
            if msg.hasPrefix("=== Backup abgebrochen ===") {
                failureMessage = "Backup wurde abgebrochen"
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.currentPhase = phase
            if newTotalDatabases > 0 { self.totalDatabases = newTotalDatabases }

            // Größen-Map und Gesamtgewicht mit neuen Einträgen aktualisieren (in Log-Reihenfolge,
            // damit databaseOrder eine stabile Basis für die Farbzuordnung pro Datenbank ist)
            for name in newSizeOrder {
                guard let size = newSizes[name], self.dbSizesKB[name] == nil else { continue }
                self.dbSizesKB[name] = size
                self.totalWeightKB += size
                self.databaseWeightsKB[name] = size
                self.databaseOrder.append(name)
            }

            // Gewicht abgeschlossener DBs summieren (jetzt aus vollständiger dbSizesKB)
            let addedWeight = completedNames.reduce(Int64(0)) { acc, name in
                acc + (self.dbSizesKB[name] ?? newSizes[name] ?? 0)
            }
            self.completedDatabases += additionalCompleted
            self.archivedCount      += additionalArchived
            self.exportedCount      += additionalExported
            self.completedWeightKB  += addedWeight
            self.criticalErrors     += additionalCritical

            // Im Nur-Export-Modus gibt es keine "Archiviert:"-Zeilen, an denen sich
            // completedDatabases sonst orientiert – dort zählt stattdessen der Export selbst
            // als abgeschlossene Einheit je Datenbank.
            if self.exportOnlyMode {
                self.completedDatabases += additionalExported
            }

            for (name, prog) in progressUpdates {
                self.databaseProgressByName[name] = prog
            }

            if forceComplete {
                self.completedWeightKB  = self.totalWeightKB
                self.completedDatabases = self.totalDatabases
            }

            if let total = moveTotalUpdate {
                self.isMovingToDestination = true
                self.moveToDestinationTotal = total
                self.moveToDestinationDone = 0
            }
            self.moveToDestinationDone += additionalMoved
            if moveFinished {
                self.isMovingToDestination = false
            }

            if let db = dbUpdate {
                self.currentDatabaseName = db.name
                self.currentDatabaseStage = db.stage
                self.currentDatabaseProgress = db.progress
            }
            if let export = exportUpdate {
                self.currentExportName = export.name
                self.currentExportStage = export.stage
                self.currentExportProgress = export.progress
                self.isExporting = export.active
            }
            if !newEntries.isEmpty {
                self.completedEntries.append(contentsOf: newEntries)
            }

            if let msg = failureMessage, case .running = self.state {
                self.state = .failed(msg)
            }
        }
    }

    // MARK: - Log-Parsing

    static func formatPhase(from logLine: String) -> String {
        let message = logLine.count > 21 ? String(logLine.dropFirst(21)) : logLine

        if message.hasPrefix("=== Backup gestartet")      { return "Backup gestartet…" }
        if message.hasPrefix("=== Backup abgeschlossen")  { return "Abgeschlossen" }
        if message.hasPrefix("=== Backup fehlgeschlagen") { return "⛔ Backup fehlgeschlagen" }
        if message.hasPrefix("=== Backup abgebrochen")    { return "Backup abgebrochen" }
        if message.hasPrefix("DB-Größe:") {
            let rest = String(message.dropFirst("DB-Größe:".count)).trimmingCharacters(in: .whitespaces)
            let name = rest.components(separatedBy: " = ").first ?? rest
            return "Messe: \(name)"
        }
        if message.hasPrefix("Verifiziere:") {
            return "Prüfe: " + message.dropFirst("Verifiziere:".count).trimmingCharacters(in: .whitespaces)
        }
        if message.hasPrefix("Optimiere:") {
            return "Optimiere: " + message.dropFirst("Optimiere:".count).trimmingCharacters(in: .whitespaces)
        }
        if message.hasPrefix("Archiviere:") {
            return "Archiviere: " + message.dropFirst("Archiviere:".count).trimmingCharacters(in: .whitespaces)
        }
        if message.hasPrefix("Archiviert:") { return "✓ " + message }
        if message.hasPrefix("Exportiere Ordnerstruktur:") {
            return "Exportiere: " + message.dropFirst("Exportiere Ordnerstruktur:".count).trimmingCharacters(in: .whitespaces)
        }
        if message.hasPrefix("Export erstellt:") {
            return "✓ Export: " + message.dropFirst("Export erstellt:".count).trimmingCharacters(in: .whitespaces)
        }
        if message.hasPrefix("Verschiebe Datei:") {
            return "Verschiebe: " + message.dropFirst("Verschiebe Datei:".count).trimmingCharacters(in: .whitespaces)
        }
        if message.hasPrefix("Verschoben:") {
            return "✓ Verschoben: " + message.dropFirst("Verschoben:".count).trimmingCharacters(in: .whitespaces)
        }
        if message.hasPrefix("Verschiebe ")             { return message }
        if message.hasPrefix("Backups verschoben nach:") { return "✓ Backups am Ziel" }
        if message.hasPrefix("Prüfe ") && message.contains("Datei") { return message }
        if message.hasPrefix("Bestätigt am Ziel:") {
            return "✓ " + message.dropFirst("Bestätigt am Ziel:".count).trimmingCharacters(in: .whitespaces)
        }
        if message.hasPrefix("KRITISCHER FEHLER") {
            return "⛔ " + message.dropFirst("KRITISCHER FEHLER: ".count)
        }
        if message.hasPrefix("FEHLER:")  { return "⚠ " + message.dropFirst("FEHLER:".count).trimmingCharacters(in: .whitespaces) }
        if message.hasPrefix("WARNUNG:") { return "⚠ " + message.dropFirst("WARNUNG:".count).trimmingCharacters(in: .whitespaces) }
        if message.hasPrefix("Rotation:") { return "Alte Backups aufräumen…" }
        return message
    }
}

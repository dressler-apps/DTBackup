import Foundation

/// Eine gefundene DEVONthink-Datenbank: `path` ist der eindeutige Schlüssel für die
/// Backup-Auswahl (identisch mit dem, was `path of database` im AppleScript liefert),
/// `name` ist nur der Anzeigename in der Auswahlliste.
struct DatabaseEntry: Identifiable, Hashable {
    let name: String
    let path: String
    var id: String { path }
}

/// Ergebnis einer Listenabfrage: `entries` kann leer sein, weil wirklich keine Datenbank
/// offen ist – ODER weil die Abfrage fehlgeschlagen ist. `diagnostic` unterscheidet das,
/// damit die UI im Fehlerfall etwas Konkretes anzeigen kann statt "keine gefunden".
struct DatabaseListResult {
    let entries: [DatabaseEntry]
    let diagnostic: String?
}

/// Ermittelt die aktuell in DEVONthink offenen Datenbanken – über einen "Nur auflisten"-Modus
/// desselben Backup-AppleScripts (DTBACKUP_LIST_ONLY=1), das Name und Pfad direkt bei
/// DEVONthink abfragt. Bewusst NICHT über `mdfind`/Dateinamen: der von DEVONthink angezeigte
/// Name kann vom Dateinamen abweichen, und nur der von DEVONthink selbst gelieferte Pfad ist
/// garantiert identisch mit dem, was der eigentliche Backup-Lauf später zum Abgleich der
/// Auswahl verwendet ("path of database").
enum DatabaseLister {
    /// Schreibt in dieselbe Log-Datei wie das AppleScript (sichtbar im "Protokoll"-Tab der App),
    /// mit "SWIFT:"-Präfix. So lässt sich anhand des Protokolls exakt nachvollziehen, bis zu
    /// welchem Schritt die App tatsächlich gekommen ist – Swift-Seite UND AppleScript-Seite
    /// zusammen in EINER Zeitleiste, statt getrennt zu raten wo es hängt.
    static func debugLog(_ msg: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "\(formatter.string(from: Date()))  SWIFT: \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        let logURL = BackupRunner.logURL
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            handle.seekToEndOfFile()
            handle.write(data)
        } else {
            try? data.write(to: logURL)
        }
    }

    static func findDatabases(scriptPath: String) -> DatabaseListResult {
        let callID = Int.random(in: 1000...9999)
        debugLog("findDatabases() Aufruf #\(callID) gestartet, Skript: \(scriptPath)")

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = [scriptPath]

        var env = ProcessInfo.processInfo.environment
        env["DTBACKUP_LIST_ONLY"] = "1"
        task.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = errPipe

        // Pipes müssen laufend gelesen werden, WÄHREND der Prozess läuft – nicht erst danach,
        // sonst droht ein Deadlock (Kind blockiert beim Schreiben in eine volle Pipe, Elternteil
        // blockiert beim Warten auf das Prozessende). Deshalb wie in BackupRunner.swift per
        // readabilityHandler asynchron mitlesen.
        var outputData = Data()
        var errorData = Data()
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { outputData.append(chunk) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { errorData.append(chunk) }
        }

        let semaphore = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in debugLog("Aufruf #\(callID): osascript-Prozess beendet.") ; semaphore.signal() }

        do {
            try task.run()
            debugLog("Aufruf #\(callID): osascript-Prozess gestartet (PID \(task.processIdentifier)), warte auf Ende…")
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            debugLog("Aufruf #\(callID): osascript konnte nicht gestartet werden: \(error.localizedDescription)")
            return DatabaseListResult(entries: [], diagnostic: "osascript konnte nicht gestartet werden: \(error.localizedDescription)")
        }

        // Watchdog: das Skript selbst begrenzt pro Datenbank auf 10s, aber falls es aus
        // irgendeinem Grund trotzdem unbegrenzt hängen bleibt (z.B. DEVONthink wartet auf
        // einen unsichtbaren Berechtigungsdialog), darf die App-Oberfläche nicht ewig blockieren.
        let didTimeOut = semaphore.wait(timeout: .now() + 120) == .timedOut
        if didTimeOut {
            debugLog("Aufruf #\(callID): 120s-Watchdog ausgelöst, breche osascript-Prozess ab.")
            task.terminate()
            _ = semaphore.wait(timeout: .now() + 5)
        }

        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        if didTimeOut {
            return DatabaseListResult(entries: [], diagnostic: "Zeitüberschreitung: DEVONthink hat innerhalb von 120s nicht geantwortet.")
        }

        let output = String(data: outputData, encoding: .utf8) ?? ""
        let errorOutput = String(data: errorData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        debugLog("Aufruf #\(callID): \(outputData.count) Byte(s) stdout, \(errorData.count) Byte(s) stderr, Exit-Code \(task.terminationStatus).")
        // Rohdarstellung mit sichtbaren Escape-Sequenzen (\t, \n, \r) statt der echten Zeichen –
        // damit sichtbar wird, OB überhaupt echte Tabs/Zeilenumbrüche ankommen, statt zu raten.
        debugLog("Aufruf #\(callID): stdout roh = \(String(output.prefix(400)).debugDescription)")

        let trimmedOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)

        // Das Skript meldet einen eigenen, nicht abgefangenen Fehler explizit über dieses
        // Präfix zurück (statt einfach leer zu bleiben) – z.B. wenn "databases" aus
        // irgendeinem Grund nicht abgefragt werden konnte.
        if trimmedOutput.hasPrefix("DTBACKUP_LIST_ERROR:") {
            let message = String(trimmedOutput.dropFirst("DTBACKUP_LIST_ERROR:".count))
            debugLog("Aufruf #\(callID): Skript meldet DTBACKUP_LIST_ERROR: \(message)")
            return DatabaseListResult(entries: [], diagnostic: "DEVONthink-Fehler: \(message)")
        }

        // Eindeutige Text-Markierung statt Tab als Trenner: robuster, falls ein Tab-Zeichen
        // auf dem Weg durch AppleScript/osascript/Pipe irgendwo verändert würde.
        let separator = "@@DTSEP@@"
        // Zeilenumbrüche robust gegen \n, \r\n UND das klassische AppleScript-\r auftrennen.
        let entries = output.components(separatedBy: CharacterSet(charactersIn: "\n\r"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .compactMap { line -> DatabaseEntry? in
                guard let range = line.range(of: separator) else { return nil }
                let name = String(line[line.startIndex..<range.lowerBound])
                let path = String(line[range.upperBound...])
                guard !name.isEmpty, !path.isEmpty else { return nil }
                return DatabaseEntry(name: name, path: path)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        debugLog("Aufruf #\(callID): \(entries.count) Datenbank(en) geparst, gebe Ergebnis an UI zurück.")

        // Kein Fehlerpräfix, aber trotzdem nichts gefunden UND osascript ist nicht sauber
        // durchgelaufen (z.B. Timeout beim Warten auf DEVONthink, Automation-Berechtigung
        // verweigert) – dann stderr als Diagnose zeigen statt stillschweigend "0" zu melden.
        if entries.isEmpty && task.terminationStatus != 0 {
            let diagnostic = errorOutput.isEmpty
                ? "osascript beendete sich mit Fehlercode \(task.terminationStatus)."
                : errorOutput
            return DatabaseListResult(entries: [], diagnostic: diagnostic)
        }

        return DatabaseListResult(entries: entries, diagnostic: nil)
    }
}

import Foundation

/// Inhalt der Statusdatei, die das Backup-Skript nach jedem Lauf schreibt.
struct BackupStatus: Codable {
    struct Database: Codable {
        var name: String
        var anteil: Double
        var schritt: String
    }

    var version: Int
    var name: String
    var zustand: String
    var beginn: String
    var ende: String?
    var meldung: String
    var fehler: Int
    var warnungen: Int
    var letzterErfolg: String?
    var gueltigTage: Int
    var fortschritt: Double?
    var datenbanken: [Database]?

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/DTBackup/status.json")

    static func load() -> BackupStatus? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(BackupStatus.self, from: data)
    }

    /// Ein abgebrochenes Skript kommt nicht mehr dazu, selbst zu schreiben – das übernimmt die App.
    static func markCancelled() {
        guard var status = load(), status.zustand == "laeuft" else { return }
        status.zustand = "fehler"
        status.ende = ISO8601DateFormatter.local.string(from: Date())
        status.meldung = "Abgebrochen"
        status.fehler = 1
        status.fortschritt = nil
        guard let data = try? JSONEncoder().encode(status) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Die Fehlerzeilen des letzten Laufs aus dem Protokoll (auch geplante Läufe).
    static func lastErrors() -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: BackupRunner.logURL) else { return [] }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: end > 200_000 ? end - 200_000 : 0)
        let text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        let lines = text.components(separatedBy: "\n")
        let start = lines.lastIndex { $0.contains("=== Backup gestartet ===") } ?? 0
        return lines[start...].compactMap { line in
            line.range(of: "KRITISCHER FEHLER: ").map { String(line[$0.upperBound...]) }
        }
    }

    /// Datum des Stands, der fortgesetzt werden kann (letzter Lauf nicht fertig geworden).
    var resumableDate: String? {
        guard zustand == "fehler" || (zustand == "laeuft" && !Self.scriptIsRunning) else { return nil }
        return String(beginn.prefix(10))
    }

    private static var scriptIsRunning: Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-f", "^/usr/bin/osascript .*DTBackup\\.scpt"]
        task.standardOutput = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    var summary: String {
        let started = ISO8601DateFormatter().date(from: beginn)
        if zustand == "laeuft" {
            if let started, Date().timeIntervalSince(started) > 12 * 3600 {
                return "Letzter Lauf wurde abgebrochen (\(Self.format(beginn)))"
            }
            return "Sicherung läuft seit \(Self.format(beginn))"
        }
        return "\(Self.format(ende ?? beginn)): \(meldung)"
    }

    var lastSuccessText: String {
        guard let letzterErfolg else { return "Noch keine vollständige Sicherung vermerkt" }
        let overdue = ISO8601DateFormatter().date(from: letzterErfolg)
            .map { Date().timeIntervalSince($0) > Double(gueltigTage) * 86400 } ?? false
        return "Letzte vollständige Sicherung: \(Self.format(letzterErfolg))" + (overdue ? " – überfällig" : "")
    }

    private static func format(_ iso: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: iso) else { return iso }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

private extension ISO8601DateFormatter {
    static var local: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        return formatter
    }
}

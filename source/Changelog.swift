import Foundation

extension Notification.Name {
    static let showChangelog = Notification.Name("DTBackup.showChangelog")
}

// ============================================================
// CHANGELOG – Neue Version ganz oben eintragen:
//
//   ## X.X.X | YYYY-MM-DD
//   + Neues Feature (wird blau dargestellt)
//   ~ Bugfix oder interne Änderung (wird orange dargestellt)
//
// Danach Version.swift aktualisieren. Das war's.
// ============================================================
enum Changelog {
    static let text = """
    ## 1.90 | 2027-01-01
    + Schlussprüfung: jede Datei wird vom Ziel zurückgelesen und mit dem Original verglichen

    ## 1.81 | 2027-01-01
    ~ Fällt eine Datenbank während des Laufs aus, bricht das Backup mit Fehler ab, statt stattdessen den Eingang zu sichern

    ## 1.80 | 2027-01-01
    + Statusdatei nennt je Datenbank Größenanteil und Arbeitsschritt

    ## 1.71 | 2027-01-01
    ~ Der Dateiexport enthält den Ordner „Tags“ und den Papierkorb nicht mehr – deutlich kleinere Archive

    ## 1.70 | 2027-01-01
    + Statusdatei enthält während des Laufs den Fortschritt
    + Nach einem Fehlschlag „Fortsetzen“: nur das Fehlende wird nachgeholt
    ~ Dateiexporte lassen sich wieder auf Netzlaufwerke kopieren
    ~ Bei einem Fehlschlag nennt die App die Ursachen
    ~ Jedes Archiv wird sofort ans Ziel verschoben, der Temp-Ordner braucht viel weniger Platz

    ## 1.62 | 2027-01-01
    ~ Zeigt die Anzahl der Dateien je Datenbank, wenn sie für einen Stand erfasst ist

    ## 1.61 | 2027-01-01
    ~ Ältere Stände werden als gesichert angezeigt statt als „Inhalt unbekannt“

    ## 1.60 | 2027-01-01
    + Neuer Bereich „Backups“: alle Stände mit Inhalt, Größe, Dateiexport und Einstellungen
    + Stände sperren, löschen oder nur den Dateiexport entfernen
    + DEVONthink-Einstellungen, Regeln und Vorlagen werden mitgesichert
    + Metadaten je Datenbank zusätzlich als lesbare JSON-Datei

    ## 1.50 | 2027-01-01
    + Ergebnis des letzten Laufs und letzte vollständige Sicherung werden angezeigt
    + Statusdatei nach jedem Lauf, damit andere Programme den Stand zeigen können
    ~ Laufwerke, die erst nach dem Start verbunden werden, werden erkannt
    ~ Vorhandene Zeitpläne verwenden jetzt das Skript der installierten Version

    ## 1.4.0 | 2026-12-29
    + Neu geschriebenes Backup-Skript
    ~ Alte Stände werden nur noch nach einem vollständigen, fehlerfreien Lauf gelöscht
    ~ Archive erscheinen erst nach vollständigem Kopieren unter ihrem Namen am Ziel

    ## 1.3.2 | 2026-07-14
    ~ Globaler Eingang wird jetzt tatsächlich mitgesichert (AppleScript-Fehler verhinderte das Anhängen an den Backup-Lauf trotz korrekter Erkennung)

    ## 1.3.1 | 2026-07-13
    ~ Datenbank-Auswahl beim manuellen Backup funktioniert jetzt zuverlässig (AppleScript-Fallstrick mit Trennzeichen behoben)
    ~ Globaler Eingang wird jetzt immer mitgesichert, unabhängig von der Datenbank-Auswahl
    ~ Manueller Export-Haken entscheidet jetzt allein über den Export (Export-Intervall betrifft nur noch geplante Backups)
    ~ Fortschrittsanzeige zeigt bei einer Datenbank-Auswahl jetzt die korrekte Anzahl statt immer aller gefundenen Datenbanken

    ## 1.3.0 | 2026-07-13
    + Manuelle Backup-Auswahl: einzelne Datenbanken lassen sich ab-/auswählen
    + Farbige Fortschrittsanzeige: jede Datenbank in eigener Farbe, auch im Gesamtbalken
    + Neue Einstellung „Festplatten-Drosselung" gegen überlastete Laufwerke
    + Protokoll-Text ist jetzt markierbar, neuer „Kopieren"-Button
    ~ Backup wird jetzt sofort nach jeder Datenbank verschoben und am Ziel verifiziert (auch Exporte)
    ~ Abbrechen eines Backups räumt die Temp-Dateien jetzt zuverlässig auf
    ~ Externe Laufwerke werden während des Backups nicht mehr in den Schlaf versetzt
    ~ Globaler Eingang wird nicht mehr fälschlich als Datenbank behandelt/gesichert
    ~ Diverse Fixes bei der Datenbank-Erkennung (Hänger, falsche Auswahl)

    ## 1.2.2 | 2026-04-19
    ~ Fortschrittsbalken gewichtet nach DB-Größe (große DBs bewegen den Balken stärker)
    ~ Pre-Scan ermittelt Größe jeder Datenbank vor dem Backup für genauen Fortschritt

    ## 1.2.1 | 2026-04-19
    ~ Verschiebevorgang (Temp → Ziel) ist jetzt Teil des Fortschrittsbalkens
    ~ Jede Backup-Datei wird nach dem Verschieben einzeln am Ziel geprüft
    ~ Kritische Fehler (fehlende Dateien am Ziel) werden rot und prominent angezeigt
    ~ Mehr Log-Meldungen: Optimiere / Archiviere / Exportiere / Bestätigt am Ziel
    ~ Backup zeigt bei Fehler oder Abbruch nicht mehr fälschlicherweise „Erfolgreich"
    ~ Fehler behoben: getExportInterval() war nicht definiert und brach das Backup ab
    ~ Fehler behoben: showProgress-Variable konnte undefiniert sein (AppleScript -2753)
    ~ Fehler behoben: Export-Intervall wurde nie gezählt (defaults read warf Fehler bei fehlendem Key)

    ## 1.2.0 | 2026-04-19
    + Echter Fortschrittsbalken: zeigt N von M Datenbanken während des Backups
    + Backup-Button dauerhaft in der Toolbar – Status sichtbar, Abbrechen möglich
    + Status-Ansicht ist jetzt Standard beim Start, ganz oben in der Sidebar
    ~ Export-Intervall gilt jetzt auch für manuell gestartete Backups

    ## 1.1.0 | 2026-04-19
    + Export-Intervall konfigurierbar: alle N Backups (0 = nie, 1 = immer, N = jeden N-ten)
    + AppleScript verwaltet Lauf-Zähler selbst – funktioniert für manuelle und geplante Backups

    ## 1.0.1 | 2026-04-19
    ~ Pfadfehler im Xcode-Projekt behoben
    ~ Entitlements-Datei ergänzt und Pfad in Build-Einstellungen korrigiert
    ~ App-Icon-Generierung korrigiert, alle Größen in Assets.xcassets

    ## 1.0.0 | 2026-04-19
    + App-Name und Versionsnummer im Hauptfenster
    + Neues App-Icon (Schild mit Pfeil)
    + Versionshistorie im Hilfe-Menü
    """

    // MARK: - Datenmodell

    struct Entry: Identifiable {
        let id = UUID()
        let version: String
        let date: String
        let items: [(type: ItemType, text: String)]

        enum ItemType { case feature, fix }
    }

    static let entries: [Entry] = parse(text)

    // MARK: - Parser

    private static func parse(_ raw: String) -> [Entry] {
        var result: [Entry] = []
        var currentVersion = ""
        var currentDate = ""
        var currentItems: [(type: Entry.ItemType, text: String)] = []

        func flush() {
            guard !currentVersion.isEmpty else { return }
            result.append(Entry(version: currentVersion, date: currentDate, items: currentItems))
        }

        for line in raw.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("## ") {
                flush()
                let parts = t.dropFirst(3).components(separatedBy: " | ")
                currentVersion = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
                currentDate    = parts.last?.trimmingCharacters(in: .whitespaces)  ?? ""
                currentItems   = []
            } else if t.hasPrefix("+ ") {
                currentItems.append((.feature, String(t.dropFirst(2))))
            } else if t.hasPrefix("~ ") {
                currentItems.append((.fix,     String(t.dropFirst(2))))
            }
        }
        flush()
        return result
    }
}

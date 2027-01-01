import Foundation

enum ScheduleType: String, Codable, CaseIterable {
    case daily    = "Täglich"
    case weekly   = "Wöchentlich"
    case interval = "Intervall"
}

struct ScheduleConfig: Codable, Equatable {
    var type: ScheduleType = .daily
    var hour: Int = 2
    var minute: Int = 0

    // Nur für .weekly: 1 = Sonntag, 2 = Montag, … 7 = Samstag (Calendar-Konvention)
    var weekday: Int = 2

    // Nur für .interval: Stunden zwischen den Läufen
    var intervalHours: Int = 24

    var scriptPath: String = ScheduleConfig.defaultScriptPath

    /// Fertig übersetztes Skript (Download) oder Quelltext (Bau aus Xcode).
    static var bundledScript: URL? {
        Bundle.main.url(forResource: "DTBackup", withExtension: "scpt")
            ?? Bundle.main.url(forResource: "DTBackup", withExtension: "applescript")
    }

    static var scriptFileName: String { bundledScript?.lastPathComponent ?? "DTBackup.scpt" }

    static var defaultScriptPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/Scripts/DTBackup/\(scriptFileName)"
    }
}

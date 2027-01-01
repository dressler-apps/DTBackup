import Foundation
import Combine

class BackupConfig: ObservableObject {
    static let domain = "com.DTBackup.devonthink.backup"

    private let defaults: UserDefaults

    @Published var backupPath: String {
        didSet { defaults.set(backupPath, forKey: "backupPath") }
    }

    @Published var tempPath: String {
        didSet { defaults.set(tempPath, forKey: "tempPath") }
    }

    @Published var maxBackups: Int {
        didSet { defaults.set(maxBackups, forKey: "maxBackups") }
    }

    /// 0 = nie exportieren, 1 = jeden Backup, N = jeden N-ten Backup.
    /// Das AppleScript liest diesen Wert und verwaltet den Lauf-Zähler selbst.
    @Published var exportInterval: Int {
        didSet { defaults.set(exportInterval, forKey: "exportInterval") }
    }

    /// Drosselt die Festplatten-E/A-Priorität (macOS "taskpolicy -d throttle") von DEVONthink
    /// selbst (verify/optimize/compress/export laufen intern dort) sowie der eigenen Shell-
    /// Befehle (ditto, mv) während des Backups – statt Pausen einzulegen. Hilfreich, wenn
    /// Quell- und Temp-Verzeichnis auf demselben (überlasteten) Laufwerk liegen.
    @Published var diskThrottleEnabled: Bool {
        didSet { defaults.set(diskThrottleEnabled, forKey: "diskThrottleEnabled") }
    }

    /// Wie viele Backups wurden bisher durchgeführt (vom AppleScript verwaltet).
    var backupRunCount: Int {
        defaults.integer(forKey: "backupRunCount")
    }

    /// Lesbare Beschreibung des nächsten Exports basierend auf dem aktuellen Zählerstand.
    var nextExportDescription: String {
        guard exportInterval > 0 else { return "Kein Export konfiguriert" }
        let remaining = exportInterval - (backupRunCount % exportInterval)
        if remaining == exportInterval {
            return "Export beim nächsten Backup"
        }
        return "Export in \(remaining) Backup(s)"
    }

    init() {
        let d = UserDefaults(suiteName: Self.domain) ?? .standard
        self.defaults = d
        self.backupPath     = d.string(forKey: "backupPath") ?? "\(NSHomeDirectory())/DEVONthink Backups"
        self.tempPath       = d.string(forKey: "tempPath")   ?? "\(NSHomeDirectory())/Library/Caches/DTBackup"
        let stored = d.integer(forKey: "maxBackups")
        self.maxBackups     = stored > 0 ? stored : 4
        self.exportInterval = d.integer(forKey: "exportInterval")
        self.diskThrottleEnabled = d.bool(forKey: "diskThrottleEnabled")
    }
}

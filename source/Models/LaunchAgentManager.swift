import Foundation

class LaunchAgentManager: ObservableObject {
    static let label = "com.DTBackup.devonthink.backup"

    @Published var isLoaded: Bool = false
    @Published var currentSchedule: ScheduleConfig?

    private var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(Self.label).plist")
    }

    init() {
        // Geplante Läufe sollen immer das Skript dieser App-Version verwenden
        try? installScript()
        refresh()
    }

    // MARK: - Öffentliche API

    func refresh() {
        isLoaded = plistExists && isCurrentlyLoaded()
        currentSchedule = loadFromDisk()
        migrateToCaffeinateIfNeeded()
        migrateScriptPathIfNeeded()
    }

    /// Zeitpläne früherer Versionen zeigen noch auf deren Skript im selben Ordner.
    /// Selbst gewählte Skripte außerhalb dieses Ordners bleiben unangetastet.
    private func migrateScriptPathIfNeeded() {
        guard var schedule = currentSchedule,
              ScheduleConfig.bundledScript != nil,
              schedule.scriptPath != ScheduleConfig.defaultScriptPath,
              (schedule.scriptPath as NSString).deletingLastPathComponent
                == (ScheduleConfig.defaultScriptPath as NSString).deletingLastPathComponent
        else { return }
        schedule.scriptPath = ScheduleConfig.defaultScriptPath
        try? save(config: schedule)
    }

    /// Bereits installierte LaunchAgents wurden ggf. noch ohne den caffeinate-Wrapper
    /// angelegt (vor diesem Fix) und starten den Backup-Lauf direkt über osascript.
    /// Dadurch kann macOS externe Volumes während eines langen Laufs in den Idle-Sleep
    /// schicken, was sie vom Bus trennt. Vorhandene Zeitpläne werden hier automatisch
    /// mit dem aktuellen (caffeinate-geschützten) Aufruf neu geschrieben.
    private func migrateToCaffeinateIfNeeded() {
        guard let schedule = currentSchedule,
              let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String],
              args.first != "/usr/bin/caffeinate"
        else { return }
        try? save(config: schedule)
    }

    func save(config: ScheduleConfig) throws {
        let plist = buildPlist(from: config)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)

        let dir = plistURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: plistURL, options: .atomic)

        unload()
        load()

        currentSchedule = config
        isLoaded = true
    }

    func delete() {
        unload()
        try? FileManager.default.removeItem(at: plistURL)
        currentSchedule = nil
        isLoaded = false
    }

    /// Installiert (oder überschreibt) das AppleScript aus dem App-Bundle nach ~/Library/Scripts/DTBackup/.
    /// Wird vor jedem Backup-Start aufgerufen, damit immer die aktuelle Version aus dem Bundle verwendet wird.
    func installScript() throws {
        guard let bundleScript = ScheduleConfig.bundledScript else { return }

        let targetDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Scripts/DTBackup")
        let targetScript = targetDir.appendingPathComponent(ScheduleConfig.scriptFileName)

        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: targetScript.path) {
            try FileManager.default.removeItem(at: targetScript)
        }
        try FileManager.default.copyItem(at: bundleScript, to: targetScript)
    }

    // MARK: - Hilfsmethoden

    var plistExists: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    var nextRunDescription: String {
        guard let sched = currentSchedule else { return "Kein Zeitplan" }
        switch sched.type {
        case .daily:
            return String(format: "Täglich um %02d:%02d Uhr", sched.hour, sched.minute)
        case .weekly:
            let days = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"]
            let day = sched.weekday >= 1 && sched.weekday <= 7 ? days[sched.weekday - 1] : "?"
            return String(format: "Wöchentlich %@ um %02d:%02d Uhr", day, sched.hour, sched.minute)
        case .interval:
            return "Alle \(sched.intervalHours) Stunde(n)"
        }
    }

    // MARK: - Privat

    private func load() {
        run("launchctl", ["load", plistURL.path])
    }

    private func unload() {
        guard plistExists else { return }
        run("launchctl", ["unload", plistURL.path])
    }

    private func isCurrentlyLoaded() -> Bool {
        let result = runWithOutput("launchctl", ["list", Self.label])
        return result.exitCode == 0
    }

    private func loadFromDisk() -> ScheduleConfig? {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return parseSchedule(from: plist)
    }

    private func buildPlist(from config: ScheduleConfig) -> [String: Any] {
        let logDir = "\(NSHomeDirectory())/Library/Logs/DTBackup"
        var dict: [String: Any] = [
            "Label":           Self.label,
            // Über caffeinate gestartet: verhindert, dass macOS externe Volumes (Backup-/Temp-Platte)
            // während eines langen, geplanten Backup-Laufs in den Idle-Sleep schickt.
            "ProgramArguments": ["/usr/bin/caffeinate", "-i", "-m", "-s", "/usr/bin/osascript", config.scriptPath],
            "StandardOutPath": "\(logDir)/launchd-stdout.log",
            "StandardErrorPath": "\(logDir)/launchd-stderr.log",
            "RunAtLoad":       false
        ]

        switch config.type {
        case .daily:
            dict["StartCalendarInterval"] = ["Hour": config.hour, "Minute": config.minute]
        case .weekly:
            // launchd: 0 = Sonntag … 6 = Samstag; Calendar: 1 = Sonntag … 7 = Samstag
            dict["StartCalendarInterval"] = [
                "Weekday": config.weekday - 1,
                "Hour":    config.hour,
                "Minute":  config.minute
            ]
        case .interval:
            dict["StartInterval"] = config.intervalHours * 3600
        }
        return dict
    }

    private func parseSchedule(from plist: [String: Any]) -> ScheduleConfig {
        var config = ScheduleConfig()
        if let args = plist["ProgramArguments"] as? [String], let last = args.last {
            config.scriptPath = last
        }
        if let interval = plist["StartInterval"] as? Int {
            config.type = .interval
            config.intervalHours = max(1, interval / 3600)
        } else if let cal = plist["StartCalendarInterval"] as? [String: Int] {
            config.hour   = cal["Hour"]   ?? 2
            config.minute = cal["Minute"] ?? 0
            if let wd = cal["Weekday"] {
                config.type    = .weekly
                config.weekday = wd + 1   // launchd → Calendar
            } else {
                config.type = .daily
            }
        }
        return config
    }

    @discardableResult
    private func run(_ command: String, _ args: [String]) -> Int32 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.arguments = [command] + args
        task.standardOutput = FileHandle.nullDevice
        task.standardError  = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
        return task.terminationStatus
    }

    private func runWithOutput(_ command: String, _ args: [String]) -> (exitCode: Int32, output: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.arguments = [command] + args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError  = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        return (task.terminationStatus, output)
    }
}

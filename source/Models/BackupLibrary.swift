import Foundation
import Combine

/// Ein Stand am Backup-Ziel (ein Datumsordner).
struct BackupSet: Identifiable {
    struct Database: Identifiable {
        var name: String
        var archive: URL?
        var export: URL?
        var metadata: URL?
        var check: String?
        var records: Int?
        var files: Int?
        var withTags: Int?
        var withComment: Int?
        var withFields: Int?
        var size: Int64 = 0
        var id: String { name }
    }

    let folder: URL
    var databases: [Database]
    var settings: Bool
    /// `nil`, wenn es für den Stand kein Inhaltsverzeichnis gibt (ältere Versionen).
    var complete: Bool?
    var errors: Int
    /// Am Ziel zurückgelesen und mit dem Original verglichen.
    var verified: Bool
    var size: Int64
    var locked: Bool
    var id: String { folder.path }

    var date: String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let day = parser.date(from: folder.lastPathComponent) else { return folder.lastPathComponent }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter.string(from: day)
    }

    var exports: [URL] { databases.compactMap(\.export) }
}

private struct ContentsFile: Decodable {
    struct Database: Decodable {
        var name: String
        var archiv: String?
        var export: String?
        var metadaten: String?
        var geprueft: String?
        var eintraege: Int?
        var dateien: Int?
        var mitTags: Int?
        var mitKommentar: Int?
        var mitFeldern: Int?
    }
    var datenbanken: [Database]
    var vollstaendig: Bool?
    var fehler: Int?
    var schlussgeprueft: Bool?
}

/// Liest, sperrt und löscht die Stände am Backup-Ziel.
final class BackupLibrary: ObservableObject {
    static let lockName = ".behalten"
    static let settingsName = "DEVONthink-Einstellungen.zip"

    @Published var sets: [BackupSet] = []
    @Published var isLoading = false
    @Published var error: String?

    func load(_ path: String) {
        isLoading = true
        let root = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Self.scan(root) }
            DispatchQueue.main.async {
                self.isLoading = false
                switch result {
                case .success(let sets):
                    self.sets = sets
                    self.error = nil
                case .failure(let failure):
                    self.sets = []
                    self.error = failure.localizedDescription
                }
            }
        }
    }

    static func scan(_ root: URL) throws -> [BackupSet] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map(read)
    }

    private static func read(_ folder: URL) throws -> BackupSet {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        var sizes: [String: Int64] = [:]
        for file in files {
            sizes[file.lastPathComponent] = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        let contents = (try? Data(contentsOf: folder.appendingPathComponent("inhalt.json")))
            .flatMap { try? JSONDecoder().decode(ContentsFile.self, from: $0) }

        var databases: [String: BackupSet.Database] = [:]
        var claimed: Set<String> = [settingsName]
        func existing(_ name: String?) -> URL? {
            guard let name, sizes[name] != nil else { return nil }
            claimed.insert(name)
            return folder.appendingPathComponent(name)
        }
        for entry in contents?.datenbanken ?? [] {
            databases[entry.name] = BackupSet.Database(
                name: entry.name, archive: existing(entry.archiv), export: existing(entry.export),
                metadata: existing(entry.metadaten), check: entry.geprueft, records: entry.eintraege,
                withTags: entry.mitTags, withComment: entry.mitKommentar, withFields: entry.mitFeldern)
            databases[entry.name]?.files = entry.dateien
        }
        // Dateien ohne Eintrag (ältere Stände): aus dem Dateinamen ableiten
        for name in sizes.keys.sorted() where name.hasSuffix(".zip") && !claimed.contains(name) {
            var base = String(name.dropLast(4))
            var isExport = false
            for suffix in [" Struktur", "-Export"] where base.hasSuffix(suffix) {
                base = String(base.dropLast(suffix.count))
                isExport = true
            }
            if base.hasSuffix(".dtSparse") { base = String(base.dropLast(9)) }
            base = base.replacingOccurrences(of: #" \d{4}-\d{2}-\d{2}$"#, with: "", options: .regularExpression)
            var database = databases[base] ?? BackupSet.Database(name: base)
            let url = folder.appendingPathComponent(name)
            if isExport { database.export = url } else { database.archive = url }
            databases[base] = database
        }
        for (key, database) in databases {
            databases[key]?.size = [database.archive, database.export, database.metadata]
                .compactMap { $0.flatMap { sizes[$0.lastPathComponent] } }.reduce(0, +)
        }
        return BackupSet(
            folder: folder,
            databases: databases.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
            settings: sizes[settingsName] != nil,
            complete: contents?.vollstaendig,
            errors: contents?.fehler ?? 0,
            verified: contents?.schlussgeprueft ?? false,
            size: sizes.values.reduce(0, +),
            locked: sizes[lockName] != nil)
    }

    func toggleLock(_ set: BackupSet, path: String) {
        let marker = set.folder.appendingPathComponent(Self.lockName)
        perform(path) {
            if set.locked { try FileManager.default.removeItem(at: marker) }
            else { try Data().write(to: marker) }
        }
    }

    func delete(_ set: BackupSet, path: String) {
        perform(path) { try FileManager.default.removeItem(at: set.folder) }
    }

    func deleteExports(_ set: BackupSet, path: String) {
        perform(path) {
            for export in set.exports { try FileManager.default.removeItem(at: export) }
        }
    }

    private func perform(_ path: String, _ action: @escaping () throws -> Void) {
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try action() }
            DispatchQueue.main.async {
                self.load(path)
                if case .failure(let failure) = result {
                    self.actionError = failure.localizedDescription
                }
            }
        }
    }

    @Published var actionError: String?
}

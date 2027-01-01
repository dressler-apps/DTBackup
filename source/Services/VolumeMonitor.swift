import AppKit
import Combine

/// Meldet, ob die Laufwerke für Ziel- und Temp-Ordner eingehängt sind – auch wenn sie
/// erst nach dem Start der App verbunden oder getrennt werden.
final class VolumeMonitor: ObservableObject {
    /// Wird bei jeder Änderung hochgezählt, damit Views neu prüfen.
    @Published private var revision = 0
    private var cancellables: Set<AnyCancellable> = []
    private var lastMounted: [URL] = []

    init() {
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didMountNotification)
            .merge(with: center.publisher(for: NSWorkspace.didUnmountNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.revision += 1 }
            .store(in: &cancellables)
        // Netzlaufwerke melden sich nicht immer – deshalb zusätzlich nachsehen
        Timer.publish(every: 3, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                let now = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
                if now != self?.lastMounted {
                    self?.lastMounted = now
                    self?.revision += 1
                }
            }
            .store(in: &cancellables)
    }

    /// Wie im Skript: Unter /Volumes zählt das eingehängte Laufwerk (den Ordner legt das
    /// Backup selbst an), sonst reicht ein lokaler Pfad.
    static func isAvailable(_ path: String) -> Bool {
        let parts = (path as NSString).expandingTildeInPath.split(separator: "/")
        guard parts.count >= 2, parts[0] == "Volumes" else { return !path.isEmpty }
        var volume = stat(), root = stat()
        guard stat("/Volumes/\(parts[1])", &volume) == 0, stat("/Volumes", &root) == 0 else { return false }
        return volume.st_dev != root.st_dev
    }
}

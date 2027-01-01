import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case status   = "Status"
    case backups  = "Backups"
    case settings = "Einstellungen"
    case schedule = "Zeitplan"
    case log      = "Protokoll"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .status:   return "bolt.fill"
        case .backups:  return "externaldrive.fill"
        case .settings: return "gearshape.fill"
        case .schedule: return "clock.fill"
        case .log:      return "doc.text.fill"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var backupConfig: BackupConfig
    @EnvironmentObject private var launchAgentManager: LaunchAgentManager
    @StateObject private var runner = BackupRunner()
    @StateObject private var volumes = VolumeMonitor()

    @State private var selection: SidebarItem? = .status
    @State private var showChangelog = false
    @State private var showWhatsNew = false

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                Label(item.rawValue, systemImage: item.icon)
                    .tag(item)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 160, ideal: 200)
            .safeAreaInset(edge: .top) {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "shield.fill")
                            .font(.title2)
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("DTBackup Manager")
                                .font(.headline)
                                .fontWeight(.semibold)
                            Text("v\(AppVersion.current)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    Divider()
                }
            }
        } detail: {
            Group {
                switch selection {
                case .status, .none:
                    StatusView(runner: runner)
                case .backups:
                    BackupsView(runner: runner)
                case .settings:
                    SettingsView()
                case .schedule:
                    ScheduleView()
                case .log:
                    LogView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("DTBackup Manager")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                BackupToolbarButton(
                    runner: runner,
                    volumesMounted: volumesMounted,
                    tempPath: backupConfig.tempPath,
                    onStart: startBackup
                )
            }
        }
        .sheet(isPresented: $showWhatsNew) {
            ChangelogView(onlyLatest: true)
        }
        .sheet(isPresented: $showChangelog) {
            ChangelogView(onlyLatest: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .showChangelog)) { _ in
            showChangelog = true
        }
        .onAppear {
            let key = "lastShownChangelogVersion"
            let lastShown = UserDefaults.standard.string(forKey: key) ?? ""
            if lastShown != AppVersion.current {
                UserDefaults.standard.set(AppVersion.current, forKey: key)
                // Kurze Verzögerung damit das Fenster erst vollständig gezeichnet ist
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    showWhatsNew = true
                }
            }
        }
    }

    private var volumesMounted: Bool {
        VolumeMonitor.isAvailable(backupConfig.backupPath) &&
        VolumeMonitor.isAvailable(backupConfig.tempPath)
    }

    private func startBackup() {
        // Neuestes Script aus dem App-Bundle installieren
        try? launchAgentManager.installScript()
        // Defaults explizit flushen damit das AppleScript aktuelle Werte liest
        UserDefaults(suiteName: BackupConfig.domain)?.synchronize()
        let scriptPath = launchAgentManager.currentSchedule?.scriptPath
            ?? ScheduleConfig.defaultScriptPath
        runner.start(scriptPath: scriptPath)
    }
}

// MARK: - Toolbar-Button (eigene View für saubere State-Darstellung)

private struct BackupToolbarButton: View {
    @ObservedObject var runner: BackupRunner
    let volumesMounted: Bool
    let tempPath: String
    let onStart: () -> Void

    var body: some View {
        switch runner.state {
        case .idle:
            Button(action: onStart) {
                Label("Backup starten", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!volumesMounted)
            .help(volumesMounted ? "Backup jetzt starten" : "Volumes nicht verfügbar")

        case .running:
            HStack(spacing: 8) {
                if runner.totalDatabases > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(runner.completedDatabases)/\(runner.totalDatabases) DBs")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        ProgressView(value: Double(runner.completedDatabases),
                                     total: Double(runner.totalDatabases))
                            .frame(width: 100)
                            .animation(.easeInOut, value: runner.completedDatabases)
                    }
                } else {
                    ProgressView().scaleEffect(0.7)
                }
                Button("Abbrechen") { runner.cancel(tempPath: tempPath) }
                    .buttonStyle(.bordered)
            }
            .help(runner.currentPhase.isEmpty ? "Backup läuft…" : runner.currentPhase)

        case .finished(let code):
            HStack(spacing: 6) {
                if runner.criticalErrors > 0 {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                } else {
                    Image(systemName: code == 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(code == 0 ? .green : .red)
                }
                Button("Zurücksetzen") { runner.reset() }
                    .buttonStyle(.bordered)
            }
            .help(runner.criticalErrors > 0
                  ? "\(runner.criticalErrors) Datei(en) fehlen am Ziel!"
                  : code == 0 ? "Backup erfolgreich" : "Backup fehlgeschlagen (Code \(code))")

        case .failed:
            HStack(spacing: 6) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                Button("Zurücksetzen") { runner.reset() }
                    .buttonStyle(.bordered)
            }
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(BackupConfig())
        .environmentObject(LaunchAgentManager())
}

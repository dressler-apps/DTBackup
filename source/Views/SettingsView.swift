import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var config: BackupConfig

    @State private var password: String = ""
    @State private var confirmPassword: String = ""
    @State private var passwordSaved = false
    @State private var passwordError: String?
    @State private var showPasswordFields = false

    var body: some View {
        Form {
            Section("Pfade") {
                PathField(label: "Backup-Zielordner", path: $config.backupPath, prompt: "/Volumes/Backup/DEVONthink")
                PathField(label: "Temp-Ordner", path: $config.tempPath, prompt: "Ordner für die Zwischenablage")
            }

            Section("Backup-Rotation") {
                HStack {
                    Text("Anzahl aufzubewahrender Backups")
                    Spacer()
                    Stepper("", value: $config.maxBackups, in: 1...30)
                        .labelsHidden()
                        .fixedSize()
                    Text("\(config.maxBackups)")
                        .monospacedDigit()
                        .frame(minWidth: 25, alignment: .leading)
                }
                Text("Im Bereich „Backups“ gesperrte Stände werden nie automatisch gelöscht und zählen hier nicht mit.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Festplatten-Entlastung") {
                Toggle(isOn: $config.diskThrottleEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Festplatten-Drosselung")
                        Text(throttleCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Ordnerstruktur-Export") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Export alle")
                        Text(exportIntervalCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Stepper("", value: $config.exportInterval, in: 0...99)
                        .labelsHidden()
                        .fixedSize()
                    Text(exportIntervalLabel)
                        .monospacedDigit()
                        .frame(minWidth: 100, alignment: .leading)
                }
            }

            Section("Passwort für verschlüsselte Datenbanken") {
                if showPasswordFields {
                    SecureField("Neues Passwort", text: $password)
                        .textContentType(.newPassword)
                    SecureField("Passwort bestätigen", text: $confirmPassword)
                        .textContentType(.newPassword)

                    HStack {
                        Button("Speichern") {
                            savePassword()
                        }
                        .disabled(password.isEmpty || password != confirmPassword)

                        Button("Abbrechen") {
                            password = ""
                            confirmPassword = ""
                            showPasswordFields = false
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }

                    if let err = passwordError {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.caption)
                    }

                    if password != confirmPassword, !confirmPassword.isEmpty {
                        Label("Passwörter stimmen nicht überein.", systemImage: "xmark.circle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                    }
                } else {
                    HStack {
                        if CredentialStore.load() != nil {
                            Label("Passwort gespeichert", systemImage: "checkmark.shield.fill")
                                .foregroundStyle(.green)
                        } else {
                            Label("Kein Passwort gespeichert", systemImage: "shield.slash")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(CredentialStore.load() != nil ? "Ändern" : "Festlegen") {
                            password = ""
                            confirmPassword = ""
                            passwordError = nil
                            showPasswordFields = true
                        }
                        if CredentialStore.load() != nil {
                            Button("Löschen") {
                                CredentialStore.delete()
                            }
                            .foregroundStyle(.red)
                        }
                    }
                }

                if passwordSaved {
                    Label("Passwort erfolgreich gespeichert.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                        .transition(.opacity)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Einstellungen")
        .padding()
    }

    private var throttleCaption: String {
        config.diskThrottleEnabled
            ? "Reduziert Lese-/Schreibgeschwindigkeit, wenn Temp- und Quell-Volume dasselbe Laufwerk sind"
            : "Volle Geschwindigkeit – keine Drosselung"
    }

    private var exportIntervalLabel: String {
        switch config.exportInterval {
        case 0:  return "Nie"
        case 1:  return "Jeden Backup"
        default: return "Jeden \(config.exportInterval). Backup"
        }
    }

    private var exportIntervalCaption: String {
        switch config.exportInterval {
        case 0:  return "Export der Ordnerstruktur deaktiviert"
        case 1:  return "ZIP-Export bei jedem Backup"
        default: return config.nextExportDescription
        }
    }

    private func savePassword() {
        do {
            try CredentialStore.save(password)
            password = ""
            confirmPassword = ""
            passwordError = nil
            showPasswordFields = false
            withAnimation {
                passwordSaved = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                withAnimation { passwordSaved = false }
            }
        } catch {
            passwordError = error.localizedDescription
        }
    }
}

// MARK: - Hilfselement: Pfad-Eingabe mit Ordner-Picker
private struct PathField: View {
    let label: String
    @Binding var path: String
    let prompt: String

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.subheadline)
                TextField(text: $path, prompt: Text(prompt).foregroundStyle(.secondary)) { EmptyView() }
                    .font(.system(.caption, design: .monospaced))
                    .textFieldStyle(.plain)
                    .foregroundStyle(pathExists ? Color.primary : .red)
            }
            Spacer()
            Button {
                chooseFolder()
            } label: {
                Image(systemName: "folder.badge.plus")
            }
            .buttonStyle(.borderless)
            .help("Ordner auswählen")
        }
        .padding(.vertical, 2)
    }

    private var pathExists: Bool {
        path.isEmpty || FileManager.default.fileExists(atPath: (path as NSString).expandingTildeInPath)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: path)
        }
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(BackupConfig())
        .frame(width: 600)
}

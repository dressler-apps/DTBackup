import SwiftUI
import AppKit

struct LogView: View {
    private static let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DTBackup/backup.log")

    @State private var logContent: String = ""
    @State private var isLoading = false

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack {
                Text("~/Library/Logs/DTBackup/backup.log")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    loadLog()
                } label: {
                    Label("Aktualisieren", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(isLoading)

                Button {
                    copyLog()
                } label: {
                    Label("Kopieren", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .disabled(logContent.isEmpty)

                Button(role: .destructive) {
                    clearLog()
                } label: {
                    Label("Log leeren", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(logContent.isEmpty)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)

            Divider()

            if isLoading {
                ProgressView("Lade Log…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if logContent.isEmpty {
                ContentUnavailableView(
                    "Kein Protokoll vorhanden",
                    systemImage: "doc.text",
                    description: Text("Nach dem ersten Backup erscheinen hier die Einträge.")
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(logContent)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .textSelection(.enabled)
                            .id("log-bottom")
                    }
                    .onAppear {
                        proxy.scrollTo("log-bottom", anchor: .bottom)
                    }
                }
            }
        }
        .navigationTitle("Protokoll")
        .onAppear { loadLog() }
    }

    private func loadLog() {
        isLoading = true
        DispatchQueue.global(qos: .utility).async {
            let content = (try? String(contentsOf: Self.logURL, encoding: .utf8)) ?? ""
            DispatchQueue.main.async {
                logContent = content
                isLoading = false
            }
        }
    }

    private func clearLog() {
        try? "".write(to: Self.logURL, atomically: true, encoding: .utf8)
        logContent = ""
    }

    private func copyLog() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(logContent, forType: .string)
    }
}

#Preview {
    LogView()
        .frame(width: 600, height: 400)
}

import SwiftUI

struct ChangelogView: View {
    @Environment(\.dismiss) private var dismiss
    /// true = "Was ist neu"-Modus (nur aktuelle Version), false = vollständige Historie
    var onlyLatest: Bool = false

    private var displayedEntries: [Changelog.Entry] {
        onlyLatest ? Array(Changelog.entries.prefix(1)) : Changelog.entries
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: onlyLatest ? "gift.fill" : "clock.badge.checkmark.fill")
                    .font(.title2)
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 1) {
                    Text(onlyLatest
                         ? "Was ist neu in Version \(AppVersion.current)"
                         : "Versionshistorie")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("DTBackup Manager")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(onlyLatest ? "Los geht's" : "Schließen") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding()

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(displayedEntries) { entry in
                        EntryRow(entry: entry, showVersion: !onlyLatest)
                    }
                }
                .padding()
            }
        }
        .frame(width: 480, height: onlyLatest ? 320 : 420)
    }
}

// MARK: - Eintrag

private struct EntryRow: View {
    let entry: Changelog.Entry
    var showVersion: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showVersion {
                HStack(alignment: .firstTextBaseline) {
                    Text("Version \(entry.version)")
                        .font(.headline)
                    Spacer()
                    Text(entry.date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            ForEach(Array(entry.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: item.type == .feature
                          ? "star.fill" : "wrench.and.screwdriver.fill")
                        .font(.caption)
                        .foregroundStyle(item.type == .feature ? Color.blue : Color.orange)
                        .frame(width: 14)
                    Text(item.text)
                        .font(.callout)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

#Preview("Was ist neu") {
    ChangelogView(onlyLatest: true)
}

#Preview("Vollständige Historie") {
    ChangelogView(onlyLatest: false)
}

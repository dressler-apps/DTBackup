import SwiftUI

/// Referenz-Design für das App-Icon (Schild + Pfeil nach unten, blauer Hintergrund).
/// In Xcode: Preview öffnen → Rechtsklick auf Vorschau → „Save as PNG" → als AppIcon verwenden.
/// Größen für Assets.xcassets: 16, 32, 64, 128, 256, 512, 1024 px.
struct AppIconView: View {
    var size: CGFloat = 512

    var body: some View {
        ZStack {
            // Blauer Verlauf-Hintergrund
            RoundedRectangle(cornerRadius: size * 0.225)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.10, green: 0.54, blue: 1.00),
                            Color(red: 0.00, green: 0.33, blue: 0.83),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            // Weißes Schild
            Image(systemName: "shield.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.white)
                .padding(size * 0.10)

            // Blauer Pfeil nach unten (auf dem Schild)
            Image(systemName: "arrow.down")
                .resizable()
                .scaledToFit()
                .fontWeight(.heavy)
                .foregroundStyle(Color(red: 0.00, green: 0.33, blue: 0.83))
                .padding(size * 0.36)
        }
        .frame(width: size, height: size)
    }
}

#Preview("512 pt") {
    AppIconView(size: 512)
        .padding(40)
        .background(Color(nsColor: .windowBackgroundColor))
}

#Preview("128 pt") {
    AppIconView(size: 128)
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
}

import SwiftUI
import UIKit

/// Branded podcast square artwork (black square + white waveform, brand colors), shared across
/// the full-screen player, mini player, episode list rows, and Lock Screen / Control Center.
struct PodcastArtworkView: View {
    var size: CGFloat = 44
    var cornerRadius: CGFloat = 10

    var body: some View {
        ZStack {
            Color.black

            Image(systemName: "waveform")
                .font(.system(size: max(12, size * 0.44), weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Renders and caches the square podcast artwork once for `MPNowPlayingInfoCenter`.
@MainActor
enum PodcastArtworkRenderer {
    private static var cachedImage: UIImage?

    static func lockScreenImage() -> UIImage? {
        if let cachedImage {
            return cachedImage
        }

        let renderer = ImageRenderer(
            content: PodcastArtworkView(size: 512, cornerRadius: 0)
        )
        renderer.scale = 1.0
        renderer.isOpaque = true
        if let image = renderer.uiImage {
            cachedImage = image
            return image
        }
        return UIImage(named: "logo_dark_app_icon") ?? UIImage(named: "logo_light_app_icon")
    }
}

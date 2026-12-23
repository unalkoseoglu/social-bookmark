import SwiftUI

/// Renders a bookmark source's real logo (clipped to a circle) when available,
/// or a consistent black circle with a white SF Symbol for generic sources.
struct SourceIconView: View {
    let source: BookmarkSource
    var size: CGFloat = 24

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let assetName = source.logoAssetName {
                Image(assetName)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                ZStack {
                    Circle()
                        .fill(Color.black)

                    Image(systemName: source.systemIcon)
                        .font(.system(size: max(8, size * 0.46), weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
            }
        }
        .overlay(
            Circle()
                .strokeBorder(
                    colorScheme == .dark ? Color(.separator) : Color.black.opacity(0.08),
                    lineWidth: colorScheme == .dark ? 0.75 : 0.5
                )
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(source.displayName)
    }
}

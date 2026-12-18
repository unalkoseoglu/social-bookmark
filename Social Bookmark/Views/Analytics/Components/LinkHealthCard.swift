import SwiftUI

struct LinkHealthCard: View {
    let stats: LinkHealthStats
    let brokenLinks: [BookmarkSnapshot]
    var onBookmarkTap: ((BookmarkSnapshot) -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var summaryLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 20))
    }

    var body: some View {
        let percentageText = AnalyticsMetrics.formattedPercentage(ratio: stats.activePercentage)
        let activeLabel = LanguageManager.shared.localized("analytics.active_count %lld", Int64(stats.active))
        let toCheckLabel = LanguageManager.shared.localized("analytics.to_check_count %lld", Int64(stats.broken))

        VStack(alignment: .leading, spacing: 16) {
            Text(LanguageManager.shared.localized("analytics.link_health"))
                .font(.headline)
                .foregroundStyle(.primary)

            summaryLayout {
                ZStack {
                    Circle()
                        .stroke(Color(uiColor: .tertiarySystemFill), lineWidth: 8)

                    if stats.checking > 0 {
                        ProgressView()
                    } else {
                        Circle()
                            .trim(from: 0, to: stats.activePercentage)
                            .stroke(
                                stats.activePercentage > 0.9 ? Color.emerald : Color.orange,
                                style: StrokeStyle(lineWidth: 8, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))

                        Text(percentageText)
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)
                            .minimumScaleFactor(0.75)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                    }
                }
                .frame(width: 80, height: 80)

                VStack(alignment: .leading, spacing: 6) {
                    Label(activeLabel, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.emerald)
                        .font(.subheadline)

                    Label(toCheckLabel, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(LanguageManager.shared.localized("analytics.link_health")), \(percentageText), \(activeLabel), \(toCheckLabel)")

            if !brokenLinks.isEmpty {
                Divider()

                Text(LanguageManager.shared.localized("analytics.broken_links_title"))
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                let previewLinks = Array(brokenLinks.prefix(3))
                VStack(spacing: 0) {
                    ForEach(Array(previewLinks.enumerated()), id: \.element.id) { index, link in
                        Button {
                            onBookmarkTap?(link)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(link.title)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    if let url = link.url {
                                        Text(url)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }

                                Spacer(minLength: 8)

                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)

                        if index < previewLinks.count - 1 {
                            Divider()
                        }
                    }
                }

                if brokenLinks.count > 3 {
                    Text(LanguageManager.shared.localized("analytics.more_count %lld", Int64(brokenLinks.count - 3)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

import SwiftUI

struct OverviewCard: View {
    let total: Int
    let thisWeek: Int
    let favorites: Int
    let categories: Int
    let staleCount: Int
    var onStaleTap: (() -> Void)? = nil
    var onCategoriesTap: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var rawIconBoxSize: CGFloat = 36

    private var iconBoxSize: CGFloat {
        min(rawIconBoxSize, 48)
    }

    private var gridColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible())]
        }
        return [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(LanguageManager.shared.localized("analytics.overview.title"))
                .font(.headline)
                .foregroundStyle(.primary)

            LazyVGrid(columns: gridColumns, spacing: 14) {
                StatItem(
                    icon: "bookmark.fill",
                    title: LanguageManager.shared.localized("home.stat.total"),
                    value: "\(total)",
                    color: .blue
                )
                StatItem(
                    icon: "plus.circle.fill",
                    title: LanguageManager.shared.localized("home.stat.this_week"),
                    value: "\(thisWeek)",
                    color: .green
                )
                StatItem(
                    icon: "star.fill",
                    title: LanguageManager.shared.localized("common.favorites"),
                    value: "\(favorites)",
                    color: .orange
                )
                StatItem(
                    icon: "folder.fill",
                    title: LanguageManager.shared.localized("category_picker.title"),
                    value: "\(categories)",
                    color: .purple,
                    action: onCategoriesTap
                )
            }

            Divider()

            staleBookmarksRow
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var staleBookmarksRow: some View {
        let title = LanguageManager.shared.localized("analytics.stale_bookmarks")
        let rowContent = HStack(spacing: 12) {
            Image(systemName: "archivebox.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.brown)
                .frame(width: iconBoxSize, height: iconBoxSize)
                .background(Color.brown.opacity(0.15))
                .clipShape(.rect(cornerRadius: 10, style: .continuous))

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 8)

            Text("\(staleCount)")
                .font(.system(.headline, design: .rounded, weight: .bold))
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())

            if onStaleTap != nil {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())

        if let onStaleTap {
            Button(action: onStaleTap) {
                rowContent
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title), \(staleCount)")
        } else {
            rowContent
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(title), \(staleCount)")
        }
    }
}

struct StatItem: View {
    let icon: String
    let title: String
    let value: String
    let color: Color
    var action: (() -> Void)? = nil

    @ScaledMetric(relativeTo: .body) private var rawIconBoxSize: CGFloat = 36

    private var iconBoxSize: CGFloat {
        min(rawIconBoxSize, 48)
    }

    var body: some View {
        if let action {
            Button(action: action) {
                itemContent(showsDisclosure: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title), \(value)")
        } else {
            itemContent(showsDisclosure: false)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(title), \(value)")
        }
    }

    private func itemContent(showsDisclosure: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: iconBoxSize, height: iconBoxSize)
                .background(color.opacity(0.15))
                .clipShape(.rect(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

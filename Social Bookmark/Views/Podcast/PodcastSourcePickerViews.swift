import SwiftUI

// MARK: - Selected Sources Strip

struct PodcastSelectedSourcesStrip: View {
    let selectedItems: [PodcastSourceItem]
    let maxCount: Int
    let onRemove: (UUID) -> Void

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(languageManager.localized("podcast.sources"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Text("\(selectedItems.count)/\(maxCount)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(selectedItems.isEmpty ? Color.secondary : Color.indigo)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(
                        selectedItems.isEmpty
                            ? Color(.tertiarySystemFill)
                            : Color.indigo.opacity(0.14),
                        in: Capsule()
                    )
                    .accessibilityLabel(
                        languageManager.localized(
                            "podcast.sources.selected_count_a11y %lld %lld",
                            Int64(selectedItems.count),
                            Int64(maxCount)
                        )
                    )
            }

            if selectedItems.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.dashed")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    Text(languageManager.localized("podcast.sources.empty_hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(Color(.separator))
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(selectedItems) { item in
                            PodcastSelectedSourceChip(item: item) {
                                onRemove(item.id)
                            }
                        }
                    }
                    .padding(.vertical, 1)
                }
            }
        }
    }
}

private struct PodcastSelectedSourceChip: View {
    let item: PodcastSourceItem
    let onRemove: () -> Void

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: item.source.systemIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(item.source.color)
                .accessibilityHidden(true)

            Text(item.title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: 150, alignment: .leading)

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(languageManager.localized("podcast.sources.remove_format %@", item.title))
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.indigo.opacity(0.35), lineWidth: 1)
        )
    }
}

// MARK: - Search Bar

struct PodcastSourceSearchBar: View {
    @Binding var text: String
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(
                languageManager.localized("podcast.sources.search_placeholder"),
                text: $text
            )
            .font(.subheadline)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)
            .submitLabel(.search)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(languageManager.localized("podcast.sources.search_clear"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Filter Chips Bar

struct PodcastSourceFilterBar: View {
    let selectedFilter: PodcastSourceFilter
    let categories: [Category]
    let sources: [BookmarkSource]
    let onSelectFilter: (PodcastSourceFilter) -> Void
    let onAddLatestFiveFromCategory: (UUID) -> Void

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                PodcastSourceFilterChip(
                    title: languageManager.localized("podcast.sources.filter.all"),
                    icon: nil,
                    tint: .indigo,
                    isSelected: selectedFilter == .all
                ) {
                    onSelectFilter(.all)
                }

                PodcastSourceFilterChip(
                    title: languageManager.localized("smart.recent.title"),
                    icon: "clock",
                    tint: .indigo,
                    isSelected: selectedFilter == .recent
                ) {
                    onSelectFilter(.recent)
                }

                PodcastSourceFilterChip(
                    title: languageManager.localized("common.favorites"),
                    icon: "star.fill",
                    tint: .yellow,
                    isSelected: selectedFilter == .favorites
                ) {
                    onSelectFilter(.favorites)
                }

                PodcastSourceFilterChip(
                    title: languageManager.localized("smart.unread.title"),
                    icon: "book.closed",
                    tint: .indigo,
                    isSelected: selectedFilter == .unread
                ) {
                    onSelectFilter(.unread)
                }

                ForEach(categories) { category in
                    PodcastSourceFilterChip(
                        title: category.name,
                        icon: category.icon,
                        tint: category.color,
                        isSelected: selectedFilter == .category(category.id)
                    ) {
                        onSelectFilter(.category(category.id))
                    }
                    .contextMenu {
                        Button {
                            onAddLatestFiveFromCategory(category.id)
                        } label: {
                            Label(
                                languageManager.localized("podcast.sources.context_add_latest_five"),
                                systemImage: "plus.circle"
                            )
                        }
                    }
                }

                ForEach(sources) { source in
                    PodcastSourceFilterChip(
                        title: languageManager.localized(source.localizationKey),
                        icon: source.systemIcon,
                        tint: source.color,
                        isSelected: selectedFilter == .source(source)
                    ) {
                        onSelectFilter(.source(source))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
    }
}

private struct PodcastSourceFilterChip: View {
    let title: String
    let icon: String?
    let tint: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }

                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                isSelected
                    ? tint.opacity(0.18)
                    : Color(.secondarySystemGroupedBackground),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? tint : Color(.separator).opacity(0.45), lineWidth: isSelected ? 1.5 : 0.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Grouped Section Card

struct PodcastSourceSectionCard: View {
    let section: PodcastSourceSection
    let visibleItems: [PodcastSourceItem]
    let isExpanded: Bool
    let selectedIDs: Set<UUID>
    let isAtSelectionLimit: Bool
    let onToggleItem: (UUID) -> Void
    let onSelectLatestFive: () -> Void
    let onToggleExpand: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var languageManager = LanguageManager.shared

    private var sectionTitle: String {
        switch section.kind {
        case .category(_, let name, _, _):
            return name
        case .uncategorized:
            return languageManager.localized("podcast.sources.other_group")
        }
    }

    private var sectionIcon: String {
        switch section.kind {
        case .category(_, _, let icon, _):
            return icon
        case .uncategorized:
            return "tray.fill"
        }
    }

    private var sectionColor: Color {
        switch section.kind {
        case .category(_, _, _, let colorHex):
            return Color(hex: colorHex) ?? .indigo
        case .uncategorized:
            return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader

            VStack(spacing: 0) {
                ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Divider()
                            .padding(.leading, 72)
                    }

                    PodcastSourceRow(
                        item: item,
                        isSelected: selectedIDs.contains(item.id),
                        isDimmed: isAtSelectionLimit && !selectedIDs.contains(item.id)
                    ) {
                        onToggleItem(item.id)
                    }
                }

                if section.totalCount > PodcastStudioViewModel.groupPreviewLimit {
                    Divider()

                    Button(action: onToggleExpand) {
                        HStack(spacing: 6) {
                            Text(
                                isExpanded
                                    ? languageManager.localized("podcast.sources.show_less")
                                    : languageManager.localized("podcast.sources.see_all_count %lld", Int64(section.totalCount))
                            )
                            .font(.subheadline.weight(.medium))

                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(.indigo)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    @ViewBuilder
    private var sectionHeader: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitleBadge
                selectLatestFiveButton
            }
            .padding(.horizontal, 4)
        } else {
            HStack(spacing: 8) {
                sectionTitleBadge
                Spacer(minLength: 8)
                selectLatestFiveButton
            }
            .padding(.horizontal, 4)
        }
    }

    private var sectionTitleBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: sectionIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(sectionColor)
                .frame(width: 22, height: 22)
                .background(sectionColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)

            Text(sectionTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text("\(section.totalCount)")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color(.tertiarySystemFill), in: Capsule())
        }
    }

    private var selectLatestFiveButton: some View {
        Button(action: onSelectLatestFive) {
            Text(languageManager.localized("podcast.sources.select_latest_five"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.indigo)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.indigo.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint(languageManager.localized("podcast.sources.context_add_latest_five"))
    }
}

// MARK: - Source Row

struct PodcastSourceRow: View {
    let item: PodcastSourceItem
    let isSelected: Bool
    let isDimmed: Bool
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var languageManager = LanguageManager.shared
    @ScaledMetric(relativeTo: .body) private var rawThumbnailSize: CGFloat = 48

    private var thumbnailSize: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 52 : min(rawThumbnailSize, 60)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                BookmarkThumbnailView(
                    imageData: item.bookmark.imageData,
                    imageUrl: item.bookmark.imageUrls?.first,
                    source: item.source,
                    size: thumbnailSize,
                    cornerRadius: 10
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    metaRow
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.indigo : Color.secondary)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .opacity(isDimmed ? 0.45 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(
            languageManager.localized(
                isSelected ? "podcast.sources.selected_value" : "podcast.sources.not_selected_value"
            )
        )
    }

    @ViewBuilder
    private var metaRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 3) {
                sourceAndDateText
                if item.isLimitedContent {
                    limitedContentBadge
                }
            }
        } else {
            HStack(spacing: 6) {
                sourceAndDateText
                if item.isLimitedContent {
                    limitedContentBadge
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
    }

    private var sourceAndDateText: some View {
        HStack(spacing: 4) {
            Image(systemName: item.source.systemIcon)
                .font(.caption2)
                .foregroundStyle(item.source.color)
                .accessibilityHidden(true)

            Text(languageManager.localized(item.source.localizationKey))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if !item.relativeDate.isEmpty {
                Text("•")
                    .font(.caption)
                    .foregroundStyle(.quaternary)
                    .accessibilityHidden(true)

                Text(item.relativeDate)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var limitedContentBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "info.circle")
                .font(.caption2)
                .accessibilityHidden(true)
            Text(languageManager.localized("podcast.sources.limited_content"))
                .font(.caption2.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.orange.opacity(0.12), in: Capsule())
    }
}

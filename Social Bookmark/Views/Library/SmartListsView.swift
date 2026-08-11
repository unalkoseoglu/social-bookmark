import SwiftUI

/// Automatically maintained views over existing bookmark fields.
struct SmartListsOverview: View {
    @Bindable var viewModel: HomeViewModel

    private let columns = [
        GridItem(.adaptive(minimum: 150), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(LanguageManager.shared.localized("smart.overview.title"))
                        .font(.title2.bold())
                    Text(LanguageManager.shared.localized("smart.overview.subtitle"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(SmartListKind.allCases) { kind in
                        NavigationLink {
                            SmartListBookmarksView(kind: kind, viewModel: viewModel)
                        } label: {
                            SmartListCard(
                                kind: kind,
                                count: viewModel.smartListCount(for: kind)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
    }
}

private struct SmartListCard: View {
    let kind: SmartListKind
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: kind.icon)
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(kind.color)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Spacer()

                Text("\(count)")
                    .font(.title2.bold())
                    .contentTransition(.numericText())
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(kind.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(kind.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kind.title), \(count)")
        .accessibilityHint(kind.description)
    }
}

struct SmartListBookmarksView: View {
    let kind: SmartListKind
    @Bindable var viewModel: HomeViewModel

    @State private var searchText = ""
    @State private var bookmarkToOrganize: Bookmark?

    private var bookmarks: [Bookmark] {
        let matches = viewModel.bookmarks(for: kind)
        guard !searchText.isEmpty else { return matches }

        return matches.filter { bookmark in
            bookmark.title.localizedCaseInsensitiveContains(searchText) ||
            bookmark.note.localizedCaseInsensitiveContains(searchText) ||
            bookmark.tags.contains { $0.localizedCaseInsensitiveContains(searchText) }
        }
    }

    private var displayModels: [BookmarkDisplayModel] {
        bookmarks.map { bookmark in
            BookmarkDisplayModel(
                bookmark: bookmark,
                category: viewModel.categories.first { $0.id == bookmark.categoryId }
            )
        }
    }

    var body: some View {
        UnifiedBookmarkList(
            bookmarks: displayModels,
            viewModel: viewModel,
            showsQuickActions: true,
            onOrganize: { bookmarkToOrganize = $0 },
            emptyTitle: kind.emptyTitle,
            emptySubtitle: kind.emptyDescription,
            emptyIcon: kind.icon
        )
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: LanguageManager.shared.localized("smart.search_prompt")
        )
        .sheet(item: $bookmarkToOrganize) { bookmark in
            BookmarkCategoryAssignmentSheet(bookmark: bookmark, viewModel: viewModel)
        }
    }
}

private struct BookmarkCategoryAssignmentSheet: View {
    let bookmark: Bookmark
    @Bindable var viewModel: HomeViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Button {
                    assign(to: nil)
                } label: {
                    categoryRow(
                        title: LanguageManager.shared.localized("smart.inbox.title"),
                        subtitle: LanguageManager.shared.localized("smart.category.keep_in_inbox.description"),
                        icon: "tray.full",
                        color: .blue,
                        isSelected: bookmark.categoryId == nil
                    )
                }

                Section {
                    ForEach(viewModel.sortedCategories) { category in
                        Button {
                            assign(to: category.id)
                        } label: {
                            categoryRow(
                                title: category.name,
                                subtitle: nil,
                                icon: category.icon,
                                color: category.color,
                                isSelected: bookmark.categoryId == category.id
                            )
                        }
                    }
                }
            }
            .navigationTitle(LanguageManager.shared.localized("smart.category.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LanguageManager.shared.localized("common.cancel")) {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func assign(to categoryID: UUID?) {
        withAnimation {
            viewModel.assignBookmark(bookmark, to: categoryID)
        }
        dismiss()
    }

    private func categoryRow(
        title: String,
        subtitle: String?,
        icon: String,
        color: Color,
        isSelected: Bool
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if isSelected {
                Image(systemName: "checkmark")
                    .foregroundStyle(.blue)
            }
        }
        .contentShape(Rectangle())
    }
}

private extension SmartListKind {
    var title: String {
        LanguageManager.shared.localized("smart.\(rawValue).title")
    }

    var description: String {
        LanguageManager.shared.localized("smart.\(rawValue).description")
    }

    var emptyTitle: String {
        LanguageManager.shared.localized("smart.\(rawValue).empty_title")
    }

    var emptyDescription: String {
        LanguageManager.shared.localized("smart.\(rawValue).empty_description")
    }

    var icon: String {
        switch self {
        case .inbox: return "tray.full"
        case .unread: return "envelope.badge"
        case .favorites: return "star.fill"
        case .recent: return "clock.fill"
        case .neglected: return "hourglass"
        }
    }

    var color: Color {
        switch self {
        case .inbox: return .blue
        case .unread: return .indigo
        case .favorites: return .orange
        case .recent: return .green
        case .neglected: return .purple
        }
    }
}

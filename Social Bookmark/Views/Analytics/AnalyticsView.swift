import SwiftUI
import SwiftData

struct AnalyticsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var viewModel: AnalyticsViewModel

    @State private var selectedTab: AnalyticsTab = .general
    @State private var selectedCategory: Category?
    @State private var selectedSnapshot: BookmarkSnapshot?
    @State private var selectedFilter: FilterType?
    @EnvironmentObject private var sessionStore: SessionStore
    @Bindable var homeViewModel: HomeViewModel

    @ScaledMetric(relativeTo: .body) private var rawIconBoxSize: CGFloat = 34

    private var iconBoxSize: CGFloat {
        min(rawIconBoxSize, 44)
    }

    init(modelContext: ModelContext, homeViewModel: HomeViewModel) {
        self.homeViewModel = homeViewModel
        _viewModel = StateObject(wrappedValue: AnalyticsViewModel(modelContext: modelContext))
    }

    enum AnalyticsTab: String, CaseIterable {
        case general = "analytics.tabs.general"
        case time = "analytics.tabs.time"
        case categories = "analytics.tabs.categories"
    }

    enum FilterType: String, Identifiable {
        case stale = "analytics.filters.stale"
        case uncategorized = "common.uncategorized"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker(LanguageManager.shared.localized("analytics.title"), selection: $selectedTab) {
                    ForEach(AnalyticsTab.allCases, id: \.self) { tab in
                        Text(LanguageManager.shared.localized(tab.rawValue)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 12)

                ScrollView {
                    VStack(spacing: 16) {
                        if viewModel.isLoading {
                            VStack(spacing: 12) {
                                ProgressView()
                                    .scaleEffect(1.2)
                                Text(LanguageManager.shared.localized("analytics.calculating"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 300)
                        } else {
                            switch selectedTab {
                            case .general:
                                generalTabView
                            case .time:
                                timeTabView
                            case .categories:
                                categoryTabView
                            }
                        }
                    }
                    .padding()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground), ignoresSafeAreaEdges: .all)
            .navigationTitle(LanguageManager.shared.localized("analytics.title"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                Task {
                    await viewModel.refreshData()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task {
                            await viewModel.refreshData()
                        }
                    } label: {
                        if viewModel.isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(viewModel.isLoading)
                    .accessibilityLabel(LanguageManager.shared.localized("analytics.refresh"))
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button(LanguageManager.shared.localized("common.done")) {
                        dismiss()
                    }
                }
            }
            .sheet(item: $selectedCategory) { category in
                CategoryDetailView(category: category, viewModel: homeViewModel)
                    .environmentObject(sessionStore)
            }
            .sheet(item: $selectedSnapshot) { snapshot in
                snapshotDetailSheet(for: snapshot)
            }
            .sheet(item: $selectedFilter) { filter in
                AnalyticsFilteredListView(filterType: filter, homeViewModel: homeViewModel)
                    .environmentObject(sessionStore)
            }
        }
    }

    @ViewBuilder
    private func snapshotDetailSheet(for snapshot: BookmarkSnapshot) -> some View {
        let targetID = snapshot.id
        let descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate<Bookmark> { $0.id == targetID })

        if let bookmark = try? modelContext.fetch(descriptor).first {
            NavigationStack {
                BookmarkDetailView(bookmark: bookmark, viewModel: homeViewModel)
                    .environmentObject(sessionStore)
            }
        } else {
            NavigationStack {
                ContentUnavailableView(
                    LanguageManager.shared.localized("analytics.bookmark_not_found"),
                    systemImage: "bookmark.slash"
                )
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(LanguageManager.shared.localized("common.done")) {
                            selectedSnapshot = nil
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var generalTabView: some View {
        if viewModel.totalBookmarks == 0 {
            ContentUnavailableView {
                Label(
                    LanguageManager.shared.localized("analytics.empty.title"),
                    systemImage: "chart.bar.xaxis"
                )
            } description: {
                Text(LanguageManager.shared.localized("analytics.empty.description"))
            }
            .frame(maxWidth: .infinity, minHeight: 320)
        } else {
            OverviewCard(
                total: viewModel.totalBookmarks,
                thisWeek: viewModel.thisWeekCount,
                favorites: viewModel.favoriteCount,
                categories: viewModel.categoryCount,
                staleCount: viewModel.staleBookmarksCount,
                onStaleTap: { selectedFilter = .stale },
                onCategoriesTap: { selectedTab = .categories }
            )

            PlatformBreakdownCard(breakdown: viewModel.platformBreakdown)

            LinkHealthCard(stats: viewModel.linkHealth, brokenLinks: viewModel.brokenLinks) { snapshot in
                selectedSnapshot = snapshot
            }

            if viewModel.mostFavorited != nil {
                highlightCard
            }
        }
    }

    @ViewBuilder
    private var timeTabView: some View {
        Picker(LanguageManager.shared.localized("analytics.activity_window"), selection: $viewModel.activityWindow) {
            Text(LanguageManager.shared.localized("analytics.window.30")).tag(30)
            Text(LanguageManager.shared.localized("analytics.window.90")).tag(90)
        }
        .pickerStyle(.segmented)
        .onChange(of: viewModel.activityWindow) { _, _ in
            Task {
                await viewModel.refreshData()
            }
        }

        ActivityHeatmap(activity: viewModel.dailyActivity, windowDays: viewModel.activityWindow)

        TimeOfDayCard(breakdown: viewModel.timeOfDayBreakdown)

        let streakLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))

        VStack(spacing: 12) {
            streakLayout {
                StatCard(
                    title: LanguageManager.shared.localized("analytics.current_streak"),
                    value: "\(viewModel.currentStreak) \(LanguageManager.shared.localized("common.days"))",
                    icon: "flame.fill",
                    color: .orange
                )
                StatCard(
                    title: LanguageManager.shared.localized("analytics.longest_streak"),
                    value: "\(viewModel.longestStreak) \(LanguageManager.shared.localized("common.days"))",
                    icon: "trophy.fill",
                    color: .yellow
                )
            }

            if let activeDay = viewModel.mostActiveDay {
                StatCard(
                    title: LanguageManager.shared.localized("analytics.most_active_day"),
                    value: activeDay,
                    icon: "calendar.badge.clock",
                    color: .blue
                )
            }
        }
    }

    @ViewBuilder
    private var categoryTabView: some View {
        let total = viewModel.categoryBreakdown.reduce(0) { $0 + $1.count }

        VStack(alignment: .leading, spacing: 16) {
            Text(LanguageManager.shared.localized("analytics.category_analysis"))
                .font(.headline)
                .foregroundStyle(.primary)

            if viewModel.categoryBreakdown.isEmpty {
                Text(LanguageManager.shared.localized("analytics.no_categories"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.categoryBreakdown.enumerated()), id: \.element.id) { index, item in
                        let displayName = item.isUncategorized
                            ? LanguageManager.shared.localized("common.uncategorized")
                            : item.name
                        let ratio = AnalyticsMetrics.shareRatio(count: item.count, total: total)
                        let percentageText = AnalyticsMetrics.formattedPercentage(count: item.count, total: total)
                        let categoryColor = Color(hex: item.colorHex) ?? .blue

                        Button {
                            if item.isUncategorized {
                                selectedFilter = .uncategorized
                            } else {
                                let id = item.id
                                let descriptor = FetchDescriptor<Category>(predicate: #Predicate<Category> { $0.id == id })
                                if let category = try? modelContext.fetch(descriptor).first {
                                    selectedCategory = category
                                }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.icon)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(categoryColor)
                                    .frame(width: iconBoxSize, height: iconBoxSize)
                                    .background(categoryColor.opacity(0.15))
                                    .clipShape(.rect(cornerRadius: 8, style: .continuous))

                                VStack(alignment: .leading, spacing: 6) {
                                    ViewThatFits(in: .horizontal) {
                                        HStack(spacing: 8) {
                                            Text(displayName)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)

                                            Spacer(minLength: 8)

                                            Text("\(item.count) (\(percentageText))")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(displayName)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)

                                            Text("\(item.count) (\(percentageText))")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }

                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule()
                                                .fill(Color(uiColor: .tertiarySystemFill))
                                                .frame(height: 6)

                                            Capsule()
                                                .fill(categoryColor)
                                                .frame(width: geo.size.width * CGFloat(ratio), height: 6)
                                        }
                                    }
                                    .frame(height: 6)
                                }

                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(displayName)
                        .accessibilityValue("\(item.count), \(percentageText)")

                        if index < viewModel.categoryBreakdown.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var highlightCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(LanguageManager.shared.localized("analytics.highlights"))
                .font(.headline)
                .foregroundStyle(.primary)

            if let favorite = viewModel.mostFavorited {
                Button {
                    selectedSnapshot = favorite
                } label: {
                    HighlightRow(
                        title: LanguageManager.shared.localized("analytics.most_favorited"),
                        content: favorite.title,
                        icon: "star.fill",
                        color: .orange
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

struct HighlightRow: View {
    let title: String
    let content: String
    let icon: String
    let color: Color

    @ScaledMetric(relativeTo: .body) private var rawIconBoxSize: CGFloat = 34

    private var iconBoxSize: CGFloat {
        min(rawIconBoxSize, 44)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: iconBoxSize, height: iconBoxSize)
                .background(color.opacity(0.15))
                .clipShape(.rect(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(content)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(content)")
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    @ScaledMetric(relativeTo: .body) private var rawIconBoxSize: CGFloat = 28

    private var iconBoxSize: CGFloat {
        min(rawIconBoxSize, 38)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: iconBoxSize, height: iconBoxSize)
                    .background(color.opacity(0.15))
                    .clipShape(.rect(cornerRadius: 8, style: .continuous))

                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Text(value)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(.primary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(value)")
    }
}

struct AnalyticsFilteredListView: View {
    let filterType: AnalyticsView.FilterType
    let homeViewModel: HomeViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var sessionStore: SessionStore

    private var title: String {
        switch filterType {
        case .stale:
            return LanguageManager.shared.localized("analytics.stale_bookmarks")
        case .uncategorized:
            return LanguageManager.shared.localized("common.uncategorized")
        }
    }

    private var filteredBookmarks: [Bookmark] {
        switch filterType {
        case .stale:
            let sixMonthsAgo = Calendar.current.date(byAdding: .month, value: -6, to: Date()) ?? Date()
            return homeViewModel.bookmarks.filter { $0.createdAt <= sixMonthsAgo }
        case .uncategorized:
            return homeViewModel.bookmarks.filter { $0.categoryId == nil }
        }
    }

    private var emptyTitle: String {
        switch filterType {
        case .stale:
            return LanguageManager.shared.localized("analytics.filtered.stale.empty.title")
        case .uncategorized:
            return LanguageManager.shared.localized("analytics.filtered.uncategorized.empty.title")
        }
    }

    private var emptyDescription: String {
        switch filterType {
        case .stale:
            return LanguageManager.shared.localized("analytics.filtered.stale.empty.description")
        case .uncategorized:
            return LanguageManager.shared.localized("analytics.filtered.uncategorized.empty.description")
        }
    }

    private var emptyIcon: String {
        switch filterType {
        case .stale:
            return "archivebox"
        case .uncategorized:
            return "questionmark.folder"
        }
    }

    var body: some View {
        let displayModels = filteredBookmarks.map { bookmark in
            BookmarkDisplayModel(
                bookmark: bookmark,
                category: homeViewModel.categories.first { $0.id == bookmark.categoryId }
            )
        }

        NavigationStack {
            UnifiedBookmarkList(
                bookmarks: displayModels,
                viewModel: homeViewModel,
                totalBookmarks: displayModels,
                emptyTitle: emptyTitle,
                emptySubtitle: emptyDescription,
                emptyIcon: emptyIcon
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground), ignoresSafeAreaEdges: .all)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(LanguageManager.shared.localized("common.done")) {
                        dismiss()
                    }
                }
            }
        }
    }
}

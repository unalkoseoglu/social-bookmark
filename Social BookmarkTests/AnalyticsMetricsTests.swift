import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import Social_Bookmark

final class AnalyticsMetricsTests: XCTestCase {
    // MARK: - Share Ratio

    func testShareRatioUsesTotalNotMaxCount() {
        // 2 out of 8 total must be 0.25 (25%), not 1.0 even when 2 is the maximum platform count.
        XCTAssertEqual(AnalyticsMetrics.shareRatio(count: 2, total: 8), 0.25, accuracy: 0.0001)
        XCTAssertEqual(AnalyticsMetrics.shareRatio(count: 1, total: 8), 0.125, accuracy: 0.0001)
    }

    func testShareRatioHandlesZeroAndInvalidBounds() {
        XCTAssertEqual(AnalyticsMetrics.shareRatio(count: 0, total: 0), 0)
        XCTAssertEqual(AnalyticsMetrics.shareRatio(count: 5, total: 0), 0)
        XCTAssertEqual(AnalyticsMetrics.shareRatio(count: -2, total: 10), 0)
        XCTAssertEqual(AnalyticsMetrics.shareRatio(count: 15, total: 10), 1)
    }

    // MARK: - Rounded Percentage

    func testRoundedPercentageRoundsHalfUpInsteadOfTruncating() {
        // 1 / 8 = 12.5% -> 13 (previously Int(0.125 * 100) truncated to 12)
        XCTAssertEqual(AnalyticsMetrics.roundedPercentage(count: 1, total: 8), 13)
        XCTAssertEqual(AnalyticsMetrics.roundedPercentage(count: 2, total: 8), 25)
        XCTAssertEqual(AnalyticsMetrics.roundedPercentage(count: 2, total: 3), 67)
        XCTAssertEqual(AnalyticsMetrics.roundedPercentage(count: 0, total: 0), 0)
    }

    // MARK: - Locale-Aware Percentage Formatting

    func testFormattedPercentageRespectsLocaleConventions() {
        let trLocale = Locale(identifier: "tr_TR")
        let enLocale = Locale(identifier: "en_US")

        XCTAssertEqual(
            AnalyticsMetrics.formattedPercentage(count: 2, total: 8, locale: trLocale),
            "%25"
        )
        XCTAssertEqual(
            AnalyticsMetrics.formattedPercentage(count: 2, total: 8, locale: enLocale),
            "25%"
        )
        XCTAssertEqual(
            AnalyticsMetrics.formattedPercentage(count: 1, total: 8, locale: trLocale),
            "%13"
        )
        XCTAssertEqual(
            AnalyticsMetrics.formattedPercentage(count: 1, total: 8, locale: enLocale),
            "13%"
        )
    }

    // MARK: - Deterministic Breakdown Sorting

    func testPlatformBreakdownSortsByCountDescThenDisplayNameAsc() {
        let locale = Locale(identifier: "en_US")
        let unsorted: [PlatformCount] = [
            PlatformCount(source: .youtube, count: 2),
            PlatformCount(source: .github, count: 2),
            PlatformCount(source: .reddit, count: 5),
            PlatformCount(source: .linkedin, count: 2),
            PlatformCount(source: .medium, count: 1)
        ]

        let sorted = AnalyticsMetrics.sortPlatformBreakdown(unsorted, locale: locale)
        XCTAssertEqual(sorted.map(\.source), [.reddit, .github, .linkedin, .youtube, .medium])

        // Order must remain identical regardless of input permutation.
        for _ in 0..<10 {
            let shuffledSorted = AnalyticsMetrics.sortPlatformBreakdown(unsorted.shuffled(), locale: locale)
            XCTAssertEqual(shuffledSorted.map(\.source), sorted.map(\.source))
        }
    }

    func testCategoryBreakdownSortsByCountDescThenNameAsc() {
        let locale = Locale(identifier: "tr_TR")
        let unsorted: [CategoryCount] = [
            CategoryCount(id: UUID(), name: "Yazılım", icon: "chevron.left.forwardslash.chevron.right", colorHex: "#000000", count: 3),
            CategoryCount(id: UUID(), name: "Bilim", icon: "atom", colorHex: "#000000", count: 3),
            CategoryCount(id: UUID(), name: "Tasarım", icon: "paintbrush", colorHex: "#000000", count: 5),
            CategoryCount(id: UUID(), name: "AI", icon: "sparkles", colorHex: "#000000", count: 3),
            CategoryCount(id: UUID(), name: "Müzik", icon: "music.note", colorHex: "#000000", count: 1)
        ]

        let sorted = AnalyticsMetrics.sortCategoryBreakdown(unsorted, locale: locale)
        XCTAssertEqual(sorted.map(\.name), ["Tasarım", "AI", "Bilim", "Yazılım", "Müzik"])

        for _ in 0..<10 {
            let shuffledSorted = AnalyticsMetrics.sortCategoryBreakdown(unsorted.shuffled(), locale: locale)
            XCTAssertEqual(shuffledSorted.map(\.name), sorted.map(\.name))
        }
    }

    @MainActor
    func testAnalyticsViewModelBreakdownsAreDeterministicOnEqualCounts() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Bookmark.self, Category.self, configurations: config)
        let context = ModelContext(container)

        let catZ = Social_Bookmark.Category(name: "Zeta", icon: "folder", colorHex: "#111111")
        let catA = Social_Bookmark.Category(name: "Alpha", icon: "folder", colorHex: "#222222")
        let catM = Social_Bookmark.Category(name: "Mid", icon: "folder", colorHex: "#333333")
        context.insert(catZ)
        context.insert(catA)
        context.insert(catM)

        let b1 = Bookmark(title: "1", source: .youtube, categoryId: catZ.id)
        let b2 = Bookmark(title: "2", source: .github, categoryId: catA.id)
        let b3 = Bookmark(title: "3", source: .reddit, categoryId: catM.id)
        context.insert(b1)
        context.insert(b2)
        context.insert(b3)
        try context.save()

        let viewModel = AnalyticsViewModel(modelContext: context)
        await viewModel.refreshData()
        let firstPlatforms = viewModel.platformBreakdown.map(\.source)
        let firstCategories = viewModel.categoryBreakdown.map(\.name)

        XCTAssertEqual(firstCategories, ["Alpha", "Mid", "Zeta"])

        for _ in 0..<5 {
            await viewModel.refreshData()
            XCTAssertEqual(viewModel.platformBreakdown.map(\.source), firstPlatforms)
            XCTAssertEqual(viewModel.categoryBreakdown.map(\.name), firstCategories)
        }
    }

    // MARK: - ViewModel Snapshot ID Preservation

    @MainActor
    func testMostFavoritedCarriesExactBookmarkIDWhenTitlesCollide() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Bookmark.self, Category.self, configurations: config)
        let context = ModelContext(container)

        let older = Bookmark(title: "Duplicate Title", isFavorite: false)
        older.createdAt = Date(timeIntervalSince1970: 1_700_000_000)

        let favorited = Bookmark(title: "Duplicate Title", isFavorite: true)
        favorited.createdAt = Date(timeIntervalSince1970: 1_700_086_400)

        context.insert(older)
        context.insert(favorited)
        try context.save()

        let viewModel = AnalyticsViewModel(modelContext: context)
        await viewModel.refreshData()

        XCTAssertEqual(viewModel.mostFavorited?.id, favorited.id)
        XCTAssertNotEqual(viewModel.mostFavorited?.id, older.id)
        XCTAssertEqual(viewModel.mostFavorited?.title, "Duplicate Title")
    }

    // MARK: - ActivityHeatmap Axis Formatting & Anchors

    func testActivityHeatmapAxisDateLabelUsesDayAndAbbreviatedMonth() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 12))!

        XCTAssertEqual(
            ActivityHeatmap.axisDateLabel(date, locale: Locale(identifier: "tr_TR")),
            "19 Kas"
        )
        XCTAssertEqual(
            ActivityHeatmap.axisDateLabel(date, locale: Locale(identifier: "en_US")),
            "Nov 19"
        )
    }

    func testActivityHeatmapAxisLabelAnchorPreventsEdgeClipping() {
        XCTAssertEqual(ActivityHeatmap.axisLabelAnchor(index: 0, count: 5), .topLeading)
        XCTAssertEqual(ActivityHeatmap.axisLabelAnchor(index: 1, count: 5), .top)
        XCTAssertEqual(ActivityHeatmap.axisLabelAnchor(index: 2, count: 5), .top)
        XCTAssertEqual(ActivityHeatmap.axisLabelAnchor(index: 3, count: 5), .top)
        XCTAssertEqual(ActivityHeatmap.axisLabelAnchor(index: 4, count: 5), .topTrailing)
        XCTAssertEqual(ActivityHeatmap.axisLabelAnchor(index: 0, count: 1), .topLeading)
    }

    // MARK: - TimeOfDayCard Layout & Baseline Alignment

    func testTimeOfDayCardBarHeightScalingAndMinimums() {
        XCTAssertEqual(TimeOfDayCard.barHeight(for: 0, maxCount: 5, maxBarHeight: 100), 4, accuracy: 0.001)
        XCTAssertEqual(TimeOfDayCard.barHeight(for: 0, maxCount: 0, maxBarHeight: 100), 4, accuracy: 0.001)
        XCTAssertEqual(TimeOfDayCard.barHeight(for: 1, maxCount: 100, maxBarHeight: 100), 10, accuracy: 0.001)
        XCTAssertEqual(TimeOfDayCard.barHeight(for: 2, maxCount: 4, maxBarHeight: 100), 50, accuracy: 0.001)
        XCTAssertEqual(TimeOfDayCard.barHeight(for: 4, maxCount: 4, maxBarHeight: 100), 100, accuracy: 0.001)
    }

    @MainActor
    func testTimeOfDayCardBarsShareCommonBaselineWhenAfternoonLabelWraps() throws {
        let originalLanguage = LanguageManager.shared.currentLanguage
        if originalLanguage != .turkish {
            LanguageManager.shared.currentLanguage = .turkish
        }
        defer {
            if LanguageManager.shared.currentLanguage != originalLanguage {
                LanguageManager.shared.currentLanguage = originalLanguage
            }
        }

        let breakdown = [
            TimeOfDayCount(label: "morning", count: 2, icon: "sun.max.fill"),
            TimeOfDayCount(label: "afternoon", count: 3, icon: "sun.horizon.fill"),
            TimeOfDayCount(label: "evening", count: 1, icon: "moon.stars.fill"),
            TimeOfDayCount(label: "night", count: 2, icon: "sparkles")
        ]

        let scenarios: [(name: String, width: CGFloat, scheme: ColorScheme, typeSize: DynamicTypeSize)] = [
            ("se320_light", 288, .light, .large),
            ("se375_light", 343, .light, .large),
            ("se375_dark", 343, .dark, .large),
            ("se375_xxxl_light", 343, .light, .xxxLarge)
        ]

        for scenario in scenarios {
            let view = TimeOfDayCard(breakdown: breakdown)
                .frame(width: scenario.width)
                .padding(16)
                .background(Color(uiColor: .systemGroupedBackground))
                .environment(\.colorScheme, scenario.scheme)
                .environment(\.dynamicTypeSize, scenario.typeSize)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0

            let uiImage = try XCTUnwrap(renderer.uiImage, "Failed to render \(scenario.name)")
            let cgImage = try XCTUnwrap(uiImage.cgImage, "Missing CGImage for \(scenario.name)")

            let columnBaselines = try extractBarBottomRows(from: cgImage, columnCount: breakdown.count)
            XCTAssertEqual(columnBaselines.count, 4, "Expected 4 bar columns in \(scenario.name)")

            let referenceBaseline = try XCTUnwrap(columnBaselines.first)
            for (index, baselineY) in columnBaselines.enumerated() {
                XCTAssertLessThanOrEqual(
                    abs(baselineY - referenceBaseline),
                    1,
                    "Bar \(index) baseline (\(baselineY)) drifted from bar 0 (\(referenceBaseline)) in \(scenario.name)"
                )
            }
        }

        // Also verify accessibility horizontal layout renders cleanly without collapsing
        let a11yView = TimeOfDayCard(breakdown: breakdown)
            .frame(width: 343)
            .padding(16)
            .background(Color(uiColor: .systemGroupedBackground))
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .accessibility3)
        let a11yRenderer = ImageRenderer(content: a11yView)
        a11yRenderer.scale = 2.0
        let a11yImage = try XCTUnwrap(a11yRenderer.uiImage)
        XCTAssertGreaterThan(a11yImage.size.height, 200)
    }

    private func extractBarBottomRows(from cgImage: CGImage, columnCount: Int) throws -> [Int] {
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw XCTSkip("Could not create bitmap context")
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Inner content area excludes outer 16pt + card 16pt padding on each side (at 2x scale = 64px each side)
        let horizontalInset = min(width / 6, 64)
        let usableWidth = max(1, width - horizontalInset * 2)
        let columnWidth = usableWidth / columnCount

        var baselines: [Int] = []
        for col in 0..<columnCount {
            let startX = horizontalInset + col * columnWidth + columnWidth / 4
            let endX = horizontalInset + (col + 1) * columnWidth - columnWidth / 4
            var bottomBlueY: Int?

            for y in stride(from: height - 1, through: 0, by: -1) {
                var foundBlue = false
                for x in startX..<endX {
                    let offset = y * bytesPerRow + x * bytesPerPixel
                    let r = Int(pixels[offset])
                    let b = Int(pixels[offset + 2])
                    if b - r > 40 {
                        foundBlue = true
                        break
                    }
                }
                if foundBlue {
                    bottomBlueY = y
                    break
                }
            }

            let y = try XCTUnwrap(bottomBlueY, "No blue bar pixels detected in column \(col)")
            baselines.append(y)
        }
        return baselines
    }
}

import SwiftUI

struct TimeOfDayCard: View {
    let breakdown: [TimeOfDayCount]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption2) private var countLabelReserve: CGFloat = 20

    private let barPlotHeight: CGFloat = 100

    private var barAreaHeight: CGFloat {
        barPlotHeight + countLabelReserve + 4
    }

    static func barHeight(for count: Int, maxCount: Int, maxBarHeight: CGFloat = 100) -> CGFloat {
        guard count > 0 else { return 4 }
        let safeMax = max(1, maxCount)
        return max(10, CGFloat(count) / CGFloat(safeMax) * maxBarHeight)
    }

    var body: some View {
        let maxCount = max(1, breakdown.map(\.count).max() ?? 1)
        let total = breakdown.reduce(0) { $0 + $1.count }

        VStack(alignment: .leading, spacing: 16) {
            Text(LanguageManager.shared.localized("analytics.time_of_day_analysis"))
                .font(.headline)
                .foregroundStyle(.primary)

            if dynamicTypeSize.isAccessibilitySize {
                accessibilityBars(total: total)
            } else {
                compactVerticalBars(maxCount: maxCount)
            }

            if let peak = breakdown.max(by: { $0.count < $1.count }), peak.count > 0 {
                peakSummaryText(for: peak)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }

    private func compactVerticalBars(maxCount: Int) -> some View {
        VStack(spacing: 8) {
            // Layer 1: Plot area — all bars rise from a shared baseline with counts directly above each bar
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(breakdown) { item in
                    let barHeight = Self.barHeight(
                        for: item.count,
                        maxCount: maxCount,
                        maxBarHeight: barPlotHeight
                    )

                    VStack(spacing: 4) {
                        Text("\(item.count)")
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(barFillStyle(for: item.count))
                            .frame(height: barHeight)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(minHeight: barAreaHeight, alignment: .bottom)

            // Layer 2 & 3: Legend — single-row aligned icons + top-aligned labels that only grow downward
            VStack(spacing: 4) {
                HStack(alignment: .center, spacing: 12) {
                    ForEach(breakdown) { item in
                        Image(systemName: item.icon)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }

                HStack(alignment: .top, spacing: 12) {
                    ForEach(breakdown) { item in
                        Text(localizedSlotTitle(for: item))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
            }
        }
        .accessibilityRepresentation {
            HStack(spacing: 12) {
                ForEach(breakdown) { item in
                    let slotTitle = localizedSlotTitle(for: item)
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityElement()
                        .accessibilityLabel(slotTitle)
                        .accessibilityValue("\(item.count)")
                }
            }
        }
    }

    private func barFillStyle(for count: Int) -> AnyShapeStyle {
        if count > 0 {
            AnyShapeStyle(
                LinearGradient(
                    colors: [Color.blue.opacity(0.85), Color.blue.opacity(0.45)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        } else {
            AnyShapeStyle(Color(uiColor: .tertiarySystemFill))
        }
    }

    private func accessibilityBars(total: Int) -> some View {
        VStack(spacing: 12) {
            ForEach(breakdown) { item in
                let slotTitle = localizedSlotTitle(for: item)
                let ratio = AnalyticsMetrics.shareRatio(count: item.count, total: total)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: item.icon)
                            .font(.subheadline)
                            .foregroundStyle(.blue)

                        Text(slotTitle)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 8)

                        Text("\(item.count)")
                            .font(.subheadline.bold())
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color(uiColor: .tertiarySystemFill))
                                .frame(height: 8)

                            Capsule()
                                .fill(Color.blue)
                                .frame(width: geo.size.width * CGFloat(ratio), height: 8)
                        }
                    }
                    .frame(height: 8)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(slotTitle)
                .accessibilityValue("\(item.count)")
            }
        }
    }

    private func localizedSlotTitle(for item: TimeOfDayCount) -> String {
        LanguageManager.shared.localized("analytics.time.\(item.label.lowercased())")
    }

    @ViewBuilder
    private func peakSummaryText(for peak: TimeOfDayCount) -> some View {
        let raw = LanguageManager.shared.localized(
            "analytics.peak_time_template %@",
            localizedSlotTitle(for: peak)
        )
        if let attributed = try? AttributedString(markdown: raw) {
            Text(attributed)
        } else {
            Text(raw)
        }
    }
}

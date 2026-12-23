import SwiftUI
import Charts

struct ActivityHeatmap: View {
    let activity: [DateActivity]
    let windowDays: Int

    private var locale: Locale {
        LanguageManager.shared.currentLanguage.locale
    }

    var body: some View {
        let maxCount = max(1, activity.map(\.count).max() ?? 1)
        let title = LanguageManager.shared.localized("analytics.last_n_days_activity %lld", Int64(windowDays))

        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)

            activityChart(maxCount: maxCount)
                .frame(minHeight: 150)

            if let mostActive = activity.max(by: { $0.count < $1.count }), mostActive.count > 0 {
                Text(
                    LanguageManager.shared.localized(
                        "analytics.most_active_day_template %@",
                        formattedDate(mostActive.date)
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func activityChart(maxCount: Int) -> some View {
        let dateAxisTitle = LanguageManager.shared.localized("analytics.chart.date")
        let countAxisTitle = LanguageManager.shared.localized("analytics.chart.bookmarks")

        let baseChart = Chart(activity) { day in
            BarMark(
                x: .value(dateAxisTitle, day.date, unit: .day),
                y: .value(countAxisTitle, day.count)
            )
            .foregroundStyle(Color.blue.gradient)
            .cornerRadius(3)
            .accessibilityLabel(formattedDate(day.date))
            .accessibilityValue("\(day.count)")
        }
        .chartYScale(domain: 0...maxCount)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 7)) { value in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(
                    anchor: Self.axisLabelAnchor(index: value.index, count: value.count),
                    collisionResolution: .greedy
                ) {
                    if let date = value.as(Date.self) {
                        Text(Self.axisDateLabel(date, locale: locale))
                            .font(.caption2)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
        }

        if windowDays > 30, let latestDate = activity.last?.date {
            baseChart
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: 30 * 86_400)
                .chartScrollPosition(initialX: latestDate)
        } else {
            baseChart
        }
    }

    static func axisDateLabel(_ date: Date, locale: Locale) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
    }

    static func axisLabelAnchor(index: Int, count: Int) -> UnitPoint {
        if index <= 0 {
            return .topLeading
        }
        if count > 1, index >= count - 1 {
            return .topTrailing
        }
        return .top
    }

    private func formattedDate(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted)
                .locale(locale)
        )
    }
}

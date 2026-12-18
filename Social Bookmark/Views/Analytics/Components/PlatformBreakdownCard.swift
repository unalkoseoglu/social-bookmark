import SwiftUI

struct PlatformBreakdownCard: View {
    let breakdown: [PlatformCount]

    @ScaledMetric(relativeTo: .body) private var rawIconBoxSize: CGFloat = 34

    private var iconBoxSize: CGFloat {
        min(rawIconBoxSize, 44)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(LanguageManager.shared.localized("analytics.platform_analysis"))
                .font(.headline)
                .foregroundStyle(.primary)

            if breakdown.isEmpty {
                Text(LanguageManager.shared.localized("analytics.no_data"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding()
            } else {
                let total = breakdown.reduce(0) { $0 + $1.count }

                VStack(spacing: 12) {
                    ForEach(breakdown) { item in
                        let ratio = AnalyticsMetrics.shareRatio(count: item.count, total: total)
                        let percentageText = AnalyticsMetrics.formattedPercentage(count: item.count, total: total)
                        let barColor = item.source.color

                        HStack(spacing: 12) {
                            Image(systemName: item.source.systemIcon)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(barColor)
                                .frame(width: iconBoxSize, height: iconBoxSize)
                                .background(barColor.opacity(0.15))
                                .clipShape(.rect(cornerRadius: 8, style: .continuous))

                            VStack(alignment: .leading, spacing: 6) {
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 8) {
                                        Text(item.source.displayName)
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
                                        Text(item.source.displayName)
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
                                            .frame(height: 8)

                                        Capsule()
                                            .fill(barColor)
                                            .frame(width: geo.size.width * CGFloat(ratio), height: 8)
                                    }
                                }
                                .frame(height: 8)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(item.source.displayName)
                        .accessibilityValue("\(item.count), \(percentageText)")
                    }
                }
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

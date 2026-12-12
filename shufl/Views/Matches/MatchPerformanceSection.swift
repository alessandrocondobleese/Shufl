import Charts
import SwiftUI

struct MatchPerformanceSection: View {
    @Environment(CardCatalog.self) private var catalog

    let report: MatchAnalyticsReport
    var showVersionBreakdown: Bool = false
    var showDeckLeaderboard: Bool = false

    enum MatchupGrouping: String, CaseIterable, Identifiable {
        case archetype = "Archetype"
        case colors = "Colors"
        var id: String { rawValue }
    }

    @State private var matchupGrouping: MatchupGrouping = .archetype

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            kpiGrid
            if showDeckLeaderboard && report.deckRankings.count > 1 {
                deckLeaderboardCard
            }
            if report.trend.count >= 2 {
                winRateTrendChart
            }
            splitsComparisonCard
            matchupMatrixCard
            if showVersionBreakdown && report.byVersion.count > 1 {
                versionComparisonCard
            }
            if !report.keyCards.isEmpty {
                keyCardsCard
            }
        }
    }

    private var kpiGrid: some View {
        let sampleNote: String
        switch report.overall.confidence {
        case .low: sampleNote = "\(report.overall.recordString) · Small sample"
        case .moderate: sampleNote = "\(report.overall.recordString) · Medium sample"
        case .high: sampleNote = "\(report.overall.recordString) · Solid sample"
        }

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            StatMetricTile(
                title: "Win Rate",
                value: report.overall.winRate.percentFormatted,
                subtitle: sampleNote,
                tint: report.overall.winRate >= 0.5 ? .green : .red
            )
            StatMetricTile(
                title: "Games",
                value: "\(report.overall.total)",
                subtitle: streakLabel,
                tint: report.currentStreak > 0 ? .green : (report.currentStreak < 0 ? .red : .primary)
            )
            StatMetricTile(
                title: "Going 1st",
                value: report.goingFirst.total > 0 ? report.goingFirst.winRate.percentFormatted : "—",
                subtitle: report.goingFirst.total > 0 ? report.goingFirst.recordString : "No games"
            )
            StatMetricTile(
                title: "Going 2nd",
                value: report.goingSecond.total > 0 ? report.goingSecond.winRate.percentFormatted : "—",
                subtitle: report.goingSecond.total > 0 ? report.goingSecond.recordString : "No games"
            )
        }
    }

    private var streakLabel: String {
        if report.currentStreak > 0 { return "W\(report.currentStreak) streak" }
        if report.currentStreak < 0 { return "L\(abs(report.currentStreak)) streak" }
        return "Even"
    }

    private var deckLeaderboardCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Top Decks", systemImage: "trophy.fill")
                    .font(.headline)
                Spacer()
                Text("Best win rate & volume")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ForEach(Array(report.deckRankings.enumerated()), id: \.element.id) { idx, row in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text("#\(idx + 1)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 24, alignment: .leading)
                        Text(row.deckName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        confidenceBadge(row.record.confidence)
                        Spacer()
                        Text(row.record.recordString)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(row.record.winRate.percentFormatted)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(row.record.winRate >= 0.5 ? .green : .red)
                            .frame(width: 38, alignment: .trailing)
                    }

                    ProgressView(value: row.record.winRate)
                        .tint(row.record.winRate >= 0.5 ? .green : .red)

                    HStack(spacing: 12) {
                        Text("1st: \(row.goingFirst.total > 0 ? "\(row.goingFirst.winRate.percentFormatted) (\(row.goingFirst.recordString))" : "—")")
                        Text("2nd: \(row.goingSecond.total > 0 ? "\(row.goingSecond.winRate.percentFormatted) (\(row.goingSecond.recordString))" : "—")")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                if idx < report.deckRankings.count - 1 {
                    Divider()
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var winRateTrendChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Win Rate Trend")
                .font(.headline)

            Chart {
                RuleMark(y: .value("50%", 50))
                    .foregroundStyle(.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                ForEach(report.trend) { point in
                    LineMark(
                        x: .value("Game", point.matchIndex),
                        y: .value("Win Rate", point.cumulativeWinRate * 100)
                    )
                    .foregroundStyle(Color.accentColor)
                    .interpolationMethod(.monotone)

                    PointMark(
                        x: .value("Game", point.matchIndex),
                        y: .value("Win Rate", point.cumulativeWinRate * 100)
                    )
                    .foregroundStyle(point.outcome.accentColor)
                    .symbolSize(36)
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxisLabel("%")
            .frame(height: 150)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var splitsComparisonCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Turn Order & Mulligan Splits")
                .font(.headline)

            splitRow(label: "Going 1st", split: report.goingFirst, tint: .blue)
            splitRow(label: "Going 2nd", split: report.goingSecond, tint: .teal)
            Divider()
            splitRow(label: "Kept Hand", split: report.keptHand, tint: .green)
            splitRow(label: "Mulliganed", split: report.withMulligan, tint: .orange)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func splitRow(label: String, split: RecordSplit, tint: Color) -> some View {
        HStack {
            Text(label)
                .font(.subheadline.weight(.medium))
                .frame(width: 92, alignment: .leading)
            ProgressView(value: split.total > 0 ? split.winRate : 0)
                .tint(tint)
            Text(split.total > 0 ? "\(split.winRate.percentFormatted) (\(split.recordString))" : "—")
                .font(.caption.weight(.semibold).monospacedDigit())
                .frame(width: 92, alignment: .trailing)
                .foregroundStyle(split.total > 0 ? .primary : .secondary)
        }
    }

    private var matchupMatrixCard: some View {
        let rows = matchupGrouping == .archetype ? report.matchupsByArchetype : report.matchupsByColorPair

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Matchups")
                    .font(.headline)
                Spacer()
                Picker("Group", selection: $matchupGrouping) {
                    ForEach(MatchupGrouping.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
            }

            if rows.isEmpty {
                Text("Log matches to populate matchup records.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            ColorPipStack(colors: row.colors, pipSize: 10)
                            Text(row.label)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            confidenceBadge(row.record.confidence)
                            Spacer()
                            Text(row.record.recordString)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(row.record.winRate.percentFormatted)
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(row.record.winRate >= 0.5 ? .green : .red)
                                .frame(width: 38, alignment: .trailing)
                        }
                        ProgressView(value: row.record.winRate)
                            .tint(row.record.winRate >= 0.5 ? .green : .red)

                        HStack(spacing: 12) {
                            Text("1st: \(row.goingFirst.total > 0 ? "\(row.goingFirst.winRate.percentFormatted) (\(row.goingFirst.recordString))" : "—")")
                            Text("2nd: \(row.goingSecond.total > 0 ? "\(row.goingSecond.winRate.percentFormatted) (\(row.goingSecond.recordString))" : "—")")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func confidenceBadge(_ level: SampleConfidence) -> some View {
        let tint: Color = switch level {
        case .high: .green
        case .moderate: .blue
        case .low: .secondary
        }
        return Text(level.rawValue)
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .foregroundStyle(tint)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private var versionComparisonCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Performance by Deck Version")
                .font(.headline)

            ForEach(report.byVersion) { row in
                HStack {
                    Text("v\(row.versionNumber)")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .frame(width: 44, alignment: .leading)
                    ProgressView(value: row.record.winRate)
                        .tint(row.record.winRate >= 0.5 ? .green : .red)
                    Text("\(row.record.winRate.percentFormatted) (\(row.record.recordString))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .frame(width: 96, alignment: .trailing)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var keyCardsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Key / MVP Cards")
                .font(.headline)

            ForEach(report.keyCards.prefix(6)) { row in
                let card = catalog.card(for: row.cardCode)
                HStack(spacing: 10) {
                    if let card {
                        CardArtworkView(imageName: card.defaultVariant.imageName, size: .thumbnail, cornerRadius: 5)
                            .frame(width: 30)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(card?.name ?? row.cardCode)
                            .font(.subheadline.weight(.medium))
                        Text(row.cardCode)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(row.record.recordString) · \(row.record.winRate.percentFormatted)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(row.record.winRate >= 0.5 ? .green : .orange)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

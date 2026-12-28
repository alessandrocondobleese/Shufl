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

        var localizedName: String {
            switch self {
            case .archetype: String(localized: "Archetype")
            case .colors: String(localized: "Colors")
            }
        }
    }

    @State private var matchupGrouping: MatchupGrouping = .archetype
    @State private var selectedTrendIndex: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            kpiGrid
            if showDeckLeaderboard && report.deckRankings.count > 1 {
                deckLeaderboardCard
            }
            if report.trend.count >= 2 {
                winRateTrendChart
            } else if report.trend.count == 1 {
                HStack(spacing: 8) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .foregroundStyle(.secondary)
                    Text("Win Rate Trend · Log 1 more match to plot your trend")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
        let bounds = report.overall.wilsonBounds
        let sampleNote: String
        switch report.overall.confidence {
        case .low: sampleNote = String(localized: "\(report.overall.recordString) · Small sample")
        case .moderate: sampleNote = String(localized: "\(report.overall.recordString) · Medium sample")
        case .high: sampleNote = String(localized: "\(report.overall.recordString) · Solid sample")
        }

        let orderEdgeValue: String
        let orderEdgeSub: String
        let orderEdgeTint: Color
        let lowOrderSample = report.goingFirst.total < 3 || report.goingSecond.total < 3
        if report.goingFirst.total > 0 && report.goingSecond.total > 0 {
            let delta = report.goingFirst.winRate - report.goingSecond.winRate
            if abs(delta) < 0.03 {
                orderEdgeValue = String(localized: "Even")
                orderEdgeSub = String(localized: "1st \(report.goingFirst.winRate.percentFormatted) vs 2nd \(report.goingSecond.winRate.percentFormatted)")
                orderEdgeTint = .primary
            } else if delta > 0 {
                orderEdgeValue = String(localized: "1st +\(Int((delta * 100).rounded())) pp")
                orderEdgeSub = "\(report.goingFirst.recordString) vs \(report.goingSecond.recordString)"
                orderEdgeTint = lowOrderSample ? .secondary : .blue
            } else {
                orderEdgeValue = String(localized: "2nd +\(Int((-delta * 100).rounded())) pp")
                orderEdgeSub = "\(report.goingSecond.recordString) vs \(report.goingFirst.recordString)"
                orderEdgeTint = lowOrderSample ? .secondary : .teal
            }
        } else {
            orderEdgeValue = "—"
            orderEdgeSub = String(localized: "Need 1st & 2nd games")
            orderEdgeTint = .secondary
        }

        let overallTint: Color = report.overall.total < 5
            ? .primary
            : (report.overall.winRate >= 0.5 ? .green : .red)

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            StatMetricTile(
                title: "Win Rate",
                value: report.overall.winRate.percentFormatted,
                subtitle: sampleNote,
                tint: overallTint
            )
            StatMetricTile(
                title: "Games",
                value: "\(report.overall.total)",
                subtitle: streakLabel,
                tint: report.currentStreak > 0 ? .green : (report.currentStreak < 0 ? .red : .primary)
            )
            StatMetricTile(
                title: "1st vs 2nd Edge",
                value: orderEdgeValue,
                subtitle: orderEdgeSub,
                tint: orderEdgeTint
            )
            if report.overall.total >= 5 {
                StatMetricTile(
                    title: "True Win Rate",
                    value: "\(bounds.lower.percentFormatted)–\(bounds.upper.percentFormatted)",
                    subtitle: String(localized: "Expected range for \(report.overall.total) games"),
                    tint: .secondary
                )
            } else {
                StatMetricTile(
                    title: "Kept Hand Win Rate",
                    value: report.keptHand.total > 0 ? report.keptHand.winRate.percentFormatted : "—",
                    subtitle: report.keptHand.total > 0 ? report.keptHand.recordString : String(localized: "Log more games"),
                    tint: report.keptHand.total >= 5 && report.keptHand.winRate >= 0.5 ? .green : .secondary
                )
            }
        }
    }

    private var streakLabel: String {
        if report.currentStreak > 0 { return String(localized: "W\(report.currentStreak) streak") }
        if report.currentStreak < 0 { return String(localized: "L\(abs(report.currentStreak)) streak") }
        return String(localized: "Even")
    }

    private var deckLeaderboardCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label("Top Decks", systemImage: "trophy.fill")
                    .font(.headline)
                InfoPopoverButton(
                    title: "Top Decks Ranking",
                    message: "Decks are ranked by their conservative win-rate floor (Wilson lower bound) so a deck with 7-3 ranks above a lucky 1-0. The shaded band shows each deck's likely true win-rate range and the dot shows its observed win rate."
                )
                Spacer()
                Text("Ranked by consistency")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ForEach(Array(report.deckRankings.enumerated()), id: \.element.id) { idx, row in
                let wrBounds = row.record.wilsonBounds
                let rowTint: Color = row.record.total < 5
                    ? .secondary
                    : (row.record.winRate >= 0.5 ? .green : .red)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text("#\(idx + 1)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 24, alignment: .leading)
                        Text(row.deckName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        gameCountPill(row.record.total)
                        Spacer()
                        Text(row.record.recordString)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(row.record.winRate.percentFormatted)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(rowTint)
                            .frame(minWidth: 38, alignment: .trailing)
                    }

                    // Wilson Confidence Range Plot with 50% reference tick + observed Win Rate dot
                    GeometryReader { geo in
                        let w = geo.size.width
                        let lowX = w * CGFloat(wrBounds.lower)
                        let highX = w * CGFloat(wrBounds.upper)
                        let obsX = w * CGFloat(row.record.winRate)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.secondary.opacity(0.14))
                                .frame(height: 6)
                            Rectangle()
                                .fill(Color.secondary.opacity(0.5))
                                .frame(width: 1.5, height: 12)
                                .offset(x: w * 0.5 - 0.75)
                            Capsule()
                                .fill(rowTint.opacity(0.35))
                                .frame(width: max(4, highX - lowX), height: 6)
                                .offset(x: lowX)
                            Circle()
                                .fill(rowTint)
                                .frame(width: 9, height: 9)
                                .offset(x: max(0, min(w - 9, obsX - 4.5)))
                        }
                    }
                    .frame(height: 12)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.deckName): \(row.record.winRate.percentFormatted), record \(row.record.recordString)")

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

            HStack {
                Text("0% — 50% — 100%")
                Spacer()
                Text("Muted = <5 games")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var winRateTrendChart: some View {
        let showRollingTen = report.trend.count >= 10
        let xMax = max(2, report.trend.count)
        let xTicks: [Int] = {
            if xMax <= 6 { return Array(1...xMax) }
            let strideVal = max(1, Int((Double(xMax) / 5.0).rounded()))
            var ticks = Array(stride(from: 1, through: xMax, by: strideVal))
            if let last = ticks.last, last != xMax {
                if xMax - last < max(2, strideVal / 2) {
                    ticks[ticks.count - 1] = xMax
                } else {
                    ticks.append(xMax)
                }
            }
            return ticks
        }()
        let selectedPoint = selectedTrendIndex.flatMap { idx in
            report.trend.first(where: { $0.matchIndex == idx })
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Win Rate Trend")
                    .font(.headline)
                Spacer()
                Text("\(report.trend.count) games")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if let sel = selectedPoint {
                HStack(spacing: 8) {
                    Text("#\(sel.matchIndex)")
                        .font(.caption.weight(.bold).monospacedDigit())
                    Text(sel.outcome.displayName)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(sel.outcome.accentColor)
                    Text(sel.date, format: .dateTime.month().day())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Overall \(sel.cumulativeWinRate.percentFormatted)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                    if showRollingTen && sel.matchIndex >= 10 {
                        Text("· L10 \(sel.rollingTenWinRate.percentFormatted)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.indigo)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Chart {
                RuleMark(y: .value("50%", 50))
                    .foregroundStyle(.secondary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                if let selIdx = selectedTrendIndex {
                    RuleMark(x: .value("Selected", selIdx))
                        .foregroundStyle(Color.accentColor.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }

                ForEach(report.trend) { point in
                    LineMark(
                        x: .value("Game", point.matchIndex),
                        y: .value("Win Rate", point.cumulativeWinRate * 100),
                        series: .value("Series", "Overall")
                    )
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 2.2))
                    .interpolationMethod(.monotone)

                    if showRollingTen && point.matchIndex >= 10 {
                        LineMark(
                            x: .value("Game", point.matchIndex),
                            y: .value("Last 10", point.rollingTenWinRate * 100),
                            series: .value("Series", "Last 10")
                        )
                        .foregroundStyle(Color.indigo)
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        .interpolationMethod(.monotone)
                    }

                    PointMark(
                        x: .value("Game", point.matchIndex),
                        y: .value("Win Rate", point.cumulativeWinRate * 100)
                    )
                    .foregroundStyle(point.outcome.accentColor)
                    .symbol(by: .value("Outcome", point.outcome.rawValue))
                    .symbolSize(report.trend.count > 20 ? 22 : 36)
                }
            }
            .chartSymbolScale([
                MatchOutcome.win.rawValue: .circle,
                MatchOutcome.loss.rawValue: .cross,
                MatchOutcome.draw.rawValue: .diamond,
            ])
            .chartXScale(domain: 1...xMax)
            .chartXAxis {
                AxisMarks(values: xTicks) { val in
                    AxisGridLine()
                    AxisValueLabel {
                        if let idx = val.as(Int.self) {
                            Text("#\(idx)")
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { val in
                    AxisGridLine()
                    AxisValueLabel {
                        if let pct = val.as(Int.self) {
                            Text("\(pct)%")
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartXSelection(value: $selectedTrendIndex)
            .chartLegend(.hidden)
            .frame(height: 165)

            // Unified custom legend with distinct color-blind-safe shapes & strokes
            WrappingChipLayout(spacing: 12, lineSpacing: 4) {
                Label("Overall", systemImage: "minus")
                    .foregroundStyle(Color.accentColor)
                if showRollingTen {
                    Label("Last 10", systemImage: "ellipsis")
                        .foregroundStyle(Color.indigo)
                }
                Label("Win", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Label("Loss", systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
                if report.trend.contains(where: { $0.outcome == .draw }) {
                    Label("Draw", systemImage: "minus.diamond.fill")
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption2.weight(.semibold))

            if !showRollingTen {
                Text("Last 10 line unlocks at 10 games")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var splitsComparisonCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("1st vs 2nd & Mulligans")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                splitGridRow(label: "Going 1st", split: report.goingFirst, tint: .blue)
                splitGridRow(label: "Going 2nd (EX)", split: report.goingSecond, tint: .teal)
                Divider()
                splitGridRow(label: "Kept Hand", split: report.keptHand, tint: .green)
                splitGridRow(label: "Mulliganed", split: report.withMulligan, tint: .orange)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func splitGridRow(label: LocalizedStringKey, split: RecordSplit, tint: Color) -> some View {
        GridRow {
            Text(label)
                .font(.caption.weight(.medium))
            ProgressView(value: split.total > 0 ? split.winRate : 0)
                .tint(tint)
            Text(split.total > 0 ? "\(split.winRate.percentFormatted) (\(split.recordString))" : "—")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(split.total > 0 ? .primary : .secondary)
                .gridColumnAlignment(.trailing)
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
                        Text(mode.localizedName).tag(mode)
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
                    let matchupTint: Color = row.record.total < 5
                        ? .secondary
                        : (row.record.winRate >= 0.5 ? .green : .red)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            ColorPipStack(colors: row.colors, pipSize: 14)
                            Text(row.label)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            gameCountPill(row.record.total)
                            Spacer()
                            Text(row.record.recordString)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .layoutPriority(1)
                            Text(row.record.winRate.percentFormatted)
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(matchupTint)
                                .frame(minWidth: 38, alignment: .trailing)
                                .layoutPriority(1)
                        }
                        GeometryReader { geo in
                            let w = geo.size.width
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.secondary.opacity(0.14)).frame(height: 6)
                                Capsule().fill(matchupTint).frame(width: max(0, w * CGFloat(row.record.winRate)), height: 6)
                                Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1.5, height: 10).offset(x: w * 0.5 - 0.75)
                            }
                        }
                        .frame(height: 10)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.label): \(row.record.winRate.percentFormatted), record \(row.record.recordString)")

                        HStack(spacing: 12) {
                            Text("1st: \(row.goingFirst.total > 0 ? "\(row.goingFirst.winRate.percentFormatted) (\(row.goingFirst.recordString))" : "—")")
                            Text("2nd: \(row.goingSecond.total > 0 ? "\(row.goingSecond.winRate.percentFormatted) (\(row.goingSecond.recordString))" : "—")")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }

                HStack {
                    Text("0% — 50% — 100%")
                    Spacer()
                    Text("Muted = <5 games")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func gameCountPill(_ count: Int) -> some View {
        Text(count == 1 ? String(localized: "1 game") : String(localized: "\(count) games"))
            .font(.caption2.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(.secondary)
            .background(Color.secondary.opacity(0.14), in: Capsule())
    }

    private var versionComparisonCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Performance by Deck Version")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                ForEach(report.byVersion) { row in
                    let verTint: Color = row.record.total < 5
                        ? .secondary
                        : (row.record.winRate >= 0.5 ? .green : .red)
                    GridRow {
                        Text("v\(row.versionNumber)")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                        ProgressView(value: row.record.winRate)
                            .tint(verTint)
                        Text("\(row.record.winRate.percentFormatted) (\(row.record.recordString))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .gridColumnAlignment(.trailing)
                    }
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
                let cardTint: Color = row.record.total < 5
                    ? .secondary
                    : (row.record.winRate >= 0.5 ? .green : .red)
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
                        .foregroundStyle(cardTint)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

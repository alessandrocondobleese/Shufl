import Charts
import SwiftUI

struct AnalyticsOverviewTab: View {
    let deckName: String
    let report: DeckAnalyticsReport
    let briefing: TacticalDeckBriefing?
    let isGeneratingBriefing: Bool
    let onGenerateBriefing: () -> Void

    enum CurveDisplayMode: String, CaseIterable, Identifiable {
        case level = "Level"
        case cost = "Cost"
        var id: String { rawValue }
    }

    @State private var curveMode: CurveDisplayMode = .level

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            overviewKPIStrip
            tacticalBriefingCard
            curveChartSection
            compositionSection
        }
    }

    private var overviewKPIStrip: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 150), spacing: 10)],
            spacing: 10
        ) {
            StatMetricTile(
                title: "Main Deck",
                value: "\(report.mainDeckCount)/50",
                subtitle: "\(report.uniqueCardCount) unique cards",
                tint: report.mainDeckCount == 50 ? .green : .orange
            )
            StatMetricTile(
                title: "Avg Level",
                value: String(format: "%.2f", report.averageLevel),
                subtitle: "Avg Cost \(String(format: "%.2f", report.averageCost))"
            )
            StatMetricTile(
                title: "Burst Cards",
                value: "\(report.burstOdds.burstCount)",
                subtitle: "~\(String(format: "%.1f", report.burstOdds.expectedInSixShields)) expected in 6 Shields",
                tint: .pink
            )
            StatMetricTile(
                title: "Links",
                value: "\(report.linkSynergy.totalLinkPairCount) pairs",
                subtitle: report.linkSynergy.totalLinkedUnitCopies > 0
                    ? "\(report.linkSynergy.coveredLinkedUnitCopies)/\(report.linkSynergy.totalLinkedUnitCopies) units covered"
                    : "No Link units",
                tint: report.linkSynergy.orphanUnits.isEmpty ? .green : .orange
            )
            StatMetricTile(
                title: "Unit Avg AP / HP",
                value: report.unitCombatStats.unitCount > 0
                    ? String(format: "%.1f / %.1f", report.unitCombatStats.averageAP, report.unitCombatStats.averageHP)
                    : "—",
                subtitle: "\(report.unitCombatStats.unitCount) Units in Main"
            )
        }
    }

    private var tacticalBriefingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Label("Deck Summary", systemImage: "sparkles")
                    .font(.headline)
                Spacer()
                Button {
                    onGenerateBriefing()
                } label: {
                    HStack(spacing: 4) {
                        if isGeneratingBriefing {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: briefing == nil ? "sparkles" : "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                        }
                        Text(briefing == nil ? "Analyze" : "Refresh")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .foregroundStyle(Color.accentColor)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isGeneratingBriefing)
            }

            if let briefing {
                HStack(spacing: 6) {
                    Text(briefing.source == .appleIntelligence ? "On-Device AI" : "Smart Summary")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .foregroundStyle(briefing.source == .appleIntelligence ? .purple : .blue)
                        .background(
                            Capsule().fill((briefing.source == .appleIntelligence ? Color.purple : Color.blue).opacity(0.14))
                        )
                }

                Text(briefing.archetypeSummary)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)

                if !briefing.strengths.isEmpty {
                    briefingList(title: "Strengths", items: briefing.strengths, icon: "checkmark.circle.fill", tint: .green)
                }

                if !briefing.bottlenecks.isEmpty {
                    briefingList(title: "Watch Out", items: briefing.bottlenecks, icon: "exclamationmark.triangle.fill", tint: .orange)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Mulligan Guide")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 8) {
                            turnOrderChip("1st", color: .blue)
                            Text(briefing.mulliganGoingFirst)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(alignment: .top, spacing: 8) {
                            turnOrderChip("2nd", color: .teal)
                            Text(briefing.mulliganGoingSecond)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if !briefing.tuningSuggestions.isEmpty {
                    briefingList(title: "Ideas to Try", items: briefing.tuningSuggestions, icon: "lightbulb.fill", tint: .indigo)
                }

                if let matchupTakeaway = briefing.matchupTakeaway {
                    Label(matchupTakeaway, systemImage: "flag.checkered")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if isGeneratingBriefing {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Checking hands, curves, and synergies...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                Text("Get a quick overview of your deck's strengths, weak spots, and what hands to keep going 1st or 2nd.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func turnOrderChip(_ label: String, color: Color) -> some View {
        Text(label)
            .font(.caption2.weight(.bold))
            .frame(width: 36, height: 22)
            .foregroundStyle(.white)
            .background(color, in: Capsule())
    }

    private func briefingList(title: String, items: [String], icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(items, id: \.self) { text in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: icon)
                        .font(.caption)
                        .foregroundStyle(tint)
                        .padding(.top, 2)
                    Text(text)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private struct StackedCurveDatum: Identifiable {
        let value: Int
        let type: CardType
        let count: Int
        var id: String { "\(value)-\(type.rawValue)" }
    }

    private var curveChartSection: some View {
        let buckets = curveMode == .level ? report.levelCurve : report.costCurve
        let stackedData: [StackedCurveDatum] = buckets.flatMap { bucket in
            CardType.mainDeckTypes.compactMap { type in
                let count = bucket.countByType[type] ?? 0
                return count > 0 ? StackedCurveDatum(value: bucket.value, type: type, count: count) : nil
            }
        }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(curveMode.rawValue) Curve")
                    .font(.headline)
                Spacer()
                Picker("Curve", selection: $curveMode) {
                    ForEach(CurveDisplayMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }

            Chart(stackedData) { item in
                BarMark(
                    x: .value(curveMode.rawValue, "\(item.value)"),
                    y: .value("Count", item.count)
                )
                .foregroundStyle(by: .value("Type", item.type.displayName))
                .cornerRadius(4)
            }
            .chartForegroundStyleScale([
                CardType.unit.displayName: CardType.unit.accentColor,
                CardType.pilot.displayName: CardType.pilot.accentColor,
                CardType.command.displayName: CardType.command.accentColor,
                CardType.base.displayName: CardType.base.accentColor,
            ])
            .chartLegend(position: .bottom, spacing: 12)
            .frame(height: 190)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var compositionSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Deck Composition")
                .font(.headline)

            if !report.colorBreakdown.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Colors")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(report.colorBreakdown) { item in
                                let fraction = CGFloat(item.count) / CGFloat(max(report.mainDeckCount, 1))
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(item.color?.swiftUIColor ?? .gray)
                                    .frame(width: max(6, geo.size.width * fraction - 2))
                            }
                        }
                    }
                    .frame(height: 12)

                    WrappingChipLayout(spacing: 10, lineSpacing: 6) {
                        ForEach(report.colorBreakdown) { item in
                            let pct = Double(item.count) / Double(max(report.mainDeckCount, 1))
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(item.color?.swiftUIColor ?? .gray)
                                    .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.7))
                                    .frame(width: 9, height: 9)
                                Text("\(item.displayName): \(item.count) (\(pct.percentFormatted))")
                                    .font(.caption.monospacedDigit())
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Card Types")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(report.typeBreakdown) { item in
                    let pct = Double(item.count) / Double(max(report.mainDeckCount, 1))
                    HStack {
                        Label(item.type.displayName, systemImage: item.type.systemImage)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(item.type.accentColor)
                            .frame(width: 112, alignment: .leading)
                        ProgressView(value: pct)
                            .tint(item.type.accentColor)
                        Text("\(item.count) (\(pct.percentFormatted))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .frame(width: 68, alignment: .trailing)
                    }
                }

                if report.dualPilotCommandCount > 0 {
                    Label(
                        "Includes \(report.dualPilotCommandCount) dual Pilot/Command cards (Effective Pilots: \(report.totalPilotSlotCount), Commands: \(report.totalCommandSlotCount))",
                        systemImage: "info.circle"
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                }
            }

            if !report.zoneBreakdown.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Unit Zones")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    WrappingChipLayout(spacing: 8, lineSpacing: 6) {
                        ForEach(report.zoneBreakdown) { item in
                            CardBadgePill(label: "\(item.zone.displayName): \(item.count)", tint: .teal)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !report.traitCounts.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Top Traits")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(report.traitCounts.prefix(12)) { item in
                            CardBadgePill(label: "\(item.label) · \(item.count)", tint: .secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

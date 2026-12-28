import Charts
import SwiftUI

struct AnalyticsSynergiesTab: View {
    let report: DeckAnalyticsReport
    let synergy: AdvancedSynergyReport

    @State private var selectedCombatLevel: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            linkSynergySection
            traitEnablerSection
            burstAndEffectsSection
            combatEfficiencySection
        }
    }

    // MARK: - 1. Link Synergy Analyzer

    private var linkSynergySection: some View {
        let link = report.linkSynergy
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Link Pairs", systemImage: "link")
                    .font(.headline)
                Spacer()
                if link.totalLinkedUnitCopies > 0 {
                    Text("\(link.coverageRatio.percentFormatted) paired")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(link.orphanUnits.isEmpty ? .green : .orange)
                }
            }

            if !link.unitSynergies.isEmpty || link.totalPilotCopies > 0 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                    StatMetricTile(
                        title: "Active Links",
                        value: "\(link.totalLinkPairCount)",
                        subtitle: String(localized: "Unit–Pilot pairs"),
                        tint: link.totalLinkPairCount > 0 ? .green : .secondary
                    )
                    StatMetricTile(
                        title: "Link Units",
                        value: "\(link.coveredLinkedUnitCopies)/\(link.totalLinkedUnitCopies)",
                        subtitle: link.orphanUnits.isEmpty ? String(localized: "All paired") : String(localized: "\(link.orphanUnits.count) missing Pilot"),
                        tint: link.orphanUnits.isEmpty ? .primary : .orange
                    )
                    StatMetricTile(
                        title: "Link Pilots",
                        value: "\(link.linkedPilotCopies)/\(link.totalPilotCopies)",
                        subtitle: String(localized: "\(link.unlinkedPilots.count) unlinked")
                    )
                }
            }

            if link.unitSynergies.isEmpty {
                Text("No Units with Link requirements in your Main Deck yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(link.unitSynergies) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(item.unitCopies)× \(item.unit.name)")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if item.isOrphan {
                                Label("0 Pilots", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.orange)
                            } else {
                                Text("\(item.totalMatchingPilotCopies) Pilot copies")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.green)
                            }
                        }

                        Text("Requires: \(item.unit.link.displaySummary)")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if !item.matchingPilots.isEmpty {
                            WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                                ForEach(item.matchingPilots) { pilot in
                                    CardBadgePill(
                                        label: "\(pilot.count)× \(pilot.card.pilotName ?? pilot.card.name)",
                                        tint: .orange
                                    )
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 10) {
                                    Text("Playable Lv.\(item.targetLinkLevel) (Cost \(item.minCombinedCost))")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.primary)
                                    Text("Linked \(item.bestLinkedAP) AP / \(item.bestLinkedHP) HP")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.orange)
                                }
                                Text("By Lv.\(item.targetLinkLevel): 1st \(item.linkTurnOddsFirst.percentFormatted) · 2nd \(item.linkTurnOddsSecond.percentFormatted)")
                                Text("Opening 5 (w/ Mulligan): \(item.mulliganComboOdds.percentFormatted)")
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(item.isOrphan ? Color.orange.opacity(0.1) : Color.secondary.opacity(0.08))
                    )
                }
            }

            if !link.unlinkedPilots.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Pilots Without Matching Link Units", systemImage: "person.fill.questionmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(link.unlinkedPilots) { pilot in
                            CardBadgePill(label: "\(pilot.count)× \(pilot.card.name)", tint: .secondary)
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

    // MARK: - 2. Trait Enabler Matrix

    private var traitEnablerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Trait Support", systemImage: "tag.fill")
                    .font(.headline)
                Spacer()
                if !synergy.traitEnablers.isEmpty {
                    Text("\(synergy.underSupportedTraitPayoffs.count) low support")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(synergy.underSupportedTraitPayoffs.isEmpty ? .green : .orange)
                }
            }

            if synergy.traitEnablers.isEmpty {
                Text("None of your Main Deck cards need specific traits to trigger.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(synergy.traitEnablers) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("\(row.payoffCopies)× \(row.payoffCard.name)")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text("\(row.enablerCopies) matches")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(row.isUnderSupported ? .orange : .green)
                        }

                        WrappingChipLayout(spacing: 8, lineSpacing: 4) {
                            CardBadgePill(label: "(\(row.requiredTrait))", tint: row.isUnderSupported ? .orange : .blue)
                            Text("If drawn: \(row.openingEnablerOdds.percentFormatted) in Opening 5 · \(row.turnTwoEnablerOdds.percentFormatted) by Lv.\(row.targetLevel)")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(row.isUnderSupported ? Color.orange.opacity(0.1) : Color.secondary.opacity(0.08))
                    )
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 3. Burst by Card Type, Triggers & Keywords

    private var burstAndEffectsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Burst, Triggers & Keywords", systemImage: "bolt.shield.fill")
                .font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                Text("Chance of Burst in 6 Shields (\(report.burstOdds.burstCount) Burst cards)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                let zeroBurst = max(0, 1.0 - report.burstOdds.atLeastOne)
                let exactOne = max(0, report.burstOdds.atLeastOne - report.burstOdds.atLeastTwo)
                let exactTwo = max(0, report.burstOdds.atLeastTwo - report.burstOdds.atLeastThree)
                let threePlus = max(0, report.burstOdds.atLeastThree)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    StatMetricTile(
                        title: "Avg Bursts",
                        value: String(format: "%.1f", report.burstOdds.expectedInSixShields),
                        subtitle: String(localized: "Expected in 6 Shields"),
                        tint: .pink,
                        surface: .nested
                    )
                    StatMetricTile(
                        title: "1+ Burst",
                        value: report.burstOdds.atLeastOne.percentFormatted,
                        subtitle: String(localized: "0 Bursts: \(zeroBurst.percentFormatted)"),
                        tint: .pink,
                        surface: .nested
                    )
                }

                // Normalized Mini PMF breakdown (0, 1, 2, 3+ Bursts in 6 Shields)
                let burstBuckets: [(label: String, prob: Double, tint: Color)] = [
                    ("0", zeroBurst, Color.secondary),
                    ("1", exactOne, Color.pink.opacity(0.65)),
                    ("2", exactTwo, Color.pink.opacity(0.85)),
                    ("3+", threePlus, Color.pink),
                ]
                let maxBucketProb = max(0.45, burstBuckets.map(\.prob).max() ?? 0.45)
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(burstBuckets, id: \.label) { item in
                        let labelColor: Color = item.label == "0" ? .secondary : .pink
                        let barHeight = max(5, CGFloat(item.prob / maxBucketProb) * 52)
                        VStack(spacing: 3) {
                            Text(item.prob.percentFormatted)
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(labelColor)
                            ZStack(alignment: .bottom) {
                                Color.clear.frame(height: 56)
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(item.tint)
                                    .frame(height: barHeight)
                            }
                            Text("\(item.label) Burst")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(8)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    burstBuckets.map { "\($0.label) Burst: \($0.prob.percentFormatted)" }.joined(separator: ", ")
                )
            }

            if !synergy.burstByType.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Burst by Card Type (Chance of 1+ in 6 Shields)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                        ForEach(synergy.burstByType) { item in
                            GridRow {
                                Label(item.type.displayName, systemImage: item.type.systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(item.type.accentColor)
                                ProgressView(value: item.atLeastOneInSixShields, total: 1.0)
                                    .tint(item.type.accentColor)
                                Text("\(item.count)× · \(item.atLeastOneInSixShields.percentFormatted)")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .gridColumnAlignment(.trailing)
                            }
                        }
                    }
                }
            }

            if !report.keywordCounts.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Keywords")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(report.keywordCounts) { item in
                            KeywordGlossaryPill(
                                keywordName: item.keyword,
                                labelOverride: "\(item.keyword.rawValue) · \(item.count)"
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !report.triggerCounts.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Triggers")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(report.triggerCounts.prefix(12)) { item in
                            CardBadgePill(
                                label: "\(item.label) · \(item.count)",
                                tint: item.label == "Burst" ? .pink : .purple
                            )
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

    // MARK: - 4. Unit Combat Efficiency vs Format

    private struct CombatChartBar: Identifiable {
        let level: String
        let series: String
        let statTotal: Double
        var id: String { "\(level)-\(series)" }
    }

    private var combatEfficiencySection: some View {
        let yourDeckSeries = String(localized: "Your Deck")
        let formatAvgSeries = String(localized: "Format Avg")
        let bars: [CombatChartBar] = synergy.combatByLevel.flatMap { row in
            [
                CombatChartBar(level: "Lv.\(row.level)", series: yourDeckSeries, statTotal: row.deckStatTotal),
                CombatChartBar(level: "Lv.\(row.level)", series: formatAvgSeries, statTotal: row.formatStatTotal),
            ]
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Label("Unit Stats vs Format Avg", systemImage: "flame.fill")
                    .font(.headline)
                InfoPopoverButton(
                    title: "Unit Combat Efficiency",
                    message: "The chart compares your Units' average combined AP + HP at each Level against the format average. Efficiency (AP+HP/Cost) measures total combat stats gained per Resource spent."
                )
                Spacer()
            }

            if synergy.deckOverallEfficiency > 0 {
                let delta = synergy.deckOverallEfficiency - synergy.formatOverallEfficiency
                let sign = delta >= 0 ? "+" : ""
                Text("Cost Efficiency: \(String(format: "%.1f", synergy.deckOverallEfficiency)) AP+HP/Cost (\(sign)\(String(format: "%.1f", delta)) vs format)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(delta >= 0 ? .green : .orange)
            }

            if bars.isEmpty {
                Text("Add Units to compare your AP + HP curve against the average card at each Level.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                if let selLabel = selectedCombatLevel,
                   let selRow = synergy.combatByLevel.first(where: { "Lv.\($0.level)" == selLabel }) {
                    let sign = selRow.statTotalDelta >= 0 ? "+" : ""
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lv.\(selRow.level) (\(selRow.deckUnitCopies) copies): \(String(format: "%.1f", selRow.deckAverageAP)) AP / \(String(format: "%.1f", selRow.deckAverageHP)) HP (\(sign)\(String(format: "%.1f", selRow.statTotalDelta)) vs format)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(selRow.statTotalDelta >= 0 ? .green : .orange)
                        Text("Format avg: \(String(format: "%.1f", selRow.formatAverageAP)) AP / \(String(format: "%.1f", selRow.formatAverageHP)) HP")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                Chart {
                    if let selLabel = selectedCombatLevel {
                        RuleMark(x: .value("Selected", selLabel))
                            .foregroundStyle(Color.accentColor.opacity(0.35))
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                    ForEach(bars) { bar in
                        BarMark(
                            x: .value("Level", bar.level),
                            y: .value("Avg AP + HP", bar.statTotal)
                        )
                        .foregroundStyle(by: .value("Source", bar.series))
                        .position(by: .value("Source", bar.series))
                        .cornerRadius(4)
                        .opacity(selectedCombatLevel == nil || selectedCombatLevel == bar.level ? 1.0 : 0.4)
                    }
                }
                .chartYAxisLabel("Avg AP + HP")
                .chartYAxis {
                    AxisMarks(position: .leading) { val in
                        AxisGridLine()
                        AxisValueLabel {
                            if let num = val.as(Double.self) {
                                Text(String(format: "%.0f", num))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .chartXSelection(value: $selectedCombatLevel)
                .chartForegroundStyleScale([
                    yourDeckSeries: Color.accentColor,
                    formatAvgSeries: Color.secondary.opacity(0.75),
                ])
                .chartLegend(position: .bottom)
                .frame(height: 185)

                if !report.unitCombatStats.apDistribution.isEmpty {
                    Divider()
                    let ap3Plus = report.unitCombatStats.apDistribution.filter { $0.value >= 3 }.reduce(0) { $0 + $1.totalCount }
                    let ap5Plus = report.unitCombatStats.apDistribution.filter { $0.value >= 5 }.reduce(0) { $0 + $1.totalCount }
                    let hp4Plus = report.unitCombatStats.hpDistribution.filter { $0.value >= 4 }.reduce(0) { $0 + $1.totalCount }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("Unit Combat Breakpoints")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            InfoPopoverButton(
                                title: "Combat Breakpoints",
                                message: "3+ AP destroys an EX Base (3 HP) in one hit. 5+ AP clears most Main Deck Bases. 4+ HP lets a Unit survive common early 3 AP attacks."
                            )
                        }
                        WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                            CardBadgePill(label: String(localized: "3+ AP (EX Base): \(ap3Plus)"), tint: .orange)
                            CardBadgePill(label: String(localized: "5+ AP (Base): \(ap5Plus)"), tint: .red)
                            CardBadgePill(label: String(localized: "4+ HP (Survives 3 AP): \(hp4Plus)"), tint: .green)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

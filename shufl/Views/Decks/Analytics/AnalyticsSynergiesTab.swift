import Charts
import SwiftUI

struct AnalyticsSynergiesTab: View {
    let report: DeckAnalyticsReport
    let synergy: AdvancedSynergyReport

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
                        subtitle: "Unit–Pilot pairs",
                        tint: link.totalLinkPairCount > 0 ? .green : .secondary
                    )
                    StatMetricTile(
                        title: "Link Units",
                        value: "\(link.coveredLinkedUnitCopies)/\(link.totalLinkedUnitCopies)",
                        subtitle: link.orphanUnits.isEmpty ? "All paired" : "\(link.orphanUnits.count) missing Pilot",
                        tint: link.orphanUnits.isEmpty ? .primary : .orange
                    )
                    StatMetricTile(
                        title: "Link Pilots",
                        value: "\(link.linkedPilotCopies)/\(link.totalPilotCopies)",
                        subtitle: "\(link.unlinkedPilots.count) unlinked"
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

                            WrappingChipLayout(spacing: 8, lineSpacing: 4) {
                                Text("Playable Lv.\(item.targetLinkLevel) (Cost \(item.minCombinedCost))")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.primary)
                                Text("Linked \(item.bestLinkedAP) AP / \(item.bestLinkedHP) HP")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.orange)
                                Text("By Lv.\(item.targetLinkLevel): 1st \(item.linkTurnOddsFirst.percentFormatted) · 2nd \(item.linkTurnOddsSecond.percentFormatted)")
                                Text("Opening 5 (w/ Mull): \(item.mulliganComboOdds.percentFormatted)")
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

                        HStack(spacing: 8) {
                            CardBadgePill(label: "(\(row.requiredTrait))", tint: row.isUnderSupported ? .orange : .blue)
                            Text("Hand: \(row.openingEnablerOdds.percentFormatted)")
                            Text("By Lv.\(row.targetLevel): \(row.turnTwoEnablerOdds.percentFormatted)")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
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

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    StatMetricTile(title: "Avg Bursts", value: String(format: "%.2f", report.burstOdds.expectedInSixShields), subtitle: "Expected in 6 Shields", tint: .pink)
                    StatMetricTile(title: "1+ Burst", value: report.burstOdds.atLeastOne.percentFormatted, subtitle: "At least one", tint: .pink)
                    StatMetricTile(title: "2+ Bursts", value: report.burstOdds.atLeastTwo.percentFormatted, subtitle: "Two or more", tint: .pink)
                    StatMetricTile(title: "3+ Bursts", value: report.burstOdds.atLeastThree.percentFormatted, subtitle: "Three or more", tint: .pink)
                }
            }

            if !synergy.burstByType.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Burst by Card Type")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(synergy.burstByType) { item in
                        HStack {
                            Label(item.type.displayName, systemImage: item.type.systemImage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(item.type.accentColor)
                                .frame(width: 92, alignment: .leading)
                            ProgressView(value: item.shareOfBursts)
                                .tint(item.type.accentColor)
                            Text("\(item.count) (1+: \(item.atLeastOneInSixShields.percentFormatted))")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .frame(width: 96, alignment: .trailing)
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
                            CardBadgePill(label: "\(item.keyword.rawValue) · \(item.count)", tint: .indigo)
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
        let bars: [CombatChartBar] = synergy.combatByLevel.flatMap { row in
            [
                CombatChartBar(level: "Lv.\(row.level)", series: "Your Deck", statTotal: row.deckStatTotal),
                CombatChartBar(level: "Lv.\(row.level)", series: "Format Avg", statTotal: row.formatStatTotal),
            ]
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Unit Stats vs Average", systemImage: "flame.fill")
                    .font(.headline)
                Spacer()
                if synergy.deckOverallEfficiency > 0 {
                    let delta = synergy.deckOverallEfficiency - synergy.formatOverallEfficiency
                    let sign = delta >= 0 ? "+" : ""
                    Text("\(String(format: "%.1f", synergy.deckOverallEfficiency)) AP+HP/Cost (\(sign)\(String(format: "%.1f", delta)))")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(delta >= 0 ? .green : .orange)
                }
            }

            if bars.isEmpty {
                Text("Add Units to compare your AP + HP curve against the average card at each Level.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Chart(bars) { bar in
                    BarMark(
                        x: .value("Level", bar.level),
                        y: .value("Avg AP + HP", bar.statTotal)
                    )
                    .foregroundStyle(by: .value("Source", bar.series))
                    .position(by: .value("Source", bar.series))
                    .cornerRadius(4)
                }
                .chartForegroundStyleScale([
                    "Your Deck": Color.accentColor,
                    "Format Avg": Color.secondary.opacity(0.45),
                ])
                .chartLegend(position: .bottom)
                .frame(height: 175)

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
                            CardBadgePill(label: "3+ AP (EX Base): \(ap3Plus)", tint: .orange)
                            CardBadgePill(label: "5+ AP (Base): \(ap5Plus)", tint: .red)
                            CardBadgePill(label: "4+ HP (Survives 3 AP): \(hp4Plus)", tint: .green)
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

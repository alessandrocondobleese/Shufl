import Charts
import SwiftData
import SwiftUI

struct DeckAnalyticsView: View {
    @Environment(CardCatalog.self) private var catalog

    let deck: Deck

    enum CurveDisplayMode: String, CaseIterable, Identifiable {
        case level = "Level"
        case cost = "Cost"
        var id: String { rawValue }
    }

    enum CalcTargetMode: String, CaseIterable, Identifiable {
        case criteria = "Criteria"
        case cards = "Cards"
        case linkCombo = "Link Combo"
        var id: String { rawValue }
    }

    enum NumericComparison: String, CaseIterable, Identifiable {
        case any = "Any"
        case equal = "="
        case atMost = "≤"
        case atLeast = "≥"
        var id: String { rawValue }

        func matches(_ value: Int, target: Int) -> Bool {
            switch self {
            case .any: true
            case .equal: value == target
            case .atMost: value <= target
            case .atLeast: value >= target
            }
        }
    }

    enum QuickPreset: String, CaseIterable, Identifiable {
        case anyUnit = "Unit"
        case anyPilot = "Pilot"
        case anyBase = "Base"
        case anyBurst = "Burst"
        case earlyLevel = "Lv. ≤ 3"
        case lowCost = "Cost ≤ 2"
        var id: String { rawValue }
    }

    @State private var curveMode: CurveDisplayMode = .level
    @State private var calcMode: CalcTargetMode = .criteria

    // Criteria mode state
    @State private var activePreset: QuickPreset? = .anyPilot
    @State private var showAdvancedCriteria = false
    @State private var levelComparison: NumericComparison = .any
    @State private var levelTarget: Int = 3
    @State private var costComparison: NumericComparison = .any
    @State private var costTarget: Int = 2
    @State private var typeFilter: CardType? = .pilot
    @State private var colorFilter: GundamColor? = nil
    @State private var keywordFilter: CardKeywordName? = nil
    @State private var triggerFilter: String? = nil
    @State private var traitFilter: String? = nil
    @State private var showMatchingCards = false

    // Multi-card custom group mode state
    @State private var selectedCardCodes: Set<String> = []

    // Link combo mode state
    @State private var selectedComboUnitCode: String = ""

    // Shared probability controls
    @State private var calcGoingFirst = true
    @State private var calcMinCopies = 1

    private var resolved: [ResolvedDeckEntry] {
        deck.resolvedEntries(using: catalog)
    }

    private var report: DeckAnalyticsReport {
        DeckAnalytics.analyze(entries: resolved)
    }

    private var mainUniqueCards: [CardCount] {
        var map: [String: (Card, Int)] = [:]
        for entry in resolved where entry.section == .main {
            let current = map[entry.card.code]?.1 ?? 0
            map[entry.card.code] = (entry.card, current + entry.quantity)
        }
        return map.values
            .map { CardCount(card: $0.0, count: $0.1) }
            .sorted { ($0.card.level, $0.card.cost, $0.card.name) < ($1.card.level, $1.card.cost, $1.card.name) }
    }

    private var deckLevels: [Int] {
        Array(Set(mainUniqueCards.map(\.card.level))).sorted()
    }

    private var deckCosts: [Int] {
        Array(Set(mainUniqueCards.map(\.card.cost))).sorted()
    }

    private var deckColors: [GundamColor] {
        let present = Set(mainUniqueCards.compactMap(\.card.color))
        return GundamColor.allCases.filter { present.contains($0) }
    }

    private var criteriaHasAnyFilter: Bool {
        levelComparison != .any
            || costComparison != .any
            || typeFilter != nil
            || colorFilter != nil
            || keywordFilter != nil
            || triggerFilter != nil
            || traitFilter != nil
    }

    private var criteriaMatchedCards: [CardCount] {
        mainUniqueCards.filter { item in
            let card = item.card
            if !levelComparison.matches(card.level, target: levelTarget) { return false }
            if !costComparison.matches(card.cost, target: costTarget) { return false }
            if let typeFilter, !card.types.contains(typeFilter) { return false }
            if let colorFilter, card.color != colorFilter { return false }
            if let keywordFilter, !card.keywords.contains(where: { $0.name == keywordFilter }) { return false }
            if let triggerFilter, !card.triggers.contains(triggerFilter) { return false }
            if let traitFilter, !card.traits.contains(traitFilter) { return false }
            return true
        }
    }

    private var customSelectedCards: [CardCount] {
        mainUniqueCards.filter { selectedCardCodes.contains($0.card.code) }
    }

    var body: some View {
        ScrollView {
            if report.mainDeckCount == 0 {
                ContentUnavailableView(
                    "No Main Deck Cards",
                    systemImage: "chart.bar.xaxis",
                    description: Text("Add cards to your Main Deck to unlock curves, Link synergies, Burst odds, and hypergeometric probabilities.")
                )
                .padding(.top, 48)
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    overviewKPIStrip
                    curveChartSection
                    compositionSection
                    linkSynergySection
                    burstAndEffectsSection
                    hypergeometricCalculatorSection
                }
                .padding()
            }
        }
        .onAppear {
            if selectedCardCodes.isEmpty, let first = mainUniqueCards.first {
                selectedCardCodes = [first.card.code]
            }
            if selectedComboUnitCode.isEmpty {
                selectedComboUnitCode = report.linkSynergy.unitSynergies.first?.unit.code ?? ""
            }
            if let firstLevel = deckLevels.first, !deckLevels.contains(levelTarget) {
                levelTarget = firstLevel
            }
            if let firstCost = deckCosts.first, !deckCosts.contains(costTarget) {
                costTarget = firstCost
            }
        }
    }

    // MARK: - 1. KPI Strip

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

    // MARK: - 2. Cost & Level Curves (Swift Charts)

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

    // MARK: - 3. Color, Type, Zone & Traits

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

    // MARK: - 4. Link Synergy Analyzer

    private var linkSynergySection: some View {
        let synergy = report.linkSynergy
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Link Synergy Analyzer", systemImage: "link")
                    .font(.headline)
                Spacer()
                if synergy.totalLinkedUnitCopies > 0 {
                    Text("\(synergy.coverageRatio.percentFormatted) covered")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(synergy.orphanUnits.isEmpty ? .green : .orange)
                }
            }

            if !synergy.unitSynergies.isEmpty || synergy.totalPilotCopies > 0 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                    StatMetricTile(
                        title: "Active Links",
                        value: "\(synergy.totalLinkPairCount)",
                        subtitle: "Unit–Pilot pairs",
                        tint: synergy.totalLinkPairCount > 0 ? .green : .secondary
                    )
                    StatMetricTile(
                        title: "Link Units",
                        value: "\(synergy.coveredLinkedUnitCopies)/\(synergy.totalLinkedUnitCopies)",
                        subtitle: "\(synergy.orphanUnits.count) orphan",
                        tint: synergy.orphanUnits.isEmpty ? .primary : .orange
                    )
                    StatMetricTile(
                        title: "Link Pilots",
                        value: "\(synergy.linkedPilotCopies)/\(synergy.totalPilotCopies)",
                        subtitle: "\(synergy.unlinkedPilots.count) unlinked"
                    )
                }
            }

            if synergy.unitSynergies.isEmpty {
                Text("No Units with Link requirements in your Main Deck yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(synergy.unitSynergies) { item in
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

                            HStack(spacing: 12) {
                                Text("Opening 5 Combo: \(item.openingComboOdds.precisePercentFormatted)")
                                Text("With Mulligan: \(item.mulliganComboOdds.precisePercentFormatted)")
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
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

            if !synergy.unlinkedPilots.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Pilots Without Matching Link Units", systemImage: "person.fill.questionmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(synergy.unlinkedPilots) { pilot in
                            CardBadgePill(
                                label: "\(pilot.count)× \(pilot.card.name)",
                                tint: .secondary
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

    // MARK: - 5. Burst, Triggers & Keywords

    private var burstAndEffectsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Burst, Triggers & Keywords", systemImage: "bolt.shield.fill")
                .font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                Text("6-Shield Burst Probability (\(report.burstOdds.burstCount) Burst cards in deck)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    StatMetricTile(title: "Expected", value: String(format: "%.2f", report.burstOdds.expectedInSixShields), subtitle: "Avg in 6 Shields", tint: .pink)
                    StatMetricTile(title: "≥ 1 Burst", value: report.burstOdds.atLeastOne.percentFormatted, subtitle: "At least one", tint: .pink)
                    StatMetricTile(title: "≥ 2 Bursts", value: report.burstOdds.atLeastTwo.percentFormatted, subtitle: "Two or more", tint: .pink)
                    StatMetricTile(title: "≥ 3 Bursts", value: report.burstOdds.atLeastThree.percentFormatted, subtitle: "Three or more", tint: .pink)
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

    // MARK: - 6. Interactive 3-Mode Hypergeometric Calculator

    private var hypergeometricCalculatorSection: some View {
        let deckSize = max(report.mainDeckCount, 1)

        return VStack(alignment: .leading, spacing: 12) {
            Label("Hypergeometric Probability Calculator", systemImage: "function")
                .font(.headline)

            Picker("Target Mode", selection: $calcMode) {
                ForEach(CalcTargetMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            switch calcMode {
            case .criteria:
                criteriaBuilderControls(deckSize: deckSize)
            case .cards:
                multiCardSelectorControls(deckSize: deckSize)
            case .linkCombo:
                linkComboSelectorControls
            }

            if calcMode != .linkCombo {
                Stepper("At least \(calcMinCopies) cop\(calcMinCopies == 1 ? "y" : "ies")", value: $calcMinCopies, in: 1...5)
                    .font(.subheadline)
            }

            Toggle("Going 1st (vs Going 2nd draw offset)", isOn: $calcGoingFirst)
                .font(.subheadline)

            if calcMode == .linkCombo {
                if let synergy = report.linkSynergy.unitSynergies.first(where: { $0.unit.code == selectedComboUnitCode }) ?? report.linkSynergy.unitSynergies.first {
                    let turnPoints: [TurnProbability] = (0...6).map { turn in
                        let extra = calcGoingFirst ? 0 : 1
                        let seen = turn == 0 ? min(5, deckSize) : min(5 + turn + extra, deckSize)
                        let p = HypergeometricMath.comboProbability(
                            population: deckSize,
                            groupA: synergy.unitCopies,
                            groupB: synergy.totalMatchingPilotCopies,
                            draws: seen
                        )
                        return TurnProbability(turn: turn, cardsSeen: seen, probability: p)
                    }
                    probabilityOutputBlock(
                        copiesLabel: "\(synergy.unitCopies) Unit + \(synergy.totalMatchingPilotCopies) Pilot",
                        opening: synergy.openingComboOdds,
                        mulligan: synergy.mulliganComboOdds,
                        curve: turnPoints
                    )
                }
            } else {
                let hits = selectedSingleGroupHits
                let opening = HypergeometricMath.probabilityAtLeast(
                    population: deckSize,
                    successes: hits,
                    draws: min(5, deckSize),
                    minimum: calcMinCopies
                )
                let mulligan = HypergeometricMath.probabilityWithMulligan(
                    population: deckSize,
                    successes: hits,
                    handSize: min(5, deckSize),
                    minimum: calcMinCopies
                )
                let curve = HypergeometricMath.turnByTurnCurve(
                    population: deckSize,
                    successes: hits,
                    goingFirst: calcGoingFirst,
                    minimum: calcMinCopies,
                    maxTurn: 6
                )
                probabilityOutputBlock(
                    copiesLabel: "\(hits)/\(deckSize) hits",
                    opening: opening,
                    mulligan: mulligan,
                    curve: curve
                )
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func criteriaBuilderControls(deckSize: Int) -> some View {
        let matched = criteriaMatchedCards
        let matchedCopies = matched.reduce(0) { $0 + $1.count }

        return VStack(alignment: .leading, spacing: 10) {
            // Simple 1-tap quick presets
            VStack(alignment: .leading, spacing: 6) {
                Text("Quick Presets")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(QuickPreset.allCases) { preset in
                        let isSelected = activePreset == preset
                        Button {
                            applyPreset(preset)
                        } label: {
                            Text(preset.rawValue)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .foregroundStyle(isSelected ? .white : .primary)
                                .background(
                                    Capsule().fill(isSelected ? Color.accentColor : Color.secondary.opacity(0.12))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Optional collapsible Advanced Filters drawer
            DisclosureGroup(isExpanded: $showAdvancedCriteria) {
                VStack(alignment: .leading, spacing: 10) {
                    // Level exact / range row
                    HStack(spacing: 8) {
                        Text("Level")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .leading)

                        Picker("Level Op", selection: Binding(
                            get: { levelComparison },
                            set: { levelComparison = $0; activePreset = nil }
                        )) {
                            ForEach(NumericComparison.allCases) { op in
                                Text(op.rawValue).tag(op)
                            }
                        }
                        .pickerStyle(.segmented)

                        if levelComparison != .any {
                            Picker("Level Val", selection: Binding(
                                get: { levelTarget },
                                set: { levelTarget = $0; activePreset = nil }
                            )) {
                                ForEach(deckLevels, id: \.self) { lvl in
                                    Text("Lv.\(lvl)").tag(lvl)
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(minWidth: 68)
                        }
                    }

                    // Cost exact / range row
                    HStack(spacing: 8) {
                        Text("Cost")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .leading)

                        Picker("Cost Op", selection: Binding(
                            get: { costComparison },
                            set: { costComparison = $0; activePreset = nil }
                        )) {
                            ForEach(NumericComparison.allCases) { op in
                                Text(op.rawValue).tag(op)
                            }
                        }
                        .pickerStyle(.segmented)

                        if costComparison != .any {
                            Picker("Cost Val", selection: Binding(
                                get: { costTarget },
                                set: { costTarget = $0; activePreset = nil }
                            )) {
                                ForEach(deckCosts, id: \.self) { c in
                                    Text("C\(c)").tag(c)
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(minWidth: 68)
                        }
                    }

                    // Optional narrowers: Type, Color, Keyword, Trigger, Trait
                    WrappingChipLayout(spacing: 8, lineSpacing: 8) {
                        Menu {
                            Button("Any Type") { typeFilter = nil; activePreset = nil }
                            Divider()
                            ForEach(CardType.mainDeckTypes) { type in
                                Button(type.displayName) { typeFilter = type; activePreset = nil }
                            }
                        } label: {
                            criteriaMenuChip(
                                label: typeFilter.map { "Type: \($0.displayName)" } ?? "Type: Any",
                                isActive: typeFilter != nil
                            )
                        }

                        if deckColors.count > 1 {
                            Menu {
                                Button("Any Color") { colorFilter = nil; activePreset = nil }
                                Divider()
                                ForEach(deckColors) { color in
                                    Button(color.rawValue) { colorFilter = color; activePreset = nil }
                                }
                            } label: {
                                criteriaMenuChip(
                                    label: colorFilter.map { "Color: \($0.rawValue)" } ?? "Color: Any",
                                    isActive: colorFilter != nil
                                )
                            }
                        }

                        if !report.keywordCounts.isEmpty {
                            Menu {
                                Button("Any Keyword") { keywordFilter = nil; activePreset = nil }
                                Divider()
                                ForEach(report.keywordCounts) { item in
                                    Button("\(item.keyword.rawValue) (\(item.count))") { keywordFilter = item.keyword; activePreset = nil }
                                }
                            } label: {
                                criteriaMenuChip(
                                    label: keywordFilter.map { "Keyword: \($0.rawValue)" } ?? "Keyword: Any",
                                    isActive: keywordFilter != nil
                                )
                            }
                        }

                        if !report.triggerCounts.isEmpty {
                            Menu {
                                Button("Any Trigger") { triggerFilter = nil; activePreset = nil }
                                Divider()
                                ForEach(report.triggerCounts) { item in
                                    Button("\(item.label) (\(item.count))") { triggerFilter = item.label; activePreset = nil }
                                }
                            } label: {
                                criteriaMenuChip(
                                    label: triggerFilter.map { "Trigger: \($0)" } ?? "Trigger: Any",
                                    isActive: triggerFilter != nil
                                )
                            }
                        }

                        if !report.traitCounts.isEmpty {
                            Menu {
                                Button("Any Trait") { traitFilter = nil; activePreset = nil }
                                Divider()
                                ForEach(report.traitCounts) { item in
                                    Button("\(item.label) (\(item.count))") { traitFilter = item.label; activePreset = nil }
                                }
                            } label: {
                                criteriaMenuChip(
                                    label: traitFilter.map { "Trait: \($0)" } ?? "Trait: Any",
                                    isActive: traitFilter != nil
                                )
                            }
                        }

                        if criteriaHasAnyFilter {
                            Button {
                                resetCriteria()
                            } label: {
                                Label("Reset", systemImage: "xmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 8)
            } label: {
                HStack(spacing: 6) {
                    Label("Advanced Filters", systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    if activePreset == nil && criteriaHasAnyFilter {
                        Text("Custom")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(Color.accentColor)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                    }
                }
            }

            Divider()

            // Match summary + expandable matched card list
            DisclosureGroup(isExpanded: $showMatchingCards) {
                if matched.isEmpty {
                    Text("No cards in your Main Deck match all active criteria.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                } else {
                    WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(matched) { item in
                            CardBadgePill(label: "\(item.count)× \(item.card.name)", tint: .secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                }
            } label: {
                HStack(spacing: 6) {
                    Text("Matching Pool:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("\(matchedCopies)/\(deckSize) copies (\(matched.count) unique)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(matchedCopies > 0 ? Color.accentColor : Color.orange)
                }
            }
        }
        .padding(10)
        .background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func applyPreset(_ preset: QuickPreset) {
        resetCriteria()
        activePreset = preset
        switch preset {
        case .anyUnit:
            typeFilter = .unit
        case .anyPilot:
            typeFilter = .pilot
        case .anyBase:
            typeFilter = .base
        case .anyBurst:
            triggerFilter = "Burst"
        case .earlyLevel:
            levelComparison = .atMost
            levelTarget = 3
        case .lowCost:
            costComparison = .atMost
            costTarget = 2
        }
    }

    private func multiCardSelectorControls(deckSize: Int) -> some View {
        let selectedCopies = customSelectedCards.reduce(0) { $0 + $1.count }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Select 1 or more cards (\(selectedCopies)/\(deckSize) copies)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !selectedCardCodes.isEmpty {
                    Button("Clear") {
                        selectedCardCodes.removeAll()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
            }

            WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                ForEach(mainUniqueCards) { item in
                    let isSelected = selectedCardCodes.contains(item.card.code)
                    Button {
                        if isSelected {
                            selectedCardCodes.remove(item.card.code)
                        } else {
                            selectedCardCodes.insert(item.card.code)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.caption2)
                            Text("\(item.count)× \(item.card.name)")
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                        .background(
                            Capsule()
                                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var linkComboSelectorControls: some View {
        if report.linkSynergy.unitSynergies.isEmpty {
            Text("Add a Unit with a Link requirement to compute Unit + Pilot combo probabilities.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            Picker("Link Unit", selection: $selectedComboUnitCode) {
                ForEach(report.linkSynergy.unitSynergies) { syn in
                    Text("\(syn.unitCopies)× \(syn.unit.name) (\(syn.totalMatchingPilotCopies) pilots)")
                        .tag(syn.unit.code)
                }
            }
            .pickerStyle(.menu)
        }
    }

    private func criteriaMenuChip(label: String, isActive: Bool) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .foregroundStyle(isActive ? Color.accentColor : Color.primary)
        .background(
            Capsule().fill(isActive ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12))
        )
    }

    private func resetCriteria() {
        activePreset = nil
        levelComparison = .any
        costComparison = .any
        typeFilter = nil
        colorFilter = nil
        keywordFilter = nil
        triggerFilter = nil
        traitFilter = nil
    }

    private var selectedSingleGroupHits: Int {
        switch calcMode {
        case .criteria:
            return criteriaMatchedCards.reduce(0) { $0 + $1.count }
        case .cards:
            return customSelectedCards.reduce(0) { $0 + $1.count }
        case .linkCombo:
            return 0
        }
    }

    private func probabilityOutputBlock(
        copiesLabel: String,
        opening: Double,
        mulligan: Double,
        curve: [TurnProbability]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                StatMetricTile(title: "Opening 5", value: opening.precisePercentFormatted, subtitle: copiesLabel, tint: .blue)
                StatMetricTile(title: "With Mulligan", value: mulligan.precisePercentFormatted, subtitle: "Redraw 5", tint: .green)
            }

            Chart(curve) { point in
                AreaMark(
                    x: .value("Turn", point.turn == 0 ? "Hand" : "T\(point.turn)"),
                    y: .value("Probability", point.probability * 100)
                )
                .foregroundStyle(Color.accentColor.opacity(0.18))
                .interpolationMethod(.catmullRom)

                LineMark(
                    x: .value("Turn", point.turn == 0 ? "Hand" : "T\(point.turn)"),
                    y: .value("Probability", point.probability * 100)
                )
                .foregroundStyle(Color.accentColor)
                .interpolationMethod(.catmullRom)

                PointMark(
                    x: .value("Turn", point.turn == 0 ? "Hand" : "T\(point.turn)"),
                    y: .value("Probability", point.probability * 100)
                )
                .foregroundStyle(Color.accentColor)
            }
            .chartYScale(domain: 0...100)
            .chartYAxisLabel("%")
            .frame(height: 150)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 6) {
                ForEach(curve) { point in
                    VStack(spacing: 2) {
                        Text(point.turn == 0 ? "Hand (5)" : "T\(point.turn) (\(point.cardsSeen))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(point.probability.precisePercentFormatted)
                            .font(.caption.weight(.bold).monospacedDigit())
                    }
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }
}

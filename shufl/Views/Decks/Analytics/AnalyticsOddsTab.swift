import Charts
import SwiftUI

struct AnalyticsOddsTab: View {
    let resolvedEntries: [ResolvedDeckEntry]
    let report: DeckAnalyticsReport

    enum CalcTargetMode: String, CaseIterable, Identifiable {
        case criteria = "Filter"
        case cards = "Cards"
        case linkCombo = "Link Pair"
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

    @State private var calcMode: CalcTargetMode = .criteria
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

    @State private var selectedCardCodes: Set<String> = []
    @State private var selectedComboUnitCode: String = ""

    @State private var calcGoingFirst = true
    @State private var calcMinCopies = 1

    private var mainUniqueCards: [CardCount] {
        var map: [String: (Card, Int)] = [:]
        for entry in resolvedEntries where entry.section == .main {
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
        let deckSize = max(report.mainDeckCount, 1)

        VStack(alignment: .leading, spacing: 12) {
            Label("Draw Odds", systemImage: "function")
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
                Stepper("Draw at least \(calcMinCopies)", value: $calcMinCopies, in: 1...5)
                    .font(.subheadline)
            }

            Picker("Turn Order", selection: $calcGoingFirst) {
                Text("Going 1st").tag(true)
                Text("Going 2nd (EX)").tag(false)
            }
            .pickerStyle(.segmented)

            Text(calcGoingFirst
                 ? "Going 1st draws on Turn 1 (+1 card seen at each Level)."
                 : "Going 2nd starts with 1 EX Resource (1 Level ahead, 1 fewer card per Level).")
                .font(.caption)
                .foregroundStyle(.secondary)

            if calcMode == .linkCombo {
                if let synergy = report.linkSynergy.unitSynergies.first(where: { $0.unit.code == selectedComboUnitCode }) ?? report.linkSynergy.unitSynergies.first {
                    let turnPoints: [TurnProbability] = (0...6).map { turn in
                        let seen = min(5 + turn, deckSize)
                        let effLevel = calcGoingFirst ? turn : (turn + 1)
                        let lbl = turn == 0 ? (calcGoingFirst ? "Hand" : "Lv.1") : "T\(turn)·L\(effLevel)"
                        let p = HypergeometricMath.comboProbability(
                            population: deckSize,
                            groupA: synergy.unitCopies,
                            groupB: synergy.totalMatchingPilotCopies,
                            draws: seen
                        )
                        return TurnProbability(
                            turn: turn,
                            effectiveLevel: effLevel,
                            cardsSeen: seen,
                            probability: p,
                            label: lbl
                        )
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

    private func criteriaBuilderControls(deckSize: Int) -> some View {
        let matched = criteriaMatchedCards
        let matchedCopies = matched.reduce(0) { $0 + $1.count }

        return VStack(alignment: .leading, spacing: 10) {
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

            DisclosureGroup(isExpanded: $showAdvancedCriteria) {
                VStack(alignment: .leading, spacing: 10) {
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
                            Menu {
                                ForEach(deckLevels, id: \.self) { lvl in
                                    Button("Lv.\(lvl)") { levelTarget = lvl; activePreset = nil }
                                }
                            } label: {
                                CompactMenuButtonLabel(title: "Lv.\(levelTarget)")
                            }
                        }
                    }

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
                            Menu {
                                ForEach(deckCosts, id: \.self) { c in
                                    Button("Cost \(c)") { costTarget = c; activePreset = nil }
                                }
                            } label: {
                                CompactMenuButtonLabel(title: "C\(costTarget)")
                            }
                        }
                    }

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
                    Text("Matching Cards:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("\(matchedCopies)/\(deckSize) (\(matched.count) unique)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(matchedCopies > 0 ? Color.accentColor : Color.orange)
                }
            }
        }
        .padding(10)
        .background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
            Text("Add a Unit with a Link requirement to check Unit + Pilot draw odds.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            let activeSyn = report.linkSynergy.unitSynergies.first(where: { $0.unit.code == selectedComboUnitCode })
                ?? report.linkSynergy.unitSynergies.first
            HStack(spacing: 10) {
                Text("Link Unit")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Menu {
                    ForEach(report.linkSynergy.unitSynergies) { syn in
                        Button {
                            selectedComboUnitCode = syn.unit.code
                        } label: {
                            Text("\(syn.unitCopies)× \(syn.unit.name) (\(syn.totalMatchingPilotCopies) pilots)")
                        }
                    }
                } label: {
                    CompactMenuButtonLabel(
                        title: activeSyn.map { "\($0.unit.name) (\($0.totalMatchingPilotCopies)p)" } ?? "Choose Unit"
                    )
                }
            }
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
                    x: .value("Turn", point.label),
                    y: .value("Probability", point.probability * 100)
                )
                .foregroundStyle(Color.accentColor.opacity(0.18))
                .interpolationMethod(.catmullRom)

                LineMark(
                    x: .value("Turn", point.label),
                    y: .value("Probability", point.probability * 100)
                )
                .foregroundStyle(Color.accentColor)
                .interpolationMethod(.catmullRom)

                PointMark(
                    x: .value("Turn", point.label),
                    y: .value("Probability", point.probability * 100)
                )
                .foregroundStyle(Color.accentColor)
            }
            .chartYScale(domain: 0...100)
            .chartYAxisLabel("%")
            .frame(height: 155)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 6)], spacing: 6) {
                ForEach(curve) { point in
                    VStack(spacing: 2) {
                        Text("\(point.label) (\(point.cardsSeen))")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(point.probability.precisePercentFormatted)
                            .font(.caption.weight(.bold).monospacedDigit())
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }
}

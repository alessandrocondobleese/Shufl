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

        var localizedName: String {
            switch self {
            case .criteria: String(localized: "Filter")
            case .cards: String(localized: "Cards")
            case .linkCombo: String(localized: "Link Pair")
            }
        }
    }

    enum NumericComparison: String, CaseIterable, Identifiable {
        case any = "Any"
        case equal = "="
        case atMost = "≤"
        case atLeast = "≥"
        var id: String { rawValue }

        var localizedName: String {
            switch self {
            case .any: String(localized: "Any")
            case .equal: "="
            case .atMost: "≤"
            case .atLeast: "≥"
            }
        }

        func matches(_ value: Int, target: Int) -> Bool {
            switch self {
            case .any: true
            case .equal: value == target
            case .atMost: value <= target
            case .atLeast: value >= target
            }
        }
    }

    enum CurveAxisMode: String, CaseIterable, Identifiable {
        case byLevel = "By Level (1st vs 2nd)"
        case byTurn = "By Turn"
        var id: String { rawValue }

        var localizedName: String {
            switch self {
            case .byLevel: String(localized: "By Level (1st vs 2nd)")
            case .byTurn: String(localized: "By Turn")
            }
        }
    }

    enum QuickPreset: String, CaseIterable, Identifiable {
        case anyUnit = "Unit"
        case earlyUnit = "T1–2 Unit"
        case anyPilot = "Pilot"
        case anyBase = "Base"
        case blocker = "Blocker"
        case actionCmd = "Action Cmd"
        case anyBurst = "Burst"
        case earlyLevel = "Lv. ≤ 3"
        case lowCost = "Cost ≤ 2"
        var id: String { rawValue }

        var localizedName: String {
            switch self {
            case .anyUnit: "Unit"
            case .earlyUnit: String(localized: "T1–2 Unit")
            case .anyPilot: "Pilot"
            case .anyBase: "Base"
            case .blocker: "Blocker"
            case .actionCmd: String(localized: "Action Cmd")
            case .anyBurst: "Burst"
            case .earlyLevel: "Lv. ≤ 3"
            case .lowCost: String(localized: "Cost ≤ 2")
            }
        }
    }

    @State private var calcMode: CalcTargetMode = .criteria
    @State private var curveAxisMode: CurveAxisMode = .byLevel
    @State private var includeMulliganInCurve = false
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
    @State private var selectedOddsPointLabel: String? = nil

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
            HStack(spacing: 6) {
                Label("Draw Odds", systemImage: "function")
                    .font(.headline)
                InfoPopoverButton(
                    title: "Exact Draw Odds",
                    message: "Calculates the exact mathematical chance of drawing your chosen cards in your opening 5 cards, after a bottom-5 mulligan, or by each Level and Turn."
                )
            }

            Picker("Target Mode", selection: $calcMode) {
                ForEach(CalcTargetMode.allCases) { mode in
                    Text(mode.localizedName).tag(mode)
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
                 ? "Going 1st draws on Turn 1 (you see 1 extra card at each Level)."
                 : "Going 2nd starts with 1 EX Resource (reaches each Level 1 turn earlier, with 1 fewer draw).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if calcMode == .linkCombo {
                if let synergy = report.linkSynergy.unitSynergies.first(where: { $0.unit.code == selectedComboUnitCode }) ?? report.linkSynergy.unitSynergies.first {
                    let levelPoints: [TurnProbability] = (1...max(6, synergy.targetLinkLevel)).map { level in
                        let seen = HypergeometricMath.cardsSeenForLevel(level, goingFirst: calcGoingFirst, population: deckSize)
                        let lbl = "Lv.\(level)"
                        let p = HypergeometricMath.comboProbability(
                            population: deckSize,
                            groupA: synergy.unitCopies,
                            groupB: synergy.totalMatchingPilotCopies,
                            draws: seen
                        )
                        return TurnProbability(
                            turn: level,
                            effectiveLevel: level,
                            cardsSeen: seen,
                            probability: p,
                            label: lbl
                        )
                    }
                    let comparisonPoints: [TurnProbability] = (1...max(6, synergy.targetLinkLevel)).map { level in
                        let seen = HypergeometricMath.cardsSeenForLevel(level, goingFirst: !calcGoingFirst, population: deckSize)
                        let lbl = "Lv.\(level)"
                        let p = HypergeometricMath.comboProbability(
                            population: deckSize,
                            groupA: synergy.unitCopies,
                            groupB: synergy.totalMatchingPilotCopies,
                            draws: seen
                        )
                        return TurnProbability(turn: level, effectiveLevel: level, cardsSeen: seen, probability: p, label: lbl)
                    }
                    let linkProb = levelPoints.first(where: { $0.effectiveLevel == synergy.targetLinkLevel })?.probability ?? 0
                    probabilityOutputBlock(
                        copiesLabel: String(localized: "\(synergy.unitCopies) Unit + \(synergy.totalMatchingPilotCopies) Pilot (Lv.\(synergy.targetLinkLevel))"),
                        takeaway: String(localized: "You'll draw both \(synergy.unit.name) and a matching Pilot by Lv.\(synergy.targetLinkLevel) in \(linkProb.percentFormatted) of games (\(humanFrequencyPhrase(linkProb))). ★ marks Link-ready Level."),
                        opening: synergy.openingComboOdds,
                        mulligan: synergy.mulliganComboOdds,
                        shieldHits: nil,
                        deckSize: deckSize,
                        curve: levelPoints,
                        comparisonCurve: comparisonPoints,
                        showCurveControls: false,
                        highlightLevelLabel: "Lv.\(synergy.targetLinkLevel)"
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
                let curve: [TurnProbability] = {
                    switch curveAxisMode {
                    case .byLevel:
                        return HypergeometricMath.levelByLevelCurve(
                            population: deckSize,
                            successes: hits,
                            goingFirst: calcGoingFirst,
                            minimum: calcMinCopies,
                            maxLevel: 6,
                            includeMulligan: includeMulliganInCurve
                        )
                    case .byTurn:
                        return HypergeometricMath.turnByTurnCurve(
                            population: deckSize,
                            successes: hits,
                            goingFirst: calcGoingFirst,
                            minimum: calcMinCopies,
                            maxTurn: 6,
                            includeMulligan: includeMulliganInCurve
                        )
                    }
                }()
                let comparisonCurve: [TurnProbability]? = curveAxisMode == .byLevel
                    ? HypergeometricMath.levelByLevelCurve(
                        population: deckSize,
                        successes: hits,
                        goingFirst: !calcGoingFirst,
                        minimum: calcMinCopies,
                        maxLevel: 6,
                        includeMulligan: includeMulliganInCurve
                    )
                    : nil
                let samplePoint = curve.first(where: { $0.turn == 2 }) ?? curve.first
                let takeawayText: String = {
                    guard hits > 0 else {
                        return String(localized: "No cards in your Main Deck currently match this selection.")
                    }
                    if let pt = samplePoint {
                        return hits == 1
                            ? String(localized: "With 1 matching card, you'll draw at least \(calcMinCopies) by \(pt.label) in \(pt.probability.percentFormatted) of games (\(humanFrequencyPhrase(pt.probability))).")
                            : String(localized: "With \(hits) matching cards, you'll draw at least \(calcMinCopies) by \(pt.label) in \(pt.probability.percentFormatted) of games (\(humanFrequencyPhrase(pt.probability))).")
                    }
                    return hits == 1
                        ? String(localized: "With 1 matching card, you'll open at least \(calcMinCopies) in \(opening.percentFormatted) of hands.")
                        : String(localized: "With \(hits) matching cards, you'll open at least \(calcMinCopies) in \(opening.percentFormatted) of hands.")
                }()
                probabilityOutputBlock(
                    copiesLabel: String(localized: "\(hits)/\(deckSize) matching"),
                    takeaway: takeawayText,
                    opening: opening,
                    mulligan: mulligan,
                    shieldHits: hits,
                    deckSize: deckSize,
                    curve: curve,
                    comparisonCurve: comparisonCurve,
                    showCurveControls: true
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
            // If deck has 0 Pilots, auto-switch default preset so Odds doesn't open on 0/50
            if activePreset == .anyPilot && criteriaMatchedCards.isEmpty {
                activePreset = .earlyLevel
                typeFilter = nil
                levelComparison = .atMost
                levelTarget = 3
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
                            Text(preset.localizedName)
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
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Level")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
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
                        Picker("Level Op", selection: Binding(
                            get: { levelComparison },
                            set: { levelComparison = $0; activePreset = nil }
                        )) {
                            ForEach(NumericComparison.allCases) { op in
                                Text(op.localizedName).tag(op)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Cost")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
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
                        Picker("Cost Op", selection: Binding(
                            get: { costComparison },
                            set: { costComparison = $0; activePreset = nil }
                        )) {
                            ForEach(NumericComparison.allCases) { op in
                                Text(op.localizedName).tag(op)
                            }
                        }
                        .pickerStyle(.segmented)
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
                                label: typeFilter.map { String(localized: "Type: \($0.displayName)") } ?? String(localized: "Type: Any"),
                                isActive: typeFilter != nil
                            )
                        }

                        if deckColors.count > 1 {
                            Menu {
                                Button("Any Color") { colorFilter = nil; activePreset = nil }
                                Divider()
                                ForEach(deckColors) { color in
                                    Button(color.localizedName) { colorFilter = color; activePreset = nil }
                                }
                            } label: {
                                criteriaMenuChip(
                                    label: colorFilter.map { String(localized: "Color: \($0.localizedName)") } ?? String(localized: "Color: Any"),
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
                                    label: keywordFilter.map { String(localized: "Keyword: \($0.rawValue)") } ?? String(localized: "Keyword: Any"),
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
                                    label: triggerFilter.map { String(localized: "Trigger: \($0)") } ?? String(localized: "Trigger: Any"),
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
                                    label: traitFilter.map { String(localized: "Trait: \($0)") } ?? String(localized: "Trait: Any"),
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
                        title: activeSyn.map { "\($0.unit.name) (\($0.totalMatchingPilotCopies) Pilots)" } ?? String(localized: "Choose Unit")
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
                .font(.caption2.weight(.semibold))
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
        case .earlyUnit:
            typeFilter = .unit
            levelComparison = .atMost
            levelTarget = 2
        case .anyPilot:
            typeFilter = .pilot
        case .anyBase:
            typeFilter = .base
        case .blocker:
            keywordFilter = .blocker
        case .actionCmd:
            typeFilter = .command
            triggerFilter = "Action"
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

    private func humanFrequencyPhrase(_ probability: Double) -> String {
        if probability >= 0.995 { return String(localized: "virtually every game") }
        if probability >= 0.95 { return String(localized: "nearly every game") }
        if probability > 0 && probability < 0.05 { return String(localized: "rare, <1 in 10") }
        let inTen = max(1, min(9, Int((probability * 10).rounded())))
        return String(localized: "about \(inTen) in 10")
    }

    private struct OddsSeriesPoint: Identifiable {
        let axisLabel: String
        let detailLabel: String
        let series: String
        let probability: Double
        var id: String { "\(series)-\(axisLabel)" }
    }

    private func probabilityOutputBlock(
        copiesLabel: String,
        takeaway: String,
        opening: Double,
        mulligan: Double,
        shieldHits: Int?,
        deckSize: Int,
        curve: [TurnProbability],
        comparisonCurve: [TurnProbability]?,
        showCurveControls: Bool,
        highlightLevelLabel: String? = nil
    ) -> some View {
        let primarySeriesName = calcGoingFirst ? String(localized: "Going 1st") : String(localized: "Going 2nd (EX)")
        let secondarySeriesName = calcGoingFirst ? String(localized: "Going 2nd (EX)") : String(localized: "Going 1st")
        let useLevelAxis = (comparisonCurve != nil)
        let chartSeries: [OddsSeriesPoint] = {
            var rows = curve.map {
                OddsSeriesPoint(
                    axisLabel: useLevelAxis ? "Lv.\($0.effectiveLevel)" : $0.label,
                    detailLabel: $0.label,
                    series: primarySeriesName,
                    probability: $0.probability * 100
                )
            }
            if let comp = comparisonCurve {
                rows.append(contentsOf: comp.map {
                    OddsSeriesPoint(
                        axisLabel: useLevelAxis ? "Lv.\($0.effectiveLevel)" : $0.label,
                        detailLabel: $0.label,
                        series: secondarySeriesName,
                        probability: $0.probability * 100
                    )
                })
            }
            return rows
        }()
        let selectedPrimary = selectedOddsPointLabel.flatMap { lbl in
            chartSeries.first(where: { $0.series == primarySeriesName && $0.axisLabel == lbl })
        }
        let selectedSecondary = selectedOddsPointLabel.flatMap { lbl in
            chartSeries.first(where: { $0.series == secondarySeriesName && $0.axisLabel == lbl })
        }

        return VStack(alignment: .leading, spacing: 10) {
            Text(takeaway)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 10) {
                StatMetricTile(title: "Opening 5", value: opening.precisePercentFormatted, subtitle: copiesLabel, tint: .blue, surface: .nested)
                StatMetricTile(title: "With Mulligan", value: mulligan.precisePercentFormatted, subtitle: String(localized: "Redraw opening 5"), tint: .green, surface: .nested)
            }

            if let hits = shieldHits, hits > 0 {
                let inShields = HypergeometricMath.probabilityAtLeast(
                    population: deckSize,
                    successes: hits,
                    draws: min(6, deckSize),
                    minimum: 1
                )
                let allTrapped = hits <= 6
                    ? HypergeometricMath.probabilityAllInShields(population: deckSize, copies: hits)
                    : 0
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Label("At least 1 in 6 Shields: \(inShields.precisePercentFormatted)", systemImage: "shield.fill")
                            .foregroundStyle(.pink)
                        if hits <= 4 {
                            Spacer()
                            Text("All \(hits) trapped in Shields: \(allTrapped.precisePercentFormatted)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Label("At least 1 in 6 Shields: \(inShields.precisePercentFormatted)", systemImage: "shield.fill")
                            .foregroundStyle(.pink)
                        if hits <= 4 {
                            Text("All \(hits) trapped in Shields: \(allTrapped.precisePercentFormatted)")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.caption2.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.pink.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if showCurveControls {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(CurveAxisMode.allCases) { axis in
                            Button(axis.localizedName) { curveAxisMode = axis }
                        }
                    } label: {
                        CompactMenuButtonLabel(title: curveAxisMode.localizedName)
                    }

                    Spacer()

                    Toggle("Mulligan", isOn: $includeMulliganInCurve)
                        .toggleStyle(.button)
                        .buttonStyle(.bordered)
                        .tint(includeMulliganInCurve ? .green : .secondary)
                        .controlSize(.small)
                }
            }

            if showCurveControls && includeMulliganInCurve {
                Label("Curve includes 1 opening mulligan (affects Opening 5 and all later turns).", systemImage: "arrow.uturn.backward.circle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.green)
            }

            if let selPrimary = selectedPrimary {
                HStack(spacing: 8) {
                    Text(selPrimary.axisLabel)
                        .font(.caption.weight(.bold).monospacedDigit())
                    Text("\(primarySeriesName): \(String(format: "%.1f%%", selPrimary.probability))")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(calcGoingFirst ? .blue : .teal)
                    if let selSec = selectedSecondary {
                        let diff = selPrimary.probability - selSec.probability
                        Text("\(secondarySeriesName): \(String(format: "%.1f%%", selSec.probability)) (\(diff >= 0 ? "+" : "")\(String(format: "%.1f", diff)) pp)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Chart {
                RuleMark(y: .value("50%", 50))
                    .foregroundStyle(.secondary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                if let highlight = highlightLevelLabel {
                    RuleMark(x: .value("Link Level", highlight))
                        .foregroundStyle(.orange.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }

                if let sel = selectedOddsPointLabel {
                    RuleMark(x: .value("Selected", sel))
                        .foregroundStyle(Color.accentColor.opacity(0.45))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }

                ForEach(chartSeries) { point in
                    LineMark(
                        x: .value("Point", point.axisLabel),
                        y: .value("Probability", point.probability)
                    )
                    .foregroundStyle(by: .value("Turn Order", point.series))
                    .lineStyle(StrokeStyle(
                        lineWidth: point.series == primarySeriesName ? 2.5 : 1.75,
                        dash: point.series == primarySeriesName ? [] : [5, 4]
                    ))
                    .interpolationMethod(.monotone)

                    if point.series == primarySeriesName {
                        PointMark(
                            x: .value("Point", point.axisLabel),
                            y: .value("Probability", point.probability)
                        )
                        .foregroundStyle(by: .value("Turn Order", point.series))
                        .symbol(point.axisLabel == highlightLevelLabel ? .diamond : .circle)
                        .symbolSize(point.axisLabel == highlightLevelLabel ? 64 : 36)
                    }
                }
            }
            .chartForegroundStyleScale([
                String(localized: "Going 1st"): Color.blue,
                String(localized: "Going 2nd (EX)"): Color.teal,
            ])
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
            .chartXSelection(value: $selectedOddsPointLabel)
            .chartLegend(.hidden)
            .frame(height: 175)

            WrappingChipLayout(spacing: 12, lineSpacing: 4) {
                HStack(spacing: 5) {
                    Capsule()
                        .fill(calcGoingFirst ? Color.blue : Color.teal)
                        .frame(width: 14, height: 3)
                    Text(primarySeriesName)
                        .font(.caption2.weight(.semibold))
                }
                if comparisonCurve != nil {
                    HStack(spacing: 5) {
                        HStack(spacing: 2) {
                            Capsule().fill(calcGoingFirst ? Color.teal : Color.blue).frame(width: 5, height: 2.5)
                            Capsule().fill(calcGoingFirst ? Color.teal : Color.blue).frame(width: 5, height: 2.5)
                        }
                        Text(secondarySeriesName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if highlightLevelLabel != nil {
                    HStack(spacing: 4) {
                        Image(systemName: "diamond.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(.orange)
                        Text("Link-ready Level")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                ForEach(curve) { point in
                    VStack(spacing: 2) {
                        Text("\(point.label) (\(point.cardsSeen))")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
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

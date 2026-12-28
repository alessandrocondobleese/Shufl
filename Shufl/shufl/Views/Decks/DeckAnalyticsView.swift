import SwiftData
import SwiftUI

struct DeckAnalyticsView: View {
    @Environment(CardCatalog.self) private var catalog

    let deck: Deck
    var onOpenBuilder: (() -> Void)? = nil

    enum AnalyticsSection: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case tempo = "Tempo"
        case synergies = "Synergies"
        case odds = "Odds"
        case compare = "Compare"

        var id: String { rawValue }

        var localizedName: String {
            switch self {
            case .overview: String(localized: "Overview")
            case .tempo: String(localized: "Tempo")
            case .synergies: String(localized: "Synergies")
            case .odds: String(localized: "Odds")
            case .compare: String(localized: "Compare")
            }
        }

        var systemImage: String {
            switch self {
            case .overview: "square.grid.2x2.fill"
            case .tempo: "cpu.fill"
            case .synergies: "link"
            case .odds: "function"
            case .compare: "arrow.left.arrow.right"
            }
        }
    }

    @State private var activeSection: AnalyticsSection = .overview
    @State private var tempoGoingFirst = true
    @State private var tempoMulliganStrategy: MulliganStrategy = .standardEarlyPlay

    @State private var simFirst: MonteCarloReport?
    @State private var simSecond: MonteCarloReport?
    @State private var isSimulating = false

    @State private var tacticalBriefing: TacticalDeckBriefing?
    @State private var isGeneratingBriefing = false
    @State private var briefingTask: Task<Void, Never>?
    @State private var activeBriefingRunID: UUID = UUID()

    @State private var cachedResolved: [ResolvedDeckEntry] = []
    @State private var cachedReport: DeckAnalyticsReport?
    @State private var cachedSynergy: AdvancedSynergyReport?

    private var activeSimulation: MonteCarloReport? {
        tempoGoingFirst ? simFirst : simSecond
    }

    private var deckSignature: String {
        deck.canonicalMainDeckSignature
    }

    private var simulationKey: String {
        "\(deck.id.uuidString)|\(deckSignature)|\(tempoMulliganStrategy.rawValue)|\(catalog.isLoaded)"
    }

    private var briefingCacheKey: String {
        let lang = Locale.current.language.languageCode?.identifier ?? "en"
        return "\(deck.id.uuidString)|\(deckSignature)|m\(deck.safeMatches.count)|\(lang)"
    }

    var body: some View {
        let resolved = cachedReport != nil ? cachedResolved : deck.resolvedEntries(using: catalog)
        let report = cachedReport ?? DeckAnalytics.analyze(entries: resolved)
        let synergyReport = cachedSynergy ?? SynergyAnalytics.analyze(entries: resolved, baseline: catalog.formatCombatBaseline)

        VStack(spacing: 0) {
            sectionTabBar
            Divider()

            ScrollView {
                if !catalog.isLoaded {
                    ProgressView("Loading card catalog...")
                        .padding(.top, 48)
                } else if report.mainDeckCount == 0 && activeSection != .compare {
                    ContentUnavailableView {
                        Label("No Main Deck Cards", systemImage: "chart.bar.xaxis")
                    } description: {
                        Text("Add cards to your Main Deck to see curves, Turn 1–5 playability, Links, and draw odds.")
                    } actions: {
                        if let onOpenBuilder {
                            Button("Go to Builder", action: onOpenBuilder)
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(.top, 48)
                } else {
                    Group {
                        switch activeSection {
                        case .overview:
                            AnalyticsOverviewTab(
                                deckName: deck.name,
                                report: report,
                                briefing: tacticalBriefing,
                                isGeneratingBriefing: isGeneratingBriefing,
                                onGenerateBriefing: { triggerBriefingGeneration(resolved: resolved, report: report, synergy: synergyReport) }
                            )
                        case .tempo:
                            AnalyticsTempoTab(
                                deck: deck,
                                resolvedEntries: resolved,
                                goingFirst: $tempoGoingFirst,
                                mulliganStrategy: $tempoMulliganStrategy,
                                simulation: activeSimulation,
                                simFirst: simFirst,
                                simSecond: simSecond,
                                isSimulating: isSimulating
                            )
                        case .synergies:
                            AnalyticsSynergiesTab(
                                report: report,
                                synergy: synergyReport
                            )
                        case .odds:
                            AnalyticsOddsTab(
                                resolvedEntries: resolved,
                                report: report
                            )
                        case .compare:
                            AnalyticsCompareTab(deck: deck)
                        }
                    }
                    .padding()
                    .frame(maxWidth: 880)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear {
            refreshCachedAnalytics()
        }
        .onChange(of: deckSignature) {
            briefingTask?.cancel()
            briefingTask = nil
            isGeneratingBriefing = false
            tacticalBriefing = nil
            refreshCachedAnalytics()
        }
        .onChange(of: deck.safeMatches.count) {
            // Refresh matchupTakeaway when new matches are logged
            if tacticalBriefing?.source != .appleIntelligence {
                tacticalBriefing = nil
            }
        }
        .onChange(of: catalog.isLoaded) {
            refreshCachedAnalytics()
        }
        .onDisappear {
            briefingTask?.cancel()
            briefingTask = nil
        }
        .task(id: briefingCacheKey) {
            guard catalog.isLoaded else { return }
            if let cached = await TacticalAnalystService.cachedBriefing(for: briefingCacheKey) {
                tacticalBriefing = cached
            } else if tacticalBriefing == nil {
                refreshCachedAnalytics()
                let currentResolved = cachedResolved
                guard let currentReport = cachedReport, let currentSynergy = cachedSynergy, currentReport.mainDeckCount > 0 else { return }
                await populateStandardBriefingIfNeeded(entries: currentResolved, report: currentReport, synergy: currentSynergy)
            }
        }
        .task(id: simulationKey) {
            refreshCachedAnalytics()
            let currentResolved = cachedResolved
            guard currentResolved.contains(where: { $0.section == .main && $0.quantity > 0 }) else {
                simFirst = nil
                simSecond = nil
                isSimulating = false
                return
            }
            await runSimulationsAsync(entries: currentResolved)
        }
    }

    private func refreshCachedAnalytics() {
        let resolved = deck.resolvedEntries(using: catalog)
        cachedResolved = resolved
        cachedReport = DeckAnalytics.analyze(entries: resolved)
        cachedSynergy = SynergyAnalytics.analyze(entries: resolved, baseline: catalog.formatCombatBaseline)
    }

    private var sectionTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AnalyticsSection.allCases) { section in
                    let isSelected = activeSection == section
                    Button {
                        activeSection = section
                    } label: {
                        Label(section.localizedName, systemImage: section.systemImage)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundStyle(isSelected ? .white : .primary)
                            .background(
                                Capsule().fill(isSelected ? Color.accentColor : Color.secondary.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private func runSimulationsAsync(entries: [ResolvedDeckEntry]) async {
        isSimulating = true
        defer { isSimulating = false }
        let strat = tempoMulliganStrategy
        async let firstTask = MetalMonteCarloEngine.shared.simulate(
            entries: entries,
            goingFirst: true,
            mulliganStrategy: strat
        )
        async let secondTask = MetalMonteCarloEngine.shared.simulate(
            entries: entries,
            goingFirst: false,
            mulliganStrategy: strat
        )
        let (r1, r2) = await (firstTask, secondTask)
        if !Task.isCancelled {
            simFirst = r1
            simSecond = r2
            // Auto-populate instant deterministic Deck Summary strictly from .standardEarlyPlay
            if tacticalBriefing == nil, let currentReport = cachedReport, let currentSynergy = cachedSynergy, currentReport.mainDeckCount > 0 {
                if strat == .standardEarlyPlay {
                    let matchSnapshots = deck.safeMatches.map(\.analyticsSnapshot)
                    let matchReport = matchSnapshots.isEmpty ? nil : MatchAnalytics.analyze(matches: matchSnapshots)
                    let summary = TacticalAnalystService.synthesizeDeterministic(
                        deckName: deck.name,
                        analytics: currentReport,
                        synergy: currentSynergy,
                        tempoFirst: r1,
                        tempoSecond: r2,
                        matches: matchReport
                    )
                    tacticalBriefing = summary
                    await TacticalAnalystService.storeCachedBriefing(summary, for: briefingCacheKey)
                } else {
                    await populateStandardBriefingIfNeeded(entries: entries, report: currentReport, synergy: currentSynergy)
                }
            }
        }
    }

    private func populateStandardBriefingIfNeeded(
        entries: [ResolvedDeckEntry],
        report: DeckAnalyticsReport,
        synergy: AdvancedSynergyReport
    ) async {
        let key = briefingCacheKey
        if let cached = await TacticalAnalystService.cachedBriefing(for: key) {
            tacticalBriefing = cached
            return
        }
        async let firstTask = MetalMonteCarloEngine.shared.simulate(
            entries: entries,
            goingFirst: true,
            mulliganStrategy: .standardEarlyPlay
        )
        async let secondTask = MetalMonteCarloEngine.shared.simulate(
            entries: entries,
            goingFirst: false,
            mulliganStrategy: .standardEarlyPlay
        )
        let (t1, t2) = await (firstTask, secondTask)
        guard !Task.isCancelled else { return }
        let matchSnapshots = deck.safeMatches.map(\.analyticsSnapshot)
        let matchReport = matchSnapshots.isEmpty ? nil : MatchAnalytics.analyze(matches: matchSnapshots)
        let summary = TacticalAnalystService.synthesizeDeterministic(
            deckName: deck.name,
            analytics: report,
            synergy: synergy,
            tempoFirst: t1,
            tempoSecond: t2,
            matches: matchReport
        )
        if tacticalBriefing == nil {
            tacticalBriefing = summary
            await TacticalAnalystService.storeCachedBriefing(summary, for: key)
        }
    }

    private func triggerBriefingGeneration(
        resolved: [ResolvedDeckEntry],
        report: DeckAnalyticsReport,
        synergy: AdvancedSynergyReport
    ) {
        guard !isGeneratingBriefing, report.mainDeckCount > 0 else { return }
        briefingTask?.cancel()
        let runID = UUID()
        activeBriefingRunID = runID
        isGeneratingBriefing = true

        let deckName = deck.name
        let key = briefingCacheKey
        let matchSnapshots = deck.safeMatches.map(\.analyticsSnapshot)
        let matchReport = matchSnapshots.isEmpty ? nil : MatchAnalytics.analyze(matches: matchSnapshots)

        briefingTask = Task {
            defer {
                if activeBriefingRunID == runID {
                    isGeneratingBriefing = false
                }
            }
            async let firstTask = MetalMonteCarloEngine.shared.simulate(
                entries: resolved,
                goingFirst: true,
                mulliganStrategy: .standardEarlyPlay
            )
            async let secondTask = MetalMonteCarloEngine.shared.simulate(
                entries: resolved,
                goingFirst: false,
                mulliganStrategy: .standardEarlyPlay
            )
            let (t1, t2) = await (firstTask, secondTask)
            guard !Task.isCancelled, activeBriefingRunID == runID else { return }
            let generated = await TacticalAnalystService.generateBriefing(
                deckName: deckName,
                analytics: report,
                synergy: synergy,
                tempoFirst: t1,
                tempoSecond: t2,
                matches: matchReport
            )
            guard !Task.isCancelled, activeBriefingRunID == runID else { return }
            tacticalBriefing = generated
            await TacticalAnalystService.storeCachedBriefing(generated, for: key)
        }
    }
}

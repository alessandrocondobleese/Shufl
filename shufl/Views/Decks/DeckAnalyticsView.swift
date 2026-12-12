import SwiftData
import SwiftUI

struct DeckAnalyticsView: View {
    @Environment(CardCatalog.self) private var catalog

    let deck: Deck

    enum AnalyticsSection: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case tempo = "Tempo"
        case synergies = "Synergies"
        case odds = "Odds"
        case compare = "Compare"

        var id: String { rawValue }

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

    @State private var activeSimulation: MonteCarloReport?
    @State private var isSimulating = false

    @State private var tacticalBriefing: TacticalDeckBriefing?
    @State private var isGeneratingBriefing = false

    private var resolved: [ResolvedDeckEntry] {
        deck.resolvedEntries(using: catalog)
    }

    private var report: DeckAnalyticsReport {
        DeckAnalytics.analyze(entries: resolved)
    }

    private var synergyReport: AdvancedSynergyReport {
        SynergyAnalytics.analyze(entries: resolved, baseline: catalog.formatCombatBaseline)
    }

    private var simulationKey: String {
        "\(deck.id.uuidString)|\(deck.updatedAt.timeIntervalSince1970)|\(tempoGoingFirst)|\(tempoMulliganStrategy.rawValue)"
    }

    var body: some View {
        VStack(spacing: 0) {
            sectionTabBar
            Divider()

            ScrollView {
                if report.mainDeckCount == 0 && activeSection != .compare {
                    ContentUnavailableView(
                        "No Main Deck Cards",
                        systemImage: "chart.bar.xaxis",
                        description: Text("Add cards to your Main Deck to see curves, Turn 1–5 playability, Links, and draw odds.")
                    )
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
                                onGenerateBriefing: { triggerBriefingGeneration() }
                            )
                        case .tempo:
                            AnalyticsTempoTab(
                                resolvedEntries: resolved,
                                goingFirst: $tempoGoingFirst,
                                mulliganStrategy: $tempoMulliganStrategy,
                                simulation: activeSimulation,
                                isSimulating: isSimulating,
                                onRunSimulation: { triggerSimulation() }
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
                }
            }
        }
        .task(id: simulationKey) {
            guard report.mainDeckCount > 0 else {
                activeSimulation = nil
                return
            }
            await runSimulationAsync()
        }
        .onChange(of: deck.updatedAt) {
            tacticalBriefing = nil
        }
    }

    private var sectionTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AnalyticsSection.allCases) { section in
                    let isSelected = activeSection == section
                    Button {
                        activeSection = section
                    } label: {
                        Label(section.rawValue, systemImage: section.systemImage)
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
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private func triggerSimulation() {
        Task { await runSimulationAsync() }
    }

    private func runSimulationAsync() async {
        isSimulating = true
        let entriesCopy = resolved
        let first = tempoGoingFirst
        let strat = tempoMulliganStrategy
        let result = await MetalMonteCarloEngine.shared.simulate(
            entries: entriesCopy,
            goingFirst: first,
            mulliganStrategy: strat
        )
        if !Task.isCancelled {
            activeSimulation = result
            isSimulating = false
        }
    }

    private func triggerBriefingGeneration() {
        guard !isGeneratingBriefing, report.mainDeckCount > 0 else { return }
        isGeneratingBriefing = true

        let deckName = deck.name
        let entriesCopy = resolved
        let currentReport = report
        let currentSynergy = synergyReport
        let matchSnapshots = deck.safeMatches.map(\.analyticsSnapshot)
        let matchReport = matchSnapshots.isEmpty ? nil : MatchAnalytics.analyze(matches: matchSnapshots)

        Task {
            async let simFirst = MetalMonteCarloEngine.shared.simulate(
                entries: entriesCopy,
                goingFirst: true,
                mulliganStrategy: .standardEarlyPlay
            )
            async let simSecond = MetalMonteCarloEngine.shared.simulate(
                entries: entriesCopy,
                goingFirst: false,
                mulliganStrategy: .standardEarlyPlay
            )
            let (t1, t2) = await (simFirst, simSecond)
            let generated = await TacticalAnalystService.generateBriefing(
                deckName: deckName,
                analytics: currentReport,
                synergy: currentSynergy,
                tempoFirst: t1,
                tempoSecond: t2,
                matches: matchReport
            )
            tacticalBriefing = generated
            isGeneratingBriefing = false
        }
    }
}

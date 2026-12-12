import SwiftUI

struct AnalyticsTempoTab: View {
    @Environment(CardCatalog.self) private var catalog

    let resolvedEntries: [ResolvedDeckEntry]
    @Binding var goingFirst: Bool
    @Binding var mulliganStrategy: MulliganStrategy
    let simulation: MonteCarloReport?
    let isSimulating: Bool
    let onRunSimulation: () -> Void

    @State private var cutCardCode: String = ""
    @State private var addCardCode: String = ""
    @State private var swapCount: Int = 2
    @State private var whatIfReport: WhatIfSwapReport?
    @State private var isRunningSwap = false

    private var mainCardsInDeck: [CardCount] {
        var map: [String: (Card, Int)] = [:]
        for entry in resolvedEntries where entry.section == .main {
            let current = map[entry.card.code]?.1 ?? 0
            map[entry.card.code] = (entry.card, current + entry.quantity)
        }
        return map.values
            .map { CardCount(card: $0.0, count: $0.1) }
            .sorted { ($0.card.level, $0.card.name) < ($1.card.level, $1.card.name) }
    }

    private var candidateAddCards: [Card] {
        let deckColors = Set(mainCardsInDeck.compactMap(\.card.color))
        let pool = catalog.cards.filter { card in
            guard card.section == .main else { return false }
            if deckColors.isEmpty { return true }
            return card.color == nil || deckColors.contains(card.color!)
        }
        return pool.sorted { ($0.level, $0.cost, $0.name) < ($1.level, $1.cost, $1.name) }
    }

    private var deckHasLinks: Bool {
        resolvedEntries.contains { $0.section == .main && $0.card.isUnit && $0.card.hasLinkRequirements }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            controlsCard
            if let simulation {
                openingHandHealthCard(simulation)
                turnByTurnPlayabilityCard(simulation)
            } else if isSimulating {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Testing 100,000 opening hands...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            whatIfSwapLabCard
        }
        .onAppear {
            if cutCardCode.isEmpty {
                cutCardCode = mainCardsInDeck.last?.card.code ?? ""
            }
            if addCardCode.isEmpty {
                addCardCode = candidateAddCards.first(where: { $0.isUnit && $0.level <= 2 })?.code
                    ?? candidateAddCards.first?.code ?? ""
            }
        }
    }

    // MARK: - 1. Controls

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("Game Start Simulation", systemImage: "cpu.fill")
                    .font(.headline)
                Spacer()
                if let simulation {
                    Text("\(simulation.iterations / 1000)k hands · \(String(format: "%.0fms", simulation.elapsedMilliseconds))")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .foregroundStyle(simulation.backendLabel == "Metal GPU" ? .purple : .blue)
                        .background(
                            Capsule().fill((simulation.backendLabel == "Metal GPU" ? Color.purple : Color.blue).opacity(0.14))
                        )
                }
            }

            Picker("Turn Order", selection: $goingFirst) {
                Text("Going 1st").tag(true)
                Text("Going 2nd (EX)").tag(false)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 10) {
                Text("Keep Hand If...")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Menu {
                    ForEach(MulliganStrategy.allCases) { strat in
                        Button {
                            mulliganStrategy = strat
                        } label: {
                            if strat == mulliganStrategy {
                                Label(strat.displayName, systemImage: "checkmark")
                            } else {
                                Text(strat.displayName)
                            }
                        }
                    }
                } label: {
                    CompactMenuButtonLabel(title: mulliganStrategy.displayName)
                }
            }

            Text(mulliganStrategy.plainExplanation(goingFirst: goingFirst))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 2. Question 1: "Will my opening hand work, or will I brick?"

    private func openingHandHealthCard(_ sim: MonteCarloReport) -> some View {
        let playableStartRate = max(0, 1.0 - sim.postMulliganBrickRate)
        let verdict: (label: String, tint: Color) = {
            if sim.postMulliganBrickRate <= 0.08 { return ("Very Consistent", .green) }
            if sim.postMulliganBrickRate <= 0.16 { return ("Moderate Risk", .orange) }
            return ("High Brick Risk", .red)
        }()

        let mulliganFrequency: String = {
            if sim.mulliganTriggerRate < 0.01 { return "Almost never" }
            let oneIn = max(1, Int((1.0 / sim.mulliganTriggerRate).rounded()))
            return "About 1 in \(oneIn) games"
        }()

        let headlineText: String = {
            if sim.mulliganStrategy == .none {
                return "\(playableStartRate.percentFormatted) of your opening hands have a play by Turn 2 (no mulligan)."
            }
            return "\(playableStartRate.percentFormatted) of your games hit \"\(sim.mulliganStrategy.displayName)\" after mulliganing."
        }()

        let missedTitle = sim.mulliganStrategy == .none ? "Dead Opening Hands" : "Missed Goal Hands"
        let missedSub = sim.mulliganStrategy == .none
            ? "No Turn 2 play in opening 5"
            : "Was \(sim.rawBrickRate.precisePercentFormatted) before mulligan"

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text("Opening Hand Health")
                    .font(.headline)
                Spacer()
                Text(verdict.label)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .foregroundStyle(verdict.tint)
                    .background(verdict.tint.opacity(0.15), in: Capsule())
            }

            Text(headlineText)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)

            // Simple 2-color visual ratio bar (Hit vs Missed)
            GeometryReader { geo in
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(verdict.tint)
                        .frame(width: max(8, geo.size.width * playableStartRate))
                    if sim.postMulliganBrickRate > 0.005 {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.red.opacity(0.35))
                    }
                }
            }
            .frame(height: 10)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                StatMetricTile(
                    title: missedTitle,
                    value: sim.postMulliganBrickRate.precisePercentFormatted,
                    subtitle: missedSub,
                    tint: verdict.tint
                )
                StatMetricTile(
                    title: "Hands Mulliganed",
                    value: sim.mulliganTriggerRate.precisePercentFormatted,
                    subtitle: mulliganFrequency
                )
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 3. Question 2: "What can I play on each turn?"

    private func turnByTurnPlayabilityCard(_ sim: MonteCarloReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("What You Can Play Each Turn")
                    .font(.headline)
                Text("Chance to hold a card whose Level & Cost you can afford on each turn.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 12) {
                ForEach(sim.turns) { row in
                    let barTint: Color = row.anyPlayableRate >= 0.85 ? .green : (row.anyPlayableRate >= 0.65 ? .blue : .orange)
                    let levelTag = goingFirst
                        ? "Lv.\(row.effectiveLevel) · \(row.cardsSeen) cards"
                        : "Lv.\(row.effectiveLevel) (EX) · \(row.cardsSeen) cards"

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Turn \(row.turn)")
                                .font(.subheadline.weight(.bold))
                            Text(levelTag)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(row.anyPlayableRate.percentFormatted)
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(barTint)
                        }

                        ProgressView(value: row.anyPlayableRate)
                            .tint(barTint)

                        HStack(spacing: 12) {
                            Label("Unit ready: \(row.unitPlayableRate.percentFormatted)", systemImage: "shield.lefthalf.filled")
                                .foregroundStyle(.secondary)
                            if deckHasLinks {
                                Label("Link ready: \(row.onCurveLinkRate.percentFormatted)", systemImage: "link")
                                    .foregroundStyle(row.onCurveLinkRate > 0 ? .orange : .secondary)
                            }
                        }
                        .font(.caption2.monospacedDigit())
                    }

                    if row.turn < 5 {
                        Divider()
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 4. Question 3: "What happens if I swap a card?"

    private var whatIfSwapLabCard: some View {
        let selectedCut = mainCardsInDeck.first(where: { $0.card.code == cutCardCode })
        let selectedAdd = candidateAddCards.first(where: { $0.code == addCardCode })

        return VStack(alignment: .leading, spacing: 12) {
            Label("Test a Card Swap", systemImage: "arrow.left.arrow.right.circle.fill")
                .font(.headline)

            Text("See how swapping a card affects your early turns without changing your saved deck.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("Remove")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(width: 50, alignment: .leading)
                    Spacer(minLength: 4)
                    Menu {
                        ForEach(mainCardsInDeck) { item in
                            Button {
                                cutCardCode = item.card.code
                            } label: {
                                Text("\(item.count)× \(item.card.name) (Lv.\(item.card.level)/C\(item.card.cost))")
                            }
                        }
                    } label: {
                        CompactMenuButtonLabel(
                            title: selectedCut.map { "\($0.card.name) (Lv.\($0.card.level))" } ?? "Choose card",
                            tint: .red
                        )
                    }
                }

                HStack(spacing: 10) {
                    Text("Add")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .frame(width: 50, alignment: .leading)
                    Spacer(minLength: 4)
                    Menu {
                        ForEach(candidateAddCards.prefix(120)) { card in
                            Button {
                                addCardCode = card.code
                            } label: {
                                Text("\(card.name) (Lv.\(card.level)/C\(card.cost))")
                            }
                        }
                    } label: {
                        CompactMenuButtonLabel(
                            title: selectedAdd.map { "\($0.name) (Lv.\($0.level))" } ?? "Choose card",
                            tint: .green
                        )
                    }
                }

                Stepper("Swap \(swapCount) cop\(swapCount == 1 ? "y" : "ies")", value: $swapCount, in: 1...4)
                    .font(.subheadline)

                Button {
                    runWhatIfSwap()
                } label: {
                    HStack {
                        if isRunningSwap {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "bolt.fill")
                        }
                        Text(isRunningSwap ? "Testing Swap..." : "Test Swap")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRunningSwap || cutCardCode.isEmpty || addCardCode.isEmpty || cutCardCode == addCardCode)
            }

            if let swap = whatIfReport {
                Divider()
                Text("–\(swap.swapCount)× \(swap.cutCard.name)  →  +\(swap.swapCount)× \(swap.addCard.name)")
                    .font(.caption.weight(.bold))

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                    deltaTile(
                        title: "Dead Hands",
                        before: swap.baseline.postMulliganBrickRate,
                        after: swap.candidate.postMulliganBrickRate,
                        lowerIsBetter: true
                    )
                    deltaTile(
                        title: "Turn 2 Play",
                        before: swap.baseline.turnMetrics(2)?.anyPlayableRate ?? 0,
                        after: swap.candidate.turnMetrics(2)?.anyPlayableRate ?? 0,
                        lowerIsBetter: false
                    )
                    deltaTile(
                        title: "Turn 3 Play",
                        before: swap.baseline.turnMetrics(3)?.anyPlayableRate ?? 0,
                        after: swap.candidate.turnMetrics(3)?.anyPlayableRate ?? 0,
                        lowerIsBetter: false
                    )
                    if deckHasLinks {
                        deltaTile(
                            title: "Turn 3 Link",
                            before: swap.baseline.turnMetrics(3)?.onCurveLinkRate ?? 0,
                            after: swap.candidate.turnMetrics(3)?.onCurveLinkRate ?? 0,
                            lowerIsBetter: false
                        )
                    }
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func deltaTile(title: String, before: Double, after: Double, lowerIsBetter: Bool) -> some View {
        let delta = after - before
        let improved = lowerIsBetter ? (delta < -0.004) : (delta > 0.004)
        let worsened = lowerIsBetter ? (delta > 0.004) : (delta < -0.004)
        let tint: Color = improved ? .green : (worsened ? .red : .secondary)
        let verdict = improved ? "Better" : (worsened ? "Worse" : "Same")
        let sign = delta >= 0 ? "+" : ""
        let subtitle = "\(before.percentFormatted) → \(after.percentFormatted) (\(sign)\(String(format: "%.1f%%", delta * 100)) · \(verdict))"
        return StatMetricTile(title: title, value: after.precisePercentFormatted, subtitle: subtitle, tint: tint)
    }

    private func runWhatIfSwap() {
        guard let cutCard = catalog.card(for: cutCardCode),
              let addCard = catalog.card(for: addCardCode)
        else { return }
        isRunningSwap = true
        let entriesCopy = resolvedEntries
        let first = goingFirst
        let strat = mulliganStrategy
        let qty = swapCount
        Task {
            let result = await MetalMonteCarloEngine.shared.simulateSwap(
                entries: entriesCopy,
                cutCard: cutCard,
                addCard: addCard,
                swapCount: qty,
                goingFirst: first,
                mulliganStrategy: strat
            )
            whatIfReport = result
            isRunningSwap = false
        }
    }
}

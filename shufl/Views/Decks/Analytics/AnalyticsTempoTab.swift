import SwiftData
import SwiftUI

struct AnalyticsTempoTab: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext

    let deck: Deck
    let resolvedEntries: [ResolvedDeckEntry]
    @Binding var goingFirst: Bool
    @Binding var mulliganStrategy: MulliganStrategy
    let simulation: MonteCarloReport?
    let simFirst: MonteCarloReport?
    let simSecond: MonteCarloReport?
    let isSimulating: Bool

    @State private var cutCardCode: String = ""
    @State private var addCardCode: String = ""
    @State private var swapCount: Int = 2
    @State private var whatIfReport: WhatIfSwapReport?
    @State private var isRunningSwap = false
    @State private var swapTask: Task<Void, Never>?
    @State private var showingAddCardPicker = false
    @State private var appliedSwapConfirmation: String? = nil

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

    private var deckColorSet: Set<GundamColor> {
        Set(mainCardsInDeck.compactMap(\.card.color))
    }

    private var deckHasLinks: Bool {
        resolvedEntries.contains { $0.section == .main && $0.card.isUnit && $0.card.hasLinkRequirements }
    }

    private func earliestLinkTurn(in sim: MonteCarloReport) -> Int {
        sim.turns.first(where: { $0.onCurveLinkRate > 0.005 })?.turn ?? 3
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            controlsCard
            if let first = simFirst, let second = simSecond {
                turnOrderEdgeCard(first: first, second: second)
            }
            if let simulation {
                openingHandHealthCard(simulation)
                turnByTurnPlayabilityCard(simulation)
            } else if isSimulating {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Testing opening hands...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            whatIfSwapLabCard
        }
        .sheet(isPresented: $showingAddCardPicker) {
            SwapAddCardPickerSheet(
                deckColors: deckColorSet,
                selectedCode: $addCardCode
            )
        }
        .onAppear {
            healSwapSelection()
            if addCardCode.isEmpty {
                let colors = deckColorSet
                let firstCandidate = catalog.cards.first { card in
                    guard card.section == .main, card.isUnit, card.level <= 2 else { return false }
                    return colors.isEmpty || (card.color.map(colors.contains) ?? true)
                }
                addCardCode = firstCandidate?.code ?? catalog.cards.first(where: { $0.section == .main })?.code ?? ""
            }
        }
        .onChange(of: goingFirst) {
            swapTask?.cancel()
            isRunningSwap = false
            whatIfReport = nil
        }
        .onChange(of: mulliganStrategy) {
            swapTask?.cancel()
            isRunningSwap = false
            whatIfReport = nil
        }
        .onChange(of: deck.updatedAt) {
            swapTask?.cancel()
            isRunningSwap = false
            whatIfReport = nil
            healSwapSelection()
        }
        .onChange(of: cutCardCode) {
            let maxQty = max(1, min(4, mainCardsInDeck.first(where: { $0.card.code == cutCardCode })?.count ?? 4))
            if swapCount > maxQty { swapCount = maxQty }
            whatIfReport = nil
            appliedSwapConfirmation = nil
        }
        .onChange(of: addCardCode) {
            whatIfReport = nil
            appliedSwapConfirmation = nil
        }
        .onDisappear {
            swapTask?.cancel()
            swapTask = nil
        }
    }

    private func healSwapSelection() {
        if cutCardCode.isEmpty || !mainCardsInDeck.contains(where: { $0.card.code == cutCardCode }) {
            cutCardCode = mainCardsInDeck.last?.card.code ?? ""
        }
        let maxQty = max(1, min(4, mainCardsInDeck.first(where: { $0.card.code == cutCardCode })?.count ?? 4))
        if swapCount > maxQty { swapCount = maxQty }
    }

    // MARK: - 1. Controls

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Label("Game Start Simulation", systemImage: "cpu.fill")
                    .font(.headline)
                InfoPopoverButton(
                    title: "How Starts Are Simulated",
                    message: "Shufl shuffles your deck tens of thousands of times using official Gundam TCG rules: 5-card opening hand, optional 1-time bottom-5 mulligan, Turn 1 draw, and 1 single-use EX Resource when going 2nd."
                )
                Spacer()
                if let simulation {
                    Text("\(simulation.iterations.formatted()) games")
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

    // MARK: - 1b. Side-by-Side Going 1st vs Going 2nd Edge

    private func turnOrderEdgeCard(first: MonteCarloReport, second: MonteCarloReport) -> some View {
        let firstT1 = first.turnMetrics(1)?.unitPlayableRate ?? 0
        let secondT1 = second.turnMetrics(1)?.unitPlayableRate ?? 0
        let firstT2U = first.turnMetrics(2)?.unitPlayableRate ?? 0
        let secondT2U = second.turnMetrics(2)?.unitPlayableRate ?? 0
        let firstBrick = first.postMulliganBrickRate
        let secondBrick = second.postMulliganBrickRate
        let linkTurn = min(earliestLinkTurn(in: first), earliestLinkTurn(in: second))
        let firstLink = first.turnMetrics(linkTurn)?.onCurveLinkRate ?? 0
        let secondLink = second.turnMetrics(linkTurn)?.onCurveLinkRate ?? 0

        let recommendation: String = {
            let brickEdge2nd = firstBrick - secondBrick
            let t2Edge2nd = secondT2U - firstT2U
            let linkEdge2nd = deckHasLinks ? (secondLink - firstLink) : 0
            if brickEdge2nd >= 0.04 || (t2Edge2nd >= 0.08 && brickEdge2nd >= 0) || linkEdge2nd >= 0.08 {
                return String(localized: "EX Resource gives a smoother early curve and faster pressure Going 2nd.")
            }
            if brickEdge2nd <= -0.03 || (firstT1 >= 0.45 && firstT2U >= secondT2U - 0.03) {
                return String(localized: "Extra card draw gives a stronger start Going 1st.")
            }
            return String(localized: "Balanced curve — choose Going 1st or 2nd based on the matchup.")
        }()

        let goalShort = mulliganStrategy == .none ? String(localized: "T2 play") : mulliganStrategy.shortName

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Going 1st vs Going 2nd", systemImage: "die.face.5.fill")
                    .font(.subheadline.weight(.bold))
                Spacer()
            }

            Text(recommendation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                StatMetricTile(
                    title: "Going 1st (\(goalShort))",
                    value: (1 - firstBrick).percentFormatted,
                    subtitle: "T1 Unit \(firstT1.percentFormatted) · T2 Unit \(firstT2U.percentFormatted)" + (deckHasLinks ? " · T\(linkTurn) Link \(firstLink.percentFormatted)" : ""),
                    tint: .blue,
                    surface: .nested
                )
                StatMetricTile(
                    title: "Going 2nd (EX)",
                    value: (1 - secondBrick).percentFormatted,
                    subtitle: "T1 Unit \(secondT1.percentFormatted) · T2 Unit \(secondT2U.percentFormatted)" + (deckHasLinks ? " · T\(linkTurn) Link \(secondLink.percentFormatted)" : ""),
                    tint: .teal,
                    surface: .nested
                )
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 2. Opening Hand Health

    private func openingHandHealthCard(_ sim: MonteCarloReport) -> some View {
        let playableStartRate = max(0, min(1, 1.0 - sim.postMulliganBrickRate))
        let verdict: (label: String, tint: Color) = {
            if sim.postMulliganBrickRate <= 0.08 { return (String(localized: "Very Consistent"), .green) }
            if sim.postMulliganBrickRate <= 0.16 { return (String(localized: "Moderate Risk"), .orange) }
            return (String(localized: "Slow-Start Risk"), .red)
        }()

        let mulliganFrequency: String = {
            if sim.mulliganTriggerRate < 0.01 { return String(localized: "Almost never") }
            let oneIn = max(1, Int((1.0 / sim.mulliganTriggerRate).rounded()))
            return String(localized: "About 1 in \(oneIn) games")
        }()

        let headlineText: String = {
            if sim.mulliganStrategy == .none {
                return String(localized: "\(playableStartRate.percentFormatted) of your opening hands have a play by Turn 2 (no mulligan).")
            }
            return String(localized: "\(playableStartRate.percentFormatted) of your games hit \"\(sim.mulliganStrategy.displayName)\" after mulliganing.")
        }()

        let missedTitle: LocalizedStringKey = sim.mulliganStrategy == .none ? "Slow Opening Hands" : "Missed Goal Hands"
        let missedSub = sim.mulliganStrategy == .none
            ? String(localized: "No Turn 2 play in opening 5")
            : String(localized: "Was \(sim.rawBrickRate.precisePercentFormatted) before mulligan")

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

            VStack(alignment: .leading, spacing: 5) {
                // Consistent semantic encoding: hit segment is ALWAYS green/blue, missed/brick segment is ALWAYS red!
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.green.opacity(0.85))
                            .frame(width: max(0, min(geo.size.width, geo.size.width * playableStartRate)))
                        if sim.postMulliganBrickRate > 0.005 {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.red.opacity(0.85))
                        }
                    }
                }
                .frame(height: 10)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                HStack {
                    Label("\(playableStartRate.percentFormatted) hit", systemImage: "circle.fill")
                        .foregroundStyle(.green)
                    Spacer()
                    Label("\(sim.postMulliganBrickRate.percentFormatted) miss", systemImage: "circle.fill")
                        .foregroundStyle(.red)
                }
                .font(.caption2.weight(.semibold).monospacedDigit())
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                StatMetricTile(
                    title: missedTitle,
                    value: sim.postMulliganBrickRate.precisePercentFormatted,
                    subtitle: missedSub,
                    tint: verdict.tint,
                    surface: .nested
                )
                StatMetricTile(
                    title: "Hands Mulliganed",
                    value: sim.mulliganTriggerRate.precisePercentFormatted,
                    subtitle: mulliganFrequency,
                    surface: .nested
                )
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 3. Turn-by-Turn Playability

    private func turnByTurnPlayabilityCard(_ sim: MonteCarloReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("What You Can Play Each Turn")
                    .font(.headline)
                Text("Chance to hold a card you can play by that turn (including your 1-use EX Resource Going 2nd and combined Unit + Pilot Link costs).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 12) {
                ForEach(sim.turns) { row in
                    let barTint: Color = row.anyPlayableRate >= 0.85 ? .green : (row.anyPlayableRate >= 0.65 ? .blue : .orange)
                    let levelTag = goingFirst
                        ? String(localized: "Lv.\(row.effectiveLevel) · \(row.cardsSeen) cards")
                        : String(localized: "Up to Lv.\(row.effectiveLevel) · \(row.cardsSeen) cards")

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

                        // Layered bullet bar: Any Play (light), Unit Ready (solid blue), Link Ready (purple overlay)
                        GeometryReader { geo in
                            let w = geo.size.width
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.secondary.opacity(0.14))
                                Capsule()
                                    .fill(barTint.opacity(0.32))
                                    .frame(width: max(0, w * CGFloat(row.anyPlayableRate)))
                                Capsule()
                                    .fill(Color.blue.opacity(0.85))
                                    .frame(width: max(0, w * CGFloat(row.unitPlayableRate)))
                                if deckHasLinks && row.onCurveLinkRate > 0 {
                                    Capsule()
                                        .fill(Color.purple)
                                        .frame(width: max(3, w * CGFloat(row.onCurveLinkRate)), height: 5)
                                }
                            }
                        }
                        .frame(height: 10)

                        HStack(spacing: 12) {
                            Label("Unit: \(row.unitPlayableRate.percentFormatted)", systemImage: "shield.lefthalf.filled")
                                .foregroundStyle(.blue)
                            if deckHasLinks {
                                Label("Link: \(row.onCurveLinkRate.percentFormatted)", systemImage: "link")
                                    .foregroundStyle(row.onCurveLinkRate > 0 ? .purple : .secondary)
                            }
                        }
                        .font(.caption2.weight(.medium).monospacedDigit())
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

    // MARK: - 4. What-If Swap Lab (Searchable Card Picker + Common Random Numbers)

    private var whatIfSwapLabCard: some View {
        let selectedCut = mainCardsInDeck.first(where: { $0.card.code == cutCardCode })
        let selectedAdd = catalog.card(for: addCardCode)

        return VStack(alignment: .leading, spacing: 12) {
            Label("Test a Card Swap", systemImage: "arrow.left.arrow.right.circle.fill")
                .font(.headline)

            Text("Preview how swapping a card changes your early turns before editing your deck.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("Remove")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(width: 54, alignment: .leading)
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
                            title: selectedCut.map { "\($0.card.name) (Lv.\($0.card.level))" } ?? String(localized: "Choose card"),
                            tint: .red
                        )
                    }
                }

                HStack(spacing: 10) {
                    Text("Add")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .frame(width: 54, alignment: .leading)
                    Spacer(minLength: 4)
                    Button {
                        showingAddCardPicker = true
                    } label: {
                        CompactMenuButtonLabel(
                            title: selectedAdd.map { "\($0.name) (Lv.\($0.level))" } ?? String(localized: "Search card..."),
                            tint: .green
                        )
                    }
                    .buttonStyle(.plain)
                }

                let maxSwappable = max(1, min(4, selectedCut?.count ?? 4))
                Stepper(
                    swapCount == 1 ? String(localized: "Swap 1 copy") : String(localized: "Swap \(swapCount) copies"),
                    value: $swapCount,
                    in: 1...maxSwappable
                )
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
                .disabled(isRunningSwap || selectedCut == nil || selectedAdd == nil || cutCardCode == addCardCode)
            }

            if let confirmation = appliedSwapConfirmation {
                Label(confirmation, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            }

            if let swap = whatIfReport {
                let linkTurn = min(earliestLinkTurn(in: swap.baseline), earliestLinkTurn(in: swap.candidate))
                Divider()
                Text("–\(swap.swapCount)× \(swap.cutCard.name)  →  +\(swap.swapCount)× \(swap.addCard.name)")
                    .font(.caption.weight(.bold))

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                    deltaTile(
                        title: "Slow Hands",
                        before: swap.baseline.postMulliganBrickRate,
                        after: swap.candidate.postMulliganBrickRate,
                        sig: swap.brickSig,
                        lowerIsBetter: true
                    )
                    deltaTile(
                        title: "Turn 2 Unit",
                        before: swap.baseline.turnMetrics(2)?.unitPlayableRate ?? 0,
                        after: swap.candidate.turnMetrics(2)?.unitPlayableRate ?? 0,
                        sig: nil,
                        lowerIsBetter: false
                    )
                    deltaTile(
                        title: "Turn 2 Any Play",
                        before: swap.baseline.turnMetrics(2)?.anyPlayableRate ?? 0,
                        after: swap.candidate.turnMetrics(2)?.anyPlayableRate ?? 0,
                        sig: swap.t2PlayableSig,
                        lowerIsBetter: false
                    )
                    if deckHasLinks {
                        deltaTile(
                            title: "Turn \(linkTurn) Link",
                            before: swap.baseline.turnMetrics(linkTurn)?.onCurveLinkRate ?? 0,
                            after: swap.candidate.turnMetrics(linkTurn)?.onCurveLinkRate ?? 0,
                            sig: linkTurn == 3 ? swap.t3LinkSig : nil,
                            lowerIsBetter: false
                        )
                    }
                }

                Button {
                    applySwapToDeck(swap)
                } label: {
                    Label("Apply Swap to Deck", systemImage: "checkmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.green)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func deltaTile(
        title: LocalizedStringKey,
        before: Double,
        after: Double,
        sig: PairedSwapSignificance?,
        lowerIsBetter: Bool
    ) -> some View {
        let delta = after - before
        let isStatSig = sig?.isSignificant ?? (abs(delta) >= 0.005)
        let improved = isStatSig && (lowerIsBetter ? (delta < -0.002) : (delta > 0.002))
        let worsened = isStatSig && (lowerIsBetter ? (delta > 0.002) : (delta < -0.002))
        let tint: Color = improved ? .green : (worsened ? .red : .secondary)
        let verdict = improved ? String(localized: "Better") : (worsened ? String(localized: "Worse") : String(localized: "No change"))
        let subtitle = "\(before.precisePercentFormatted) → \(after.precisePercentFormatted)\n\(delta.ppDeltaFormatted) · \(verdict)"
        return StatMetricTile(
            title: title,
            value: after.precisePercentFormatted,
            subtitle: subtitle,
            tint: tint,
            surface: .nested
        )
    }

    private func runWhatIfSwap() {
        guard let cutCard = catalog.card(for: cutCardCode),
              let addCard = catalog.card(for: addCardCode)
        else { return }
        swapTask?.cancel()
        isRunningSwap = true
        let entriesCopy = resolvedEntries
        let first = goingFirst
        let strat = mulliganStrategy
        let qty = swapCount
        swapTask = Task {
            defer { isRunningSwap = false }
            let result = await MetalMonteCarloEngine.shared.simulateSwap(
                entries: entriesCopy,
                cutCard: cutCard,
                addCard: addCard,
                swapCount: qty,
                goingFirst: first,
                mulliganStrategy: strat
            )
            guard !Task.isCancelled else { return }
            whatIfReport = result
        }
    }

    private func applySwapToDeck(_ swap: WhatIfSwapReport) {
        var remainingToCut = swap.swapCount
        let cutEntries = deck.entries(in: .main).filter { $0.cardCode == swap.cutCard.code }
        for entry in cutEntries.reversed() where remainingToCut > 0 {
            let take = min(entry.quantity, remainingToCut)
            deck.setQuantity(for: entry, quantity: entry.quantity - take, in: modelContext)
            remainingToCut -= take
        }
        let actuallySwapped = swap.swapCount - remainingToCut
        if actuallySwapped > 0 {
            deck.addCard(swap.addCard, quantity: actuallySwapped, section: .main, in: modelContext)
            appliedSwapConfirmation = String(localized: "Swapped –\(actuallySwapped)× \(swap.cutCard.name) → +\(actuallySwapped)× \(swap.addCard.name)")
        }
        whatIfReport = nil
    }
}

private struct SwapAddCardPickerSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    let deckColors: Set<GundamColor>
    @Binding var selectedCode: String

    @State private var query = ""
    @State private var onlyDeckColors = true

    private var matchingCards: [Card] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return catalog.cards.filter { card in
            guard card.section == .main else { return false }
            if onlyDeckColors && !deckColors.isEmpty {
                guard card.color.map(deckColors.contains) ?? true else { return false }
            }
            if !needle.isEmpty {
                return card.name.lowercased().contains(needle)
                    || card.code.lowercased().contains(needle)
                    || card.traits.contains { $0.lowercased().contains(needle) }
            }
            return true
        }
        .sorted { ($0.level, $0.cost, $0.name) < ($1.level, $1.cost, $1.name) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !deckColors.isEmpty {
                    Toggle("Limit to Deck Colors", isOn: $onlyDeckColors)
                }

                ForEach(matchingCards) { card in
                    Button {
                        selectedCode = card.code
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            CardArtworkView(imageName: card.defaultVariant.imageName, size: .thumbnail, cornerRadius: 5)
                                .frame(width: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(card.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                HStack(spacing: 6) {
                                    Text(card.code).font(.caption2.monospaced())
                                    Text("Lv.\(card.level) · C\(card.cost)")
                                    if let stat = card.compactStatLabel {
                                        Text(stat).foregroundStyle(card.isBaseLike ? .teal : .orange)
                                    }
                                }
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if card.code == selectedCode {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .searchable(text: $query, prompt: "Search any Main Deck card...")
            .navigationTitle("Choose Card to Add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

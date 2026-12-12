import Charts
import SwiftData
import SwiftUI

struct AnalyticsCompareTab: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Deck.updatedAt, order: .reverse) private var allDecks: [Deck]

    let deck: Deck

    enum CompareMode: String, CaseIterable, Identifiable {
        case versions = "Versions"
        case decks = "Other Deck"
        var id: String { rawValue }
    }

    enum CurveKind: String, CaseIterable, Identifiable {
        case level = "Level"
        case cost = "Cost"
        var id: String { rawValue }
    }

    @State private var mode: CompareMode = .versions
    @State private var curveKind: CurveKind = .level
    @State private var baseSnapshotVersion: Int = 1
    @State private var otherDeckID: UUID? = nil
    @State private var simGoingFirst: Bool = true
    @State private var simMulliganStrategy: MulliganStrategy = .standardEarlyPlay
    @State private var showAllDiffItems: Bool = false

    @State private var simA: MonteCarloReport?
    @State private var simB: MonteCarloReport?
    @State private var isSimulatingTempo = false
    @State private var simTask: Task<Void, Never>?

    private var snapshots: [DeckSnapshot] {
        deck.safeSnapshots
    }

    private var otherDecks: [Deck] {
        allDecks.filter { $0.id != deck.id }
    }

    private var comparisonInputs: (labelA: String, entriesA: [ResolvedDeckEntry], matchA: RecordSplit?, labelB: String, entriesB: [ResolvedDeckEntry], matchB: RecordSplit?)? {
        switch mode {
        case .versions:
            guard let snap = snapshots.first(where: { $0.versionNumber == baseSnapshotVersion }) ?? snapshots.first else {
                return nil
            }
            let entriesA = resolve(snapshotEntries: snap.decodedEntries)
            let entriesB = deck.resolvedEntries(using: catalog)
            let matchesA = deck.safeMatches.filter { $0.deckVersionNumber == snap.versionNumber }.map(\.analyticsSnapshot)
            let matchesB = deck.safeMatches.filter { $0.deckVersionNumber == deck.currentVersionNumber }.map(\.analyticsSnapshot)
            return (
                snap.displayTitle,
                entriesA,
                matchesA.isEmpty ? nil : MatchAnalytics.split(matchesA),
                "Current Draft (v\(deck.currentVersionNumber))",
                entriesB,
                matchesB.isEmpty ? nil : MatchAnalytics.split(matchesB)
            )

        case .decks:
            guard let other = otherDecks.first(where: { $0.id == otherDeckID }) ?? otherDecks.first else {
                return nil
            }
            let entriesA = deck.resolvedEntries(using: catalog)
            let entriesB = other.resolvedEntries(using: catalog)
            let matchesA = deck.safeMatches.map(\.analyticsSnapshot)
            let matchesB = other.safeMatches.map(\.analyticsSnapshot)
            return (
                deck.name,
                entriesA,
                matchesA.isEmpty ? nil : MatchAnalytics.split(matchesA),
                other.name,
                entriesB,
                matchesB.isEmpty ? nil : MatchAnalytics.split(matchesB)
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            selectorCard

            if let inputs = comparisonInputs {
                let comp = DeckComparator.compare(
                    labelA: inputs.labelA,
                    entriesA: inputs.entriesA,
                    labelB: inputs.labelB,
                    entriesB: inputs.entriesB,
                    matchSplitA: inputs.matchA,
                    matchSplitB: inputs.matchB,
                    cardNameLookup: { catalog.card(for: $0)?.name ?? $0 }
                )

                deltaKPIGrid(comp)
                metalTempoDeltaCard(inputs: inputs)
                overlaidCurveCard(comp)
                cardDiffCard(comp)
            } else {
                ContentUnavailableView {
                    Label(
                        mode == .versions ? "No Saved Versions Yet" : "No Other Decks to Compare",
                        systemImage: "arrow.left.arrow.right"
                    )
                } description: {
                    Text(mode == .versions
                        ? "Save a snapshot of your current deck now, then compare it against future edits."
                        : "Create a second deck to compare curves, synergies, and playability side by side.")
                } actions: {
                    if mode == .versions {
                        Button("Save Snapshot v1 Now") {
                            let saved = deck.saveSnapshot(label: "Initial Snapshot", changeNote: "", in: modelContext)
                            baseSnapshotVersion = saved.versionNumber
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.top, 24)
            }
        }
        .onAppear {
            if let firstSnap = snapshots.first {
                baseSnapshotVersion = firstSnap.versionNumber
            }
            if otherDeckID == nil {
                otherDeckID = otherDecks.first?.id
            }
        }
        .onChange(of: mode) { cancelCompareSims() }
        .onChange(of: baseSnapshotVersion) { cancelCompareSims() }
        .onChange(of: otherDeckID) { cancelCompareSims() }
        .onChange(of: deck.updatedAt) { cancelCompareSims() }
        .onDisappear { cancelCompareSims() }
    }

    private func cancelCompareSims() {
        simTask?.cancel()
        simTask = nil
        isSimulatingTempo = false
        simA = nil
        simB = nil
    }

    private var selectorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Compare Mode", selection: $mode) {
                ForEach(CompareMode.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)

            switch mode {
            case .versions:
                if !snapshots.isEmpty {
                    let selectedSnap = snapshots.first(where: { $0.versionNumber == baseSnapshotVersion }) ?? snapshots.first
                    HStack(spacing: 10) {
                        Text("Baseline")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Menu {
                            ForEach(snapshots) { snap in
                                Button {
                                    baseSnapshotVersion = snap.versionNumber
                                } label: {
                                    if snap.versionNumber == baseSnapshotVersion {
                                        Label(snap.displayTitle, systemImage: "checkmark")
                                    } else {
                                        Text(snap.displayTitle)
                                    }
                                }
                            }
                        } label: {
                            CompactMenuButtonLabel(title: selectedSnap?.displayTitle ?? "v1")
                        }
                    }

                    Text("Comparing \(selectedSnap?.displayTitle ?? "v1") (A) → Current Draft (B)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

            case .decks:
                if !otherDecks.isEmpty {
                    let selectedDeck = otherDecks.first(where: { $0.id == otherDeckID }) ?? otherDecks.first
                    HStack(spacing: 10) {
                        Text("Compare Against")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Menu {
                            ForEach(otherDecks) { other in
                                Button {
                                    otherDeckID = other.id
                                } label: {
                                    if other.id == selectedDeck?.id {
                                        Label(other.name, systemImage: "checkmark")
                                    } else {
                                        Text(other.name)
                                    }
                                }
                            }
                        } label: {
                            CompactMenuButtonLabel(title: selectedDeck?.name ?? "Choose deck")
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func deltaKPIGrid(_ comp: DeckComparisonReport) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            StatMetricTile(
                title: "Avg Level (A → B)",
                value: "\(String(format: "%.2f", comp.reportA.averageLevel)) → \(String(format: "%.2f", comp.reportB.averageLevel))",
                subtitle: signedFloat(comp.avgLevelDelta)
            )
            StatMetricTile(
                title: "Avg Cost (A → B)",
                value: "\(String(format: "%.2f", comp.reportA.averageCost)) → \(String(format: "%.2f", comp.reportB.averageCost))",
                subtitle: signedFloat(comp.avgCostDelta)
            )
            StatMetricTile(
                title: "Burst Cards",
                value: "\(comp.reportA.burstOdds.burstCount) → \(comp.reportB.burstOdds.burstCount)",
                subtitle: "Change: \(signedInt(comp.burstCountDelta))",
                tint: comp.burstCountDelta > 0 ? .green : (comp.burstCountDelta < 0 ? .orange : .primary)
            )
            StatMetricTile(
                title: "Active Link Pairs",
                value: "\(comp.reportA.linkSynergy.totalLinkPairCount) → \(comp.reportB.linkSynergy.totalLinkPairCount)",
                subtitle: "Change: \(signedInt(comp.linkPairsDelta))",
                tint: comp.linkPairsDelta > 0 ? .green : (comp.linkPairsDelta < 0 ? .orange : .primary)
            )
            let unitDelta = comp.reportB.unitCount - comp.reportA.unitCount
            let pilotDelta = comp.reportB.totalPilotSlotCount - comp.reportA.totalPilotSlotCount
            let cmdDelta = comp.reportB.totalCommandSlotCount - comp.reportA.totalCommandSlotCount
            let baseDelta = comp.reportB.baseCount - comp.reportA.baseCount
            let blockA = comp.reportA.keywordCounts.first(where: { $0.keyword == .blocker })?.count ?? 0
            let blockB = comp.reportB.keywordCounts.first(where: { $0.keyword == .blocker })?.count ?? 0

            StatMetricTile(
                title: "Units / Pilots",
                value: "\(comp.reportA.unitCount)/\(comp.reportA.totalPilotSlotCount) → \(comp.reportB.unitCount)/\(comp.reportB.totalPilotSlotCount)",
                subtitle: "Units \(signedInt(unitDelta)) · Pilots \(signedInt(pilotDelta))"
            )
            StatMetricTile(
                title: "Cmd / Bases / Blockers",
                value: "\(comp.reportA.totalCommandSlotCount)/\(comp.reportA.baseCount)/\(blockA) → \(comp.reportB.totalCommandSlotCount)/\(comp.reportB.baseCount)/\(blockB)",
                subtitle: "Cmd \(signedInt(cmdDelta)) · Bases \(signedInt(baseDelta)) · Blockers \(signedInt(blockB - blockA))"
            )
            if let splitA = comp.matchSplitA, let splitB = comp.matchSplitB {
                let wrDelta = comp.winRateDelta ?? 0
                let lowSample = splitA.total < 5 || splitB.total < 5
                StatMetricTile(
                    title: "Match Win Rate",
                    value: "\(splitA.winRate.percentFormatted) → \(splitB.winRate.percentFormatted)",
                    subtitle: "\(splitA.recordString) vs \(splitB.recordString)\(lowSample ? " (Small sample)" : "")",
                    tint: lowSample ? .secondary : (wrDelta >= 0 ? .green : .red)
                )
            }
        }
    }

    private func metalTempoDeltaCard(
        inputs: (labelA: String, entriesA: [ResolvedDeckEntry], matchA: RecordSplit?, labelB: String, entriesB: [ResolvedDeckEntry], matchB: RecordSplit?)
    ) -> some View {
        let canSimulate = inputs.entriesA.contains(where: { $0.section == .main })
            && inputs.entriesB.contains(where: { $0.section == .main })

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Playability Comparison", systemImage: "cpu")
                    .font(.headline)
                Spacer()
                Button {
                    runComparisonSims(entriesA: inputs.entriesA, entriesB: inputs.entriesB)
                } label: {
                    if isSimulatingTempo {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(simA == nil ? "Compare" : "Re-run", systemImage: "bolt.fill")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isSimulatingTempo || !canSimulate)
            }

            Picker("Turn Order", selection: $simGoingFirst) {
                Text("Going 1st").tag(true)
                Text("Going 2nd (EX)").tag(false)
            }
            .pickerStyle(.segmented)
            .onChange(of: simGoingFirst) {
                cancelCompareSims()
            }

            HStack {
                Text("Keep Hand If...")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(MulliganStrategy.allCases) { strat in
                        Button(strat.displayName) {
                            simMulliganStrategy = strat
                            cancelCompareSims()
                        }
                    }
                } label: {
                    CompactMenuButtonLabel(title: simMulliganStrategy.displayName)
                }
            }

            if let simA, let simB {
                let brickDelta = simB.postMulliganBrickRate - simA.postMulliganBrickRate
                let t2Delta = (simB.turnMetrics(2)?.anyPlayableRate ?? 0) - (simA.turnMetrics(2)?.anyPlayableRate ?? 0)
                let linkDelta = (simB.turnMetrics(3)?.onCurveLinkRate ?? 0) - (simA.turnMetrics(3)?.onCurveLinkRate ?? 0)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 8)], spacing: 8) {
                    StatMetricTile(
                        title: "Slow Hands",
                        value: "\(simA.postMulliganBrickRate.percentFormatted) → \(simB.postMulliganBrickRate.percentFormatted)",
                        subtitle: "Change: \(signedPercent(brickDelta))",
                        tint: brickDelta < -0.005 ? .green : (brickDelta > 0.005 ? .red : .primary)
                    )
                    StatMetricTile(
                        title: "Turn 2 Play",
                        value: "\((simA.turnMetrics(2)?.anyPlayableRate ?? 0).percentFormatted) → \((simB.turnMetrics(2)?.anyPlayableRate ?? 0).percentFormatted)",
                        subtitle: "Change: \(signedPercent(t2Delta))",
                        tint: t2Delta > 0.005 ? .green : (t2Delta < -0.005 ? .red : .primary)
                    )
                    StatMetricTile(
                        title: "Turn 3 Link",
                        value: "\((simA.turnMetrics(3)?.onCurveLinkRate ?? 0).percentFormatted) → \((simB.turnMetrics(3)?.onCurveLinkRate ?? 0).percentFormatted)",
                        subtitle: "Change: \(signedPercent(linkDelta))",
                        tint: linkDelta > 0.005 ? .green : (linkDelta < -0.005 ? .red : .primary)
                    )
                }
            } else if !canSimulate {
                Text("Add Main Deck cards to both builds before comparing playability.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Test 60,000 hands on both decks to compare slow hands, Turn 2 playability, and Turn 3 Links.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private struct CompareBarDatum: Identifiable {
        let bucket: String
        let build: String
        let count: Int
        var id: String { "\(bucket)-\(build)" }
    }

    private func overlaidCurveCard(_ comp: DeckComparisonReport) -> some View {
        let points = curveKind == .level ? comp.levelComparison : comp.costComparison
        let bars: [CompareBarDatum] = points.flatMap { pt in
            [
                CompareBarDatum(bucket: "\(pt.value)", build: "A", count: pt.countA),
                CompareBarDatum(bucket: "\(pt.value)", build: "B", count: pt.countB),
            ]
        }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(curveKind.rawValue) Curve Comparison")
                    .font(.headline)
                Spacer()
                Picker("Curve", selection: $curveKind) {
                    ForEach(CurveKind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }

            HStack(spacing: 12) {
                Label("A: \(comp.labelA)", systemImage: "square.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Label("B: \(comp.labelB)", systemImage: "square.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }

            Chart(bars) { bar in
                BarMark(
                    x: .value(curveKind.rawValue, bar.bucket),
                    y: .value("Count", bar.count)
                )
                .foregroundStyle(by: .value("Build", bar.build))
                .position(by: .value("Build", bar.build))
                .cornerRadius(4)
            }
            .chartForegroundStyleScale([
                "A": Color.secondary.opacity(0.45),
                "B": Color.accentColor,
            ])
            .chartLegend(.hidden)
            .frame(height: 185)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func cardDiffCard(_ comp: DeckComparisonReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Card Differences (A → B)")
                    .font(.headline)
                Spacer()
                if !comp.diff.isEmpty {
                    Text("+\(comp.diff.totalCardsAdded) / –\(comp.diff.totalCardsRemoved)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if comp.diff.isEmpty {
                Text("Both builds have identical card lists.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                let displayedItems = showAllDiffItems ? comp.diff.items : Array(comp.diff.items.prefix(24))
                ForEach(displayedItems) { item in
                    HStack {
                        Text(item.delta > 0 ? "+\(item.delta)" : "\(item.delta)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .frame(width: 30, alignment: .leading)
                            .foregroundStyle(item.delta > 0 ? .green : .red)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.cardName)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Text("\(item.cardCode) · \(item.section.shortName)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Text("\(item.beforeQuantity) → \(item.afterQuantity)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if comp.diff.items.count > 24 {
                    Button(showAllDiffItems ? "Show Fewer" : "Show All \(comp.diff.items.count) Differences") {
                        showAllDiffItems.toggle()
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.top, 4)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func resolve(snapshotEntries: [SnapshotCardEntry]) -> [ResolvedDeckEntry] {
        snapshotEntries.compactMap { snap in
            guard let card = catalog.card(for: snap.cardCode) else { return nil }
            return ResolvedDeckEntry(
                id: snap.id,
                card: card,
                variant: card.variant(for: snap.variantID),
                quantity: snap.quantity,
                section: snap.section
            )
        }
    }

    private func runComparisonSims(entriesA: [ResolvedDeckEntry], entriesB: [ResolvedDeckEntry]) {
        simTask?.cancel()
        isSimulatingTempo = true
        let first = simGoingFirst
        let strat = simMulliganStrategy
        simTask = Task {
            defer { isSimulatingTempo = false }
            async let a = MetalMonteCarloEngine.shared.simulate(
                entries: entriesA,
                goingFirst: first,
                mulliganStrategy: strat,
                iterations: 60_000
            )
            async let b = MetalMonteCarloEngine.shared.simulate(
                entries: entriesB,
                goingFirst: first,
                mulliganStrategy: strat,
                iterations: 60_000
            )
            let (resA, resB) = await (a, b)
            guard !Task.isCancelled else { return }
            simA = resA
            simB = resB
        }
    }

    private func signedInt(_ val: Int) -> String {
        val > 0 ? "+\(val)" : "\(val)"
    }

    private func signedFloat(_ val: Double) -> String {
        let sign = val >= 0 ? "+" : ""
        return "Change: \(sign)\(String(format: "%.2f", val))"
    }

    private func signedPercent(_ val: Double) -> String {
        let sign = val >= 0 ? "+" : ""
        return "\(sign)\(String(format: "%.1f%%", val * 100))"
    }
}

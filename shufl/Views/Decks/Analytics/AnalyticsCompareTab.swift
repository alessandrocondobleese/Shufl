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

        var localizedName: String {
            switch self {
            case .versions: String(localized: "Versions")
            case .decks: String(localized: "Other Deck")
            }
        }
    }

    enum CurveKind: String, CaseIterable, Identifiable {
        case level = "Level"
        case cost = "Cost"
        var id: String { rawValue }

        var localizedName: String {
            switch self {
            case .level: String(localized: "Level")
            case .cost: String(localized: "Cost")
            }
        }
    }

    @State private var mode: CompareMode = .versions
    @State private var curveKind: CurveKind = .level
    @State private var baseSnapshotVersion: Int = 1
    @State private var targetSnapshotVersion: Int? = nil // nil = Current Draft
    @State private var otherDeckID: UUID? = nil
    @State private var simGoingFirst: Bool = true
    @State private var simMulliganStrategy: MulliganStrategy = .standardEarlyPlay
    @State private var showAllDiffItems: Bool = false
    @State private var selectedCompareBucket: String? = nil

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
            guard let snap = snapshots.first(where: { $0.versionNumber == baseSnapshotVersion }) ?? snapshots.last else {
                return nil
            }
            let entriesA = resolve(snapshotEntries: snap.decodedEntries)
            let matchesA = deck.safeMatches.filter { $0.deckVersionNumber == snap.versionNumber }.map(\.analyticsSnapshot)

            if let targetVer = targetSnapshotVersion,
               let targetSnap = snapshots.first(where: { $0.versionNumber == targetVer }) {
                let entriesB = resolve(snapshotEntries: targetSnap.decodedEntries)
                let matchesB = deck.safeMatches.filter { $0.deckVersionNumber == targetSnap.versionNumber }.map(\.analyticsSnapshot)
                return (
                    snap.displayTitle,
                    entriesA,
                    matchesA.isEmpty ? nil : MatchAnalytics.split(matchesA),
                    targetSnap.displayTitle,
                    entriesB,
                    matchesB.isEmpty ? nil : MatchAnalytics.split(matchesB)
                )
            } else {
                let entriesB = deck.resolvedEntries(using: catalog)
                let matchesB = deck.safeMatches.filter { $0.deckVersionNumber == deck.currentVersionNumber }.map(\.analyticsSnapshot)
                return (
                    snap.displayTitle,
                    entriesA,
                    matchesA.isEmpty ? nil : MatchAnalytics.split(matchesA),
                    String(localized: "Current Draft (v\(deck.currentVersionNumber))"),
                    entriesB,
                    matchesB.isEmpty ? nil : MatchAnalytics.split(matchesB)
                )
            }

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
                            let saved = deck.saveSnapshot(label: String(localized: "Initial Snapshot"), changeNote: "", in: modelContext)
                            baseSnapshotVersion = saved.versionNumber
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.top, 24)
            }
        }
        .onAppear {
            if let latestSnap = snapshots.last {
                baseSnapshotVersion = latestSnap.versionNumber
            }
            if otherDeckID == nil {
                otherDeckID = otherDecks.first?.id
            }
        }
        .onChange(of: mode) { cancelCompareSims(); selectedCompareBucket = nil }
        .onChange(of: baseSnapshotVersion) { cancelCompareSims(); selectedCompareBucket = nil }
        .onChange(of: targetSnapshotVersion) { cancelCompareSims(); selectedCompareBucket = nil }
        .onChange(of: otherDeckID) { cancelCompareSims(); selectedCompareBucket = nil }
        .onChange(of: deck.canonicalMainDeckSignature) { cancelCompareSims() }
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
                    Text(item.localizedName).tag(item)
                }
            }
            .pickerStyle(.segmented)

            switch mode {
            case .versions:
                if !snapshots.isEmpty {
                    let selectedSnap = snapshots.first(where: { $0.versionNumber == baseSnapshotVersion }) ?? snapshots.last
                    let targetLabel: String = {
                        if let ver = targetSnapshotVersion, let snap = snapshots.first(where: { $0.versionNumber == ver }) {
                            return snap.displayTitle
                        }
                        return String(localized: "Current Draft (v\(deck.currentVersionNumber))")
                    }()

                    HStack(spacing: 10) {
                        Text("Baseline (A)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Menu {
                            ForEach(snapshots) { snap in
                                Button {
                                    baseSnapshotVersion = snap.versionNumber
                                } label: {
                                    if snap.versionNumber == selectedSnap?.versionNumber {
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

                    if snapshots.count >= 2 {
                        HStack(spacing: 10) {
                            Text("Target (B)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Menu {
                                Button {
                                    targetSnapshotVersion = nil
                                } label: {
                                    if targetSnapshotVersion == nil {
                                        Label("Current Draft (v\(deck.currentVersionNumber))", systemImage: "checkmark")
                                    } else {
                                        Text("Current Draft (v\(deck.currentVersionNumber))")
                                    }
                                }
                                Divider()
                                ForEach(snapshots) { snap in
                                    Button {
                                        targetSnapshotVersion = snap.versionNumber
                                    } label: {
                                        if targetSnapshotVersion == snap.versionNumber {
                                            Label(snap.displayTitle, systemImage: "checkmark")
                                        } else {
                                            Text(snap.displayTitle)
                                        }
                                    }
                                }
                            } label: {
                                CompactMenuButtonLabel(title: targetLabel)
                            }
                        }
                    }

                    Text("Comparing \(selectedSnap?.displayTitle ?? "v1") (A) → \(targetLabel) (B)")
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
                            CompactMenuButtonLabel(title: selectedDeck?.name ?? String(localized: "Choose deck"))
                        }
                    }

                    if let selectedDeck {
                        Text("Comparing \(selectedDeck.name) (A) → \(deck.name) (B)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func deltaKPIGrid(_ comp: DeckComparisonReport) -> some View {
        let blockA = comp.reportA.keywordCounts.first(where: { $0.keyword == .blocker })?.count ?? 0
        let blockB = comp.reportB.keywordCounts.first(where: { $0.keyword == .blocker })?.count ?? 0

        let rows: [(label: String, a: String, b: String, delta: String, tint: Color)] = [
            (String(localized: "Avg Level"), String(format: "%.2f", comp.reportA.averageLevel), String(format: "%.2f", comp.reportB.averageLevel), signedShortFloat(comp.avgLevelDelta), .secondary),
            (String(localized: "Avg Cost"), String(format: "%.2f", comp.reportA.averageCost), String(format: "%.2f", comp.reportB.averageCost), signedShortFloat(comp.avgCostDelta), .secondary),
            ("Units", "\(comp.reportA.unitCount)", "\(comp.reportB.unitCount)", signedInt(comp.reportB.unitCount - comp.reportA.unitCount), .secondary),
            ("Pilots", "\(comp.reportA.totalPilotSlotCount)", "\(comp.reportB.totalPilotSlotCount)", signedInt(comp.reportB.totalPilotSlotCount - comp.reportA.totalPilotSlotCount), .secondary),
            ("Commands", "\(comp.reportA.totalCommandSlotCount)", "\(comp.reportB.totalCommandSlotCount)", signedInt(comp.reportB.totalCommandSlotCount - comp.reportA.totalCommandSlotCount), .secondary),
            ("Bases", "\(comp.reportA.baseCount)", "\(comp.reportB.baseCount)", signedInt(comp.reportB.baseCount - comp.reportA.baseCount), .secondary),
            ("Blockers", "\(blockA)", "\(blockB)", signedInt(blockB - blockA), .secondary),
            (String(localized: "Burst Cards"), "\(comp.reportA.burstOdds.burstCount)", "\(comp.reportB.burstOdds.burstCount)", signedInt(comp.burstCountDelta), .secondary),
            (String(localized: "Link Pairs"), "\(comp.reportA.linkSynergy.totalLinkPairCount)", "\(comp.reportB.linkSynergy.totalLinkPairCount)", signedInt(comp.linkPairsDelta), .secondary),
        ]

        return VStack(alignment: .leading, spacing: 10) {
            Text("Deck Metrics (A → B)")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Metric")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text("A")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    Text("B")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .gridColumnAlignment(.trailing)
                    Text("Δ")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                }
                Divider()
                ForEach(rows, id: \.label) { row in
                    let isPositive = row.delta.hasPrefix("+")
                    let isNegative = row.delta.hasPrefix("-") || row.delta.hasPrefix("−")
                    GridRow {
                        Text(row.label)
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(row.a)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(row.b)
                            .font(.caption.weight(.semibold).monospacedDigit())
                        Text(row.delta)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(isPositive ? Color.blue : (isNegative ? Color.orange : Color.secondary))
                    }
                    Divider().opacity(0.35)
                }
            }

            if let splitA = comp.matchSplitA, let splitB = comp.matchSplitB {
                let wrDelta = comp.winRateDelta ?? 0
                let lowSample = splitA.total < 5 || splitB.total < 5
                StatMetricTile(
                    title: "Match Win Rate",
                    value: "\(splitA.winRate.percentFormatted) → \(splitB.winRate.percentFormatted)",
                    subtitle: lowSample
                        ? String(localized: "\(splitA.recordString) vs \(splitB.recordString) (Small sample)")
                        : "\(splitA.recordString) vs \(splitB.recordString) (\(wrDelta.ppDeltaFormatted))",
                    tint: lowSample ? .secondary : (wrDelta >= 0 ? .green : .red),
                    surface: .nested
                )
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                let linkA = simA.turnMetrics(3)?.onCurveLinkRate ?? 0
                let linkB = simB.turnMetrics(3)?.onCurveLinkRate ?? 0
                let linkDelta = linkB - linkA
                let sigThreshold = 0.01 // 1.0 pp significance threshold prevents Monte Carlo noise coloring

                let brickCue = brickDelta <= -sigThreshold ? String(localized: "Better") : (brickDelta >= sigThreshold ? String(localized: "Worse") : String(localized: "Same"))
                let t2Cue = t2Delta >= sigThreshold ? String(localized: "Better") : (t2Delta <= -sigThreshold ? String(localized: "Worse") : String(localized: "Same"))
                let linkCue = linkDelta >= sigThreshold ? String(localized: "Better") : (linkDelta <= -sigThreshold ? String(localized: "Worse") : String(localized: "Same"))

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 8)], spacing: 8) {
                    StatMetricTile(
                        title: "Slow Hands",
                        value: "\(simA.postMulliganBrickRate.percentFormatted) → \(simB.postMulliganBrickRate.percentFormatted)",
                        subtitle: "\(brickDelta.ppDeltaFormatted) · \(brickCue)",
                        tint: brickDelta <= -sigThreshold ? .green : (brickDelta >= sigThreshold ? .red : .primary),
                        surface: .nested
                    )
                    StatMetricTile(
                        title: "Turn 2 Play",
                        value: "\((simA.turnMetrics(2)?.anyPlayableRate ?? 0).percentFormatted) → \((simB.turnMetrics(2)?.anyPlayableRate ?? 0).percentFormatted)",
                        subtitle: "\(t2Delta.ppDeltaFormatted) · \(t2Cue)",
                        tint: t2Delta >= sigThreshold ? .green : (t2Delta <= -sigThreshold ? .red : .primary),
                        surface: .nested
                    )
                    if linkA > 0 || linkB > 0 {
                        StatMetricTile(
                            title: "Turn 3 Link",
                            value: "\(linkA.percentFormatted) → \(linkB.percentFormatted)",
                            subtitle: "\(linkDelta.ppDeltaFormatted) · \(linkCue)",
                            tint: linkDelta >= sigThreshold ? .green : (linkDelta <= -sigThreshold ? .red : .primary),
                            surface: .nested
                        )
                    }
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
                Text(curveKind == .level ? "Level Curve Comparison" : "Cost Curve Comparison")
                    .font(.headline)
                Spacer()
                Picker("Curve", selection: $curveKind) {
                    ForEach(CurveKind.allCases) { kind in
                        Text(kind.localizedName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .onChange(of: curveKind) { selectedCompareBucket = nil }
            }

            WrappingChipLayout(spacing: 12, lineSpacing: 4) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.75)).frame(width: 10, height: 10)
                    Text("A: \(comp.labelA)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor).frame(width: 10, height: 10)
                    Text("B: \(comp.labelB)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let selBucket = selectedCompareBucket,
               let pt = points.first(where: { "\($0.value)" == selBucket }) {
                let delta = pt.countB - pt.countA
                HStack(spacing: 8) {
                    Text("\(curveKind.localizedName) \(pt.value):")
                        .font(.caption2.weight(.bold))
                    Text("A \(pt.countA) → B \(pt.countB) (\(signedInt(delta)))")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(delta > 0 ? .blue : (delta < 0 ? .orange : .secondary))
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Chart {
                if let selBucket = selectedCompareBucket {
                    RuleMark(x: .value("Selected", selBucket))
                        .foregroundStyle(Color.accentColor.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                ForEach(bars) { bar in
                    BarMark(
                        x: .value(curveKind.rawValue, bar.bucket),
                        y: .value("Cards", bar.count)
                    )
                    .foregroundStyle(by: .value("Build", bar.build))
                    .position(by: .value("Build", bar.build))
                    .cornerRadius(4)
                    .opacity(selectedCompareBucket == nil || selectedCompareBucket == bar.bucket ? 1.0 : 0.4)
                }
            }
            .chartYAxisLabel("Cards")
            .chartYAxis {
                AxisMarks(position: .leading) { val in
                    AxisGridLine()
                    AxisValueLabel {
                        if let intVal = val.as(Int.self) {
                            Text("\(intVal)")
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartXSelection(value: $selectedCompareBucket)
            .chartForegroundStyleScale([
                "A": Color.secondary.opacity(0.75),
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
        let sharedSeed = UInt64.random(in: 1...UInt64.max)
        simTask = Task {
            defer { isSimulatingTempo = false }
            async let a = MetalMonteCarloEngine.shared.simulate(
                entries: entriesA,
                goingFirst: first,
                mulliganStrategy: strat,
                iterations: 60_000,
                seed: sharedSeed
            )
            async let b = MetalMonteCarloEngine.shared.simulate(
                entries: entriesB,
                goingFirst: first,
                mulliganStrategy: strat,
                iterations: 60_000,
                seed: sharedSeed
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

    private func signedShortFloat(_ val: Double) -> String {
        if abs(val) < 0.005 { return "0.00" }
        return String(format: "%+.2f", val)
    }
}

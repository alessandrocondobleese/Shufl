import SwiftData
import SwiftUI

enum DeckGroupingMode: String, CaseIterable, Identifiable {
    case type = "Type"
    case level = "Level"
    case cost = "Cost"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .type: String(localized: "Type")
        case .level: String(localized: "Level")
        case .cost: String(localized: "Cost")
        }
    }
}

private struct CardDetailPresentation: Identifiable {
    let id = UUID()
    let card: Card
    let initialVariantID: String?
    let section: DeckSection
}

private struct RemovedEntryUndo: Identifiable {
    let id = UUID()
    let card: Card
    let variant: CardVariant
    let quantity: Int
    let section: DeckSection
    let previousCoverCode: String?
    let previousCoverVariantID: String?
}

struct DeckBuilderView: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let deck: Deck
    var onOpenVersions: (() -> Void)? = nil

    @AppStorage("shufl.deckBuilder.grouping") private var groupingRaw: String = DeckGroupingMode.type.rawValue
    @AppStorage("shufl.deckBuilder.showCompactCurves") private var showingCompactCurves = false

    @State private var activeSection: DeckSection = .main
    @State private var showingAddCardsSheet = false
    @State private var showingValidationDetails = false
    @State private var detailPresentation: CardDetailPresentation?
    @State private var variantTargetCard: Card?
    @State private var cachedAnalytics: DeckAnalyticsReport?
    @State private var cachedValidation: DeckValidationReport?
    @State private var cachedGroups: [EntryGroup] = []
    @State private var hasUnsavedSnapshotChanges = false
    @State private var browserFilter = CardFilter()
    @State private var browserOnlyLinks = false
    @State private var removedUndo: RemovedEntryUndo?

    private var grouping: DeckGroupingMode {
        DeckGroupingMode(rawValue: groupingRaw) ?? .type
    }

    private var groupingBinding: Binding<DeckGroupingMode> {
        Binding(
            get: { grouping },
            set: { groupingRaw = $0.rawValue }
        )
    }

    private var resolvedAll: [ResolvedDeckEntry] {
        deck.resolvedEntries(using: catalog)
    }

    private var validation: DeckValidationReport {
        cachedValidation ?? DeckValidator.validate(entries: resolvedAll)
    }

    private var analytics: DeckAnalyticsReport {
        cachedAnalytics ?? DeckAnalytics.analyze(entries: resolvedAll)
    }

    private var orphanLinkCodes: Set<String> {
        Set(analytics.linkSynergy.orphanUnits.map(\.unit.code))
    }

    private var sectionEntries: [(entry: DeckEntry, card: Card, variant: CardVariant)] {
        deck.entries(in: activeSection).compactMap { entry in
            guard let card = catalog.card(for: entry.cardCode) else { return nil }
            return (entry, card, card.variant(for: entry.variantID))
        }
        .sorted { lhs, rhs in
            if lhs.card.level != rhs.card.level { return lhs.card.level < rhs.card.level }
            if lhs.card.cost != rhs.card.cost { return lhs.card.cost < rhs.card.cost }
            if lhs.card.code != rhs.card.code { return lhs.card.code < rhs.card.code }
            return lhs.variant.id < rhs.variant.id
        }
    }

    private var missingSuggestedTokens: [Card] {
        let existingTokenCodes = Set(deck.entries(in: .tokenEX).map(\.cardCode))
        return catalog.tokenCards(for: analytics.suggestedTokenCodes)
            .filter { !existingTokenCodes.contains($0.code) }
    }

    private var compositionSummaryText: String {
        var parts: [String] = []
        parts.append("\(analytics.unitCount) Units")
        if analytics.purePilotCount > 0 { parts.append("\(analytics.purePilotCount) Pilots") }
        if analytics.dualPilotCommandCount > 0 { parts.append("\(analytics.dualPilotCommandCount) Dual") }
        if analytics.pureCommandCount > 0 { parts.append("\(analytics.pureCommandCount) Cmd") }
        if analytics.baseCount > 0 { parts.append("\(analytics.baseCount) Bases") }
        parts.append("\(analytics.burstOdds.burstCount) Burst")
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                // iPhone Duo unfolded / iPad side-by-side workspace
                HStack(spacing: 0) {
                    deckListPane
                        .frame(minWidth: 320, maxWidth: 440)
                    Divider()
                    DeckCardBrowserPane(
                        deck: deck,
                        section: activeSection,
                        filter: $browserFilter,
                        onlyLinksWithDeck: $browserOnlyLinks
                    )
                }
            } else {
                deckListPane
            }
        }
        .sheet(isPresented: $showingAddCardsSheet) {
            NavigationStack {
                DeckCardBrowserPane(
                    deck: deck,
                    section: activeSection,
                    filter: $browserFilter,
                    onlyLinksWithDeck: $browserOnlyLinks
                )
                .navigationTitle("Add to \(activeSection.displayName)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 6) {
                            ColorPipStack(colors: validation.distinctColors, pipSize: 10)
                            Text(activeSection == .main ? "\(validation.mainDeckCount)/50" : "\(activeSection.displayName) (\(deck.totalCount(in: activeSection)))")
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .accessibleNumericTransition()
                                .foregroundStyle(
                                    activeSection == .main
                                        ? (validation.mainDeckCount == 50 ? Color.primary : Color.orange)
                                        : Color.primary
                                )
                            Circle()
                                .fill(validation.isTournamentLegal ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                                .accessibilityHidden(true)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showingAddCardsSheet = false }
                            .fontWeight(.semibold)
                    }
                }
            }
        }
        .sheet(item: $detailPresentation) { item in
            CardDetailSheet(
                card: item.card,
                initialVariantID: item.initialVariantID,
                deckContext: (deck, item.section)
            )
        }
        .sheet(item: $variantTargetCard) { card in
            VariantPickerSheet(deck: deck, card: card, section: activeSection)
        }
        .overlay(alignment: .bottom) {
            if let undo = removedUndo {
                HStack(spacing: 10) {
                    Image(systemName: "trash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Removed \(undo.quantity)× \(undo.card.name)")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Button("Undo") {
                        restoreRemovedEntry(undo)
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: Capsule())
                .padding(.bottom, 14)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .task(id: undo.id) {
                    try? await Task.sleep(for: .seconds(4))
                    if removedUndo?.id == undo.id {
                        withReducedMotionAwareAnimation(reduceMotion) {
                            removedUndo = nil
                        }
                    }
                }
            }
        }
        .onAppear {
            refreshDerivedStats()
        }
        .onChange(of: deck.updatedAt) {
            refreshDerivedStats()
        }
        .onChange(of: catalog.isLoaded) {
            refreshDerivedStats()
        }
        .onChange(of: activeSection) {
            refreshGroupedSections()
        }
        .onChange(of: groupingRaw) {
            refreshGroupedSections()
        }
        .onChange(of: deck.safeSnapshots.count) {
            refreshUnsavedIndicator()
        }
    }

    private func refreshDerivedStats() {
        let resolved = deck.resolvedEntries(using: catalog)
        cachedValidation = DeckValidator.validate(entries: resolved)
        cachedAnalytics = DeckAnalytics.analyze(entries: resolved)
        refreshGroupedSections()
        refreshUnsavedIndicator()
    }

    private func refreshUnsavedIndicator() {
        guard let latest = deck.safeSnapshots.last else {
            hasUnsavedSnapshotChanges = false
            return
        }
        let diff = DeckDiffEngine.diff(
            from: latest.decodedEntries,
            to: deck.snapshotEntries,
            cardNameLookup: { catalog.card(for: $0)?.name ?? $0 }
        )
        hasUnsavedSnapshotChanges = !diff.isEmpty
    }

    private func refreshGroupedSections() {
        cachedGroups = computeGroupedSections()
    }

    private func removeEntryWithUndo(_ entry: DeckEntry, card: Card, variant: CardVariant) {
        let undo = RemovedEntryUndo(
            card: card,
            variant: variant,
            quantity: entry.quantity,
            section: entry.section,
            previousCoverCode: deck.coverCardCode,
            previousCoverVariantID: deck.coverVariantID
        )
        deck.removeEntry(entry, in: modelContext)
        withReducedMotionAwareAnimation(reduceMotion) {
            removedUndo = undo
        }
    }

    private func restoreRemovedEntry(_ undo: RemovedEntryUndo) {
        deck.addCard(
            undo.card,
            variant: undo.variant,
            quantity: undo.quantity,
            section: undo.section,
            in: modelContext
        )
        if let prevCode = undo.previousCoverCode {
            deck.coverCardCode = prevCode
            deck.coverVariantID = undo.previousCoverVariantID
        }
        withReducedMotionAwareAnimation(reduceMotion) {
            removedUndo = nil
        }
    }

    private func jumpToMatchingPilots(for unit: Card) {
        browserFilter.clearFilters(keepSectionScope: true)
        browserFilter.types = [.pilot]
        if let firstReq = unit.link.pilots.first ?? unit.link.traits.first {
            browserFilter.searchText = firstReq
            browserOnlyLinks = false
        } else {
            browserOnlyLinks = true
        }
        activeSection = .main
        if horizontalSizeClass != .regular {
            showingAddCardsSheet = true
        }
    }

    private var deckListPane: some View {
        VStack(spacing: 0) {
            deckSummaryHeader
            Divider()

            List {
                if !missingSuggestedTokens.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("Suggested Unit Tokens", systemImage: "sparkles")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.indigo)
                                Spacer()
                                Text("Deployed by Main Deck")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(missingSuggestedTokens) { token in
                                        SuggestedTokenCard(
                                            token: token,
                                            onInspect: {
                                                detailPresentation = CardDetailPresentation(
                                                    card: token,
                                                    initialVariantID: token.defaultVariant.id,
                                                    section: .tokenEX
                                                )
                                            },
                                            onAdd: {
                                                deck.addCard(token, quantity: 1, section: .tokenEX, in: modelContext)
                                            }
                                        )
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if cachedGroups.isEmpty || cachedGroups.allSatisfy({ $0.items.isEmpty }) {
                    Section {
                        ContentUnavailableView {
                            Label("No \(activeSection.displayName) Cards", systemImage: "plus.rectangle.on.rectangle")
                        } description: {
                            let hint = horizontalSizeClass == .regular
                                ? String(localized: "Use the + button on any card in the browser on the right to add it.")
                                : String(localized: "Tap Add Cards to browse and add cards to \(activeSection.displayName).")
                            switch activeSection {
                            case .main:
                                Text("50 Main Deck cards · Max 2 Colors · Up to 4 copies per card.\n\(hint)")
                            case .resource:
                                Text("Optional: leave empty to use generic table Resources, or add exactly 10 Resource cards.\n\(hint)")
                            case .tokenEX:
                                Text("Optional reference area for EX Base, EX Resource, and Unit Tokens deployed by your Main Deck.\n\(hint)")
                            }
                        } actions: {
                            if horizontalSizeClass != .regular {
                                Button("Add Cards") {
                                    showingAddCardsSheet = true
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                } else {
                    ForEach(cachedGroups, id: \.title) { group in
                        Section {
                            ForEach(group.items, id: \.entry.id) { item in
                                let totalForCode = deck.totalQuantity(for: item.card.code, in: activeSection)
                                DeckEntryRow(
                                    deck: deck,
                                    entry: item.entry,
                                    card: item.card,
                                    variant: item.variant,
                                    totalCopiesForCode: totalForCode,
                                    isOverCopyLimit: validation.overCopyLimitCodes[item.card.code] != nil,
                                    isOrphanLinkUnit: orphanLinkCodes.contains(item.card.code),
                                    onInspect: {
                                        detailPresentation = CardDetailPresentation(
                                            card: item.card,
                                            initialVariantID: item.variant.id,
                                            section: activeSection
                                        )
                                    },
                                    onPickVariant: { variantTargetCard = item.card },
                                    onRemoveWithUndo: {
                                        removeEntryWithUndo(item.entry, card: item.card, variant: item.variant)
                                    },
                                    onFindPilots: {
                                        jumpToMatchingPilots(for: item.card)
                                    }
                                )
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        removeEntryWithUndo(item.entry, card: item.card, variant: item.variant)
                                    } label: {
                                        Label("Remove", systemImage: "trash")
                                    }
                                    if item.card.variants.count > 1 {
                                        Button {
                                            variantTargetCard = item.card
                                        } label: {
                                            Label("Artwork", systemImage: "photo.stack")
                                        }
                                        .tint(.indigo)
                                    }
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    if activeSection == .main && totalForCode < DeckValidationReport.maxCopiesPerCardCode {
                                        let delta = DeckValidationReport.maxCopiesPerCardCode - totalForCode
                                        Button {
                                            deck.setQuantity(for: item.entry, quantity: item.entry.quantity + delta, in: modelContext)
                                        } label: {
                                            Label("Fill to 4×", systemImage: "4.circle.fill")
                                        }
                                        .tint(.blue)
                                    }
                                }
                            }
                        } header: {
                            HStack {
                                Text(group.title)
                                Spacer()
                                Text("\(group.totalCount)")
                                    .font(.caption.weight(.bold).monospacedDigit())
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private var deckSummaryHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ColorPipStack(colors: validation.distinctColors, pipSize: 12)

                Text("\(validation.mainDeckCount)/50")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(validation.mainDeckCount == 50 ? Color.primary : Color.orange)

                Button {
                    showingValidationDetails.toggle()
                } label: {
                    ValidityBadge(report: validation, showsDisclosureIndicator: true)
                }
                .buttonStyle(.plain)

                if hasUnsavedSnapshotChanges, let onOpenVersions {
                    Button(action: onOpenVersions) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                            Text("Save v\(deck.currentVersionNumber)")
                                .font(.caption2.weight(.bold).monospacedDigit())
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Save unsaved changes as version \(deck.currentVersionNumber)")
                }

                Spacer()

                if horizontalSizeClass != .regular {
                    Button {
                        showingAddCardsSheet = true
                    } label: {
                        Label("Add Cards", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            if showingValidationDetails && !validation.issues.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(validation.issues) { issue in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: issue.severity == .error ? "xmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(issue.severity == .error ? .red : .orange)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(issue.title)
                                    .font(.caption.weight(.semibold))
                                Text(issue.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if activeSection == .main && analytics.mainDeckCount > 0 {
                // Readable composition summary + collapsible mini curves
                HStack(spacing: 6) {
                    Text(compositionSummaryText)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    InfoPopoverButton(
                        title: "Deck Breakdown",
                        message: "Dual cards can be played as either a Pilot or a Command. Burst cards trigger a bonus effect when revealed from your Shields."
                    )

                    Spacer(minLength: 4)

                    if horizontalSizeClass != .regular {
                        Button {
                            withReducedMotionAwareAnimation(reduceMotion) {
                                showingCompactCurves.toggle()
                            }
                        } label: {
                            Label(showingCompactCurves ? "Hide" : "Curve", systemImage: "chart.bar.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if (horizontalSizeClass == .regular || showingCompactCurves) && !analytics.levelCurve.isEmpty {
                    let sharedMax = max(
                        analytics.levelCurve.map(\.totalCount).max() ?? 1,
                        analytics.costCurve.map(\.totalCount).max() ?? 1
                    )
                    HStack(spacing: 12) {
                        CompactCurveMiniBar(buckets: analytics.levelCurve, title: String(localized: "Level Curve"), sharedMaxCount: sharedMax)
                        CompactCurveMiniBar(buckets: analytics.costCurve, title: String(localized: "Cost Curve"), sharedMaxCount: sharedMax)
                    }
                }
            }

            HStack(spacing: 8) {
                Picker("Section", selection: $activeSection) {
                    Text("Main (\(validation.mainDeckCount))").tag(DeckSection.main)
                    Text("Res (\(validation.resourceDeckCount))").tag(DeckSection.resource)
                    Text("Tokens (\(validation.tokenEXCount))").tag(DeckSection.tokenEX)
                }
                .pickerStyle(.segmented)

                if activeSection == .main {
                    Menu {
                        Picker("Group By", selection: groupingBinding) {
                            ForEach(DeckGroupingMode.allCases) { mode in
                                Text("Group by \(mode.localizedName)").tag(mode)
                            }
                        }
                    } label: {
                        Image(systemName: "rectangle.3.group")
                            .font(.body.weight(.semibold))
                            .frame(width: 34, height: 32)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .accessibilityLabel("Group deck cards by \(grouping.localizedName)")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private struct EntryGroup {
        let title: String
        let items: [(entry: DeckEntry, card: Card, variant: CardVariant)]
        var totalCount: Int { items.reduce(0) { $0 + $1.entry.quantity } }
    }

    private func computeGroupedSections() -> [EntryGroup] {
        let entries = sectionEntries
        guard activeSection == .main else {
            return entries.isEmpty ? [] : [EntryGroup(title: activeSection.displayName, items: entries)]
        }

        switch grouping {
        case .type:
            let grouped = Dictionary(grouping: entries) { $0.card.primaryType }
            var groups: [EntryGroup] = CardType.mainDeckTypes.compactMap { type in
                guard let items = grouped[type], !items.isEmpty else { return nil }
                return EntryGroup(title: "\(type.displayName)s", items: items)
            }
            let knownTypes = Set(CardType.mainDeckTypes)
            let otherItems = entries.filter { !knownTypes.contains($0.card.primaryType) }
            if !otherItems.isEmpty {
                groups.append(EntryGroup(title: String(localized: "Other Cards"), items: otherItems))
            }
            return groups
        case .level:
            let grouped = Dictionary(grouping: entries) { $0.card.level }
            return grouped.keys.sorted().map { level in
                EntryGroup(title: String(localized: "Level \(level)"), items: grouped[level] ?? [])
            }
        case .cost:
            let grouped = Dictionary(grouping: entries) { $0.card.cost }
            return grouped.keys.sorted().map { cost in
                EntryGroup(title: String(localized: "Cost \(cost)"), items: grouped[cost] ?? [])
            }
        }
    }
}

private struct SuggestedTokenCard: View {
    let token: Card
    let onInspect: () -> Void
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: onInspect) {
                CardArtworkView(
                    imageName: token.defaultVariant.imageName,
                    size: .medium,
                    cornerRadius: 7
                )
            }
            .buttonStyle(.plain)

            Text(token.name)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.primary)

            Text("\(token.ap)/\(token.hp)")
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Button(action: onAdd) {
                Label("Add", systemImage: "plus")
                    .font(.caption2.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .controlSize(.mini)
        }
        .frame(width: 92)
        .padding(7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

private struct DeckEntryRow: View {
    @Environment(\.modelContext) private var modelContext

    let deck: Deck
    let entry: DeckEntry
    let card: Card
    let variant: CardVariant
    let totalCopiesForCode: Int
    let isOverCopyLimit: Bool
    var isOrphanLinkUnit: Bool = false
    let onInspect: () -> Void
    let onPickVariant: () -> Void
    let onRemoveWithUndo: () -> Void
    let onFindPilots: () -> Void

    @State private var hapticCount = 0
    @State private var showingOrphanLinkTip = false

    private var atMainCopyCap: Bool {
        entry.section == .main && totalCopiesForCode >= DeckValidationReport.maxCopiesPerCardCode
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onInspect) {
                HStack(spacing: 10) {
                    CardArtworkView(imageName: variant.imageName, size: .thumbnail, cornerRadius: 5)
                        .frame(width: 38)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            if let color = card.color {
                                ColorPip(color: color, size: 9)
                            }
                            Text(card.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if isOverCopyLimit {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                    .accessibilityLabel("Over 4 copy limit")
                            }
                            if isOrphanLinkUnit {
                                Button {
                                    showingOrphanLinkTip.toggle()
                                } label: {
                                    Image(systemName: "link.badge.plus")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Missing Link Pilot")
                                .popover(isPresented: $showingOrphanLinkTip) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Label("No Matching Link Pilot", systemImage: "link.badge.plus")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.orange)
                                        Text("Requires \(card.link.displaySummary). Add a matching Pilot to activate Link abilities.")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Button {
                                            showingOrphanLinkTip = false
                                            onFindPilots()
                                        } label: {
                                            Label("Find Matching Pilots", systemImage: "magnifyingglass")
                                                .font(.caption.weight(.semibold))
                                                .frame(maxWidth: .infinity)
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.orange)
                                        .controlSize(.small)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: 250)
                                    .presentationCompactAdaptation(.popover)
                                }
                            }
                        }

                        WrappingChipLayout(spacing: 5, lineSpacing: 2) {
                            if !card.isResourceLike && !card.isUnitToken && !card.isEXBase {
                                Text("Lv.\(card.level)·C\(card.cost)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if let stat = card.compactStatLabel {
                                Text(stat)
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(card.isBaseLike ? .teal : (card.isPureCommand ? .purple : .orange))
                            }
                            if card.isDualPilotCommand {
                                Text("Pilot/Cmd")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.purple)
                            }
                            if let topKW = card.keywords.first {
                                Text(topKW.displayLabel)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.indigo)
                            }
                            if card.hasBurst {
                                Text("Burst")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.pink)
                            }
                            if card.variants.count > 1 {
                                Text(variant.displayRarity)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                Button {
                    if entry.quantity <= 1 {
                        onRemoveWithUndo()
                    } else {
                        deck.setQuantity(for: entry, quantity: entry.quantity - 1, in: modelContext)
                    }
                    hapticCount += 1
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove 1 copy of \(card.name)")

                Text("\(entry.quantity)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .accessibleNumericTransition()
                    .frame(minWidth: 18)
                    .foregroundStyle(isOverCopyLimit ? .red : .primary)

                Button {
                    deck.setQuantity(for: entry, quantity: entry.quantity + 1, in: modelContext)
                    hapticCount += 1
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                        .foregroundStyle(atMainCopyCap ? Color.secondary.opacity(0.3) : Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(atMainCopyCap)
                .accessibilityLabel("Add 1 copy of \(card.name)")
            }
        }
        .padding(.vertical, 2)
        .sensoryFeedback(.impact(weight: .light), trigger: hapticCount)
        .contextMenu {
            Button(action: onInspect) {
                Label("Details & Artwork", systemImage: "info.circle")
            }
            if entry.section == .main && totalCopiesForCode < DeckValidationReport.maxCopiesPerCardCode {
                let delta = DeckValidationReport.maxCopiesPerCardCode - totalCopiesForCode
                Button {
                    deck.setQuantity(for: entry, quantity: entry.quantity + delta, in: modelContext)
                    hapticCount += 1
                } label: {
                    Label("Fill to 4× Playset", systemImage: "4.circle")
                }
            }
            if card.variants.count > 1 {
                Button(action: onPickVariant) {
                    Label("Choose Card Artworks", systemImage: "photo.stack")
                }
            }
            Button {
                deck.coverCardCode = card.code
                deck.coverVariantID = variant.id
                deck.updatedAt = Date()
            } label: {
                Label("Set as Deck Cover", systemImage: "star")
            }
            Button(role: .destructive) {
                onRemoveWithUndo()
            } label: {
                Label("Remove from Deck", systemImage: "trash")
            }
        }
    }
}

struct DeckCardBrowserPane: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext

    let deck: Deck
    let section: DeckSection
    @Binding var filter: CardFilter
    @Binding var onlyLinksWithDeck: Bool

    @State private var displayedCards: [Card] = []
    @State private var lastSearchText = ""
    @State private var showingFilters = false
    @State private var detailCard: Card?
    @State private var variantCard: Card?
    @State private var hapticCount = 0

    private var effectiveFilter: CardFilter {
        var copy = filter
        copy.sectionScope = section
        return copy
    }

    private let columns = [
        GridItem(.adaptive(minimum: 112, maximum: 152), spacing: 10)
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search \(section.displayName)...", text: $filter.searchText)
                        .textFieldStyle(.plain)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !filter.searchText.isEmpty {
                        Button {
                            filter.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 32, minHeight: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button {
                    showingFilters = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        if filter.activeFilterCount > 0 {
                            Text("\(filter.activeFilterCount)")
                                .font(.caption.weight(.bold).monospacedDigit())
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(filter.isActive ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12))
                    )
                    .foregroundStyle(filter.isActive ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(filter.activeFilterCount > 0 ? "Filters, \(filter.activeFilterCount) active" : "Filters")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            if section == .main {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("\(displayedCards.count)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)

                        let activeDeckColors = deck.activeColors(using: catalog)
                        if !activeDeckColors.isEmpty && filter.colors != Set(activeDeckColors) {
                            Button {
                                filter.colors = Set(activeDeckColors)
                            } label: {
                                Label("Deck Colors", systemImage: "paintpalette")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(Color.accentColor.opacity(0.16), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(GundamColor.allCases) { color in
                            let selected = filter.colors.contains(color)
                            Button {
                                if selected { filter.colors.remove(color) } else { filter.colors.insert(color) }
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(color.swiftUIColor)
                                        .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.7))
                                        .frame(width: 9, height: 9)
                                    Text(color.shortCode)
                                        .font(.caption2.weight(.bold))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(selected ? color.swiftUIColor.opacity(0.24) : Color.secondary.opacity(0.1))
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(color.localizedName) filter")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }

                        ForEach(CardType.mainDeckTypes) { type in
                            let selected = filter.types.contains(type)
                            Button {
                                if selected { filter.types.remove(type) } else { filter.types.insert(type) }
                            } label: {
                                Text(type.displayName)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .foregroundStyle(selected ? type.accentColor : .primary)
                                    .background(
                                        Capsule().fill(selected ? type.accentColor.opacity(0.22) : Color.secondary.opacity(0.1))
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }

                        Button {
                            onlyLinksWithDeck.toggle()
                        } label: {
                            Label("Matches My Links", systemImage: "link")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .foregroundStyle(onlyLinksWithDeck ? .white : .orange)
                                .background(
                                    Capsule().fill(onlyLinksWithDeck ? Color.orange : Color.orange.opacity(0.14))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(onlyLinksWithDeck ? .isSelected : [])

                        if filter.isActive || onlyLinksWithDeck {
                            Button("Clear") {
                                filter.clearFilters(keepSectionScope: true)
                                onlyLinksWithDeck = false
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
            }

            Divider()

            if !catalog.isLoaded {
                ProgressView("Loading cards...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if displayedCards.isEmpty {
                ContentUnavailableView {
                    Label("No Matching Cards", systemImage: "magnifyingglass")
                } description: {
                    Text("No cards match your current search or filter settings.")
                } actions: {
                    if filter.isActive || !filter.searchText.isEmpty || onlyLinksWithDeck {
                        Button("Clear Filters") {
                            filter.searchText = ""
                            filter.clearFilters(keepSectionScope: true)
                            onlyLinksWithDeck = false
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
            let qtyByCode = Dictionary(
                deck.entries(in: section).map { ($0.cardCode, $0.quantity) },
                uniquingKeysWith: +
            )
            let deckColorSet = Set(deck.activeColors(using: catalog))
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(displayedCards) { card in
                        let currentQty = qtyByCode[card.code] ?? 0
                        let atCap = section == .main && currentQty >= DeckValidationReport.maxCopiesPerCardCode
                        let isThirdColor = section == .main
                            && deckColorSet.count >= DeckValidationReport.maxColors
                            && card.color.map { !deckColorSet.contains($0) } == true
                            && currentQty == 0
                        VStack(alignment: .leading, spacing: 5) {
                            // Consistent rule: tapping the card ALWAYS opens CardDetailSheet (with deck controls & artwork picker)
                            Button {
                                detailCard = card
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    ZStack(alignment: .topTrailing) {
                                        CardArtworkView(
                                            imageName: card.defaultVariant.imageName,
                                            size: .medium,
                                            cornerRadius: 8
                                        )
                                        .opacity(isThirdColor ? 0.55 : 1.0)
                                        if card.variants.count > 1 {
                                            Text("+\(card.variants.count - 1)")
                                                .font(.caption2.weight(.bold).monospacedDigit())
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(.ultraThinMaterial, in: Capsule())
                                                .padding(4)
                                        }
                                    }

                                    Text(card.name)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    HStack(spacing: 4) {
                                        if !card.isResourceLike && !card.isUnitToken && !card.isEXBase {
                                            Text("L\(card.level)·C\(card.cost)")
                                                .foregroundStyle(.secondary)
                                        }
                                        if let stat = card.compactStatLabel {
                                            Text(stat)
                                                .fontWeight(.semibold)
                                                .foregroundStyle(card.isBaseLike ? .teal : .orange)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .font(.caption2.monospacedDigit())
                                    .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)

                            // Explicit - / count / + bar for zero-ambiguity adding & removing
                            HStack(spacing: 0) {
                                Button {
                                    decrementOne(of: card)
                                    hapticCount += 1
                                } label: {
                                    Image(systemName: "minus")
                                        .font(.caption.weight(.bold))
                                        .frame(maxWidth: .infinity, minHeight: 40)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(currentQty > 0 ? Color.primary : Color.secondary.opacity(0.3))
                                .disabled(currentQty == 0)
                                .accessibilityLabel("Remove 1 copy of \(card.name)")

                                Text(section == .main && atCap ? "\(currentQty)/4" : "\(currentQty)")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .accessibleNumericTransition()
                                    .frame(minWidth: 24)
                                    .foregroundStyle(
                                        section == .main && currentQty > 4
                                            ? Color.red
                                            : (currentQty > 0 ? Color.accentColor : Color.secondary)
                                    )

                                Button {
                                    deck.addCard(card, quantity: 1, section: section, in: modelContext)
                                    hapticCount += 1
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.caption.weight(.bold))
                                        .frame(maxWidth: .infinity, minHeight: 40)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(atCap ? Color.secondary.opacity(0.3) : Color.accentColor)
                                .disabled(atCap)
                                .accessibilityLabel("Add 1 copy of \(card.name)")
                            }
                            .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .contextMenu {
                            if section == .main && currentQty < DeckValidationReport.maxCopiesPerCardCode {
                                let delta = DeckValidationReport.maxCopiesPerCardCode - currentQty
                                Button {
                                    deck.addCard(card, quantity: delta, section: section, in: modelContext)
                                    hapticCount += 1
                                } label: {
                                    Label(
                                        currentQty == 0 ? String(localized: "Add Playset (4×)") : String(localized: "Fill to 4× (+\(delta))"),
                                        systemImage: "4.circle"
                                    )
                                }
                            }
                            if card.variants.count > 1 {
                                Button {
                                    variantCard = card
                                } label: {
                                    Label("Choose Artwork", systemImage: "photo.stack")
                                }
                            }
                            if currentQty > 0 {
                                Button(role: .destructive) {
                                    for entry in deck.entries(in: section) where entry.cardCode == card.code {
                                        deck.removeEntry(entry, in: modelContext)
                                    }
                                    hapticCount += 1
                                } label: {
                                    Label("Remove All", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                .padding(12)
            }
            .scrollDismissesKeyboard(.interactively)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: hapticCount)
        .task(id: BrowserQueryKey(
            filter: effectiveFilter,
            onlyLinksWithDeck: onlyLinksWithDeck,
            deckUpdatedAt: onlyLinksWithDeck ? deck.updatedAt : .distantPast,
            isLoaded: catalog.isLoaded
        )) {
            guard catalog.isLoaded else {
                displayedCards = []
                return
            }
            let searchChanged = filter.searchText != lastSearchText
            lastSearchText = filter.searchText
            if searchChanged && !filter.searchText.isEmpty {
                try? await Task.sleep(for: .milliseconds(120))
                if Task.isCancelled { return }
            }
            displayedCards = applyBrowserFilter()
        }
        .sheet(isPresented: $showingFilters) {
            CardFilterSheet(filter: $filter, lockSectionScope: true)
        }
        .sheet(item: $detailCard) { card in
            CardDetailSheet(card: card, deckContext: (deck, section))
        }
        .sheet(item: $variantCard) { card in
            VariantPickerSheet(deck: deck, card: card, section: section)
        }
    }

    private func applyBrowserFilter() -> [Card] {
        let base = catalog.filtered(with: effectiveFilter)
        guard onlyLinksWithDeck, section == .main else { return base }
        let deckMainCards = deck.resolvedEntries(using: catalog, section: .main).map(\.card)
        let deckLinkUnits = deckMainCards.filter { $0.isUnit && $0.hasLinkRequirements }
        let deckPilots = deckMainCards.filter(\.isPilot)
        return base.filter { candidate in
            if candidate.isPilot {
                return deckLinkUnits.contains { $0.matchesLink(with: candidate) }
            }
            if candidate.isUnit && candidate.hasLinkRequirements {
                return deckPilots.contains { candidate.matchesLink(with: $0) }
            }
            return false
        }
    }

    private func decrementOne(of card: Card) {
        if let entry = deck.entries(in: section).last(where: { $0.cardCode == card.code }) {
            deck.setQuantity(for: entry, quantity: entry.quantity - 1, in: modelContext)
        }
    }

    private struct BrowserQueryKey: Equatable {
        let filter: CardFilter
        let onlyLinksWithDeck: Bool
        let deckUpdatedAt: Date
        let isLoaded: Bool
    }
}

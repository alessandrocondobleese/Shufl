import SwiftData
import SwiftUI

enum DeckGroupingMode: String, CaseIterable, Identifiable {
    case type = "Type"
    case level = "Level"
    case cost = "Cost"

    var id: String { rawValue }
}

private struct CardDetailPresentation: Identifiable {
    let id = UUID()
    let card: Card
    let initialVariantID: String?
    let section: DeckSection
}

struct DeckBuilderView: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let deck: Deck

    @State private var activeSection: DeckSection = .main
    @State private var grouping: DeckGroupingMode = .type
    @State private var showingAddCardsSheet = false
    @State private var showingValidationDetails = false
    @State private var detailPresentation: CardDetailPresentation?
    @State private var variantTargetCard: Card?

    private var resolvedAll: [ResolvedDeckEntry] {
        deck.resolvedEntries(using: catalog)
    }

    private var validation: DeckValidationReport {
        DeckValidator.validate(entries: resolvedAll)
    }

    private var analytics: DeckAnalyticsReport {
        DeckAnalytics.analyze(entries: resolvedAll)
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

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                // iPhone Duo unfolded / iPad side-by-side workspace
                HStack(spacing: 0) {
                    deckListPane
                        .frame(minWidth: 320, maxWidth: 440)
                    Divider()
                    DeckCardBrowserPane(deck: deck, section: activeSection)
                }
            } else {
                deckListPane
            }
        }
        .sheet(isPresented: $showingAddCardsSheet) {
            NavigationStack {
                DeckCardBrowserPane(deck: deck, section: activeSection)
                    .navigationTitle("Add to \(activeSection.displayName)")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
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

                if sectionEntries.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("No \(activeSection.displayName) Cards", systemImage: "plus.rectangle.on.rectangle")
                        } description: {
                            Text(horizontalSizeClass == .regular
                                ? "Use the + button on any card in the browser on the right to add it."
                                : "Tap Add Cards to browse and add cards to \(activeSection.displayName).")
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
                    ForEach(groupedSections, id: \.title) { group in
                        Section {
                            ForEach(group.items, id: \.entry.id) { item in
                                DeckEntryRow(
                                    deck: deck,
                                    entry: item.entry,
                                    card: item.card,
                                    variant: item.variant,
                                    isOverCopyLimit: validation.overCopyLimitCodes[item.card.code] != nil,
                                    onInspect: {
                                        detailPresentation = CardDetailPresentation(
                                            card: item.card,
                                            initialVariantID: item.variant.id,
                                            section: activeSection
                                        )
                                    },
                                    onPickVariant: { variantTargetCard = item.card }
                                )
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
                    ValidityBadge(report: validation)
                }
                .buttonStyle(.plain)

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

            if activeSection == .main && !analytics.levelCurve.isEmpty {
                HStack(spacing: 12) {
                    CompactCurveMiniBar(buckets: analytics.levelCurve, title: "Level Curve")
                    CompactCurveMiniBar(buckets: analytics.costCurve, title: "Cost Curve")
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
                        Picker("Group By", selection: $grouping) {
                            ForEach(DeckGroupingMode.allCases) { mode in
                                Text("Group by \(mode.rawValue)").tag(mode)
                            }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.title3)
                    }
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

    private var groupedSections: [EntryGroup] {
        guard activeSection == .main else {
            return [EntryGroup(title: activeSection.displayName, items: sectionEntries)]
        }

        switch grouping {
        case .type:
            let grouped = Dictionary(grouping: sectionEntries) { $0.card.primaryType }
            return CardType.mainDeckTypes.compactMap { type in
                guard let items = grouped[type], !items.isEmpty else { return nil }
                return EntryGroup(title: "\(type.displayName)s", items: items)
            }
        case .level:
            let grouped = Dictionary(grouping: sectionEntries) { $0.card.level }
            return grouped.keys.sorted().map { level in
                EntryGroup(title: "Level \(level)", items: grouped[level] ?? [])
            }
        case .cost:
            let grouped = Dictionary(grouping: sectionEntries) { $0.card.cost }
            return grouped.keys.sorted().map { cost in
                EntryGroup(title: "Cost \(cost)", items: grouped[cost] ?? [])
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
                    size: .thumbnail,
                    cornerRadius: 7
                )
            }
            .buttonStyle(.plain)

            Text(token.name)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.primary)

            Text("AP \(token.ap) / HP \(token.hp)")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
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
    let isOverCopyLimit: Bool
    let onInspect: () -> Void
    let onPickVariant: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onInspect) {
                HStack(spacing: 10) {
                    CardArtworkView(imageName: variant.imageName, size: .thumbnail, cornerRadius: 5)
                        .frame(width: 38)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(card.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if isOverCopyLimit {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            }
                        }

                        HStack(spacing: 6) {
                            Text(card.code)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            Text("Lv.\(card.level) · C\(card.cost)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if card.hasBurst {
                                Text("Burst")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.pink)
                            }
                            if card.variants.count > 1 {
                                Text(variant.displayRarity)
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 5)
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

            HStack(spacing: 8) {
                Button {
                    deck.setQuantity(for: entry, quantity: entry.quantity - 1, in: modelContext)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Text("\(entry.quantity)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .frame(minWidth: 18)
                    .foregroundStyle(isOverCopyLimit ? .red : .primary)

                Button {
                    deck.setQuantity(for: entry, quantity: entry.quantity + 1, in: modelContext)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button(action: onInspect) {
                Label("Details & Artwork", systemImage: "info.circle")
            }
            if card.variants.count > 1 {
                Button(action: onPickVariant) {
                    Label("Split Copies by Variant", systemImage: "photo.stack")
                }
            }
            Button {
                deck.coverCardCode = card.code
                deck.coverVariantID = variant.id
            } label: {
                Label("Set as Deck Cover", systemImage: "star")
            }
            Button(role: .destructive) {
                deck.removeEntry(entry, in: modelContext)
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

    @State private var filter = CardFilter()
    @State private var displayedCards: [Card] = []
    @State private var lastSearchText = ""
    @State private var showingFilters = false
    @State private var detailCard: Card?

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
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !filter.searchText.isEmpty {
                        Button {
                            filter.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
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
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(filter.isActive ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12))
                    )
                    .foregroundStyle(filter.isActive ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)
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
                        }

                        if filter.isActive {
                            Button("Clear") {
                                filter.clearFilters(keepSectionScope: true)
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

            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(displayedCards) { card in
                        let currentQty = deck.totalQuantity(for: card.code, in: section)
                        VStack(alignment: .leading, spacing: 5) {
                            // Consistent rule: tapping the card ALWAYS opens CardDetailSheet (with deck controls & artwork picker)
                            Button {
                                detailCard = card
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    ZStack(alignment: .topTrailing) {
                                        CardArtworkView(
                                            imageName: card.defaultVariant.imageName,
                                            size: .thumbnail,
                                            cornerRadius: 8
                                        )
                                        if card.variants.count > 1 {
                                            Text("+\(card.variants.count - 1)")
                                                .font(.system(size: 9, weight: .bold).monospacedDigit())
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
                                }
                            }
                            .buttonStyle(.plain)

                            // Explicit - / count / + bar for zero-ambiguity adding & removing
                            HStack(spacing: 0) {
                                Button {
                                    decrementOne(of: card)
                                } label: {
                                    Image(systemName: "minus")
                                        .font(.caption.weight(.bold))
                                        .frame(maxWidth: .infinity, minHeight: 26)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(currentQty > 0 ? Color.primary : Color.secondary.opacity(0.3))
                                .disabled(currentQty == 0)

                                Text("\(currentQty)")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .frame(minWidth: 22)
                                    .foregroundStyle(
                                        section == .main && currentQty > 4
                                            ? Color.red
                                            : (currentQty > 0 ? Color.accentColor : Color.secondary)
                                    )

                                Button {
                                    deck.addCard(card, quantity: 1, section: section, in: modelContext)
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.caption.weight(.bold))
                                        .frame(maxWidth: .infinity, minHeight: 26)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            }
                            .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                .padding(12)
            }
        }
        .task(id: effectiveFilter) {
            let searchChanged = filter.searchText != lastSearchText
            lastSearchText = filter.searchText
            if searchChanged && !filter.searchText.isEmpty {
                try? await Task.sleep(for: .milliseconds(120))
                if Task.isCancelled { return }
            }
            displayedCards = catalog.filtered(with: effectiveFilter)
        }
        .onAppear {
            if displayedCards.isEmpty {
                displayedCards = catalog.filtered(with: effectiveFilter)
            }
        }
        .sheet(isPresented: $showingFilters) {
            CardFilterSheet(filter: $filter, lockSectionScope: true)
        }
        .sheet(item: $detailCard) { card in
            CardDetailSheet(card: card, deckContext: (deck, section))
        }
    }

    private func decrementOne(of card: Card) {
        if let entry = deck.entries(in: section).last(where: { $0.cardCode == card.code }) {
            deck.setQuantity(for: entry, quantity: entry.quantity - 1, in: modelContext)
        }
    }
}

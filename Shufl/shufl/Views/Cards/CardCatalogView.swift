import SwiftData
import SwiftUI

struct CardCatalogView: View {
    @Environment(CardCatalog.self) private var catalog

    @AppStorage("shufl.cardCatalog.isGridView") private var isGridView = true
    @State private var filter = CardFilter()
    @State private var displayedCards: [Card] = []
    @State private var lastSearchText = ""
    @State private var showingFilters = false
    @State private var selectedCard: Card?

    private let gridColumns = [
        GridItem(.adaptive(minimum: 112, maximum: 156), spacing: 10)
    ]

    private struct CatalogQueryKey: Equatable {
        let filter: CardFilter
        let isLoaded: Bool
    }

    var body: some View {
        Group {
            if let error = catalog.loadError {
                ContentUnavailableView(
                    "Catalog Unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else if !catalog.isLoaded {
                ProgressView("Loading card catalog...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    pinnedSearchBar
                    quickFilterBar
                    Divider()
                    if displayedCards.isEmpty {
                        ContentUnavailableView {
                            Label("No Matching Cards", systemImage: "magnifyingglass")
                        } description: {
                            Text("Try clearing a filter or adjusting your search query.")
                        } actions: {
                            if filter.isActive || !filter.searchText.isEmpty {
                                Button("Clear Filters") {
                                    filter.searchText = ""
                                    filter.clearFilters(keepSectionScope: false)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    } else if isGridView {
                        cardGrid
                    } else {
                        cardList
                    }
                }
            }
        }
        .navigationTitle("Cards")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort By", selection: $filter.sortOrder) {
                        ForEach(CardSortOrder.allCases) { order in
                            Text(order.localizedName).tag(order)
                        }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }

                Button {
                    isGridView.toggle()
                } label: {
                    Label(isGridView ? "List View" : "Grid View", systemImage: isGridView ? "list.bullet" : "square.grid.3x3")
                }
            }
        }
        .task(id: CatalogQueryKey(filter: filter, isLoaded: catalog.isLoaded)) {
            guard catalog.isLoaded else { return }
            let searchChanged = filter.searchText != lastSearchText
            lastSearchText = filter.searchText
            if searchChanged && !filter.searchText.isEmpty {
                try? await Task.sleep(for: .milliseconds(120))
                if Task.isCancelled { return }
            }
            displayedCards = catalog.filtered(with: filter)
        }
        .onAppear {
            if catalog.isLoaded && displayedCards.isEmpty {
                displayedCards = catalog.filtered(with: filter)
            }
        }
        .sheet(isPresented: $showingFilters) {
            CardFilterSheet(filter: $filter)
        }
        .sheet(item: $selectedCard) { card in
            CardDetailSheet(card: card)
        }
    }

    private var pinnedSearchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search name, code, trait, pilot, effect...", text: $filter.searchText)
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
            .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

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
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(filter.isActive ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12))
                )
                .foregroundStyle(filter.isActive ? Color.accentColor : Color.primary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(filter.activeFilterCount > 0 ? "Filters, \(filter.activeFilterCount) active" : "Filters")
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var quickFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("\(displayedCards.count) cards")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)

                if filter.isActive {
                    Button {
                        filter.clearFilters(keepSectionScope: false)
                    } label: {
                        Label("Clear", systemImage: "xmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.red.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Divider()
                    .frame(height: 16)

                ForEach(GundamColor.allCases) { color in
                    let isSelected = filter.colors.contains(color)
                    Button {
                        if isSelected {
                            filter.colors.remove(color)
                        } else {
                            filter.colors.insert(color)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(color.swiftUIColor)
                                .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.75))
                                .frame(width: 10, height: 10)
                            Text(color.localizedName)
                                .font(.caption.weight(.medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(isSelected ? color.swiftUIColor.opacity(0.22) : Color.secondary.opacity(0.1))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? color.swiftUIColor : .clear, lineWidth: 1.2)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(color.localizedName) filter")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }

                ForEach(CardType.mainDeckTypes) { type in
                    let isSelected = filter.types.contains(type)
                    Button {
                        if isSelected {
                            filter.types.remove(type)
                        } else {
                            filter.types.insert(type)
                        }
                    } label: {
                        Text(type.displayName)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .fill(isSelected ? type.accentColor.opacity(0.22) : Color.secondary.opacity(0.1))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(isSelected ? type.accentColor : .clear, lineWidth: 1.2)
                            )
                            .foregroundStyle(isSelected ? type.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }

                Button {
                    filter.onlyBurst.toggle()
                } label: {
                    Text("Burst")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(filter.onlyBurst ? Color.pink.opacity(0.22) : Color.secondary.opacity(0.1))
                        )
                        .foregroundStyle(filter.onlyBurst ? .pink : .primary)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(filter.onlyBurst ? .isSelected : [])
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private var cardGrid: some View {
        ScrollView {
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(displayedCards) { card in
                    Button {
                        selectedCard = card
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                CardArtworkView(
                                    imageName: card.defaultVariant.imageName,
                                    size: .medium,
                                    cornerRadius: 8
                                )
                                if card.variants.count > 1 {
                                    Text("+\(card.variants.count - 1)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(.regularMaterial, in: Capsule())
                                        .overlay(Capsule().strokeBorder(.primary.opacity(0.18), lineWidth: 0.75))
                                        .padding(4)
                                }
                            }
                            Text(card.name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(.primary)
                            HStack(spacing: 4) {
                                Text(card.code)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 2)
                                if let stat = card.compactStatLabel {
                                    Text(stat)
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(card.isBaseLike ? .teal : .orange)
                                }
                                if !card.isResourceLike && !card.isUnitToken && !card.isEXBase {
                                    Text("Lv.\(card.level)·C\(card.cost)")
                                        .font(.caption2.weight(.medium).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var cardList: some View {
        List(displayedCards) { card in
            Button {
                selectedCard = card
            } label: {
                HStack(spacing: 12) {
                    CardArtworkView(
                        imageName: card.defaultVariant.imageName,
                        size: .thumbnail,
                        cornerRadius: 6
                    )
                    .frame(width: 44)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(card.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Text(card.code)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 6) {
                            Text(card.typeDisplayLabel)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            if let pilotName = card.pilotName, card.isDualPilotCommand {
                                Text("[\(pilotName)]")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                            }
                        }
                        CardQuickStatsRow(card: card)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
    }
}

#Preview {
    NavigationStack {
        CardCatalogView()
    }
    .environment(CardCatalog())
    .environment(CardImageLoader())
    .modelContainer(for: [Deck.self, DeckEntry.self, DeckSnapshot.self, MatchSession.self, MatchRecord.self], inMemory: true)
}

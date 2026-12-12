import SwiftData
import SwiftUI

struct DeckCoverPickerSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    let deck: Deck

    @State private var includeAllAltArts = false

    private struct CoverOption: Identifiable, Hashable {
        let card: Card
        let variant: CardVariant
        var id: String { "\(card.code)|\(variant.id)" }
    }

    private var coverOptions: [CoverOption] {
        let resolved = deck.resolvedEntries(using: catalog)
        var seen: Set<String> = []
        var options: [CoverOption] = []

        // Order Main Deck cards first, then Resources, then Tokens/EX
        let ordered = resolved.sorted { lhs, rhs in
            if lhs.section != rhs.section {
                return sectionRank(lhs.section) < sectionRank(rhs.section)
            }
            if lhs.card.primaryType.sortOrder != rhs.card.primaryType.sortOrder {
                return lhs.card.primaryType.sortOrder < rhs.card.primaryType.sortOrder
            }
            return (lhs.card.level, lhs.card.code) > (rhs.card.level, rhs.card.code)
        }

        for entry in ordered {
            let variantsToShow = includeAllAltArts ? entry.card.variants : [entry.variant]
            for variant in variantsToShow {
                let key = "\(entry.card.code)|\(variant.id)"
                if seen.insert(key).inserted {
                    options.append(CoverOption(card: entry.card, variant: variant))
                }
            }
        }
        return options
    }

    private func sectionRank(_ section: DeckSection) -> Int {
        switch section {
        case .main: 0
        case .resource: 1
        case .tokenEX: 2
        }
    }

    private let columns = [
        GridItem(.adaptive(minimum: 108, maximum: 148), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            Group {
                if coverOptions.isEmpty {
                    ContentUnavailableView(
                        "No Cards in Deck",
                        systemImage: "photo.on.rectangle.angled",
                        description: Text("Add cards to \(deck.name) first to pick a cover card.")
                    )
                } else {
                    VStack(spacing: 0) {
                        Toggle("Show All Alt-Art Variants", isOn: $includeAllAltArts)
                            .font(.subheadline)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.bar)

                        Divider()

                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(coverOptions) { option in
                                    let isCurrent = isSelectedCover(option)
                                    Button {
                                        deck.coverCardCode = option.card.code
                                        deck.coverVariantID = option.variant.id
                                        deck.updatedAt = Date()
                                        dismiss()
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            ZStack(alignment: .topTrailing) {
                                                CardArtworkView(
                                                    imageName: option.variant.imageName,
                                                    size: .thumbnail,
                                                    cornerRadius: 8
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                        .strokeBorder(isCurrent ? Color.accentColor : .clear, lineWidth: 3)
                                                )

                                                if isCurrent {
                                                    Image(systemName: "star.circle.fill")
                                                        .font(.title3)
                                                        .symbolRenderingMode(.palette)
                                                        .foregroundStyle(.white, Color.accentColor)
                                                        .padding(5)
                                                }
                                            }

                                            Text(option.card.name)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)

                                            Text("\(option.card.code) · \(option.variant.displayRarity)")
                                                .font(.system(size: 10).monospaced())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(14)
                        }
                    }
                }
            }
            .navigationTitle("Choose Deck Cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if deck.coverCardCode != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Auto") {
                            deck.coverCardCode = nil
                            deck.coverVariantID = nil
                            deck.updatedAt = Date()
                            dismiss()
                        }
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func isSelectedCover(_ option: CoverOption) -> Bool {
        guard let effective = deck.effectiveCover(using: catalog) else { return false }
        return effective.0.code == option.card.code && effective.1.id == option.variant.id
    }
}

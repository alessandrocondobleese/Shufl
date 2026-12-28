import SwiftData
import SwiftUI

struct VariantPickerSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let deck: Deck
    let card: Card
    let section: DeckSection

    @State private var hapticCount = 0

    private var entriesForCard: [DeckEntry] {
        deck.entries(in: section).filter { $0.cardCode == card.code }
    }

    private var totalAcrossVariants: Int {
        entriesForCard.reduce(0) { $0 + $1.quantity }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("Total \(card.code) in \(section.displayName)")
                            .font(.subheadline)
                        Spacer()
                        Text("\(totalAcrossVariants)" + (section == .main ? " / 4" : ""))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(section == .main && totalAcrossVariants > 4 ? .red : .primary)
                    }
                } footer: {
                    Text("All alt-art variants of \(card.code) share the 4-copy deck limit. Adjust quantities per artwork below.")
                }

                Section("Available Artwork Variants") {
                    ForEach(card.variants) { variant in
                        let currentQty = quantity(for: variant)
                        HStack(spacing: 12) {
                            CardArtworkView(imageName: variant.imageName, size: .thumbnail, cornerRadius: 7)
                                .frame(width: 54)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(variant.displayRarity)
                                    .font(.headline)
                                if let label = variant.label, !label.isEmpty {
                                    Text(label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Text(variant.id)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                            }

                            Spacer()

                            HStack(spacing: 4) {
                                Button {
                                    deck.addCard(card, variant: variant, quantity: -1, section: section, in: modelContext)
                                    hapticCount += 1
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .font(.title2)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(currentQty > 0 ? Color.secondary : Color.secondary.opacity(0.25))
                                .disabled(currentQty == 0)
                                .accessibilityLabel("Remove 1 copy of \(variant.displayRarity)")

                                Text("\(currentQty)")
                                    .font(.headline.monospacedDigit())
                                    .frame(minWidth: 20)

                                let atMainCap = (section == .main && totalAcrossVariants >= DeckValidationReport.maxCopiesPerCardCode)
                                Button {
                                    deck.addCard(card, variant: variant, quantity: 1, section: section, in: modelContext)
                                    hapticCount += 1
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.title2)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(atMainCap ? Color.secondary.opacity(0.3) : Color.accentColor)
                                .disabled(atMainCap)
                                .accessibilityLabel("Add 1 copy of \(variant.displayRarity)")
                            }
                        }
                        .padding(.vertical, 4)

                        if totalAcrossVariants > 0 && currentQty < totalAcrossVariants {
                            Button {
                                useVariantForAllCopies(variant)
                                hapticCount += 1
                            } label: {
                                Label("Use \(variant.displayRarity) for All \(totalAcrossVariants)×", systemImage: "sparkles.rectangle.stack")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Artwork Variants")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.impact(weight: .light), trigger: hapticCount)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func useVariantForAllCopies(_ target: CardVariant) {
        let total = totalAcrossVariants
        guard total > 0 else { return }
        for entry in entriesForCard {
            deck.removeEntry(entry, in: modelContext)
        }
        deck.addCard(card, variant: target, quantity: total, section: section, in: modelContext)
    }

    private func quantity(for variant: CardVariant) -> Int {
        entriesForCard.first(where: { $0.variantID == variant.id })?.quantity ?? 0
    }
}

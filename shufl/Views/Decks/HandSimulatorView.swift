import SwiftData
import SwiftUI

struct HandSimulatorView: View {
    @Environment(CardCatalog.self) private var catalog

    let deck: Deck

    @State private var simulator = HandSimulator()
    @State private var detailCard: Card?

    private var resolvedMain: [ResolvedDeckEntry] {
        deck.resolvedEntries(using: catalog, section: .main)
    }

    private let handColumns = [
        GridItem(.adaptive(minimum: 98, maximum: 136), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            if resolvedMain.isEmpty {
                ContentUnavailableView(
                    "No Main Deck Cards",
                    systemImage: "hand.raised.fingers.spread",
                    description: Text("Add cards to your Main Deck to test opening hands, mulligans, and 6-Shield Burst setups.")
                )
                .padding(.top, 48)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    controlsBar
                    statusSummaryStrip
                    if !simulator.handLinkedPairs.isEmpty {
                        liveLinkBanner
                    }
                    openingHandSection
                    shieldsSection
                    remainingOddsSection
                }
                .padding()
            }
        }
        .onAppear {
            if simulator.totalDeckCount == 0 {
                simulator.load(entries: resolvedMain)
            }
        }
        .onChange(of: deck.updatedAt) {
            simulator.load(entries: resolvedMain)
        }
        .sheet(item: $detailCard) { card in
            CardDetailSheet(card: card)
        }
    }

    private var controlsBar: some View {
        HStack(spacing: 10) {
            Button {
                simulator.load(entries: resolvedMain)
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "shuffle")
                        .font(.subheadline.weight(.semibold))
                    Text("New Hand")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)

            Button {
                simulator.performMulligan()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                    Text("Mulligan")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .disabled(!simulator.canMulligan)

            Button {
                simulator.drawNextCard()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "plus.rectangle.on.rectangle")
                        .font(.subheadline.weight(.semibold))
                    Text("Draw")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .disabled(!simulator.canDraw)
        }
    }

    private var statusSummaryStrip: some View {
        HStack(spacing: 8) {
            StatMetricTile(
                title: "Turn",
                value: simulator.turnNumber == 0 ? "Opening" : "Turn \(simulator.turnNumber)",
                subtitle: simulator.hasMulliganed ? "Mulliganed" : "Kept"
            )
            StatMetricTile(
                title: "Hand",
                value: "\(simulator.hand.count)",
                subtitle: "\(simulator.library.count) in deck"
            )
            StatMetricTile(
                title: "Shields",
                value: "\(simulator.shields.count)",
                subtitle: simulator.revealShields ? "\(simulator.shieldBurstCount) Burst" : "Hidden",
                tint: simulator.revealShields && simulator.shieldBurstCount > 0 ? .pink : .primary
            )
        }
    }

    private var liveLinkBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Active Link Ready in Hand!", systemImage: "link.circle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.green)
            ForEach(Array(simulator.handLinkedPairs.enumerated()), id: \.offset) { _, pair in
                Text("\(pair.unit.name) + \(pair.pilot.pilotName ?? pair.pilot.name)")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var openingHandSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Hand (\(simulator.hand.count))")
                    .font(.headline)
                Spacer()
                Text("Tap a card for details")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: handColumns, spacing: 10) {
                ForEach(simulator.hand) { instance in
                    Button {
                        detailCard = instance.card
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            CardArtworkView(imageName: instance.variant.imageName, size: .medium, cornerRadius: 8)
                            Text(instance.card.name)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(.primary)
                            Text("Lv.\(instance.card.level) · C\(instance.card.cost) · \(instance.card.primaryType.displayName)")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var shieldsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("6 Shields", systemImage: "shield.fill")
                    .font(.headline)
                Spacer()
                Toggle("Peek Shields", isOn: $simulator.revealShields)
                    .labelsHidden()
                Text(simulator.revealShields ? "Visible" : "Face Down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(simulator.shields.enumerated()), id: \.element.id) { idx, instance in
                        if simulator.revealShields {
                            Button {
                                detailCard = instance.card
                            } label: {
                                VStack(spacing: 4) {
                                    ZStack(alignment: .topTrailing) {
                                        CardArtworkView(imageName: instance.variant.imageName, size: .thumbnail, cornerRadius: 7)
                                            .frame(width: 72)
                                        if instance.card.hasBurst {
                                            Text("BURST")
                                                .font(.system(size: 8, weight: .black))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .foregroundStyle(.white)
                                                .background(.pink, in: Capsule())
                                                .padding(3)
                                        }
                                    }
                                    Text("S\(idx + 1)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        } else {
                            VStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(.regularMaterial)
                                    .overlay(
                                        VStack(spacing: 4) {
                                            Image(systemName: "shield.lefthalf.filled")
                                                .font(.title3)
                                                .foregroundStyle(.secondary)
                                            Text("#\(idx + 1)")
                                                .font(.caption2.weight(.bold).monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(.secondary.opacity(0.25), lineWidth: 1)
                                    )
                                    .aspectRatio(63.0 / 88.0, contentMode: .fit)
                                    .frame(width: 72)
                                Text("Shield")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var remainingOddsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Next Draw Chances (\(simulator.library.count) cards left)")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 8)], spacing: 8) {
                ForEach(simulator.remainingCategoryOdds) { item in
                    StatMetricTile(
                        title: item.label,
                        value: item.nextDrawProbability.precisePercentFormatted,
                        subtitle: "\(item.remainingCopies) left"
                    )
                }
            }
        }
    }
}

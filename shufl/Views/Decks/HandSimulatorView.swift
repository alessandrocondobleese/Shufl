import SwiftData
import SwiftUI

struct HandSimulatorView: View {
    @Environment(CardCatalog.self) private var catalog

    let deck: Deck

    @State private var simulator = HandSimulator()
    @State private var detailCard: Card?
    @State private var hapticCount = 0

    private var resolvedMain: [ResolvedDeckEntry] {
        deck.resolvedEntries(using: catalog, section: .main)
    }

    private let handColumns = [
        GridItem(.adaptive(minimum: 100, maximum: 140), spacing: 10)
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
                    turnOrderBar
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
                .frame(maxWidth: 840)
                .frame(maxWidth: .infinity)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: hapticCount)
        .onAppear {
            if catalog.isLoaded && simulator.totalDeckCount == 0 && !resolvedMain.isEmpty {
                simulator.load(entries: resolvedMain)
            }
        }
        .onChange(of: catalog.isLoaded) {
            if catalog.isLoaded && !resolvedMain.isEmpty {
                simulator.load(entries: resolvedMain)
            }
        }
        .onChange(of: deck.updatedAt) {
            if catalog.isLoaded {
                simulator.load(entries: resolvedMain)
            }
        }
        .sheet(item: $detailCard) { card in
            CardDetailSheet(card: card)
        }
    }

    private var turnOrderBar: some View {
        Picker("Turn Order", selection: Bindable(simulator).goingFirst) {
            Text("Going 1st").tag(true)
            Text("Going 2nd (EX)").tag(false)
        }
        .pickerStyle(.segmented)
    }

    private var controlsBar: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.25)) {
                    simulator.load(entries: resolvedMain)
                }
                hapticCount += 1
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
                withAnimation(.snappy(duration: 0.25)) {
                    simulator.performMulligan()
                }
                hapticCount += 1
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
                withAnimation(.snappy(duration: 0.25)) {
                    simulator.drawNextCard()
                }
                hapticCount += 1
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "plus.rectangle.on.rectangle")
                        .font(.subheadline.weight(.semibold))
                    Text("Draw (T\(simulator.turnNumber + 1))")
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
                title: "Turn & Level",
                value: simulator.turnNumber == 0
                    ? (simulator.goingFirst ? "Open" : "Opp T1 · Lv.1")
                    : "T\(simulator.turnNumber) · Lv.\(simulator.simulatedEffectiveLevel)",
                subtitle: simulator.hasMulliganed
                    ? "Mulliganed · \(simulator.simulatedResources) Res\(simulator.hasSimulatedEXResource ? "+EX" : "")"
                    : "Kept · \(simulator.simulatedResources) Res\(simulator.hasSimulatedEXResource ? "+EX" : "")"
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
        let isPlayableNow = simulator.hasPlayableLinkNow
        let onlineLevel = simulator.earliestHandLinkLevel ?? 0
        let bannerTint: Color = isPlayableNow ? .green : .orange

        return VStack(alignment: .leading, spacing: 4) {
            Label(
                isPlayableNow
                    ? "Link Playable Now! (Lv.\(simulator.simulatedEffectiveLevel))"
                    : "Link Pair in Hand — Online at Lv.\(onlineLevel)",
                systemImage: "link.circle.fill"
            )
            .font(.caption.weight(.bold))
            .foregroundStyle(bannerTint)

            ForEach(Array(simulator.handLinkedPairs.enumerated()), id: \.offset) { _, pair in
                let linkLv = max(pair.unit.level, pair.pilot.level)
                let combinedCost = pair.unit.cost + pair.pilot.cost
                Text("\(pair.unit.name) + \(pair.pilot.pilotName ?? pair.pilot.name) (Lv.\(linkLv) · C\(combinedCost))")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bannerTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var openingHandSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Hand (\(simulator.hand.count))")
                    .font(.headline)
                Spacer()
                Text(simulator.turnNumber == 0 ? "Tap Draw to start Turn 1" : "Green = playable now")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: handColumns, spacing: 10) {
                ForEach(simulator.hand) { instance in
                    let playable = simulator.isPlayableNow(instance.card)
                    Button {
                        detailCard = instance.card
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ZStack(alignment: .topLeading) {
                                CardArtworkView(imageName: instance.variant.imageName, size: .medium, cornerRadius: 8)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(playable ? Color.green : Color.clear, lineWidth: 2)
                                    )
                                if playable {
                                    Text("PLAY")
                                        .font(.caption2.weight(.black))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .foregroundStyle(.white)
                                        .background(Color.green, in: Capsule())
                                        .padding(4)
                                }
                            }
                            Text(instance.card.name)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(.primary)
                            HStack(spacing: 4) {
                                Text("L\(instance.card.level)·C\(instance.card.cost)")
                                    .foregroundStyle(.secondary)
                                if let stat = instance.card.compactStatLabel {
                                    Text(stat)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(instance.card.isBaseLike ? .teal : .orange)
                                }
                                if instance.card.isDualPilotCommand {
                                    Text("P/C")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.purple)
                                }
                            }
                            .font(.caption2.monospacedDigit())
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
                Label("Shields (\(simulator.shields.count))", systemImage: "shield.fill")
                    .font(.headline)
                Spacer()
                if !simulator.shields.isEmpty {
                    Button("Break Top") {
                        withAnimation(.snappy(duration: 0.25)) {
                            _ = simulator.breakTopShield()
                        }
                        hapticCount += 1
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            Toggle("Peek Shields (\(simulator.revealShields ? "Visible" : "Face Down"))", isOn: $simulator.revealShields)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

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
                                                .font(.caption2.weight(.black))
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

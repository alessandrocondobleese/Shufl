import SwiftData
import SwiftUI
import UIKit

struct CardDetailSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(CardImageLoader.self) private var imageLoader
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]

    let card: Card
    var initialVariantID: String? = nil
    var deckContext: (deck: Deck, section: DeckSection)? = nil

    @State private var selectedVariantID: String = ""
    @State private var addedToast: String?
    @State private var inspectedRelatedCard: Card? = nil
    @State private var showAllLinkMatches = false
    @State private var activeFullImage: UIImage? = nil
    @State private var copyHapticCount = 0

    private var activeVariant: CardVariant {
        card.variant(for: selectedVariantID.isEmpty ? initialVariantID : selectedVariantID)
    }

    private var matchingLinkPilots: [Card] {
        guard card.hasLinkRequirements else { return [] }
        return catalog.cards.filter { $0.isPilot && card.matchesLink(with: $0) }
    }

    private var matchingLinkUnits: [Card] {
        guard card.isPilot else { return [] }
        return catalog.compatibleLinkUnits(for: card)
    }

    private var decksContainingCard: [(deck: Deck, count: Int)] {
        decks.compactMap { deck in
            let count = deck.totalQuantity(for: card.code)
            return count > 0 ? (deck, count) : nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    artworkHeader
                    if let ctx = deckContext {
                        deckContextControls(deck: ctx.deck, section: ctx.section)
                    }
                    if !card.isResourceLike {
                        statsGrid
                    }
                    metadataSection
                    if !card.link.isEmpty {
                        linkSection
                    }
                    if card.isPilot && !matchingLinkUnits.isEmpty {
                        reverseLinkUnitsSection
                    }
                    if !card.visibleEffects.isEmpty {
                        effectsSection
                    }
                    if !card.tokenCodes.isEmpty {
                        tokensSection
                    }
                    if deckContext == nil {
                        deckMembershipSection
                    }
                }
                .padding()
            }
            .navigationTitle(card.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if deckContext == nil {
                        if decks.isEmpty {
                            Button {
                                let newDeck = Deck(name: String(localized: "\(card.name) Deck"))
                                modelContext.insert(newDeck)
                                newDeck.addCard(card, variant: activeVariant, quantity: 1, in: modelContext)
                                addedToast = String(localized: "Created \(newDeck.name)")
                            } label: {
                                Label("New Deck", systemImage: "plus.square.on.square")
                            }
                        } else {
                            Menu {
                                ForEach(decks) { deck in
                                    Button {
                                        deck.addCard(card, variant: activeVariant, quantity: 1, in: modelContext)
                                        addedToast = String(localized: "Added \(card.name) to \(deck.name)")
                                    } label: {
                                        let qty = deck.totalQuantity(for: card.code)
                                        Label(qty > 0 ? "\(deck.name) (\(qty))" : deck.name, systemImage: "plus.circle")
                                    }
                                }
                            } label: {
                                Label("Add to Deck", systemImage: "plus.square.on.square")
                            }
                        }
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .overlay(alignment: .bottom) {
                if let addedToast {
                    Text(addedToast)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: Capsule())
                        .padding(.bottom, 12)
                        .task(id: addedToast) {
                            try? await Task.sleep(for: .seconds(1.8))
                            self.addedToast = nil
                        }
                }
            }
            .sheet(item: $inspectedRelatedCard) { related in
                CardDetailSheet(card: related)
            }
            .onAppear {
                if selectedVariantID.isEmpty {
                    selectedVariantID = card.variant(for: initialVariantID).id
                }
            }
            .task(id: activeVariant.imageName) {
                activeFullImage = await imageLoader.loadImage(imageName: activeVariant.imageName, size: .full)
            }
            .sensoryFeedback(.impact(weight: .light), trigger: copyHapticCount)
        }
    }

    private func copyActiveArtworkImage() {
        Task {
            let image: UIImage?
            if let existing = activeFullImage {
                image = existing
            } else {
                image = await imageLoader.loadImage(imageName: activeVariant.imageName, size: .full)
            }
            guard let image else {
                addedToast = String(localized: "Could not load card image")
                return
            }
            UIPasteboard.general.image = image
            copyHapticCount += 1
            addedToast = String(localized: "Card image copied")
        }
    }

    private var artworkHeader: some View {
        VStack(spacing: 12) {
            CardArtworkView(imageName: activeVariant.imageName, size: .full, cornerRadius: 14)
                .frame(maxWidth: 250)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                .contextMenu {
                    Button {
                        copyActiveArtworkImage()
                    } label: {
                        Label("Copy Image", systemImage: "doc.on.doc")
                    }
                    Button {
                        UIPasteboard.general.string = "\(card.code) \(card.name)"
                        copyHapticCount += 1
                        addedToast = String(localized: "Card code & name copied")
                    } label: {
                        Label("Copy Code & Name", systemImage: "text.badge.checkmark")
                    }
                }
                .frame(maxWidth: .infinity)

            HStack(spacing: 10) {
                Button {
                    copyActiveArtworkImage()
                } label: {
                    Label("Copy Image", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.secondary.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)

                if let shareUIImage = activeFullImage {
                    let swiftUIImage = Image(uiImage: shareUIImage)
                    ShareLink(
                        item: swiftUIImage,
                        preview: SharePreview("\(card.name) (\(card.code))", image: swiftUIImage)
                    ) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.secondary.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if card.variants.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Artwork (\(card.variants.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(card.variants) { variant in
                                let isSelected = variant.id == activeVariant.id
                                let variantDeckQty = deckContext.map { ctx in
                                    ctx.deck.entries(in: ctx.section)
                                        .first(where: { $0.cardCode == card.code && $0.variantID == variant.id })?
                                        .quantity ?? 0
                                } ?? 0

                                Button {
                                    selectedVariantID = variant.id
                                } label: {
                                    VStack(spacing: 4) {
                                        ZStack(alignment: .topTrailing) {
                                            CardArtworkView(imageName: variant.imageName, size: .thumbnail, cornerRadius: 7)
                                                .frame(width: 56)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2.5)
                                                )
                                            if variantDeckQty > 0 {
                                                Text("\(variantDeckQty)×")
                                                    .font(.caption2.weight(.bold).monospacedDigit())
                                                    .padding(.horizontal, 4)
                                                    .padding(.vertical, 1)
                                                    .foregroundStyle(.white)
                                                    .background(Color.accentColor, in: Capsule())
                                                    .padding(3)
                                            }
                                        }
                                        Text(variant.displayRarity)
                                            .font(.caption2.weight(isSelected ? .bold : .regular))
                                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                    if let label = activeVariant.label, !label.isEmpty {
                        Text(label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            } else {
                Text("\(card.code) · \(activeVariant.displayLabel)")
                    .font(.caption.weight(.semibold).monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func deckContextControls(deck: Deck, section: DeckSection) -> some View {
        let cardEntries = deck.entries(in: section).filter { $0.cardCode == card.code }
        let totalInSection = cardEntries.reduce(0) { $0 + $1.quantity }
        let currentVariantQty = cardEntries.first(where: { $0.variantID == activeVariant.id })?.quantity ?? 0
        let hasOtherVariantCopies = totalInSection > currentVariantQty

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("In \(deck.name)")
                        .font(.subheadline.weight(.semibold))
                    Text("Selected art: \(activeVariant.displayRarity) · Total \(card.code): \(totalInSection)\(section == .main ? "/4" : "")")
                        .font(.caption)
                        .foregroundStyle(section == .main && totalInSection > 4 ? Color.red : Color.secondary)
                }
                Spacer()
                HStack(spacing: 4) {
                    Button {
                        deck.addCard(card, variant: activeVariant, quantity: -1, section: section, in: modelContext)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.title2)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(currentVariantQty > 0 ? Color.secondary : Color.secondary.opacity(0.25))
                    .disabled(currentVariantQty == 0)
                    .accessibilityLabel("Remove 1 copy")

                    Text("\(currentVariantQty)")
                        .font(.headline.monospacedDigit())
                        .frame(minWidth: 22)

                    Button {
                        deck.addCard(card, variant: activeVariant, quantity: 1, section: section, in: modelContext)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Add 1 copy")
                }
            }

            if hasOtherVariantCopies {
                Button {
                    switchAllCopies(in: deck, section: section, to: activeVariant)
                    addedToast = String(localized: "Switched \(totalInSection)× to \(activeVariant.displayRarity)")
                } label: {
                    Label("Use \(activeVariant.displayRarity) for All \(totalInSection)×", systemImage: "photo.on.rectangle.angled")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            let isCurrentCover = deck.coverCardCode == card.code && deck.coverVariantID == activeVariant.id
            Button {
                deck.coverCardCode = card.code
                deck.coverVariantID = activeVariant.id
                deck.updatedAt = Date()
                addedToast = String(localized: "Deck cover updated")
            } label: {
                Label(
                    isCurrentCover ? "Current Deck Cover" : "Set as Deck Cover",
                    systemImage: isCurrentCover ? "star.fill" : "star"
                )
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(isCurrentCover ? .orange : .accentColor)
            .controlSize(.small)
            .disabled(isCurrentCover)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func switchAllCopies(in deck: Deck, section: DeckSection, to targetVariant: CardVariant) {
        let matching = deck.entries(in: section).filter { $0.cardCode == card.code }
        let total = matching.reduce(0) { $0 + $1.quantity }
        guard total > 0 else { return }
        for entry in matching {
            deck.removeEntry(entry, in: modelContext)
        }
        deck.addCard(card, variant: targetVariant, quantity: total, section: section, in: modelContext)
    }

    @ViewBuilder
    private var statsGrid: some View {
        if card.isUnitToken {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                StatMetricTile(title: "AP", value: "\(card.ap)", tint: .orange)
                StatMetricTile(title: "HP", value: "\(card.hp)", tint: .green)
            }
        } else if card.isEXBase {
            LazyVGrid(columns: [GridItem(.flexible())], spacing: 8) {
                StatMetricTile(title: "Base HP", value: "\(card.hp)", tint: .teal)
            }
        } else if card.isBase {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                StatMetricTile(title: "Level", value: "\(card.level)")
                StatMetricTile(title: "Cost", value: "\(card.cost)", tint: .blue)
                StatMetricTile(title: "Base HP", value: "\(card.hp)", tint: .teal)
            }
        } else if card.isPureCommand {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                StatMetricTile(title: "Level", value: "\(card.level)")
                StatMetricTile(title: "Cost", value: "\(card.cost)", tint: .blue)
                StatMetricTile(title: "Timing", value: card.commandTimingLabel ?? "Command", tint: .purple)
            }
        } else if card.isPilot {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                StatMetricTile(title: "Level", value: "\(card.level)")
                StatMetricTile(title: "Cost", value: "\(card.cost)", tint: .blue)
                StatMetricTile(title: "AP Bonus", value: "+\(card.ap)", tint: .orange)
                StatMetricTile(title: "HP Bonus", value: "+\(card.hp)", tint: .green)
            }
        } else {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                StatMetricTile(title: "Level", value: "\(card.level)")
                StatMetricTile(title: "Cost", value: "\(card.cost)", tint: .blue)
                StatMetricTile(title: "AP", value: "\(card.ap)", tint: .orange)
                StatMetricTile(title: "HP", value: "\(card.hp)", tint: .green)
            }
        }
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            WrappingChipLayout(spacing: 8, lineSpacing: 8) {
                if let color = card.color {
                    metadataPill(
                        label: color.localizedName,
                        tint: color.swiftUIColor,
                        dotColor: color.swiftUIColor
                    )
                }

                metadataPill(label: card.typeDisplayLabel, tint: card.primaryType.accentColor)
                metadataPill(label: card.setCode, tint: .secondary)

                if let zone = card.zone {
                    metadataPill(label: zone.displayName, tint: .teal)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let pilotName = card.pilotName, card.isDualPilotCommand {
                Label("Pilot Identity: \(pilotName)", systemImage: "person.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            if !card.traits.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Traits")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(card.traits, id: \.self) { trait in
                            CardBadgePill(label: trait, tint: .secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !card.keywords.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Keywords (Tap to explain)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(card.keywords) { kw in
                            KeywordGlossaryPill(keyword: kw)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func metadataPill(label: String, tint: Color, dotColor: Color? = nil) -> some View {
        HStack(spacing: 5) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.75))
                    .frame(width: 9, height: 9)
            }
            Text(label)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(dotColor != nil ? Color.primary : tint)
        .background(tint.opacity(0.16), in: Capsule())
    }

    private var linkSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("Link Requirement", systemImage: "link")
                    .font(.headline)
                InfoPopoverButton(
                    title: "Pair vs. Link",
                    message: "Any Pilot can Pair with a Unit for bonus stats. When a Pilot matches the Unit's Link requirement, it becomes a Link Unit — allowing it to attack on the turn it is deployed and triggering [When Linked] / [During Link] effects."
                )
            }

            Text(card.link.displaySummary)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)

            if !matchingLinkPilots.isEmpty {
                let displayedPilots = showAllLinkMatches ? matchingLinkPilots : Array(matchingLinkPilots.prefix(12))
                HStack {
                    Text("Compatible Pilots (\(matchingLinkPilots.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if matchingLinkPilots.count > 12 {
                        Button(showAllLinkMatches ? "Show Less" : "Show All") {
                            showAllLinkMatches.toggle()
                        }
                        .font(.caption2.weight(.semibold))
                    }
                }
                WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(displayedPilots) { pilot in
                        Button {
                            inspectedRelatedCard = pilot
                        } label: {
                            Text("\(pilot.code) \(pilot.name)")
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .foregroundStyle(.primary)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var reverseLinkUnitsSection: some View {
        let displayedUnits = showAllLinkMatches ? matchingLinkUnits : Array(matchingLinkUnits.prefix(12))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Compatible Link Units (\(matchingLinkUnits.count))", systemImage: "link")
                    .font(.headline)
                Spacer()
                if matchingLinkUnits.count > 12 {
                    Button(showAllLinkMatches ? "Show Less" : "Show All") {
                        showAllLinkMatches.toggle()
                    }
                    .font(.caption2.weight(.semibold))
                }
            }

            WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                ForEach(displayedUnits) { unit in
                    Button {
                        inspectedRelatedCard = unit
                    } label: {
                        HStack(spacing: 4) {
                            if let color = unit.color {
                                ColorPip(color: color, size: 7)
                            }
                            Text("\(unit.code) \(unit.name) (Lv.\(unit.level))")
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .foregroundStyle(.primary)
                        .background(Color.blue.opacity(0.13), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var effectsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Effects")
                .font(.headline)

            ForEach(Array(card.visibleEffects.enumerated()), id: \.offset) { _, effect in
                VStack(alignment: .leading, spacing: 4) {
                    if !effect.triggers.isEmpty || effect.cost > 0 {
                        WrappingChipLayout(spacing: 6, lineSpacing: 4) {
                            ForEach(effect.triggers, id: \.self) { trig in
                                CardBadgePill(
                                    label: trig,
                                    tint: trig == "Burst" ? .pink : .purple
                                )
                            }
                            if effect.cost > 0 {
                                CardBadgePill(label: String(localized: "Cost \(effect.cost)"), tint: .blue)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text(effect.description)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var tokensSection: some View {
        let tokens = catalog.tokenCards(for: card.tokenCodes)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Generated Tokens")
                .font(.headline)
            ForEach(tokens) { token in
                Button {
                    inspectedRelatedCard = token
                } label: {
                    HStack(spacing: 10) {
                        CardArtworkView(imageName: token.defaultVariant.imageName, size: .thumbnail, cornerRadius: 5)
                            .frame(width: 40)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(token.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("\(token.code) · \(token.compactStatLabel ?? "Token")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !token.keywords.isEmpty || !token.traits.isEmpty {
                                WrappingChipLayout(spacing: 4, lineSpacing: 4) {
                                    ForEach(token.keywords) { kw in
                                        CardBadgePill(label: kw.displayLabel, tint: .indigo)
                                    }
                                    ForEach(token.traits.prefix(2), id: \.self) { tr in
                                        CardBadgePill(label: tr, tint: .secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var deckMembershipSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("In Your Decks")
                .font(.headline)
            if decksContainingCard.isEmpty {
                Text("Not used in any deck yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(decksContainingCard, id: \.deck.id) { item in
                    HStack {
                        ColorPipStack(colors: item.deck.activeColors(using: catalog), pipSize: 10)
                        Text(item.deck.name)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(item.count)×")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

private struct KeywordGlossaryPill: View {
    let keyword: CardKeyword
    @State private var isPresented = false

    private var explanation: String {
        switch keyword.name {
        case .blocker:
            return String(localized: "You may rest this Unit during your opponent's attack to redirect the attack to this Unit.")
        case .highManeuver:
            return String(localized: "Cannot be blocked by opponent's Units with <Blocker>.")
        case .breach:
            let dmg = keyword.value ?? 1
            return String(localized: "When this Unit destroys an enemy Unit in battle, deal \(dmg) damage to the top card of the opponent's Shield area.")
        case .firstStrike:
            return String(localized: "Deals battle damage first when attacking; if the defending Unit is destroyed, this Unit takes no battle damage.")
        case .repair:
            let heal = keyword.value ?? 1
            return String(localized: "At the end of your turn, this Unit recovers \(heal) HP.")
        case .suppression:
            return String(localized: "Damages 2 Shields simultaneously when attacking the opponent directly.")
        case .support:
            let bonus = keyword.value ?? 1
            return String(localized: "Rest this Unit during your Main Phase to give another friendly Unit +\(bonus) AP this turn.")
        }
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(keyword.displayLabel)
                Image(systemName: "info.circle")
                    .font(.caption2)
            }
            .font(.caption2.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(.indigo)
            .background(Color.indigo.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Explain \(keyword.displayLabel)")
        .popover(isPresented: $isPresented) {
            VStack(alignment: .leading, spacing: 6) {
                Text(keyword.displayLabel)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.indigo)
                Text(explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: 260)
            .presentationCompactAdaptation(.popover)
        }
    }
}

#Preview {
    let catalog = CardCatalog()
    if let card = catalog.card(for: "GD01-001") {
        CardDetailSheet(card: card)
            .environment(catalog)
            .environment(CardImageLoader())
            .modelContainer(for: [Deck.self, DeckEntry.self, DeckSnapshot.self, MatchSession.self, MatchRecord.self], inMemory: true)
    }
}

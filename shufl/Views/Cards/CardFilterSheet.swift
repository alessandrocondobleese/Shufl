import SwiftUI

struct CardFilterSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    @Binding var filter: CardFilter
    var lockSectionScope: Bool = false

    @State private var traitSearch = ""

    private var visibleTraits: [String] {
        let trimmed = traitSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching: [String]
        if trimmed.isEmpty {
            matching = Array(catalog.traitsByFrequency.prefix(36))
        } else {
            matching = catalog.traitsByFrequency.filter { $0.localizedCaseInsensitiveContains(trimmed) }
        }
        let pinnedSelected = filter.traits.sorted()
        let remainder = matching.filter { !filter.traits.contains($0) }
        return pinnedSelected + remainder
    }

    var body: some View {
        NavigationStack {
            Form {
                if !lockSectionScope {
                    Section("Deck Section") {
                        chipRowContainer {
                            filterChip(
                                title: String(localized: "All Cards"),
                                isSelected: filter.sectionScope == nil,
                                tint: .accentColor
                            ) {
                                filter.sectionScope = nil
                            }
                            ForEach(DeckSection.allCases) { section in
                                filterChip(
                                    title: section.displayName,
                                    isSelected: filter.sectionScope == section,
                                    tint: .accentColor
                                ) {
                                    filter.sectionScope = section
                                }
                            }
                        }
                    }
                }

                Section("Color") {
                    chipRowContainer {
                        ForEach(GundamColor.allCases) { color in
                            filterChip(
                                title: color.localizedName,
                                isSelected: filter.colors.contains(color),
                                tint: color.swiftUIColor
                            ) {
                                toggle(&filter.colors, item: color)
                            }
                        }
                        filterChip(
                            title: String(localized: "Colorless"),
                            isSelected: filter.includeColorless,
                            tint: .gray
                        ) {
                            filter.includeColorless.toggle()
                        }
                    }
                }

                Section("Card Type") {
                    chipRowContainer {
                        ForEach(CardType.allCases) { type in
                            filterChip(
                                title: type.displayName,
                                isSelected: filter.types.contains(type),
                                tint: type.accentColor
                            ) {
                                toggle(&filter.types, item: type)
                            }
                        }
                    }
                }

                Section("Level") {
                    chipRowContainer {
                        ForEach(catalog.allLevels, id: \.self) { level in
                            filterChip(
                                title: "Lv.\(level)",
                                isSelected: filter.levels.contains(level),
                                tint: .accentColor
                            ) {
                                toggle(&filter.levels, item: level)
                            }
                        }
                    }
                }

                Section("Cost") {
                    chipRowContainer {
                        ForEach(catalog.allCosts, id: \.self) { cost in
                            filterChip(
                                title: "\(cost)",
                                isSelected: filter.costs.contains(cost),
                                tint: .blue
                            ) {
                                toggle(&filter.costs, item: cost)
                            }
                        }
                    }
                }

                Section("Zone & Mechanics") {
                    chipRowContainer {
                        ForEach(CardZone.allCases) { zone in
                            filterChip(
                                title: zone.displayName,
                                isSelected: filter.zones.contains(zone),
                                tint: .teal
                            ) {
                                toggle(&filter.zones, item: zone)
                            }
                        }
                    }

                    Toggle("Has Burst", isOn: $filter.onlyBurst)
                    Toggle("Has Link Requirement", isOn: $filter.onlyWithLink)
                    Toggle("Dual Pilot / Command Only", isOn: $filter.onlyDualPilotCommand)
                    HStack {
                        TextField("Link Pilot or Trait (e.g. Amuro, Zeon)...", text: $filter.linkQuery)
                            .autocorrectionDisabled()
                        if !filter.linkQuery.isEmpty {
                            Button {
                                filter.linkQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear Link query")
                        }
                    }
                }

                Section("Combat Stats (Minimum)") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Min AP")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        chipRowContainer {
                            filterChip(title: String(localized: "Any"), isSelected: filter.minAP == nil, tint: .orange) {
                                filter.minAP = nil
                            }
                            ForEach([2, 3, 4, 5, 6], id: \.self) { val in
                                filterChip(title: "\(val)+", isSelected: filter.minAP == val, tint: .orange) {
                                    filter.minAP = (filter.minAP == val) ? nil : val
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Min HP")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        chipRowContainer {
                            filterChip(title: String(localized: "Any"), isSelected: filter.minHP == nil, tint: .green) {
                                filter.minHP = nil
                            }
                            ForEach([3, 4, 5, 6, 7], id: \.self) { val in
                                filterChip(title: "\(val)+", isSelected: filter.minHP == val, tint: .green) {
                                    filter.minHP = (filter.minHP == val) ? nil : val
                                }
                            }
                        }
                    }
                }

                Section("Keywords") {
                    chipRowContainer {
                        ForEach(CardKeywordName.allCases) { kw in
                            filterChip(
                                title: kw.rawValue,
                                isSelected: filter.keywords.contains(kw),
                                tint: .indigo
                            ) {
                                toggle(&filter.keywords, item: kw)
                            }
                        }
                    }
                }

                Section("Triggers") {
                    let topTriggers = [
                        "Burst", "Deploy", "Main", "Action", "Attack",
                        "Once per Turn", "During Link", "When Paired", "When Linked",
                        "During Pair", "Destroyed", "Activate Main", "Activate Action", "Pilot"
                    ]
                    chipRowContainer {
                        ForEach(topTriggers, id: \.self) { trig in
                            filterChip(
                                title: trig,
                                isSelected: filter.triggers.contains(trig),
                                tint: .purple
                            ) {
                                toggle(&filter.triggers, item: trig)
                            }
                        }
                    }
                }

                Section("Set") {
                    chipRowContainer {
                        ForEach(catalog.allSets, id: \.self) { setCode in
                            filterChip(
                                title: setCode,
                                isSelected: filter.sets.contains(setCode),
                                tint: .secondary
                            ) {
                                toggle(&filter.sets, item: setCode)
                            }
                        }
                    }
                }

                Section("Traits") {
                    HStack {
                        TextField("Search traits (e.g. Zeon, Newtype)...", text: $traitSearch)
                        if !traitSearch.isEmpty {
                            Button {
                                traitSearch = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear trait search")
                        }
                    }
                    chipRowContainer {
                        ForEach(visibleTraits, id: \.self) { trait in
                            filterChip(
                                title: trait,
                                isSelected: filter.traits.contains(trait),
                                tint: .orange
                            ) {
                                toggle(&filter.traits, item: trait)
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .sensoryFeedback(.selection, trigger: filter)
            .navigationTitle("Filter Cards")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                let matchCount = catalog.isLoaded ? catalog.filtered(with: filter).count : 0
                Button {
                    dismiss()
                } label: {
                    Text(
                        matchCount == 0
                            ? String(localized: "No Matching Cards")
                            : (matchCount == 1
                                ? String(localized: "Show 1 Card")
                                : String(localized: "Show \(matchCount) Cards"))
                    )
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(matchCount == 0 ? .orange : .accentColor)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") {
                        filter.clearFilters(keepSectionScope: lockSectionScope)
                    }
                    .disabled(!filter.isActive)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    @ViewBuilder
    private func chipRowContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        WrappingChipLayout(spacing: 8, lineSpacing: 8) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private func toggle<T: Hashable>(_ set: inout Set<T>, item: T) {
        if set.contains(item) {
            set.remove(item)
        } else {
            set.insert(item)
        }
    }

    private func filterChip(title: String, isSelected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                }
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(minHeight: 34)
            .foregroundStyle(Color.primary)
            .background(
                Capsule()
                    .fill(isSelected ? tint.opacity(0.24) : Color.secondary.opacity(0.1))
            )
            .overlay(
                Capsule()
                    .strokeBorder(isSelected ? tint : Color.primary.opacity(0.12), lineWidth: isSelected ? 1.5 : 0.75)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

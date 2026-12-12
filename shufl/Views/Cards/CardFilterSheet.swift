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
            matching = Array(catalog.allTraits.prefix(36))
        } else {
            matching = catalog.allTraits.filter { $0.localizedCaseInsensitiveContains(trimmed) }
        }
        // Keep active selected traits pinned at the top so user always sees active selections
        let pinnedSelected = filter.traits.sorted()
        let remainder = matching.filter { !filter.traits.contains($0) }
        return pinnedSelected + remainder
    }

    var body: some View {
        NavigationStack {
            Form {
                if !lockSectionScope {
                    Section("Deck Section") {
                        Picker("Section", selection: $filter.sectionScope) {
                            Text("All Cards").tag(DeckSection?.none)
                            ForEach(DeckSection.allCases) { section in
                                Text(section.displayName).tag(Optional(section))
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Section("Color") {
                    chipRowContainer {
                        ForEach(GundamColor.allCases) { color in
                            filterChip(
                                title: color.rawValue,
                                isSelected: filter.colors.contains(color),
                                tint: color.swiftUIColor
                            ) {
                                toggle(&filter.colors, item: color)
                            }
                        }
                        filterChip(
                            title: "Colorless",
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
                    TextField("Search traits (e.g. Zeon, Newtype)...", text: $traitSearch)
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
            .navigationTitle("Filter Cards")
            .navigationBarTitleDisplayMode(.inline)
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
            Text(title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? tint : .primary)
                .background(
                    Capsule()
                        .fill(isSelected ? tint.opacity(0.2) : Color.secondary.opacity(0.1))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(isSelected ? tint : .clear, lineWidth: 1.2)
                )
        }
        .buttonStyle(.plain)
    }
}

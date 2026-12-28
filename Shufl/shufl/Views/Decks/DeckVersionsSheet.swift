import SwiftData
import SwiftUI

struct DeckVersionsSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let deck: Deck

    @State private var newLabel = ""
    @State private var newNote = ""
    @State private var baseVersionIndex: Int = 1
    @State private var compareToCurrentDraft = true
    @State private var targetVersionNumber: Int = 1
    @State private var snapshotToRestore: DeckSnapshot? = nil

    private var snapshots: [DeckSnapshot] {
        deck.safeSnapshots
    }

    private var draftDiffAgainstLatest: DeckDiffSummary? {
        guard let latest = snapshots.last else { return nil }
        return DeckDiffEngine.diff(
            from: latest.decodedEntries,
            to: deck.snapshotEntries,
            cardNameLookup: { catalog.card(for: $0)?.name ?? $0 }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Save New Version Snapshot") {
                    TextField("Version label (e.g. Starter Upgrade, Friday Shop Night)", text: $newLabel)
                    TextField("Change notes (optional)", text: $newNote)
                    Button {
                        let saved = deck.saveSnapshot(label: newLabel, changeNote: newNote, in: modelContext)
                        baseVersionIndex = saved.versionNumber
                        targetVersionNumber = saved.versionNumber
                        newLabel = ""
                        newNote = ""
                        try? modelContext.save()
                    } label: {
                        Label("Save Snapshot v\((snapshots.last?.versionNumber ?? 0) + 1)", systemImage: "camera.aperture")
                            .fontWeight(.semibold)
                    }

                    if let diff = draftDiffAgainstLatest {
                        if diff.isEmpty {
                            Label("Current draft matches latest snapshot (v\(snapshots.last?.versionNumber ?? 1))", systemImage: "checkmark.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Label("Unsaved changes vs v\(snapshots.last?.versionNumber ?? 1): +\(diff.totalCardsAdded) / -\(diff.totalCardsRemoved) cards", systemImage: "arrow.triangle.branch")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                }

                if !snapshots.isEmpty {
                    Section("Compare Changes") {
                        Picker("From", selection: $baseVersionIndex) {
                            ForEach(snapshots) { snap in
                                Text(snap.displayTitle).tag(snap.versionNumber)
                            }
                        }

                        Toggle("Compare against Current Draft", isOn: $compareToCurrentDraft)

                        if !compareToCurrentDraft {
                            Picker("To", selection: $targetVersionNumber) {
                                ForEach(snapshots) { snap in
                                    Text(snap.displayTitle).tag(snap.versionNumber)
                                }
                            }
                        }

                        let activeDiff = computedComparisonDiff
                        if activeDiff.isEmpty {
                            Text("No card differences between selected builds.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(activeDiff.items) { item in
                                HStack {
                                    Text(item.delta > 0 ? "+\(item.delta)" : "\(item.delta)")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .frame(width: 34, alignment: .leading)
                                        .foregroundStyle(item.delta > 0 ? .green : .red)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.cardName)
                                            .font(.subheadline.weight(.medium))
                                        Text("\(item.cardCode) · \(item.section.shortName)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    Text("\(item.beforeQuantity) → \(item.afterQuantity)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    Section("Version History") {
                        ForEach(snapshots.reversed()) { snap in
                            let matchesForVersion = deck.safeMatches.filter { $0.deckVersionNumber == snap.versionNumber }
                            let split = MatchAnalytics.split(matchesForVersion.map(\.analyticsSnapshot))
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(snap.displayTitle)
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    if split.total > 0 {
                                        Text("\(split.recordString) (\(split.winRate.percentFormatted))")
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(split.winRate >= 0.5 ? .green : .red)
                                    }
                                }
                                HStack {
                                    Text(snap.createdAt, format: .dateTime.month().day().hour().minute())
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text("· \(snap.decodedEntries.filter { $0.section == .main }.reduce(0) { $0 + $1.quantity }) Main")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Restore") {
                                        snapshotToRestore = snap
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                                if !snap.changeNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text(snap.changeNote)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("Deck History & Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                if let latest = snapshots.last {
                    baseVersionIndex = latest.versionNumber
                    targetVersionNumber = latest.versionNumber
                }
            }
            .confirmationDialog(
                "Restore \(snapshotToRestore?.displayTitle ?? "Version")?",
                isPresented: Binding(
                    get: { snapshotToRestore != nil },
                    set: { if !$0 { snapshotToRestore = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Restore Build to Draft", role: .destructive) {
                    if let snap = snapshotToRestore {
                        deck.restoreSnapshot(snap, in: modelContext)
                        try? modelContext.save()
                    }
                    snapshotToRestore = nil
                }
                Button("Cancel", role: .cancel) {
                    snapshotToRestore = nil
                }
            } message: {
                Text("This replaces your current draft cards with the saved cards from this snapshot.")
            }
        }
    }

    private var computedComparisonDiff: DeckDiffSummary {
        let baseEntries = snapshots.first(where: { $0.versionNumber == baseVersionIndex })?.decodedEntries ?? []
        let targetEntries = compareToCurrentDraft
            ? deck.snapshotEntries
            : (snapshots.first(where: { $0.versionNumber == targetVersionNumber })?.decodedEntries ?? [])
        return DeckDiffEngine.diff(
            from: baseEntries,
            to: targetEntries,
            cardNameLookup: { catalog.card(for: $0)?.name ?? $0 }
        )
    }
}

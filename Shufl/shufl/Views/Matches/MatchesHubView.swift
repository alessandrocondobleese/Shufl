import SwiftData
import SwiftUI

struct MatchesHubView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \MatchRecord.playedAt, order: .reverse) private var allMatches: [MatchRecord]
    @Query(sort: \MatchSession.date, order: .reverse) private var sessions: [MatchSession]
    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]

    @State private var selectedDeckID: UUID? = nil
    @State private var selectedContext: MatchContext? = nil
    @State private var timeWindow: MatchTimeWindow = .all
    @State private var includeIrregularGames = false
    @State private var showingLogMatch = false
    @State private var showingCreateDeckAlert = false
    @State private var quickDeckName = ""
    @State private var editingMatch: MatchRecord? = nil
    @State private var matchPendingDelete: MatchRecord? = nil

    private var activeSelectedDeckID: UUID? {
        guard let id = selectedDeckID, decks.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    private var filteredSessions: [MatchSession] {
        sessions.filter { session in
            if let selectedContext, session.context != selectedContext { return false }
            if let deckID = activeSelectedDeckID {
                return session.safeMatches.contains { $0.deck?.id == deckID }
            }
            return true
        }
    }

    private var filteredMatches: [MatchRecord] {
        let base = allMatches.filter { match in
            if let deckID = activeSelectedDeckID, match.deck?.id != deckID {
                return false
            }
            if let selectedContext, match.context != selectedContext {
                return false
            }
            return true
        }
        let allowedIDs = Set(timeWindow.apply(to: base.map(\.analyticsSnapshot)).map(\.id))
        return base.filter { allowedIDs.contains($0.id) }
    }

    private var irregularCountInScope: Int {
        filteredMatches.filter(\.isRulesDispute).count
    }

    private var report: MatchAnalyticsReport {
        MatchAnalytics.analyze(
            matches: filteredMatches.map(\.analyticsSnapshot),
            includeIrregular: includeIrregularGames
        )
    }

    var body: some View {
        Group {
            if allMatches.isEmpty && sessions.isEmpty {
                ContentUnavailableView {
                    Label("No Matches Logged", systemImage: "chart.line.uptrend.xyaxis")
                } description: {
                    Text("Track your Gundam TCG games in seconds to uncover win rates, Going 1st vs 2nd splits, and matchup trends.")
                } actions: {
                    Button("Log First Match") {
                        showingLogMatch = true
                    }
                    .buttonStyle(.borderedProminent)
                    if decks.isEmpty {
                        Button("Create Your First Deck") {
                            quickDeckName = ""
                            showingCreateDeckAlert = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        filterBar
                        if irregularCountInScope > 0 {
                            IrregularGamesNoticeBar(
                                count: irregularCountInScope,
                                includeIrregular: $includeIrregularGames
                            )
                        }
                        if filteredMatches.isEmpty {
                            ContentUnavailableView(
                                "No Matches For Filter",
                                systemImage: "line.3.horizontal.decrease.circle",
                                description: Text("Try selecting All Decks or All Play Modes.")
                            )
                            .padding(.top, 24)
                        } else if report.overall.total == 0 {
                            ContentUnavailableView {
                                Label("Only Irregular Games in View", systemImage: "exclamationmark.shield")
                            } description: {
                                Text(
    irregularCountInScope == 1
        ? "The 1 match in this filter is flagged as irregular and excluded from stats."
        : "All \(irregularCountInScope) matches in this filter are flagged as irregular and excluded from stats."
)
                            } actions: {
                                Button("Include Irregular Games") {
                                    includeIrregularGames = true
                                }
                                .buttonStyle(.bordered)
                            }
                            .padding(.top, 16)
                        } else {
                            MatchPerformanceSection(
                                report: report,
                                showVersionBreakdown: activeSelectedDeckID != nil,
                                showDeckLeaderboard: activeSelectedDeckID == nil
                            )
                        }

                        if !filteredSessions.isEmpty {
                            sessionsSection
                        }

                        if !filteredMatches.isEmpty {
                            matchHistorySection
                        }
                    }
                    .padding()
                    .frame(maxWidth: 880)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle("Matches")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: MatchSession.self) { session in
            SessionDetailView(session: session)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingLogMatch = true
                } label: {
                    Label("Log Match", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingLogMatch) {
            QuickLogMatchSheet(preselectedDeck: decks.first(where: { $0.id == activeSelectedDeckID }))
        }
        .alert("New Deck", isPresented: $showingCreateDeckAlert) {
            TextField("Deck Name", text: $quickDeckName)
            Button("Cancel", role: .cancel) {}
            Button("Create & Log Match") {
                let trimmed = quickDeckName.trimmingCharacters(in: .whitespacesAndNewlines)
                let newDeck = Deck(name: trimmed.isEmpty ? String(localized: "My Gundam Deck") : trimmed)
                modelContext.insert(newDeck)
                selectedDeckID = newDeck.id
                showingLogMatch = true
            }
        } message: {
            Text("Create a deck so you can track win rates and matchups for it.")
        }
        .sheet(item: $editingMatch) { record in
            QuickLogMatchSheet(editingRecord: record)
        }
        .confirmationDialog(
            "Delete this match record?",
            isPresented: Binding(
                get: { matchPendingDelete != nil },
                set: { if !$0 { matchPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Match", role: .destructive) {
                if let target = matchPendingDelete {
                    modelContext.delete(target)
                    try? modelContext.save()
                }
                matchPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { matchPendingDelete = nil }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button("All Decks") { selectedDeckID = nil }
                    Divider()
                    ForEach(decks) { deck in
                        Button(deck.name) { selectedDeckID = deck.id }
                    }
                } label: {
                    let label = decks.first(where: { $0.id == selectedDeckID })?.name ?? String(localized: "All Decks")
                    Label(label, systemImage: "square.stack.3d.up")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }

                Menu {
                    Button("All Play Modes") { selectedContext = nil }
                    Divider()
                    ForEach(MatchContext.allCases) { ctx in
                        Button {
                            selectedContext = ctx
                        } label: {
                            Label(ctx.displayName, systemImage: ctx.systemImage)
                        }
                    }
                } label: {
                    let label = selectedContext?.displayName ?? String(localized: "All Play Modes")
                    Label(label, systemImage: "trophy")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }

                Menu {
                    ForEach(MatchTimeWindow.allCases) { window in
                        Button(window.localizedName) { timeWindow = window }
                    }
                } label: {
                    Label(timeWindow.localizedName, systemImage: "calendar")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }

                if activeSelectedDeckID != nil || selectedContext != nil || timeWindow != .all {
                    Button("Reset") {
                        selectedDeckID = nil
                        selectedContext = nil
                        timeWindow = .all
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
            }
        }
    }

    private var sessionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sessions & Tournaments")
                .font(.headline)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(filteredSessions) { session in
                        let split = MatchAnalytics.split(session.safeMatches.map(\.analyticsSnapshot), includeIrregular: true)
                        NavigationLink(value: session) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: session.context.systemImage)
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                    Text(session.date, format: .dateTime.month().day())
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(split.recordString)
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(split.winRate >= 0.5 ? .green : .red)
                                }
                                Text(session.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                HStack(spacing: 4) {
                                    Text(split.total == 1 ? "1 round" : "\(split.total) rounds")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 2)
                                    ForEach(session.safeMatches.prefix(5)) { round in
                                        Text(round.outcome.shortLabel)
                                            .font(.caption2.weight(.black))
                                            .frame(minWidth: 16, minHeight: 16)
                                            .padding(.horizontal, 2)
                                            .foregroundStyle(.white)
                                            .background(round.outcome.accentColor, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                            .accessibilityLabel(round.outcome.displayName)
                                    }
                                }
                            }
                            .padding(12)
                            .frame(width: 175, alignment: .leading)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var matchHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent Matches (\(filteredMatches.count))")
                .font(.headline)

            ForEach(filteredMatches) { match in
                MatchRowCard(
                    match: match,
                    showDeckName: activeSelectedDeckID == nil,
                    onEdit: { editingMatch = match },
                    onDelete: { matchPendingDelete = match }
                )
            }
        }
    }
}

struct DeckMatchesTabView: View {
    @Environment(\.modelContext) private var modelContext

    let deck: Deck
    let onLogMatch: () -> Void

    @State private var selectedVersion: Int? = nil
    @State private var timeWindow: MatchTimeWindow = .all
    @State private var includeIrregularGames = false
    @State private var editingMatch: MatchRecord? = nil
    @State private var matchPendingDelete: MatchRecord? = nil

    private var allDeckMatches: [MatchRecord] {
        deck.safeMatches
    }

    private var availableVersions: [Int] {
        Array(Set(allDeckMatches.map(\.deckVersionNumber))).sorted(by: >)
    }

    private var filteredMatches: [MatchRecord] {
        let byVersion: [MatchRecord]
        if let selectedVersion {
            byVersion = allDeckMatches.filter { $0.deckVersionNumber == selectedVersion }
        } else {
            byVersion = allDeckMatches
        }
        let allowedIDs = Set(timeWindow.apply(to: byVersion.map(\.analyticsSnapshot)).map(\.id))
        return byVersion.filter { allowedIDs.contains($0.id) }
    }

    private var irregularCountInScope: Int {
        filteredMatches.filter(\.isRulesDispute).count
    }

    private var report: MatchAnalyticsReport {
        MatchAnalytics.analyze(
            matches: filteredMatches.map(\.analyticsSnapshot),
            includeIrregular: includeIrregularGames
        )
    }

    var body: some View {
        ScrollView {
            if allDeckMatches.isEmpty {
                ContentUnavailableView {
                    Label("No Matches For This Deck", systemImage: "flag.checkered")
                } description: {
                    Text("Log your games with \(deck.name) to track win rates by version, turn order, and opponent matchups.")
                } actions: {
                    Button("Log Match", action: onLogMatch)
                        .buttonStyle(.borderedProminent)
                }
                .padding(.top, 48)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Menu {
                                ForEach(MatchTimeWindow.allCases) { window in
                                    Button(window.localizedName) { timeWindow = window }
                                }
                            } label: {
                                Label(timeWindow.localizedName, systemImage: "calendar")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.regularMaterial, in: Capsule())
                            }

                            if availableVersions.count > 1 {
                                versionChip(label: String(localized: "All Versions"), version: nil)
                                ForEach(availableVersions, id: \.self) { version in
                                    versionChip(label: "v\(version)", version: version)
                                }
                            }
                        }
                    }

                    if irregularCountInScope > 0 {
                        IrregularGamesNoticeBar(
                            count: irregularCountInScope,
                            includeIrregular: $includeIrregularGames
                        )
                    }

                    if report.overall.total > 0 {
                        MatchPerformanceSection(
                            report: report,
                            showVersionBreakdown: selectedVersion == nil
                        )
                    } else if irregularCountInScope > 0 {
                        ContentUnavailableView {
                            Label("Only Irregular Games in View", systemImage: "exclamationmark.shield")
                        } description: {
                            Text(
    irregularCountInScope == 1
        ? "The 1 match in this filter is flagged as irregular and excluded from stats."
        : "All \(irregularCountInScope) matches in this filter are flagged as irregular and excluded from stats."
)
                        } actions: {
                            Button("Include Irregular Games") {
                                includeIrregularGames = true
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Match History (\(filteredMatches.count))")
                            .font(.headline)

                        ForEach(filteredMatches) { match in
                            MatchRowCard(
                                match: match,
                                showDeckName: false,
                                onEdit: { editingMatch = match },
                                onDelete: { matchPendingDelete = match }
                            )
                        }
                    }
                }
                .padding()
                .frame(maxWidth: 880)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(item: $editingMatch) { record in
            QuickLogMatchSheet(editingRecord: record)
        }
        .confirmationDialog(
            "Delete this match record?",
            isPresented: Binding(
                get: { matchPendingDelete != nil },
                set: { if !$0 { matchPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Match", role: .destructive) {
                if let target = matchPendingDelete {
                    modelContext.delete(target)
                    try? modelContext.save()
                }
                matchPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { matchPendingDelete = nil }
        }
    }

    private func versionChip(label: String, version: Int?) -> some View {
        let isSelected = selectedVersion == version
        return Button(label) {
            selectedVersion = version
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .foregroundStyle(isSelected ? .white : .primary)
        .background(
            Capsule().fill(isSelected ? Color.accentColor : Color.secondary.opacity(0.14))
        )
        .buttonStyle(.plain)
    }
}

struct MatchRowCard: View {
    @Environment(CardCatalog.self) private var catalog
    @ScaledMetric(relativeTo: .subheadline) private var badgeSize: CGFloat = 34

    let match: MatchRecord
    var showDeckName: Bool = true
    var onEdit: (() -> Void)? = nil
    let onDelete: () -> Void

    var body: some View {
        Button {
            onEdit?()
        } label: {
        HStack(spacing: 12) {
            Text(match.outcome.shortLabel)
                .font(.subheadline.weight(.black))
                .frame(minWidth: badgeSize, minHeight: badgeSize)
                .padding(.horizontal, 2)
                .foregroundStyle(.white)
                .background(match.outcome.accentColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityLabel(match.outcome.displayName)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    ColorPipStack(colors: match.opponentColors, pipSize: 10)
                    Text("vs \(match.opponentDisplayLabel)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if match.isRulesDispute {
                        Label("Irregular", systemImage: "exclamationmark.shield.fill")
                            .font(.caption2.weight(.bold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(.orange)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                    }
                    Spacer()
                    Text(match.playedAt, format: .dateTime.month().day())
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                let metaParts: [String] = {
                    var parts: [String] = []
                    if showDeckName {
                        parts.append("\(match.resolvedDeckName) v\(match.deckVersionNumber)")
                    } else {
                        parts.append("v\(match.deckVersionNumber)")
                    }
                    parts.append(match.turnOrder.shortLabel)
                    parts.append(match.context.displayName)
                    if let turns = match.turnCount, turns > 0 {
                        parts.append("T\(turns)")
                    }
                    if match.didMulligan {
                        parts.append("Mulligan")
                    }
                    return parts
                }()
                Text(metaParts.joined(separator: " · "))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                if match.decidingFactor != nil || (match.keyCardCode != nil && catalog.card(for: match.keyCardCode ?? "") != nil) {
                    HStack(spacing: 8) {
                        if let factor = match.decidingFactor {
                            Label(factor.displayName, systemImage: factor.systemImage)
                                .foregroundStyle(.blue)
                        }
                        if let keyCode = match.keyCardCode, let card = catalog.card(for: keyCode) {
                            Label("MVP: \(card.name)", systemImage: "star.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.caption2.weight(.medium))
                }

                if match.isRulesDispute && !match.rulesDisputeReason.isEmpty {
                    Label(match.rulesDisputeReason, systemImage: "exclamationmark.shield")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }

                if !match.notes.isEmpty {
                    Text(match.notes)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let onEdit {
                Button(action: onEdit) {
                    Label("Edit Match", systemImage: "pencil")
                }
            }
            Button(role: .destructive, action: onDelete) {
                Label("Delete Match", systemImage: "trash")
            }
        }
    }
}

struct IrregularGamesNoticeBar: View {
    let count: Int
    @Binding var includeIrregular: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Text(
                includeIrregular
                    ? (count == 1 ? "Including 1 irregular game in stats" : "Including \(count) irregular games in stats")
                    : (count == 1 ? "1 irregular game excluded from stats" : "\(count) irregular games excluded from stats")
            )
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(includeIrregular ? "Exclude" : "Include") {
                includeIrregular.toggle()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .tint(.orange)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

#Preview {
    NavigationStack {
        MatchesHubView()
    }
    .environment(CardCatalog())
    .environment(CardImageLoader())
    .modelContainer(for: [Deck.self, DeckEntry.self, DeckSnapshot.self, MatchSession.self, MatchRecord.self], inMemory: true)
}

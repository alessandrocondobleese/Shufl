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
    @State private var showingLogMatch = false

    private var filteredMatches: [MatchRecord] {
        let base = allMatches.filter { match in
            if let selectedDeckID, match.deck?.id != selectedDeckID {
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

    private var report: MatchAnalyticsReport {
        MatchAnalytics.analyze(matches: filteredMatches.map(\.analyticsSnapshot))
    }

    var body: some View {
        Group {
            if allMatches.isEmpty && sessions.isEmpty {
                ContentUnavailableView {
                    Label("No Matches Logged", systemImage: "chart.line.uptrend.xyaxis")
                } description: {
                    Text("Track your Gundam TCG games in seconds to uncover winrates, Going 1st vs 2nd splits, and matchup trends.")
                } actions: {
                    Button("Log First Match") {
                        showingLogMatch = true
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(decks.isEmpty)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        filterBar
                        if filteredMatches.isEmpty {
                            ContentUnavailableView(
                                "No Matches For Filter",
                                systemImage: "line.3.horizontal.decrease.circle",
                                description: Text("Try selecting All Decks or All Contexts.")
                            )
                            .padding(.top, 24)
                        } else {
                            MatchPerformanceSection(
                                report: report,
                                showVersionBreakdown: selectedDeckID != nil,
                                showDeckLeaderboard: selectedDeckID == nil
                            )
                        }

                        if !sessions.isEmpty {
                            sessionsSection
                        }

                        if !filteredMatches.isEmpty {
                            matchHistorySection
                        }
                    }
                    .padding()
                }
            }
        }
        .navigationTitle("Matches")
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
            QuickLogMatchSheet(preselectedDeck: decks.first(where: { $0.id == selectedDeckID }))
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
                    let label = decks.first(where: { $0.id == selectedDeckID })?.name ?? "All Decks"
                    Label(label, systemImage: "square.stack.3d.up")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }

                Menu {
                    Button("All Contexts") { selectedContext = nil }
                    Divider()
                    ForEach(MatchContext.allCases) { ctx in
                        Button {
                            selectedContext = ctx
                        } label: {
                            Label(ctx.displayName, systemImage: ctx.systemImage)
                        }
                    }
                } label: {
                    let label = selectedContext?.displayName ?? "All Contexts"
                    Label(label, systemImage: "trophy")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }

                Menu {
                    ForEach(MatchTimeWindow.allCases) { window in
                        Button(window.rawValue) { timeWindow = window }
                    }
                } label: {
                    Label(timeWindow.rawValue, systemImage: "calendar")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }

                if selectedDeckID != nil || selectedContext != nil || timeWindow != .all {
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
                    ForEach(sessions) { session in
                        let split = MatchAnalytics.split(session.safeMatches.map(\.analyticsSnapshot))
                        NavigationLink(value: session) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: session.context.systemImage)
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                    Text(session.date, format: .dateTime.month().day())
                                        .font(.caption2)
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
                                Text("\(split.total) round\(split.total == 1 ? "" : "s")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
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
                MatchRowCard(match: match, showDeckName: selectedDeckID == nil) {
                    modelContext.delete(match)
                }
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

    private var report: MatchAnalyticsReport {
        MatchAnalytics.analyze(matches: filteredMatches.map(\.analyticsSnapshot))
    }

    var body: some View {
        ScrollView {
            if allDeckMatches.isEmpty {
                ContentUnavailableView {
                    Label("No Matches For This Deck", systemImage: "flag.checkered")
                } description: {
                    Text("Log your games with \(deck.name) to track winrates by version, turn order, and opponent matchups.")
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
                                    Button(window.rawValue) { timeWindow = window }
                                }
                            } label: {
                                Label(timeWindow.rawValue, systemImage: "calendar")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.regularMaterial, in: Capsule())
                            }

                            if availableVersions.count > 1 {
                                versionChip(label: "All Versions", version: nil)
                                ForEach(availableVersions, id: \.self) { version in
                                    versionChip(label: "v\(version)", version: version)
                                }
                            }
                        }
                    }

                    MatchPerformanceSection(
                        report: report,
                        showVersionBreakdown: selectedVersion == nil
                    )

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Match History (\(filteredMatches.count))")
                            .font(.headline)

                        ForEach(filteredMatches) { match in
                            MatchRowCard(match: match, showDeckName: false) {
                                modelContext.delete(match)
                            }
                        }
                    }
                }
                .padding()
            }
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

    let match: MatchRecord
    var showDeckName: Bool = true
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(match.outcome.shortLabel)
                .font(.subheadline.weight(.black))
                .frame(width: 34, height: 34)
                .foregroundStyle(.white)
                .background(match.outcome.accentColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    ColorPipStack(colors: match.opponentColors, pipSize: 10)
                    Text("vs \(match.opponentDisplayLabel)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(match.playedAt, format: .dateTime.month().day())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    if showDeckName {
                        Text("\(match.deck?.name ?? "Deck") v\(match.deckVersionNumber)")
                            .fontWeight(.medium)
                    } else {
                        Text("v\(match.deckVersionNumber)")
                            .fontWeight(.medium)
                    }
                    Text("· \(match.turnOrder.shortLabel)")
                    Text("· \(match.context.displayName)")
                    if match.didMulligan {
                        Text("· Mulligan")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                if let keyCode = match.keyCardCode, let card = catalog.card(for: keyCode) {
                    Label("MVP: \(card.name)", systemImage: "star.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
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
        .contextMenu {
            Button(role: .destructive, action: onDelete) {
                Label("Delete Match", systemImage: "trash")
            }
        }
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

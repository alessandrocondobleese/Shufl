import SwiftData
import SwiftUI
import UIKit

struct SessionDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let session: MatchSession

    @State private var showingLogMatch = false
    @State private var showingEditSession = false
    @State private var includeIrregularGames = false
    @State private var editingMatch: MatchRecord? = nil
    @State private var matchPendingDelete: MatchRecord? = nil
    @State private var showingDeleteSessionConfirm = false
    @State private var pendingDeleteSession = false
    @State private var toastMessage: String? = nil
    @State private var copyHapticCount = 0

    private var officialSplit: RecordSplit {
        MatchAnalytics.split(session.safeMatches.map(\.analyticsSnapshot), includeIrregular: true)
    }

    private var irregularCount: Int {
        session.safeMatches.filter(\.isRulesDispute).count
    }

    private var report: MatchAnalyticsReport {
        MatchAnalytics.analyze(
            matches: session.safeMatches.map(\.analyticsSnapshot),
            includeIrregular: includeIrregularGames
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(session.context.displayName, systemImage: session.context.systemImage)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                        Text(session.date, format: .dateTime.month().day().year())
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(irregularCount > 0 ? String(localized: "Official \(officialSplit.recordString)") : officialSplit.recordString)
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(officialSplit.winRate >= 0.5 ? .green : .red)
                    }

                    if !session.safeMatches.isEmpty {
                        HStack(spacing: 5) {
                            ForEach(session.safeMatches) { round in
                                Text(round.outcome.shortLabel)
                                    .font(.caption2.weight(.black))
                                    .frame(width: 20, height: 20)
                                    .foregroundStyle(.white)
                                    .background(round.outcome.accentColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                        }
                    }

                    if !session.location.isEmpty {
                        Label(session.location, systemImage: "mappin.and.ellipse")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if !session.notes.isEmpty {
                        Text(session.notes)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if session.safeMatches.isEmpty {
                    ContentUnavailableView(
                        "No Rounds Logged",
                        systemImage: "flag.checkered",
                        description: Text("Add rounds to track your tournament or locals run.")
                    )
                } else {
                    if irregularCount > 0 {
                        IrregularGamesNoticeBar(
                            count: irregularCount,
                            includeIrregular: $includeIrregularGames
                        )
                    }

                    if report.overall.total > 0 {
                        MatchPerformanceSection(report: report)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Rounds (\(session.safeMatches.count))")
                            .font(.headline)

                        ForEach(Array(session.safeMatches.enumerated()), id: \.element.id) { idx, match in
                            Button {
                                editingMatch = match
                            } label: {
                                HStack(spacing: 10) {
                                    Text("R\(idx + 1)")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 26)

                                    Text(match.outcome.shortLabel)
                                        .font(.caption.weight(.black))
                                        .frame(width: 26, height: 26)
                                        .foregroundStyle(.white)
                                        .background(match.outcome.accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            ColorPipStack(colors: match.opponentColors, pipSize: 9)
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
                                        }
                                        let roundMeta = "\(match.resolvedDeckName) v\(match.deckVersionNumber) · \(match.turnOrder.shortLabel)"
                                            + (match.didMulligan ? " · Mulligan" : "")
                                        Text(roundMeta)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                        if match.isRulesDispute && !match.rulesDisputeReason.isEmpty {
                                            Text(match.rulesDisputeReason)
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(.orange)
                                                .lineLimit(1)
                                        }
                                    }

                                    Spacer()
                                }
                                .padding(10)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    editingMatch = match
                                } label: {
                                    Label("Edit Round", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    matchPendingDelete = match
                                } label: {
                                    Label("Delete Round", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .padding()
            .frame(maxWidth: 880)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(session.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showingLogMatch = true
                } label: {
                    Label("Add Round", systemImage: "plus")
                }

                Menu {
                    Button {
                        showingEditSession = true
                    } label: {
                        Label("Edit Session", systemImage: "pencil")
                    }

                    Button {
                        copySessionReport()
                    } label: {
                        Label("Copy Report", systemImage: "doc.on.clipboard")
                    }

                    Divider()

                    Button(role: .destructive) {
                        showingDeleteSessionConfirm = true
                    } label: {
                        Label("Delete Session", systemImage: "trash")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showingLogMatch) {
            QuickLogMatchSheet(preselectedSession: session)
        }
        .sheet(isPresented: $showingEditSession) {
            EditSessionSheet(session: session)
        }
        .sheet(item: $editingMatch) { record in
            QuickLogMatchSheet(editingRecord: record)
        }
        .sensoryFeedback(.success, trigger: copyHapticCount)
        .overlay(alignment: .bottom) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.bottom, 14)
                    .task(id: toastMessage) {
                        try? await Task.sleep(for: .seconds(2))
                        self.toastMessage = nil
                    }
            }
        }
        .confirmationDialog(
            "Delete this round?",
            isPresented: Binding(
                get: { matchPendingDelete != nil },
                set: { if !$0 { matchPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Round", role: .destructive) {
                if let target = matchPendingDelete {
                    modelContext.delete(target)
                    try? modelContext.save()
                }
                matchPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { matchPendingDelete = nil }
        }
        .confirmationDialog(
            "Delete \"\(session.displayName)\"?",
            isPresented: $showingDeleteSessionConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Session", role: .destructive) {
                pendingDeleteSession = true
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The session will be removed. Logged match records will remain in Matches.")
        }
        .onDisappear {
            if pendingDeleteSession {
                pendingDeleteSession = false
                modelContext.delete(session)
                try? modelContext.save()
            }
        }
    }

    private func copySessionReport() {
        var lines: [String] = []
        let header = "\(session.displayName) — \(officialSplit.recordString) (\(officialSplit.winRate.percentFormatted))"
        lines.append(header)
        var meta: [String] = [session.context.displayName]
        if !session.location.isEmpty { meta.append(session.location) }
        meta.append(session.date.formatted(date: .abbreviated, time: .omitted))
        lines.append(meta.joined(separator: " · "))
        if !session.notes.isEmpty {
            lines.append(session.notes)
        }
        if !session.safeMatches.isEmpty {
            lines.append("")
            for (idx, round) in session.safeMatches.enumerated() {
                let mul = round.didMulligan ? " · Mulligan" : ""
                lines.append("R\(idx + 1): \(round.outcome.shortLabel) vs \(round.opponentDisplayLabel) (\(round.resolvedDeckName) v\(round.deckVersionNumber), \(round.turnOrder.shortLabel)\(mul))")
            }
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        copyHapticCount += 1
        toastMessage = String(localized: "Session report copied")
    }
}

private struct EditSessionSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let session: MatchSession

    @State private var name: String = ""
    @State private var context: MatchContext = .locals
    @State private var location: String = ""
    @State private var date: Date = Date()
    @State private var notes: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Session Info") {
                    TextField("Session Name", text: $name)
                    Picker("Play Setting", selection: $context) {
                        ForEach(MatchContext.allCases) { ctx in
                            Label(ctx.displayName, systemImage: ctx.systemImage).tag(ctx)
                        }
                    }
                    DatePicker("Date", selection: $date, displayedComponents: [.date])
                    TextField("Location / Store (optional)", text: $location)
                }

                Section("Notes") {
                    TextField("Placing, meta takeaways, tech notes...", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Edit Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            session.name = trimmed
                        }
                        session.context = context
                        session.location = location.trimmingCharacters(in: .whitespacesAndNewlines)
                        session.date = date
                        session.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        try? modelContext.save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                name = session.name
                context = session.context
                location = session.location
                date = session.date
                notes = session.notes
            }
        }
    }
}

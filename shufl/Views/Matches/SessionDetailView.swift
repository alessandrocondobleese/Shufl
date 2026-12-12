import SwiftData
import SwiftUI

struct SessionDetailView: View {
    @Environment(\.modelContext) private var modelContext

    let session: MatchSession

    @State private var showingLogMatch = false

    private var report: MatchAnalyticsReport {
        MatchAnalytics.analyze(matches: session.safeMatches.map(\.analyticsSnapshot))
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
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(report.overall.recordString)
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(report.overall.winRate >= 0.5 ? .green : .red)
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
                    MatchPerformanceSection(report: report)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Rounds (\(session.safeMatches.count))")
                            .font(.headline)

                        ForEach(Array(session.safeMatches.enumerated()), id: \.element.id) { idx, match in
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
                                    }
                                    HStack(spacing: 6) {
                                        Text("\(match.deck?.name ?? "Deck") v\(match.deckVersionNumber)")
                                        Text("· \(match.turnOrder.shortLabel)")
                                        if match.didMulligan {
                                            Text("· Mulligan")
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }

                                Spacer()
                            }
                            .padding(10)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle(session.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingLogMatch = true
                } label: {
                    Label("Add Round", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingLogMatch) {
            QuickLogMatchSheet(preselectedSession: session)
        }
    }
}

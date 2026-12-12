import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

nonisolated enum BriefingSource: String, Hashable, Sendable {
    case appleIntelligence = "Apple Intelligence (On-Device)"
    case deterministicEngine = "Tactical Engine (Deterministic)"

    var shortBadge: String {
        switch self {
        case .appleIntelligence: "Apple Intelligence"
        case .deterministicEngine: "Tactical Engine"
        }
    }
}

nonisolated struct TacticalDeckBriefing: Hashable, Sendable {
    let archetypeSummary: String
    let strengths: [String]
    let bottlenecks: [String]
    let mulliganGoingFirst: String
    let mulliganGoingSecond: String
    let tuningSuggestions: [String]
    let matchupTakeaway: String?
    let source: BriefingSource
    let generatedAt: Date
}

#if canImport(FoundationModels)
@Generable
private struct GeneratedTacticalBriefing {
    @Guide(description: "One concise sentence describing the deck's Gundam TCG identity, speed, and color strategy based strictly on the provided stats.")
    var archetypeSummary: String

    @Guide(description: "Exactly 3 short bullet strings highlighting the deck's strongest statistical advantages citing exact provided numbers.")
    var strengths: [String]

    @Guide(description: "0 to 3 short bullet strings ONLY for genuine weaknesses listed under 'Real Warnings' in the stats. Never turn a good stat or 'None' into a warning. Return an empty list if there are no real warnings.")
    var bottlenecks: [String]

    @Guide(description: "One concise actionable mulligan rule when Going 1st (draws on Turn 1, reaches Level L with 5+L cards).")
    var mulliganGoingFirst: String

    @Guide(description: "One concise actionable mulligan rule when Going 2nd (starts with 1 EX Resource for +1 effective Level/Cost, reaches Level L with 4+L cards).")
    var mulliganGoingSecond: String

    @Guide(description: "2 to 3 specific, actionable deck-tuning suggestions grounded in the provided metrics.")
    var tuningSuggestions: [String]

    @Guide(description: "One short sentence summarizing logged match performance if matches were provided, or an empty string if fewer than 3 matches exist.")
    var matchupTakeaway: String
}
#endif

nonisolated enum TacticalAnalystService {
    static var isAppleIntelligenceAvailable: Bool {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            return true
        }
        #endif
        return false
    }

    @concurrent
    static func generateBriefing(
        deckName: String,
        analytics: DeckAnalyticsReport,
        synergy: AdvancedSynergyReport,
        tempoFirst: MonteCarloReport,
        tempoSecond: MonteCarloReport,
        matches: MatchAnalyticsReport?
    ) async -> TacticalDeckBriefing {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let dossier = buildFactualDossier(
                deckName: deckName,
                analytics: analytics,
                synergy: synergy,
                tempoFirst: tempoFirst,
                tempoSecond: tempoSecond,
                matches: matches
            )

            do {
                let session = LanguageModelSession(
                    instructions: """
                    You are a helpful Gundam TCG deck coach inside Shufl.
                    Write in simple, plain, everyday player English—avoid academic or statistical jargon.
                    Use ONLY the exact numbers provided in the deck stats below. Never invent cards or numbers.
                    Keep every bullet short and easy to scan in seconds.
                    Remember official Gundam TCG rules: Going 1st draws on Turn 1 (+1 card seen at each Level); Going 2nd starts with 1 EX Resource (+1 Level & Cost early).
                    """
                )
                let response = try await session.respond(
                    to: dossier,
                    generating: GeneratedTacticalBriefing.self
                )
                let out = response.content
                let cleanMatchup = out.matchupTakeaway.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanBottlenecks = out.bottlenecks
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { item in
                        guard !item.isEmpty else { return false }
                        let lower = item.lowercased()
                        // Guard against on-device LLM echoing "None" / "no orphan" / "no missing" as a warning
                        if lower.contains("orphans: none")
                            || lower.contains("no missing link")
                            || lower.contains("no orphan")
                            || lower == "none"
                            || lower == "none."
                        {
                            return false
                        }
                        return true
                    }
                return TacticalDeckBriefing(
                    archetypeSummary: out.archetypeSummary,
                    strengths: Array(out.strengths.prefix(3)),
                    bottlenecks: Array(cleanBottlenecks.prefix(3)),
                    mulliganGoingFirst: out.mulliganGoingFirst,
                    mulliganGoingSecond: out.mulliganGoingSecond,
                    tuningSuggestions: Array(out.tuningSuggestions.prefix(3)),
                    matchupTakeaway: cleanMatchup.isEmpty ? nil : cleanMatchup,
                    source: .appleIntelligence,
                    generatedAt: Date()
                )
            } catch {
                // Fall through cleanly to deterministic engine
            }
        }
        #endif

        return synthesizeDeterministic(
            deckName: deckName,
            analytics: analytics,
            synergy: synergy,
            tempoFirst: tempoFirst,
            tempoSecond: tempoSecond,
            matches: matches
        )
    }

    // MARK: - Factual Prompt Dossier

    private static func buildFactualDossier(
        deckName: String,
        analytics: DeckAnalyticsReport,
        synergy: AdvancedSynergyReport,
        tempoFirst: MonteCarloReport,
        tempoSecond: MonteCarloReport,
        matches: MatchAnalyticsReport?
    ) -> String {
        let colors = analytics.colorBreakdown.map { "\($0.displayName) \($0.count)" }.joined(separator: ", ")
        let types = analytics.typeBreakdown.map { "\($0.type.displayName) \($0.count)" }.joined(separator: ", ")
        let t2First = tempoFirst.turnMetrics(2)?.anyPlayableRate ?? 0
        let t3First = tempoFirst.turnMetrics(3)?.anyPlayableRate ?? 0
        let t3LinkFirst = tempoFirst.turnMetrics(3)?.onCurveLinkRate ?? 0
        let t2Second = tempoSecond.turnMetrics(2)?.anyPlayableRate ?? 0
        let t3Second = tempoSecond.turnMetrics(3)?.onCurveLinkRate ?? 0

        var realWarnings: [String] = []
        if tempoFirst.postMulliganBrickRate >= 0.12 {
            realWarnings.append(String(format: "High dead opening hand rate going 1st: %.1f%% after mulligan", tempoFirst.postMulliganBrickRate * 100))
        }
        if !analytics.linkSynergy.orphanUnits.isEmpty {
            let names = analytics.linkSynergy.orphanUnits.map { "\($0.unit.name) (\($0.unitCopies)x)" }.joined(separator: ", ")
            realWarnings.append("Unpaired Link Units (0 matching Pilots): \(names)")
        }
        if !synergy.underSupportedTraitPayoffs.isEmpty {
            let items = synergy.underSupportedTraitPayoffs.prefix(3).map {
                "\($0.payoffCard.name) needs (\($0.requiredTrait)) but only has \($0.enablerCopies) other matching cards"
            }.joined(separator: "; ")
            realWarnings.append("Low trait support: \(items)")
        }
        if analytics.burstOdds.burstCount < 8 {
            realWarnings.append("Low Burst count: only \(analytics.burstOdds.burstCount) Burst cards")
        }

        var lines: [String] = [
            "Deck: \(deckName) (\(analytics.mainDeckCount)/50 cards)",
            "Colors: \(colors)",
            "Types: \(types) (Dual Pilot/Command: \(analytics.dualPilotCommandCount))",
            String(format: "Curve: Avg Level %.1f, Avg Cost %.1f", analytics.averageLevel, analytics.averageCost),
            String(format: "Unit Stats: %d Units, Avg AP %.1f / HP %.1f, Stats/Cost %.1f vs Format %.1f",
                   analytics.unitCombatStats.unitCount,
                   analytics.unitCombatStats.averageAP,
                   analytics.unitCombatStats.averageHP,
                   synergy.deckOverallEfficiency,
                   synergy.formatOverallEfficiency),
            String(format: "Burst: %d cards (%.0f%% chance of >=1 in 6 Shields, avg %.1f)",
                   analytics.burstOdds.burstCount,
                   analytics.burstOdds.atLeastOne * 100,
                   analytics.burstOdds.expectedInSixShields),
            "Links: \(analytics.linkSynergy.totalLinkPairCount) active pairs, \(analytics.linkSynergy.coveredLinkedUnitCopies)/\(analytics.linkSynergy.totalLinkedUnitCopies) Link Units paired, \(analytics.linkSynergy.linkedPilotCopies)/\(analytics.linkSynergy.totalPilotCopies) Pilots paired",
            String(format: "Going 1st (%d simulated games): Dead hands before mulligan %.1f%%, after mulligan %.1f%%, Turn 2 play %.0f%%, Turn 3 play %.0f%%, Turn 3 Link %.0f%%",
                   tempoFirst.iterations,
                   tempoFirst.rawBrickRate * 100,
                   tempoFirst.postMulliganBrickRate * 100,
                   t2First * 100,
                   t3First * 100,
                   t3LinkFirst * 100),
            String(format: "Going 2nd with EX Resource (%d simulated games): Dead hands before mulligan %.1f%%, after mulligan %.1f%%, Turn 2 play %.0f%%, Turn 3 Link %.0f%%",
                   tempoSecond.iterations,
                   tempoSecond.rawBrickRate * 100,
                   tempoSecond.postMulliganBrickRate * 100,
                   t2Second * 100,
                   t3Second * 100),
        ]

        if !realWarnings.isEmpty {
            lines.append("Real Warnings: " + realWarnings.joined(separator: " | "))
        } else {
            lines.append("Real Warnings: (No major weaknesses detected — leave bottlenecks empty.)")
        }

        if let matches, matches.overall.total >= 3 {
            let best = matches.matchupsByArchetype.max(by: { $0.record.winRate < $1.record.winRate })
            let worst = matches.matchupsByArchetype.min(by: { $0.record.winRate < $1.record.winRate })
            lines.append(
                String(format: "Match History (%d games): Record %@ (%.0f%% WR), Going 1st %.0f%% (%@), Going 2nd %.0f%% (%@)",
                       matches.overall.total,
                       matches.overall.recordString,
                       matches.overall.winRate * 100,
                       matches.goingFirst.winRate * 100,
                       matches.goingFirst.recordString,
                       matches.goingSecond.winRate * 100,
                       matches.goingSecond.recordString)
            )
            if let best, let worst, best.label != worst.label {
                lines.append("Best Matchup: \(best.label) (\(best.record.recordString)); Toughest Matchup: \(worst.label) (\(worst.record.recordString))")
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Deterministic Quantitative Synthesizer (Guaranteed Fallback)

    static func synthesizeDeterministic(
        deckName: String,
        analytics: DeckAnalyticsReport,
        synergy: AdvancedSynergyReport,
        tempoFirst: MonteCarloReport,
        tempoSecond: MonteCarloReport,
        matches: MatchAnalyticsReport?
    ) -> TacticalDeckBriefing {
        let colorText = analytics.colorBreakdown
            .compactMap { $0.color?.rawValue }
            .prefix(2)
            .joined(separator: "/")

        let speedLabel: String
        if analytics.averageLevel <= 3.1 {
            speedLabel = "fast early-game"
        } else if analytics.averageLevel <= 4.0 {
            speedLabel = "balanced midrange"
        } else {
            speedLabel = "late-game"
        }

        let summary = "\(deckName) is a \(colorText.isEmpty ? "colorless" : colorText) \(speedLabel) deck (Avg Lv.\(String(format: "%.1f", analytics.averageLevel)), Avg Cost \(String(format: "%.1f", analytics.averageCost))) with \(analytics.unitCombatStats.unitCount) Units and \(analytics.linkSynergy.totalLinkPairCount) Link pairs."

        // Strengths
        var strengths: [String] = []
        let t2First = tempoFirst.turnMetrics(2)?.anyPlayableRate ?? 0
        let t2Second = tempoSecond.turnMetrics(2)?.anyPlayableRate ?? 0
        if t2Second >= 0.85 || t2First >= 0.80 {
            strengths.append(String(format: "Consistent early game: %.0f%% chance of a Turn 2 play going 1st, %.0f%% going 2nd.", t2First * 100, t2Second * 100))
        }
        if analytics.linkSynergy.totalLinkedUnitCopies > 0 && analytics.linkSynergy.coverageRatio >= 0.85 {
            strengths.append("Reliable Links: \(analytics.linkSynergy.coveredLinkedUnitCopies) of \(analytics.linkSynergy.totalLinkedUnitCopies) Link Units have matching Pilots (\(analytics.linkSynergy.totalLinkPairCount) pairs).")
        }
        if analytics.burstOdds.atLeastOne >= 0.75 {
            strengths.append(String(format: "Strong Shields: %d Burst cards give a %.0f%% chance of at least 1 Burst in your 6 Shields.", analytics.burstOdds.burstCount, analytics.burstOdds.atLeastOne * 100))
        }
        if synergy.deckOverallEfficiency > synergy.formatOverallEfficiency + 0.15 {
            strengths.append(String(format: "Above-average Unit stats: %.1f stats per Cost vs %.1f format average.", synergy.deckOverallEfficiency, synergy.formatOverallEfficiency))
        }
        if strengths.isEmpty {
            strengths.append(String(format: "Mulliganing helps a lot, cutting dead opening hands from %.0f%% down to %.0f%%.", tempoFirst.rawBrickRate * 100, tempoFirst.postMulliganBrickRate * 100))
        }

        // Watch Out
        var bottlenecks: [String] = []
        if tempoFirst.postMulliganBrickRate >= 0.12 {
            bottlenecks.append(String(format: "Slow starts going 1st: %.0f%% of hands still have no Turn 2 play even after a mulligan.", tempoFirst.postMulliganBrickRate * 100))
        }
        if !analytics.linkSynergy.orphanUnits.isEmpty {
            let names = analytics.linkSynergy.orphanUnits.prefix(2).map(\.unit.name).joined(separator: ", ")
            bottlenecks.append("\(analytics.linkSynergy.orphanUnits.count) Link Unit(s) have no matching Pilot in the deck (\(names)).")
        }
        if !synergy.underSupportedTraitPayoffs.isEmpty {
            let top = synergy.underSupportedTraitPayoffs[0]
            bottlenecks.append("\(top.payoffCard.name) only has \(top.enablerCopies) other (\(top.requiredTrait)) cards to trigger it.")
        }
        if analytics.burstOdds.burstCount < 8 {
            bottlenecks.append(String(format: "Low Burst count (%d cards): %.0f%% chance to see at least 1 in 6 Shields.", analytics.burstOdds.burstCount, analytics.burstOdds.atLeastOne * 100))
        }
        if bottlenecks.isEmpty {
            bottlenecks.append("No major gaps found—your curve, Links, and Shields look well balanced.")
        }

        // Mulligan plans
        let mullFirst = String(
            format: "Look for a Lv.≤2 / Cost≤2 play. Mulliganing dead hands lowers brick risk from %.0f%% to %.0f%%.",
            tempoFirst.rawBrickRate * 100,
            tempoFirst.postMulliganBrickRate * 100
        )
        let mullSecond = String(
            format: "Use your EX Resource to land a Lv.2–3 Unit early (%.0f%% chance of a Turn 2 play).",
            t2Second * 100
        )

        // Ideas to try
        var suggestions: [String] = []
        if tempoFirst.rawBrickRate >= 0.22 {
            suggestions.append("Try adding 2–4 more Lv.≤2 Units using Test a Card Swap in the Tempo tab.")
        }
        if !analytics.linkSynergy.orphanUnits.isEmpty {
            suggestions.append("Add matching Pilots for your unpaired Link Units, or swap them for standalone Units.")
        }
        if analytics.linkSynergy.unlinkedPilots.count >= 2 {
            suggestions.append("Check your \(analytics.linkSynergy.unlinkedPilots.count) unpaired Pilot(s)—matching them to your Link Units boosts Turn 3–4 combos.")
        }
        if !synergy.underSupportedTraitPayoffs.isEmpty {
            let top = synergy.underSupportedTraitPayoffs[0]
            suggestions.append("Add more (\(top.requiredTrait)) cards (aim for 10+) or swap out \(top.payoffCard.name).")
        }
        if suggestions.isEmpty {
            suggestions.append("Use Test a Card Swap in Tempo to fine-tune 1–2 flex slots and track results in Matches.")
        }

        // Matchup takeaway
        var matchupTakeaway: String? = nil
        if let matches, matches.overall.total >= 3 {
            let firstWR = matches.goingFirst.total > 0 ? matches.goingFirst.winRate.percentFormatted : "—"
            let secondWR = matches.goingSecond.total > 0 ? matches.goingSecond.winRate.percentFormatted : "—"
            matchupTakeaway = "Over \(matches.overall.total) games (\(matches.overall.recordString), \(matches.overall.winRate.percentFormatted) win rate): \(firstWR) going 1st vs \(secondWR) going 2nd."
        }

        return TacticalDeckBriefing(
            archetypeSummary: summary,
            strengths: Array(strengths.prefix(3)),
            bottlenecks: Array(bottlenecks.prefix(3)),
            mulliganGoingFirst: mullFirst,
            mulliganGoingSecond: mullSecond,
            tuningSuggestions: Array(suggestions.prefix(3)),
            matchupTakeaway: matchupTakeaway,
            source: .deterministicEngine,
            generatedAt: Date()
        )
    }
}

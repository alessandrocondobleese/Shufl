import Foundation
import os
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

nonisolated enum AppleIntelligenceAvailability: Hashable, Sendable {
    case available
    case notEnabled
    case modelDownloading
    case unsupportedDevice

    var isAvailable: Bool {
        self == .available
    }

    var statusDescription: String {
        switch self {
        case .available:
            String(localized: "Apple Intelligence is ready on this device to write a custom tactical summary.")
        case .notEnabled:
            String(localized: "Apple Intelligence is turned off in iOS Settings. Using Shufl's offline Smart Summary.")
        case .modelDownloading:
            String(localized: "Apple Intelligence model is still downloading on this device. Using offline Smart Summary for now.")
        case .unsupportedDevice:
            String(localized: "On-device Apple Intelligence is not supported on this device. Using Shufl's offline Smart Summary.")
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
    let fallbackReason: String?

    init(
        archetypeSummary: String,
        strengths: [String],
        bottlenecks: [String],
        mulliganGoingFirst: String,
        mulliganGoingSecond: String,
        tuningSuggestions: [String],
        matchupTakeaway: String?,
        source: BriefingSource,
        generatedAt: Date,
        fallbackReason: String? = nil
    ) {
        self.archetypeSummary = archetypeSummary
        self.strengths = strengths
        self.bottlenecks = bottlenecks
        self.mulliganGoingFirst = mulliganGoingFirst
        self.mulliganGoingSecond = mulliganGoingSecond
        self.tuningSuggestions = tuningSuggestions
        self.matchupTakeaway = matchupTakeaway
        self.source = source
        self.generatedAt = generatedAt
        self.fallbackReason = fallbackReason
    }
}

#if canImport(FoundationModels)
@Generable
private struct GeneratedTacticalBriefing {
    @Guide(description: "One concise sentence describing the deck's Gundam TCG identity, speed, and color strategy based strictly on the provided stats.")
    var archetypeSummary: String

    @Guide(description: "1 to 3 short bullet strings highlighting the deck's strongest statistical advantages citing exact provided numbers.", .count(1...3))
    var strengths: [String]

    @Guide(description: "0 to 3 short bullet strings ONLY for genuine weaknesses listed under 'Real Warnings' in the stats. Never turn a good stat or 'None' into a warning. Return an empty list if there are no real warnings.", .maximumCount(3))
    var bottlenecks: [String]

    @Guide(description: "One concise actionable mulligan rule when Going 1st (draws on Turn 1, reaches Level L with 5+L cards).")
    var mulliganGoingFirst: String

    @Guide(description: "One concise actionable mulligan rule when Going 2nd (starts with 1 EX Resource for +1 effective Level/Cost, reaches Level L with 4+L cards).")
    var mulliganGoingSecond: String

    @Guide(description: "2 to 3 specific, actionable deck-tuning suggestions grounded in the provided metrics.", .count(2...3))
    var tuningSuggestions: [String]

    @Guide(description: "One short sentence summarizing logged match performance if matches were provided, or an empty string if fewer than 3 matches exist.")
    var matchupTakeaway: String
}
#endif

private actor TacticalBriefingCache {
    private let maxEntries = 16
    private var storage: [String: TacticalDeckBriefing] = [:]
    private var order: [String] = []

    func get(_ key: String) -> TacticalDeckBriefing? {
        guard let value = storage[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return value
    }

    func set(_ value: TacticalDeckBriefing, for key: String) {
        storage[key] = value
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
        while order.count > maxEntries {
            let oldest = order.removeFirst()
            storage.removeValue(forKey: oldest)
        }
    }
}

nonisolated enum TacticalAnalystService {
    private static let logger = Logger(subsystem: "shufl", category: "TacticalAnalyst")
    private static let briefingCache = TacticalBriefingCache()

    static func cachedBriefing(for key: String) async -> TacticalDeckBriefing? {
        await briefingCache.get(key)
    }

    static func storeCachedBriefing(_ briefing: TacticalDeckBriefing, for key: String) async {
        await briefingCache.set(briefing, for: key)
    }

    static var availability: AppleIntelligenceAvailability {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            switch reason {
            case .appleIntelligenceNotEnabled:
                return .notEnabled
            case .modelNotReady:
                return .modelDownloading
            case .deviceNotEligible:
                return .unsupportedDevice
            @unknown default:
                return .unsupportedDevice
            }
        }
        #else
        return .unsupportedDevice
        #endif
    }

    static var isAppleIntelligenceAvailable: Bool {
        availability.isAvailable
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
        let realWarnings = collectRealWarnings(
            analytics: analytics,
            synergy: synergy,
            tempoFirst: tempoFirst
        )

        var fallbackNote: String? = nil

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let dossier = buildFactualDossier(
                deckName: deckName,
                analytics: analytics,
                synergy: synergy,
                tempoFirst: tempoFirst,
                tempoSecond: tempoSecond,
                matches: matches,
                realWarnings: realWarnings
            )

            do {
                let isSpanish = Locale.current.language.languageCode?.identifier == "es"
                let languageDirective = isSpanish
                    ? "Write EVERY field in clear, natural neutral Latin American Spanish (using 'tú') for Gundam TCG players. Keep official English game terms (Unit, Pilot, Command, Base, Resource, EX Resource, EX Base, Link, Link Unit, Burst, Mulligan, Keep, Blocker, Breach, Repair, Suppression, Support, First Strike, High-Maneuver, AP, HP, Lv.), and ALWAYS translate interface terms consistently: Escudos (never Shields), Mazo (except Main Deck), Costo (never Coste), Turno."
                    : "Write in simple, plain, everyday player English—avoid academic or statistical jargon."
                let session = LanguageModelSession(
                    instructions: """
                    You are a helpful Gundam TCG deck coach inside Shufl.
                    \(languageDirective)
                    Use ONLY the exact numbers provided in the deck stats below. Never invent cards or numbers.
                    Keep every bullet short and easy to scan in seconds.
                    Remember official Gundam TCG rules: Going 1st draws on Turn 1 (+1 card seen at each Level); Going 2nd starts with 1 EX Resource (+1 Level & Cost once early).
                    """
                )
                let response = try await session.respond(
                    to: dossier,
                    generating: GeneratedTacticalBriefing.self,
                    options: GenerationOptions(temperature: 0.2)
                )
                let out = response.content
                // Programmatic guard: only surface matchupTakeaway when >= 3 clean matches actually exist,
                // and strip boilerplate "None" / "No match history" strings.
                let rawMatchup = out.matchupTakeaway.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanMatchup: String? = {
                    guard (matches?.overall.total ?? 0) >= 3, !rawMatchup.isEmpty else { return nil }
                    let lower = rawMatchup.lowercased()
                    if lower == "none"
                        || lower == "none."
                        || lower == "ninguno"
                        || lower == "ninguno."
                        || lower == "ninguna"
                        || lower == "ninguna."
                        || lower.contains("no match history")
                        || lower.contains("fewer than 3")
                        || lower.contains("sin historial")
                        || lower.contains("no hay historial")
                        || lower.contains("menos de 3")
                    {
                        return nil
                    }
                    return rawMatchup
                }()
                // Programmatic guard: if there are zero real warnings in the dossier, never display hallucinated warnings.
                let cleanBottlenecks: [String]
                if realWarnings.isEmpty {
                    cleanBottlenecks = []
                } else {
                    cleanBottlenecks = out.bottlenecks
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { item in
                            guard !item.isEmpty else { return false }
                            let lower = item.lowercased()
                            if lower.contains("orphans: none")
                                || lower.contains("no missing link")
                                || lower.contains("no orphan")
                                || lower.contains("no major weakness")
                                || lower.contains("sin debilidades")
                                || lower.contains("no hay debilidades")
                                || lower.contains("ninguna debilidad")
                                || lower.contains("sin huérfanas")
                                || lower == "none"
                                || lower == "none."
                                || lower == "ninguno"
                                || lower == "ninguno."
                                || lower == "ninguna"
                                || lower == "ninguna."
                            {
                                return false
                            }
                            return true
                        }
                }
                return TacticalDeckBriefing(
                    archetypeSummary: out.archetypeSummary,
                    strengths: Array(out.strengths.prefix(3)),
                    bottlenecks: Array(cleanBottlenecks.prefix(3)),
                    mulliganGoingFirst: out.mulliganGoingFirst,
                    mulliganGoingSecond: out.mulliganGoingSecond,
                    tuningSuggestions: Array(out.tuningSuggestions.prefix(3)),
                    matchupTakeaway: cleanMatchup,
                    source: .appleIntelligence,
                    generatedAt: Date()
                )
            } catch is CancellationError {
                // Propagate clean fallback without noisy log
            } catch let genError as LanguageModelSession.GenerationError {
                logger.notice("FoundationModels generation error (\(String(describing: genError), privacy: .public)); falling back to deterministic engine.")
                fallbackNote = String(localized: "On-device AI couldn't complete right now — showing Smart Summary instead.")
            } catch {
                logger.notice("FoundationModels briefing fell back to deterministic engine: \(error.localizedDescription, privacy: .public)")
                fallbackNote = String(localized: "On-device AI couldn't complete right now — showing Smart Summary instead.")
            }
        }
        #endif

        let deterministic = synthesizeDeterministic(
            deckName: deckName,
            analytics: analytics,
            synergy: synergy,
            tempoFirst: tempoFirst,
            tempoSecond: tempoSecond,
            matches: matches
        )
        if let fallbackNote {
            return TacticalDeckBriefing(
                archetypeSummary: deterministic.archetypeSummary,
                strengths: deterministic.strengths,
                bottlenecks: deterministic.bottlenecks,
                mulliganGoingFirst: deterministic.mulliganGoingFirst,
                mulliganGoingSecond: deterministic.mulliganGoingSecond,
                tuningSuggestions: deterministic.tuningSuggestions,
                matchupTakeaway: deterministic.matchupTakeaway,
                source: deterministic.source,
                generatedAt: deterministic.generatedAt,
                fallbackReason: fallbackNote
            )
        }
        return deterministic
    }

    private static func collectRealWarnings(
        analytics: DeckAnalyticsReport,
        synergy: AdvancedSynergyReport,
        tempoFirst: MonteCarloReport
    ) -> [String] {
        var warnings: [String] = []
        if analytics.mainDeckCount != 50 {
            warnings.append("Main Deck has \(analytics.mainDeckCount)/50 cards (not tournament legal)")
        }
        if analytics.colorBreakdown.filter({ $0.color != nil }).count > 2 {
            warnings.append("Deck uses more than 2 colors (not tournament legal)")
        }
        if tempoFirst.postMulliganBrickRate >= 0.12 {
            warnings.append(String(format: "High dead opening hand rate going 1st: %.1f%% after mulligan", tempoFirst.postMulliganBrickRate * 100))
        }
        if !analytics.linkSynergy.orphanUnits.isEmpty {
            let names = analytics.linkSynergy.orphanUnits.prefix(5).map { "\($0.unit.name) (\($0.unitCopies)x)" }.joined(separator: ", ")
            let suffix = analytics.linkSynergy.orphanUnits.count > 5 ? " +\(analytics.linkSynergy.orphanUnits.count - 5) more" : ""
            warnings.append("Unpaired Link Units (0 matching Pilots): \(names)\(suffix)")
        }
        if !synergy.underSupportedTraitPayoffs.isEmpty {
            let items = synergy.underSupportedTraitPayoffs.prefix(3).map {
                "\($0.payoffCard.name) needs (\($0.requiredTrait)) but only has \($0.enablerCopies) other matching cards"
            }.joined(separator: "; ")
            warnings.append("Low trait support: \(items)")
        }
        if analytics.burstOdds.burstCount < 8 && analytics.mainDeckCount > 0 {
            warnings.append("Low Burst count: only \(analytics.burstOdds.burstCount) Burst cards")
        }
        return warnings
    }

    // MARK: - Factual Prompt Dossier

    private static func buildFactualDossier(
        deckName: String,
        analytics: DeckAnalyticsReport,
        synergy: AdvancedSynergyReport,
        tempoFirst: MonteCarloReport,
        tempoSecond: MonteCarloReport,
        matches: MatchAnalyticsReport?,
        realWarnings: [String]
    ) -> String {
        let safeDeckName = String(
            deckName
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(60)
        )
        let colors = analytics.colorBreakdown.map { "\($0.displayName) \($0.count)" }.joined(separator: ", ")
        let levelBuckets = analytics.levelCurve.filter { $0.totalCount > 0 }.map { "L\($0.value):\($0.totalCount)" }.joined(separator: " ")
        let unitLevelBuckets = analytics.levelCurve.filter { $0.units > 0 }.map { "L\($0.value):\($0.units)" }.joined(separator: " ")
        let topTraits = analytics.traitCounts.prefix(3).map { "\($0.label)(\($0.count))" }.joined(separator: ", ")
        let topKeywords = analytics.keywordCounts.prefix(3).map { "\($0.keyword.rawValue)(\($0.count))" }.joined(separator: ", ")
        let topLinkPairs = analytics.linkSynergy.unitSynergies
            .filter { !$0.isOrphan }
            .prefix(3)
            .map { "\($0.unit.name) (Lv.\($0.targetLinkLevel))" }
            .joined(separator: ", ")
        let t1First = tempoFirst.turnMetrics(1)?.anyPlayableRate ?? 0
        let t2First = tempoFirst.turnMetrics(2)?.anyPlayableRate ?? 0
        let t2UnitFirst = tempoFirst.turnMetrics(2)?.unitPlayableRate ?? 0
        let t3First = tempoFirst.turnMetrics(3)?.anyPlayableRate ?? 0
        let t3LinkFirst = tempoFirst.turnMetrics(3)?.onCurveLinkRate ?? 0
        let t1Second = tempoSecond.turnMetrics(1)?.anyPlayableRate ?? 0
        let t2Second = tempoSecond.turnMetrics(2)?.anyPlayableRate ?? 0
        let t2UnitSecond = tempoSecond.turnMetrics(2)?.unitPlayableRate ?? 0
        let t3PlaySecond = tempoSecond.turnMetrics(3)?.anyPlayableRate ?? 0
        let t3LinkSecond = tempoSecond.turnMetrics(3)?.onCurveLinkRate ?? 0

        var lines: [String] = [
            "Deck: \(safeDeckName.isEmpty ? "Untitled Deck" : safeDeckName) (\(analytics.mainDeckCount)/50 cards)",
            "Colors: \(colors)",
            "Composition: \(analytics.unitCount) Units, \(analytics.purePilotCount) Pilots, \(analytics.dualPilotCommandCount) Dual Pilot/Cmd, \(analytics.pureCommandCount) Commands (\(analytics.actionOnlyCommandCount + analytics.dualTimingCommandCount) Action), \(analytics.baseCount) Bases",
            String(format: "Curve: Avg Level %.1f, Avg Cost %.1f | All Levels: %@ | Unit Levels: %@", analytics.averageLevel, analytics.averageCost, levelBuckets, unitLevelBuckets.isEmpty ? "None" : unitLevelBuckets),
            "Themes: Traits [\(topTraits.isEmpty ? "None" : topTraits)] | Keywords [\(topKeywords.isEmpty ? "None" : topKeywords)]",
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
            "Links: \(analytics.linkSynergy.totalLinkPairCount) active pairs (\(topLinkPairs.isEmpty ? "None" : topLinkPairs)), \(analytics.linkSynergy.coveredLinkedUnitCopies)/\(analytics.linkSynergy.totalLinkedUnitCopies) Link Units paired, \(analytics.linkSynergy.unlinkedPilots.count) unpaired Pilots",
            String(format: "Going 1st (%d games): Mulligan %.0f%%, Dead hands %.1f%% -> %.1f%%, T1 %.0f%%, T2 %.0f%% (T2 Unit %.0f%%), T3 %.0f%%, T3 Link %.0f%%",
                   tempoFirst.iterations,
                   tempoFirst.mulliganTriggerRate * 100,
                   tempoFirst.rawBrickRate * 100,
                   tempoFirst.postMulliganBrickRate * 100,
                   t1First * 100,
                   t2First * 100,
                   t2UnitFirst * 100,
                   t3First * 100,
                   t3LinkFirst * 100),
            String(format: "Going 2nd with EX (%d games): Dead hands %.1f%% -> %.1f%%, T1 %.0f%%, T2 %.0f%% (T2 Unit %.0f%%), T3 %.0f%%, T3 Link %.0f%%",
                   tempoSecond.iterations,
                   tempoSecond.rawBrickRate * 100,
                   tempoSecond.postMulliganBrickRate * 100,
                   t1Second * 100,
                   t2Second * 100,
                   t2UnitSecond * 100,
                   t3PlaySecond * 100,
                   t3LinkSecond * 100),
        ]

        if !realWarnings.isEmpty {
            lines.append("Real Warnings: " + realWarnings.joined(separator: " | "))
        } else {
            lines.append("Real Warnings: (No major weaknesses detected — leave bottlenecks empty.)")
        }

        if let matches, matches.overall.total >= 3 {
            let qualifiedMatchups = matches.matchupsByArchetype.filter { $0.record.total >= 3 }
            let best = qualifiedMatchups.max(by: { $0.record.wilsonBounds.lower < $1.record.wilsonBounds.lower })
            let worst = qualifiedMatchups.min(by: { $0.record.wilsonBounds.upper < $1.record.wilsonBounds.upper })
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
                lines.append("Best Matchup (3+ games): \(best.label) (\(best.record.recordString)); Toughest Matchup (3+ games): \(worst.label) (\(worst.record.recordString))")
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
            .compactMap { $0.color?.localizedName }
            .prefix(2)
            .joined(separator: "/")

        let unitShare = analytics.mainDeckCount > 0 ? Double(analytics.unitCount) / Double(analytics.mainDeckCount) : 0
        let speedLabel: String
        if analytics.averageLevel <= 3.1 && unitShare >= 0.48 {
            speedLabel = String(localized: "fast early-game")
        } else if analytics.averageLevel <= 4.0 {
            speedLabel = String(localized: "balanced midrange")
        } else {
            speedLabel = String(localized: "late-game")
        }

        let colorLabel = colorText.isEmpty ? String(localized: "colorless") : colorText
        let avgLvStr = String(format: "%.1f", analytics.averageLevel)
        let avgCostStr = String(format: "%.1f", analytics.averageCost)
        let summary = String(localized: "\(deckName) is a \(colorLabel) \(speedLabel) deck (Avg Lv.\(avgLvStr), Avg Cost \(avgCostStr)) with \(analytics.unitCombatStats.unitCount) Units and \(analytics.linkSynergy.totalLinkPairCount) Link pairs.")

        // Strengths
        var strengths: [String] = []
        let t2First = tempoFirst.turnMetrics(2)?.anyPlayableRate ?? 0
        let t2Second = tempoSecond.turnMetrics(2)?.anyPlayableRate ?? 0
        if t2Second >= 0.85 || t2First >= 0.80 {
            let p1 = Int((t2First * 100).rounded())
            let p2 = Int((t2Second * 100).rounded())
            strengths.append(String(localized: "Consistent early game: \(p1)% chance of a Turn 2 play going 1st, \(p2)% going 2nd."))
        }
        if analytics.linkSynergy.totalLinkedUnitCopies > 0 && analytics.linkSynergy.coverageRatio >= 0.85 {
            strengths.append(String(localized: "Reliable Links: \(analytics.linkSynergy.coveredLinkedUnitCopies) of \(analytics.linkSynergy.totalLinkedUnitCopies) Link Units have matching Pilots (\(analytics.linkSynergy.totalLinkPairCount) pairs)."))
        }
        if analytics.burstOdds.atLeastOne >= 0.75 {
            let pBurst = Int((analytics.burstOdds.atLeastOne * 100).rounded())
            strengths.append(String(localized: "Strong Shields: \(analytics.burstOdds.burstCount) Burst cards give a \(pBurst)% chance of at least 1 Burst in your 6 Shields."))
        }
        if synergy.deckOverallEfficiency > synergy.formatOverallEfficiency + 0.15 {
            let dEff = String(format: "%.1f", synergy.deckOverallEfficiency)
            let fEff = String(format: "%.1f", synergy.formatOverallEfficiency)
            strengths.append(String(localized: "Above-average Unit stats: \(dEff) stats per Cost vs \(fEff) format average."))
        }
        if strengths.isEmpty {
            if tempoFirst.rawBrickRate > tempoFirst.postMulliganBrickRate + 0.01 {
                let rawP = Int((tempoFirst.rawBrickRate * 100).rounded())
                let postP = Int((tempoFirst.postMulliganBrickRate * 100).rounded())
                strengths.append(String(localized: "Mulliganing helps noticeably, cutting dead opening hands from \(rawP)% down to \(postP)%."))
            } else {
                strengths.append(String(localized: "Balanced curve profile across \(analytics.unitCount) Units and \(analytics.totalCommandSlotCount) Commands."))
            }
        }

        // Watch Out (only genuine weaknesses — empty if everything looks healthy)
        var bottlenecks: [String] = []
        if analytics.mainDeckCount != 50 {
            bottlenecks.append(String(localized: "Main Deck currently has \(analytics.mainDeckCount)/50 cards."))
        }
        if analytics.colorBreakdown.filter({ $0.color != nil }).count > 2 {
            bottlenecks.append(String(localized: "Deck uses more than 2 colors (not tournament legal)."))
        }
        if tempoFirst.postMulliganBrickRate >= 0.12 {
            let pBrick = Int((tempoFirst.postMulliganBrickRate * 100).rounded())
            bottlenecks.append(String(localized: "Slow starts going 1st: \(pBrick)% of hands still have no Turn 2 play even after a mulligan."))
        }
        if !analytics.linkSynergy.orphanUnits.isEmpty {
            let count = analytics.linkSynergy.orphanUnits.count
            let names = analytics.linkSynergy.orphanUnits.prefix(2).map(\.unit.name).joined(separator: ", ")
            bottlenecks.append(
                count == 1
                    ? String(localized: "1 Link Unit has no matching Pilot in the deck (\(names)).")
                    : String(localized: "\(count) Link Units have no matching Pilot in the deck (\(names)).")
            )
        }
        if !synergy.underSupportedTraitPayoffs.isEmpty {
            let top = synergy.underSupportedTraitPayoffs[0]
            bottlenecks.append(
                top.enablerCopies == 1
                    ? String(localized: "\(top.payoffCard.name) only has 1 other (\(top.requiredTrait)) card to trigger it.")
                    : String(localized: "\(top.payoffCard.name) only has \(top.enablerCopies) other (\(top.requiredTrait)) cards to trigger it.")
            )
        }
        if analytics.burstOdds.burstCount < 8 && analytics.mainDeckCount > 0 {
            let pBurst = Int((analytics.burstOdds.atLeastOne * 100).rounded())
            bottlenecks.append(String(localized: "Low Burst count (\(analytics.burstOdds.burstCount) cards): \(pBurst)% chance to see at least 1 in 6 Shields."))
        }

        // Mulligan plans
        let rawBrickInt = Int((tempoFirst.rawBrickRate * 100).rounded())
        let postBrickInt = Int((tempoFirst.postMulliganBrickRate * 100).rounded())
        let t2SecInt = Int((t2Second * 100).rounded())
        let mullFirst = String(localized: "Look for a Lv.≤2 / Cost≤2 play. Mulliganing dead hands lowers brick risk from \(rawBrickInt)% to \(postBrickInt)%.")
        let mullSecond = String(localized: "Use your EX Resource to land a Lv.2–3 Unit early (\(t2SecInt)% chance of a Turn 2 play).")

        // Ideas to try
        var suggestions: [String] = []
        if tempoFirst.rawBrickRate >= 0.22 {
            suggestions.append(String(localized: "Try adding 2–4 more Lv.≤2 Units using Test a Card Swap in the Tempo tab."))
        }
        if !analytics.linkSynergy.orphanUnits.isEmpty {
            suggestions.append(String(localized: "Add matching Pilots for your unpaired Link Units, or swap them for standalone Units."))
        }
        if analytics.linkSynergy.unlinkedPilots.count >= 2 {
            let count = analytics.linkSynergy.unlinkedPilots.count
            suggestions.append(String(localized: "Check your \(count) unpaired Pilots—matching them to your Link Units boosts Turn 3–4 combos."))
        }
        if !synergy.underSupportedTraitPayoffs.isEmpty {
            let top = synergy.underSupportedTraitPayoffs[0]
            suggestions.append(String(localized: "Add more (\(top.requiredTrait)) cards (aim for 10+) or swap out \(top.payoffCard.name)."))
        }
        if suggestions.isEmpty {
            suggestions.append(String(localized: "Use Test a Card Swap in Tempo to fine-tune 1–2 flex slots and track results in Matches."))
        }

        // Matchup takeaway
        var matchupTakeaway: String? = nil
        if let matches, matches.overall.total >= 3 {
            let firstWR = matches.goingFirst.total > 0 ? matches.goingFirst.winRate.percentFormatted : "—"
            let secondWR = matches.goingSecond.total > 0 ? matches.goingSecond.winRate.percentFormatted : "—"
            let overallWR = matches.overall.winRate.percentFormatted
            matchupTakeaway = String(localized: "Over \(matches.overall.total) games (\(matches.overall.recordString), \(overallWR) win rate): \(firstWR) going 1st vs \(secondWR) going 2nd.")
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

import Foundation

nonisolated enum ValidationSeverity: String, Hashable, Sendable {
    case error
    case warning
}

nonisolated struct ValidationIssue: Hashable, Sendable, Identifiable {
    let id: String
    let severity: ValidationSeverity
    let title: String
    let detail: String
}

nonisolated struct DeckValidationReport: Hashable, Sendable {
    static let officialMainDeckSize = 50
    static let officialResourceDeckSize = 10
    static let maxCopiesPerCardCode = 4
    static let maxColors = 2

    let mainDeckCount: Int
    let resourceDeckCount: Int
    let tokenEXCount: Int
    let distinctColors: [GundamColor]
    let overCopyLimitCodes: [String: Int]
    let misplacedCardCodes: [String]
    let issues: [ValidationIssue]

    var isTournamentLegal: Bool {
        !issues.contains(where: { $0.severity == .error })
    }

    var errorCount: Int {
        issues.filter { $0.severity == .error }.count
    }

    var warningCount: Int {
        issues.filter { $0.severity == .warning }.count
    }

    var statusSummary: String {
        if isTournamentLegal {
            return warningCount == 0
                ? String(localized: "Legal")
                : String(localized: "Legal (\(warningCount) notes)")
        }
        if errorCount == 1, let single = issues.first(where: { $0.severity == .error }) {
            if single.id == "main-under" {
                let needed = DeckValidationReport.officialMainDeckSize - mainDeckCount
                return String(localized: "Need \(needed) more")
            } else if single.id == "main-over" {
                let extra = mainDeckCount - DeckValidationReport.officialMainDeckSize
                return String(localized: "Remove \(extra)")
            } else if single.id == "color-limit" {
                return String(localized: "\(distinctColors.count)/\(DeckValidationReport.maxColors) colors")
            } else if single.id.hasPrefix("copies-") {
                return String(localized: "Over 4 copies")
            } else if single.id == "resource-count" {
                return String(localized: "Res \(resourceDeckCount)/10")
            }
            return String(localized: "1 issue")
        }
        return String(localized: "\(errorCount) issues")
    }
}

nonisolated enum DeckValidator {
    static func validate(entries: [ResolvedDeckEntry]) -> DeckValidationReport {
        let mainEntries = entries.filter { $0.section == .main }
        let resourceEntries = entries.filter { $0.section == .resource }
        let tokenEntries = entries.filter { $0.section == .tokenEX }

        let mainCount = mainEntries.reduce(0) { $0 + $1.quantity }
        let resourceCount = resourceEntries.reduce(0) { $0 + $1.quantity }
        let tokenCount = tokenEntries.reduce(0) { $0 + $1.quantity }

        var issues: [ValidationIssue] = []

        if mainCount < DeckValidationReport.officialMainDeckSize {
            let needed = DeckValidationReport.officialMainDeckSize - mainCount
            issues.append(
                ValidationIssue(
                    id: "main-under",
                    severity: .error,
                    title: String(localized: "Main Deck incomplete (\(mainCount)/50)"),
                    detail: needed == 1
                        ? String(localized: "Add 1 more card to reach 50.")
                        : String(localized: "Add \(needed) more cards to reach 50.")
                )
            )
        } else if mainCount > DeckValidationReport.officialMainDeckSize {
            let extra = mainCount - DeckValidationReport.officialMainDeckSize
            issues.append(
                ValidationIssue(
                    id: "main-over",
                    severity: .error,
                    title: String(localized: "Main Deck over limit (\(mainCount)/50)"),
                    detail: extra == 1
                        ? String(localized: "Remove 1 card to return to 50.")
                        : String(localized: "Remove \(extra) cards to return to 50.")
                )
            )
        }

        // Copy limit across ALL variants of the same card code in Main Deck
        var countsByCode: [String: Int] = [:]
        var nameByCode: [String: String] = [:]
        for entry in mainEntries {
            countsByCode[entry.card.code, default: 0] += entry.quantity
            nameByCode[entry.card.code] = entry.card.name
        }
        let overLimit = countsByCode.filter { $0.value > DeckValidationReport.maxCopiesPerCardCode }
        for code in overLimit.keys.sorted() {
            let qty = overLimit[code] ?? 0
            let name = nameByCode[code] ?? code
            issues.append(
                ValidationIssue(
                    id: "copies-\(code)",
                    severity: .error,
                    title: String(localized: "Too many copies of \(name) (\(qty)/4)"),
                    detail: String(localized: "\(code) exceeds the 4-copy limit across variants.")
                )
            )
        }

        // Color limit: max 2 distinct colors in Main Deck (colorless ignored)
        let colorSet = Set(mainEntries.compactMap { $0.card.color })
        let distinctColors = GundamColor.allCases.filter { colorSet.contains($0) }
        if distinctColors.count > DeckValidationReport.maxColors {
            let colorNames = distinctColors.map(\.localizedName).joined(separator: ", ")
            issues.append(
                ValidationIssue(
                    id: "colors-over",
                    severity: .error,
                    title: String(localized: "Too many colors (\(distinctColors.count)/2)"),
                    detail: String(localized: "Main Deck contains \(colorNames). Maximum allowed is 2 colors.")
                )
            )
        }

        // Official Resource Deck check: must be exactly 10 when populated (0/10 uses generic table Resources).
        if resourceCount > 0 && resourceCount != DeckValidationReport.officialResourceDeckSize {
            issues.append(
                ValidationIssue(
                    id: "resource-count",
                    severity: .error,
                    title: String(localized: "Resource Deck has \(resourceCount)/10 cards"),
                    detail: String(localized: "Official Gundam TCG Resource Decks must contain exactly 10 cards (or leave empty to use generic Resources).")
                )
            )
        }

        // Section compatibility check
        var misplaced: [String] = []
        for entry in entries where entry.card.section != entry.section {
            if !misplaced.contains(entry.card.code) {
                misplaced.append(entry.card.code)
                issues.append(
                    ValidationIssue(
                        id: "section-\(entry.card.code)",
                        severity: .error,
                        title: String(localized: "\(entry.card.name) is in \(entry.section.displayName)"),
                        detail: String(localized: "\(entry.card.code) belongs in \(entry.card.section.displayName).")
                    )
                )
            }
        }

        return DeckValidationReport(
            mainDeckCount: mainCount,
            resourceDeckCount: resourceCount,
            tokenEXCount: tokenCount,
            distinctColors: distinctColors,
            overCopyLimitCodes: overLimit,
            misplacedCardCodes: misplaced,
            issues: issues
        )
    }
}

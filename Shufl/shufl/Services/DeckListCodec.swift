import Foundation

nonisolated struct ImportedDeckEntry: Hashable, Sendable {
    let card: Card
    let quantity: Int
    let section: DeckSection
}

nonisolated struct DeckImportResult: Hashable, Sendable {
    let entries: [ImportedDeckEntry]
    let unknownLines: [String]
    let suggestedName: String?

    var totalMainCount: Int {
        entries.filter { $0.section == .main }.reduce(0) { $0 + $1.quantity }
    }

    var totalResourceCount: Int {
        entries.filter { $0.section == .resource }.reduce(0) { $0 + $1.quantity }
    }
}

nonisolated enum DeckListCodec {
    // Supports "4 GD01-001", "4x GD01-001", "4xGD01-001", "4 GD01-001_p1", "4 GD01-001+"
    private static let qtyFirstRegex = try? NSRegularExpression(
        pattern: #"^\s*(\d{1,3})(?:\s*[xX×]\s*|\s+)([A-Za-z0-9]+-\d+)(?:_[A-Za-z0-9]+|-P|\+)?(?=\s|$|[(\[,])"#
    )
    private static let codeFirstRegex = try? NSRegularExpression(
        pattern: #"^\s*([A-Za-z0-9]+-\d+)(?:_[A-Za-z0-9]+|-P|\+)?(?:\s*[xX×]\s*|\s+)(\d{1,3})\b"#
    )
    private static let sectionHeaderRegex = try? NSRegularExpression(
        pattern: #"^(?:main(?:\s+deck)?|resource(?:\s+deck)?|tokens?(?:\s*(?:/|&)\s*ex)?|ex\s+cards?|units?|pilots?|commands?|bases?)(?:\s*[:\-])?(?:\s*(?:\(\d+\)|\d+))?$"#,
        options: [.caseInsensitive]
    )

    static func exportText(deckName: String, entries: [ResolvedDeckEntry]) -> String {
        var lines: [String] = []
        lines.append("// \(deckName)")

        for section in DeckSection.allCases {
            let sectionEntries = entries.filter { $0.section == section }
            guard !sectionEntries.isEmpty else { continue }

            // Consolidate alt-art variants by cardCode for clean community export
            var totals: [String: (card: Card, qty: Int)] = [:]
            for entry in sectionEntries {
                let current = totals[entry.card.code]?.qty ?? 0
                totals[entry.card.code] = (entry.card, current + entry.quantity)
            }

            let sorted = totals.values.sorted {
                if $0.card.primaryType.sortOrder != $1.card.primaryType.sortOrder {
                    return $0.card.primaryType.sortOrder < $1.card.primaryType.sortOrder
                }
                return ($0.card.level, $0.card.cost, $0.card.code) < ($1.card.level, $1.card.cost, $1.card.code)
            }

            let totalQty = sorted.reduce(0) { $0 + $1.qty }
            lines.append("")
            lines.append("// \(section.displayName) (\(totalQty))")
            for item in sorted {
                lines.append("\(item.qty) \(item.card.code) \(item.card.name)")
            }
        }

        return lines.joined(separator: "\n")
    }

    static func parse(_ rawText: String, cardLookup: (String) -> Card?) -> DeckImportResult {
        var totals: [String: (card: Card, section: DeckSection, qty: Int)] = [:]
        var unknownLines: [String] = []
        var suggestedName: String? = nil

        let lines = rawText.components(separatedBy: .newlines)
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            // Header / comment line
            if trimmed.hasPrefix("//") || trimmed.hasPrefix("#") {
                let header = trimmed
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/#"))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let nsHeader = header as NSString
                let isSectionHeader = sectionHeaderRegex?.firstMatch(
                    in: header,
                    range: NSRange(location: 0, length: nsHeader.length)
                ) != nil
                if !isSectionHeader && suggestedName == nil && !header.isEmpty {
                    suggestedName = header
                }
                continue
            }

            // Plain un-commented section/category headers (e.g., "Main Deck", "Units (24)", "Resource Deck:")
            let nsTrimmed = trimmed as NSString
            if sectionHeaderRegex?.firstMatch(
                in: trimmed,
                range: NSRange(location: 0, length: nsTrimmed.length)
            ) != nil {
                continue
            }

            var parsedCode: String?
            var parsedQty: Int?

            let nsLine = trimmed as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)

            if let match = qtyFirstRegex?.firstMatch(in: trimmed, range: fullRange),
               match.numberOfRanges == 3 {
                parsedQty = Int(nsLine.substring(with: match.range(at: 1)))
                parsedCode = nsLine.substring(with: match.range(at: 2)).uppercased()
            } else if let match = codeFirstRegex?.firstMatch(in: trimmed, range: fullRange),
                      match.numberOfRanges == 3 {
                parsedCode = nsLine.substring(with: match.range(at: 1)).uppercased()
                parsedQty = Int(nsLine.substring(with: match.range(at: 2)))
            }

            guard let code = parsedCode, let rawQty = parsedQty, rawQty > 0 else {
                unknownLines.append(trimmed)
                continue
            }
            let qty = min(rawQty, 99)

            guard let card = cardLookup(code) else {
                unknownLines.append(trimmed)
                continue
            }

            let section = card.section
            let key = "\(section.rawValue)|\(card.code)"
            let prev = totals[key]?.qty ?? 0
            totals[key] = (card, section, min(999, prev + qty))
        }

        let entries = totals.values
            .map { ImportedDeckEntry(card: $0.card, quantity: $0.qty, section: $0.section) }
            .sorted { ($0.section.rawValue, $0.card.code) < ($1.section.rawValue, $1.card.code) }

        return DeckImportResult(
            entries: entries,
            unknownLines: unknownLines,
            suggestedName: suggestedName
        )
    }
}

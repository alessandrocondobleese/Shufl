import Foundation
import Observation

// MARK: - Codable DTOs (nonisolated for Swift 6 Sendable / Codable safety)

nonisolated struct ApiHealthResponse: Codable, Sendable, Equatable {
    let status: String
    let version: String
    let neo4jConnected: Bool
    let cardsInGraph: Int?
    let llmProvider: String?
    let embeddingProvider: String?

    enum CodingKeys: String, CodingKey {
        case status
        case version
        case neo4jConnected = "neo4j_connected"
        case cardsInGraph = "cards_in_graph"
        case llmProvider = "llm_provider"
        case embeddingProvider = "embedding_provider"
    }
}

nonisolated struct ApiCardGraphResponse: Codable, Sendable {
    let card: ApiGraphCardDetail
    let links: [ApiGraphLinkEdge]
    let synergies: [ApiGraphSynergyEdge]
    let counters: [ApiGraphCounterEdge]
}

nonisolated struct ApiGraphCardDetail: Codable, Sendable {
    let code: String
    let name: String
    let color: String?
    let series: [String]
    let mechanics: [String]
    let producesStates: [String]
    let requiresStates: [String]
}

nonisolated struct ApiGraphLinkEdge: Codable, Sendable, Identifiable {
    let unitCode: String
    let unitName: String
    let pilotCode: String
    let pilotName: String
    let matchType: String
    let matchedValue: String
    let sameColor: Bool

    var id: String { "\(unitCode)|\(pilotCode)|\(matchedValue)" }
}

nonisolated struct ApiGraphSynergyEdge: Codable, Sendable, Identifiable {
    let sourceCode: String
    let sourceName: String
    let sourceColor: String?
    let targetCode: String
    let targetName: String
    let targetColor: String?
    let kind: String
    let via: String
    let score: Double
    let reason: String

    var id: String { "\(sourceCode)|\(targetCode)|\(kind)|\(via)" }

    func partnerCode(relativeTo cardCode: String) -> String {
        sourceCode == cardCode ? targetCode : sourceCode
    }

    func partnerName(relativeTo cardCode: String) -> String {
        sourceCode == cardCode ? targetName : sourceName
    }
}

nonisolated struct ApiGraphCounterEdge: Codable, Sendable, Identifiable {
    let sourceCode: String
    let sourceName: String
    let targetCode: String
    let targetName: String
    let kind: String
    let via: String
    let detail: String

    var id: String { "\(sourceCode)|\(targetCode)|\(kind)|\(via)" }
}

nonisolated struct ApiAskCitation: Codable, Sendable, Identifiable, Hashable {
    let code: String
    let name: String
    var id: String { code }
}

nonisolated struct ApiAskResponse: Codable, Sendable {
    let answer: String
    let language: String
    let intent: String
    let citations: [ApiAskCitation]
    let unverifiedCodes: [String]

    enum CodingKeys: String, CodingKey {
        case answer
        case language
        case intent
        case citations
        case unverifiedCodes = "unverified_codes"
    }
}

nonisolated struct ApiMatchedArchetype: Codable, Sendable {
    let slug: String
    let name: String
    let playstyle: String?
    let colors: [String]?
    let metaShare: Double?
    let score: Double?
    let confidence: Double?

    enum CodingKeys: String, CodingKey {
        case slug
        case name
        case playstyle
        case colors
        case metaShare
        case score
        case confidence
    }
}

nonisolated struct ApiDeckRecommendation: Codable, Sendable, Identifiable {
    let code: String
    let name: String
    let color: String?
    let level: Int
    let cost: Int
    let types: [String]
    let currentCopies: Int
    let v1SynergyScore: Double
    let v2CooccurrenceScore: Double
    let v2ArchetypeScore: Double
    let archetypeSlot: String?
    let suggestedCopies: Int?
    let reasons: [String]
    let totalScore: Double

    var id: String { code }

    enum CodingKeys: String, CodingKey {
        case code
        case name
        case color
        case level
        case cost
        case types
        case currentCopies = "current_copies"
        case v1SynergyScore = "v1_synergy_score"
        case v2CooccurrenceScore = "v2_cooccurrence_score"
        case v2ArchetypeScore = "v2_archetype_score"
        case archetypeSlot = "archetype_slot"
        case suggestedCopies = "suggested_copies"
        case reasons
        case totalScore = "total_score"
    }
}

nonisolated struct ApiDeckRecommendResponse: Codable, Sendable {
    let formatCode: String
    let deckColors: [String]
    let matchedArchetype: ApiMatchedArchetype?
    let recommendations: [ApiDeckRecommendation]

    enum CodingKeys: String, CodingKey {
        case formatCode = "format_code"
        case deckColors = "deck_colors"
        case matchedArchetype = "matched_archetype"
        case recommendations
    }
}

nonisolated struct ApiDeckImportResponse: Codable, Sendable {
    let deckID: String
    let versionID: String
    let signature: String
    let name: String
    let isLegal: Bool
    let linkPairCount: Int
    let matchedArchetype: ApiMatchedArchetype?

    enum CodingKeys: String, CodingKey {
        case deckID = "deck_id"
        case versionID = "version_id"
        case signature
        case name
        case isLegal = "is_legal"
        case linkPairCount = "link_pair_count"
        case matchedArchetype = "matched_archetype"
    }
}

nonisolated struct ApiTelemetryResponse: Codable, Sendable {
    let playerID: String
    let sessionsSaved: Int
    let matchesSaved: Int
    let rulesDisputeExcluded: Int

    enum CodingKeys: String, CodingKey {
        case playerID = "player_id"
        case sessionsSaved = "sessions_saved"
        case matchesSaved = "matches_saved"
        case rulesDisputeExcluded = "rules_dispute_excluded_from_meta"
    }
}

// MARK: - Internal Request Payloads

private nonisolated struct ApiAskPayload: Encodable, Sendable {
    let question: String
    let deck_colors: [String]?
    let top_k: Int
}

private nonisolated struct ApiDeckEntryPayload: Encodable, Sendable {
    let code: String
    let quantity: Int
    let section: String?
}

private nonisolated struct ApiDeckRecommendPayload: Encodable, Sendable {
    let cards: [ApiDeckEntryPayload]
    let format_code: String
    let limit: Int
}

private nonisolated struct ApiDeckImportPayload: Encodable, Sendable {
    let name: String
    let deck_id: String
    let player_id: String
    let format_code: String
    let visibility: String
    let source: String
    let share_for_meta: Bool
    let version_number: Int
    let cards: [ApiDeckEntryPayload]
}

private nonisolated struct ApiSessionPayload: Encodable, Sendable {
    let session_id: String
    let name: String
    let context: String
    let location: String
    let date: String
}

private nonisolated struct ApiMatchPayload: Encodable, Sendable {
    let match_id: String
    let session_id: String?
    let outcome: String
    let turn_order: String
    let opponent_colors: [String]
    let opponent_archetype: String
    let did_mulligan: Bool
    let context: String
    let key_card_code: String?
    let turn_count: Int?
    let deciding_factor: String?
    let is_rules_dispute: Bool
    let rules_dispute_reason: String
    let played_at: String
}

private nonisolated struct ApiTelemetryPayload: Encodable, Sendable {
    let player_id: String
    let share_for_meta: Bool
    let sessions: [ApiSessionPayload]
    let matches: [ApiMatchPayload]
}

// MARK: - Client Errors & Connection State

enum ShuflApiConnectionState: Equatable {
    case disabled
    case unknown
    case checking
    case connected(cardsInGraph: Int, llmProvider: String)
    case offline(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

enum ShuflApiError: LocalizedError {
    case disabled
    case invalidURL
    case httpStatus(Int, String)
    case unreachable(String)

    var errorDescription: String? {
        switch self {
        case .disabled:
            return String(localized: "ShuflApi online features are turned off in Server Settings.")
        case .invalidURL:
            return String(localized: "Invalid ShuflApi server URL.")
        case .httpStatus(let code, let detail):
            return String(localized: "Server returned HTTP \(code): \(detail)")
        case .unreachable(let reason):
            return String(localized: "Could not reach ShuflApi: \(reason)")
        }
    }
}

// MARK: - Observable Client (Offline-First, Optional Online Enrichment)

enum ShuflApiEnvironmentPreset: String, CaseIterable, Identifiable {
    case localSimulator
    case productionRender

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .localSimulator: String(localized: "Local Simulator")
        case .productionRender: String(localized: "Production (Render)")
        }
    }
}

@Observable
final class ShuflApiClient {
    private enum Keys {
        static let isEnabled = "shufl.api.isEnabled"
        static let baseURL = "shufl.api.baseURL"
        static let productionURL = "shufl.api.productionURL"
        static let environmentPreset = "shufl.api.environmentPreset"
        static let shareForMeta = "shufl.api.shareForMeta"
        static let playerID = "shufl.api.playerID"
        static let formatCode = "shufl.api.formatCode"
    }

    static let defaultBaseURL = "http://127.0.0.1:8000"
    static let defaultProductionURL = "https://shufl-api.onrender.com"

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Keys.isEnabled)
            if !isEnabled {
                connectionState = .disabled
            }
        }
    }

    var environmentPreset: ShuflApiEnvironmentPreset {
        didSet {
            UserDefaults.standard.set(environmentPreset.rawValue, forKey: Keys.environmentPreset)
            switch environmentPreset {
            case .localSimulator:
                baseURLString = Self.defaultBaseURL
            case .productionRender:
                baseURLString = productionURLString
            }
        }
    }

    var productionURLString: String {
        didSet {
            UserDefaults.standard.set(productionURLString, forKey: Keys.productionURL)
            if environmentPreset == .productionRender {
                baseURLString = productionURLString
            }
        }
    }

    var baseURLString: String {
        didSet {
            UserDefaults.standard.set(baseURLString, forKey: Keys.baseURL)
            cardGraphCache.removeAll()
        }
    }

    var shareForMeta: Bool {
        didSet { UserDefaults.standard.set(shareForMeta, forKey: Keys.shareForMeta) }
    }

    var formatCode: String {
        didSet { UserDefaults.standard.set(formatCode, forKey: Keys.formatCode) }
    }

    let playerID: String
    private(set) var connectionState: ShuflApiConnectionState = .unknown

    private var cardGraphCache: [String: ApiCardGraphResponse] = [:]

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Keys.isEnabled) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = defaults.bool(forKey: Keys.isEnabled)
        }
        let savedProd = defaults.string(forKey: Keys.productionURL) ?? Self.defaultProductionURL
        self.productionURLString = savedProd
        #if targetEnvironment(simulator)
        let defaultPreset: ShuflApiEnvironmentPreset = .localSimulator
        #else
        let defaultPreset: ShuflApiEnvironmentPreset = .productionRender
        #endif
        let savedPreset = defaults.string(forKey: Keys.environmentPreset)
            .flatMap(ShuflApiEnvironmentPreset.init(rawValue:)) ?? defaultPreset
        self.environmentPreset = savedPreset
        self.baseURLString = defaults.string(forKey: Keys.baseURL)
            ?? (savedPreset == .productionRender ? savedProd : Self.defaultBaseURL)
        self.shareForMeta = defaults.bool(forKey: Keys.shareForMeta)
        self.formatCode = defaults.string(forKey: Keys.formatCode) ?? "STANDARD"

        if let savedPlayer = defaults.string(forKey: Keys.playerID), !savedPlayer.isEmpty {
            self.playerID = savedPlayer
        } else {
            let created = UUID().uuidString.lowercased()
            defaults.set(created, forKey: Keys.playerID)
            self.playerID = created
        }

        if !self.isEnabled {
            self.connectionState = .disabled
        }
    }

    var normalizedBaseURLString: String {
        var cleaned = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty && !cleaned.contains("://") {
            cleaned = "https://\(cleaned)"
        }
        for suffix in ["/health", "/docs", "/openapi.json"] {
            if cleaned.lowercased().hasSuffix(suffix) {
                cleaned = String(cleaned.dropLast(suffix.count))
            }
        }
        return cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func endpointURL(_ path: String) throws -> URL {
        let base = normalizedBaseURLString
        guard !base.isEmpty,
              let url = URL(string: "\(base)\(path)"),
              let scheme = url.scheme,
              scheme == "http" || scheme == "https",
              url.host != nil else {
            throw ShuflApiError.invalidURL
        }
        return url
    }

    private func performRequest<T: Decodable>(
        path: String,
        method: String = "GET",
        body: Data? = nil,
        timeout: TimeInterval = 30
    ) async throws -> T {
        guard isEnabled else { throw ShuflApiError.disabled }
        let url = try endpointURL(path)
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw ShuflApiError.unreachable("\(url.host ?? baseURLString): \(error.localizedDescription)")
        }

        guard let http = response as? HTTPURLResponse else {
            throw ShuflApiError.unreachable("Invalid HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: data.prefix(220), encoding: .utf8) ?? ""
            throw ShuflApiError.httpStatus(http.statusCode, detail)
        }

        return try JSONDecoder().decode(T.self, from: data)
    }

    func checkHealth() async {
        guard isEnabled else {
            connectionState = .disabled
            return
        }
        connectionState = .checking
        do {
            let health: ApiHealthResponse = try await performRequest(path: "/health", timeout: 25)
            if health.neo4jConnected {
                connectionState = .connected(
                    cardsInGraph: health.cardsInGraph ?? 0,
                    llmProvider: health.llmProvider ?? "llm"
                )
            } else {
                connectionState = .offline(String(localized: "Neo4j database disconnected"))
            }
        } catch {
            connectionState = .offline(error.localizedDescription)
        }
    }

    func fetchCardGraph(code: String) async throws -> ApiCardGraphResponse {
        let key = code.uppercased()
        if let cached = cardGraphCache[key] {
            return cached
        }
        let encodedCode = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key
        let result: ApiCardGraphResponse = try await performRequest(
            path: "/cards/\(encodedCode)/graph",
            timeout: 20
        )
        cardGraphCache[key] = result
        return result
    }

    func askGraphRAG(question: String, deckColors: [String]? = nil) async throws -> ApiAskResponse {
        let payload = ApiAskPayload(
            question: question,
            deck_colors: deckColors?.isEmpty == true ? nil : deckColors,
            top_k: 10
        )
        let data = try JSONEncoder().encode(payload)
        return try await performRequest(path: "/ask", method: "POST", body: data, timeout: 45)
    }

    func fetchDeckRecommendations(deck: Deck, catalog: CardCatalog) async throws -> ApiDeckRecommendResponse {
        let consolidated = consolidatedMainEntries(for: deck, catalog: catalog)
        guard !consolidated.isEmpty else {
            return ApiDeckRecommendResponse(
                formatCode: formatCode,
                deckColors: [],
                matchedArchetype: nil,
                recommendations: []
            )
        }
        let payload = ApiDeckRecommendPayload(
            cards: consolidated,
            format_code: formatCode,
            limit: 15
        )
        let data = try JSONEncoder().encode(payload)
        return try await performRequest(
            path: "/v2/decks/recommend",
            method: "POST",
            body: data,
            timeout: 30
        )
    }

    func syncDeckToMeta(
        deck: Deck,
        catalog: CardCatalog,
        visibility: String = "private",
        shareForMeta: Bool? = nil
    ) async throws -> ApiDeckImportResponse {
        let entries = consolidatedAllEntries(for: deck, catalog: catalog)
        guard !entries.isEmpty else {
            throw ShuflApiError.unreachable(String(localized: "Add at least one card before syncing."))
        }
        let payload = ApiDeckImportPayload(
            name: deck.name,
            deck_id: deck.id.uuidString.lowercased(),
            player_id: playerID,
            format_code: formatCode,
            visibility: visibility,
            source: "user",
            share_for_meta: shareForMeta ?? self.shareForMeta,
            version_number: deck.currentVersionNumber,
            cards: entries
        )
        let data = try JSONEncoder().encode(payload)
        return try await performRequest(
            path: "/v2/decks/import",
            method: "POST",
            body: data,
            timeout: 30
        )
    }

    func uploadMatchTelemetry(
        sessions: [MatchSession],
        matches: [MatchRecord],
        shareForMeta: Bool? = nil
    ) async throws -> ApiTelemetryResponse {
        let iso = ISO8601DateFormatter()
        let sessionPayloads = sessions.map { s in
            ApiSessionPayload(
                session_id: s.id.uuidString.lowercased(),
                name: s.name,
                context: s.context.rawValue,
                location: s.location,
                date: iso.string(from: s.date)
            )
        }
        let matchPayloads = matches.map { m in
            ApiMatchPayload(
                match_id: m.id.uuidString.lowercased(),
                session_id: m.session?.id.uuidString.lowercased(),
                outcome: m.outcome.rawValue,
                turn_order: m.turnOrder.rawValue,
                opponent_colors: m.opponentColors.map(\.rawValue),
                opponent_archetype: m.opponentArchetype,
                did_mulligan: m.didMulligan,
                context: m.context.rawValue,
                key_card_code: m.keyCardCode,
                turn_count: m.turnCount,
                deciding_factor: m.decidingFactor?.rawValue,
                is_rules_dispute: m.isRulesDispute,
                rules_dispute_reason: m.rulesDisputeReason,
                played_at: iso.string(from: m.playedAt)
            )
        }
        let payload = ApiTelemetryPayload(
            player_id: playerID,
            share_for_meta: shareForMeta ?? self.shareForMeta,
            sessions: sessionPayloads,
            matches: matchPayloads
        )
        let data = try JSONEncoder().encode(payload)
        return try await performRequest(
            path: "/v2/telemetry/matches",
            method: "POST",
            body: data,
            timeout: 15
        )
    }

    private func consolidatedMainEntries(for deck: Deck, catalog: CardCatalog) -> [ApiDeckEntryPayload] {
        var counts: [String: Int] = [:]
        for entry in deck.entries(in: .main) where entry.quantity > 0 {
            if catalog.card(for: entry.cardCode) != nil {
                counts[entry.cardCode, default: 0] += entry.quantity
            }
        }
        return counts.keys.sorted().map {
            ApiDeckEntryPayload(code: $0, quantity: counts[$0] ?? 1, section: "main")
        }
    }

    private func consolidatedAllEntries(for deck: Deck, catalog: CardCatalog) -> [ApiDeckEntryPayload] {
        var out = consolidatedMainEntries(for: deck, catalog: catalog)
        var resCounts: [String: Int] = [:]
        for entry in deck.entries(in: .resource) where entry.quantity > 0 {
            if catalog.card(for: entry.cardCode) != nil {
                resCounts[entry.cardCode, default: 0] += entry.quantity
            }
        }
        out.append(contentsOf: resCounts.keys.sorted().map {
            ApiDeckEntryPayload(code: $0, quantity: resCounts[$0] ?? 1, section: "resource")
        })
        return out
    }
}

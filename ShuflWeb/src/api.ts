export interface HealthResponse {
  status: string;
  version: string;
  neo4j_connected: boolean;
  cards_in_graph?: number;
  llm_provider?: string;
  embedding_provider?: string;
}

export interface AskCitation {
  code: string;
  name: string;
}

export interface AskResponse {
  answer: string;
  language: string;
  intent: string;
  citations: AskCitation[];
  unverified_codes: string[];
  context_counts: Record<string, number>;
}

export interface CardGraphResponse {
  card: {
    code: string;
    name: string;
    color: string | null;
    level: number;
    cost: number;
    ap: number;
    hp: number;
    types: string[];
    hasBurst: boolean;
    pilotName: string | null;
    rawText: string;
    series: string[];
    traits: string[];
    zones: string[];
    keywords: Array<{ name: string; value: number | null }>;
    variants: Array<{ id: string; rarity: string; imageURL?: string | null; label?: string | null }>;
    mechanics: string[];
    producesStates: string[];
    requiresStates: string[];
  };
  links: Array<{
    unitCode: string;
    unitName: string;
    pilotCode: string;
    pilotName: string;
    matchType: string;
    matchedValue: string;
    sameColor: boolean;
  }>;
  synergies: Array<{
    sourceCode: string;
    sourceName: string;
    sourceColor: string | null;
    targetCode: string;
    targetName: string;
    targetColor: string | null;
    kind: string;
    via: string;
    score: number;
    reason: string;
  }>;
  counters: Array<{
    sourceCode: string;
    sourceName: string;
    targetCode: string;
    targetName: string;
    kind: string;
    via: string;
    detail: string;
  }>;
}

export interface DeckImportResponse {
  deck_id: string;
  version_id: string;
  signature: string;
  name: string;
  format_code: string;
  is_legal: boolean;
  validation_errors: string[];
  metrics: {
    main_count: number;
    resource_count: number;
    colors: string[];
    avg_cost: number;
    avg_level: number;
    unit_count: number;
    pilot_count: number;
    command_count: number;
    base_count: number;
    burst_count: number;
  };
  unknown_lines: string[];
  link_pair_count: number;
  matched_archetype: {
    slug: string;
    name: string;
    playstyle?: string;
    confidence?: number;
  } | null;
}

export interface DeckRecommendResponse {
  format_code: string;
  deck_colors: string[];
  matched_archetype: {
    slug: string;
    name: string;
    playstyle?: string;
    metaShare?: number;
  } | null;
  recommendations: Array<{
    code: string;
    name: string;
    color: string | null;
    level: number;
    cost: number;
    types: string[];
    current_copies: number;
    v1_synergy_score: number;
    v2_cooccurrence_score: number;
    v2_archetype_score: number;
    archetype_slot: string | null;
    suggested_copies: number | null;
    reasons: string[];
    total_score: number;
  }>;
}

export interface ArchetypesResponse {
  format_code: string;
  count: number;
  archetypes: Array<{
    slug: string;
    name: string;
    colors: string[];
    playstyle: string;
    coreTraits: string[];
    bossCardCodes: string[];
    deckListCount: number;
    metaShare: number;
    slotCounts: { core: number; staple: number; flex: number; tech: number };
    telemetry: {
      matches: number;
      winRate: number | null;
      goingFirstWinRate: number | null;
      goingSecondWinRate: number | null;
    };
  }>;
}

async function apiFetch<T>(baseUrl: string, path: string, init?: RequestInit): Promise<T> {
  const cleanBase = baseUrl.replace(/\/+$/, "");
  const res = await fetch(`${cleanBase}${path}`, {
    ...init,
    headers: {
      "Content-Type": "application/json",
      ...(init?.headers ?? {}),
    },
  });
  if (!res.ok) {
    const text = await res.text();
    throw new Error(`HTTP ${res.status}: ${text.slice(0, 260)}`);
  }
  return (await res.json()) as T;
}

export const shuflApi = {
  health: (baseUrl: string) => apiFetch<HealthResponse>(baseUrl, "/health"),
  cardGraph: (baseUrl: string, code: string) =>
    apiFetch<CardGraphResponse>(baseUrl, `/cards/${encodeURIComponent(code.trim().toUpperCase())}/graph`),
  ask: (baseUrl: string, question: string, deckColors: string[]) =>
    apiFetch<AskResponse>(baseUrl, "/ask", {
      method: "POST",
      body: JSON.stringify({
        question,
        deck_colors: deckColors.length ? deckColors : null,
        top_k: 10,
      }),
    }),
  importDeckText: (baseUrl: string, rawText: string, formatCode = "STANDARD") =>
    apiFetch<DeckImportResponse>(baseUrl, "/v2/decks/import", {
      method: "POST",
      body: JSON.stringify({
        raw_text: rawText,
        format_code: formatCode,
        visibility: "private",
        share_for_meta: false,
      }),
    }),
  recommendDeck: (baseUrl: string, cards: Array<{ code: string; quantity: number }>, formatCode = "STANDARD") =>
    apiFetch<DeckRecommendResponse>(baseUrl, "/v2/decks/recommend", {
      method: "POST",
      body: JSON.stringify({ cards, format_code: formatCode, limit: 15 }),
    }),
  metaArchetypes: (baseUrl: string, formatCode = "STANDARD") =>
    apiFetch<ArchetypesResponse>(
      baseUrl,
      `/v2/meta/archetypes?format_code=${encodeURIComponent(formatCode)}`
    ),
};

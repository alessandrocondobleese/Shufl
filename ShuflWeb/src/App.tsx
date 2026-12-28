import React, { useEffect, useState } from "react";
import {
  shuflApi,
  type ArchetypesResponse,
  type AskResponse,
  type CardGraphResponse,
  type DeckImportResponse,
  type DeckRecommendResponse,
  type HealthResponse,
} from "./api";
import { CardGraphCanvas } from "./components/CardGraphCanvas";

type TabId = "ask" | "explorer" | "deck" | "meta";

const COLORS = ["Blue", "Green", "White", "Red", "Purple"];
const FEATURED_CARDS = ["EB01-002", "EB01-004", "EB01-045", "EB01-024", "EB01-001", "GD04-045"];

const SAMPLE_DECK = `// Blue G Generation Control
4 EB01-001 Gundam Astray Red Frame Custom (EX)
4 EB01-002 Hi-Nu Gundam (EX)
4 EB01-004 Gundam Barbatos Lupus Rex (EX)
4 EB01-008 Gundam Delta Kai
4 EB01-009 Gundam Full Armor (Thunderbolt) (EX)
4 EB01-011 Beginning Gundam
4 EB01-019 Gundam Pixy
4 EB01-061 Ellis Claude
4 EB01-062 Jona Basta
4 EB01-063 Io Fleming
4 EB01-076 Gerbera Straight
4 EB01-085 Kudelia Aina Bernstein & Isaribi
2 EB01-086 Kycilia Zabi & Gwazine`;

function resolveDefaultApiBaseUrl(): string {
  const raw = (import.meta.env.VITE_API_BASE_URL as string | undefined)?.trim();
  if (!raw) return "http://127.0.0.1:8000";
  if (raw.startsWith("http://") || raw.startsWith("https://")) {
    return raw.replace(/\/+$/, "");
  }
  return `https://${raw.replace(/\/+$/, "")}`;
}

export const App: React.FC = () => {
  const [baseUrl, setBaseUrl] = useState(resolveDefaultApiBaseUrl);
  const [health, setHealth] = useState<HealthResponse | null>(null);
  const [healthError, setHealthError] = useState<string | null>(null);
  const [activeTab, setActiveTab] = useState<TabId>("ask");

  // GraphRAG /ask state
  const [question, setQuestion] = useState(
    "¿Qué cartas hacen buena sinergia con Hi-Nu Gundam (EX) [EB01-002] en Azul y qué Pilots hacen Link con él?"
  );
  const [selectedColors, setSelectedColors] = useState<string[]>(["Blue"]);
  const [askLoading, setAskLoading] = useState(false);
  const [askResult, setAskResult] = useState<AskResponse | null>(null);
  const [askError, setAskError] = useState<string | null>(null);

  // Card Explorer state
  const [cardQuery, setCardQuery] = useState("EB01-002");
  const [cardLoading, setCardLoading] = useState(false);
  const [cardGraph, setCardGraph] = useState<CardGraphResponse | null>(null);
  const [cardError, setCardError] = useState<string | null>(null);

  // Deck Analyzer & Hybrid Recommender state
  const [deckText, setDeckText] = useState(SAMPLE_DECK);
  const [deckLoading, setDeckLoading] = useState(false);
  const [deckImport, setDeckImport] = useState<DeckImportResponse | null>(null);
  const [deckRecommend, setDeckRecommend] = useState<DeckRecommendResponse | null>(null);
  const [deckError, setDeckError] = useState<string | null>(null);

  // Meta Explorer state
  const [metaFormat, setMetaFormat] = useState("STANDARD");
  const [metaData, setMetaData] = useState<ArchetypesResponse | null>(null);
  const [metaLoading, setMetaLoading] = useState(false);

  const checkHealth = async (url = baseUrl) => {
    setHealthError(null);
    try {
      const h = await shuflApi.health(url);
      setHealth(h);
    } catch (err) {
      setHealth(null);
      setHealthError(err instanceof Error ? err.message : String(err));
    }
  };

  const loadCardGraph = async (code: string) => {
    setCardQuery(code);
    setCardLoading(true);
    setCardError(null);
    try {
      const res = await shuflApi.cardGraph(baseUrl, code);
      setCardGraph(res);
    } catch (err) {
      setCardError(err instanceof Error ? err.message : String(err));
    } finally {
      setCardLoading(false);
    }
  };

  const openCardInExplorer = (code: string) => {
    setActiveTab("explorer");
    void loadCardGraph(code);
  };

  const handleAsk = async (e: React.FormEvent) => {
    e.preventDefault();
    if (question.trim().length < 3) return;
    setAskLoading(true);
    setAskError(null);
    try {
      const res = await shuflApi.ask(baseUrl, question.trim(), selectedColors);
      setAskResult(res);
    } catch (err) {
      setAskError(err instanceof Error ? err.message : String(err));
    } finally {
      setAskLoading(false);
    }
  };

  const handleAnalyzeDeck = async () => {
    setDeckLoading(true);
    setDeckError(null);
    try {
      const imp = await shuflApi.importDeckText(baseUrl, deckText, metaFormat);
      setDeckImport(imp);
      // Extract card quantities from text for recommender
      const cards: Array<{ code: string; quantity: number }> = [];
      for (const line of deckText.split(/\r?\n/)) {
        const m = line.trim().match(/^(\d+)\s*[xX]?\s+([A-Za-z0-9]+-\d+)/);
        if (m) cards.push({ quantity: Number(m[1]), code: m[2].toUpperCase() });
      }
      if (cards.length > 0) {
        const rec = await shuflApi.recommendDeck(baseUrl, cards, metaFormat);
        setDeckRecommend(rec);
      }
    } catch (err) {
      setDeckError(err instanceof Error ? err.message : String(err));
    } finally {
      setDeckLoading(false);
    }
  };

  const loadMeta = async (fmt = metaFormat) => {
    setMetaLoading(true);
    try {
      setMetaData(await shuflApi.metaArchetypes(baseUrl, fmt));
    } catch {
      setMetaData(null);
    } finally {
      setMetaLoading(false);
    }
  };

  useEffect(() => {
    void checkHealth();
    void loadCardGraph("EB01-002");
    void loadMeta();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const toggleColor = (col: string) => {
    setSelectedColors((prev) =>
      prev.includes(col) ? prev.filter((c) => c !== col) : prev.length < 2 ? [...prev, col] : [prev[1], col]
    );
  };

  return (
    <div className="shell">
      <header className="topbar">
        <div className="brand">
          <span className="logo-dot" />
          <div>
            <h1>ShuflWeb</h1>
            <p>Gundam TCG Knowledge Graph · Neo4j + GraphRAG</p>
          </div>
        </div>

        <div className="server-bar">
          <input
            value={baseUrl}
            onChange={(e) => setBaseUrl(e.target.value)}
            aria-label="ShuflApi URL"
          />
          <button type="button" className="btn-secondary" onClick={() => void checkHealth()}>
            Conectar
          </button>
          {health?.neo4j_connected ? (
            <span className="pill ok">
              Online · {health.cards_in_graph} cartas ({health.llm_provider})
            </span>
          ) : (
            <span className="pill err">{healthError ? "Offline" : "Verificando..."}</span>
          )}
        </div>
      </header>

      <nav className="tabs">
        <button className={activeTab === "ask" ? "active" : ""} onClick={() => setActiveTab("ask")}>
          Graph AI (/ask)
        </button>
        <button className={activeTab === "explorer" ? "active" : ""} onClick={() => setActiveTab("explorer")}>
          Explorador de Grafo
        </button>
        <button className={activeTab === "deck" ? "active" : ""} onClick={() => setActiveTab("deck")}>
          Analizador y Recomendador v1+v2
        </button>
        <button
          className={activeTab === "meta" ? "active" : ""}
          onClick={() => {
            setActiveTab("meta");
            void loadMeta();
          }}
        >
          Meta y Arquetipos (GDS)
        </button>
      </nav>

      <main className="content">
        {activeTab === "ask" && (
          <section className="panel">
            <h2>Estratega GraphRAG</h2>
            <p className="muted">
              Consulta sinergias, Links CR 3-2-6-4, counters o mejoras de mazo respaldadas por Neo4j con citas verificables.
            </p>
            <form onSubmit={handleAsk} className="stack">
              <textarea
                rows={3}
                value={question}
                onChange={(e) => setQuestion(e.target.value)}
                placeholder="Pregunta sobre cartas, combos o counters..."
              />
              <div className="row wrap">
                <span className="muted small">Filtro de colores (máx. 2):</span>
                {COLORS.map((col) => (
                  <button
                    key={col}
                    type="button"
                    className={`chip ${selectedColors.includes(col) ? "chip-active" : ""}`}
                    onClick={() => toggleColor(col)}
                  >
                    {col}
                  </button>
                ))}
                <button type="submit" className="btn-primary ml-auto" disabled={askLoading}>
                  {askLoading ? "Consultando Neo4j + LLM..." : "Preguntar al Grafo"}
                </button>
              </div>
            </form>

            {askError && <div className="alert err">{askError}</div>}

            {askResult && (
              <div className="card-box stack">
                <div className="row space-between">
                  <span className="pill ok">Respuesta verificada · {askResult.intent}</span>
                  <span className="muted small">
                    Citas: {askResult.citations.length} · No verificadas: {askResult.unverified_codes.length}
                  </span>
                </div>
                <pre className="answer-text">{askResult.answer}</pre>
                {askResult.citations.length > 0 && (
                  <div>
                    <p className="muted small">Cartas citadas (clic para explorar en el grafo):</p>
                    <div className="row wrap">
                      {askResult.citations.map((c) => (
                        <button
                          key={c.code}
                          type="button"
                          className="chip chip-cite"
                          onClick={() => openCardInExplorer(c.code)}
                        >
                          [{c.code}] {c.name}
                        </button>
                      ))}
                    </div>
                  </div>
                )}
              </div>
            )}
          </section>
        )}

        {activeTab === "explorer" && (
          <section className="panel stack">
            <div className="row wrap">
              <input
                value={cardQuery}
                onChange={(e) => setCardQuery(e.target.value)}
                placeholder="Código de carta (ej. EB01-002)"
                onKeyDown={(e) => e.key === "Enter" && void loadCardGraph(cardQuery)}
              />
              <button type="button" className="btn-primary" onClick={() => void loadCardGraph(cardQuery)}>
                {cardLoading ? "Cargando..." : "Explorar"}
              </button>
              <div className="row wrap">
                {FEATURED_CARDS.map((code) => (
                  <button key={code} type="button" className="chip" onClick={() => void loadCardGraph(code)}>
                    {code}
                  </button>
                ))}
              </div>
            </div>

            {cardError && <div className="alert err">{cardError}</div>}

            {cardGraph && (
              <div className="explorer-grid">
                <div className="card-box stack">
                  {cardGraph.card.variants[0]?.imageURL && (
                    <img
                      src={cardGraph.card.variants[0].imageURL}
                      alt={cardGraph.card.name}
                      className="card-art"
                    />
                  )}
                  <h3>
                    [{cardGraph.card.code}] {cardGraph.card.name}
                  </h3>
                  <p className="muted small">
                    {cardGraph.card.color ?? "Colorless"} · {cardGraph.card.types.join(" / ")} · Lv.
                    {cardGraph.card.level} · Costo {cardGraph.card.cost} · AP {cardGraph.card.ap} / HP{" "}
                    {cardGraph.card.hp}
                  </p>
                  {cardGraph.card.series.length > 0 && (
                    <p className="small">
                      <strong>Serie:</strong> {cardGraph.card.series.join(" · ")}
                    </p>
                  )}
                  {cardGraph.card.mechanics.length > 0 && (
                    <div className="row wrap">
                      {cardGraph.card.mechanics.map((m) => (
                        <span key={m} className="tag">
                          {m}
                        </span>
                      ))}
                    </div>
                  )}
                </div>

                <div className="stack">
                  <CardGraphCanvas data={cardGraph} onSelectCard={(code) => void loadCardGraph(code)} />

                  <div className="card-box stack">
                    <h4>Sinergias principales ({cardGraph.synergies.length})</h4>
                    <div className="row wrap">
                      {cardGraph.synergies.slice(0, 12).map((s) => {
                        const partnerCode =
                          s.sourceCode === cardGraph.card.code ? s.targetCode : s.sourceCode;
                        const partnerName =
                          s.sourceCode === cardGraph.card.code ? s.targetName : s.sourceName;
                        return (
                          <button
                            key={`${s.sourceCode}-${s.targetCode}-${s.via}`}
                            type="button"
                            className="chip"
                            onClick={() => void loadCardGraph(partnerCode)}
                          >
                            [{partnerCode}] {partnerName} · {s.via}
                          </button>
                        );
                      })}
                    </div>
                  </div>
                </div>
              </div>
            )}
          </section>
        )}

        {activeTab === "deck" && (
          <section className="panel stack">
            <h2>Analizador de Mazo y Recomendador Híbrido v1 + v2</h2>
            <textarea rows={10} value={deckText} onChange={(e) => setDeckText(e.target.value)} />
            <div className="row">
              <button type="button" className="btn-primary" onClick={() => void handleAnalyzeDeck()} disabled={deckLoading}>
                {deckLoading ? "Analizando..." : "Validar y Recomendar"}
              </button>
            </div>
            {deckError && <div className="alert err">{deckError}</div>}

            {deckImport && (
              <div className="card-box stack">
                <div className="row space-between">
                  <strong>{deckImport.name}</strong>
                  <span className={`pill ${deckImport.is_legal ? "ok" : "err"}`}>
                    {deckImport.is_legal ? "Legal Torneo (50)" : `No legal (${deckImport.metrics.main_count}/50)`}
                  </span>
                </div>
                <p className="muted small">
                  Colores: {deckImport.metrics.colors.join(" / ") || "None"} · Links activos CR 3-2-6-4:{" "}
                  {deckImport.link_pair_count} · Avg Lv.{deckImport.metrics.avg_level} · Avg Costo{" "}
                  {deckImport.metrics.avg_cost}
                </p>
                {deckImport.validation_errors.length > 0 && (
                  <ul className="small err-text">
                    {deckImport.validation_errors.map((e) => (
                      <li key={e}>{e}</li>
                    ))}
                  </ul>
                )}
              </div>
            )}

            {deckRecommend && (
              <div className="card-box stack">
                <h4>Top Recomendaciones Híbridas (Sinergia v1 + Co-ocurrencia PMI v2 + Arquetipo)</h4>
                <div className="rec-list">
                  {deckRecommend.recommendations.map((rec) => (
                    <div key={rec.code} className="rec-item">
                      <div>
                        <button
                          type="button"
                          className="link-btn"
                          onClick={() => openCardInExplorer(rec.code)}
                        >
                          [{rec.code}] {rec.name}
                        </button>
                        <p className="muted small">
                          {rec.color ?? "Colorless"} · Lv.{rec.level} · Costo {rec.cost} · Score{" "}
                          {Math.round(rec.total_score * 100)}
                        </p>
                        {rec.reasons.map((r) => (
                          <p key={r} className="small muted">
                            • {r}
                          </p>
                        ))}
                      </div>
                      {rec.archetype_slot && <span className="tag">{rec.archetype_slot.toUpperCase()}</span>}
                    </div>
                  ))}
                </div>
              </div>
            )}
          </section>
        )}

        {activeTab === "meta" && (
          <section className="panel stack">
            <div className="row">
              <input value={metaFormat} onChange={(e) => setMetaFormat(e.target.value)} />
              <button type="button" className="btn-primary" onClick={() => void loadMeta()}>
                {metaLoading ? "Cargando..." : "Cargar Meta"}
              </button>
            </div>
            {!metaData || metaData.archetypes.length === 0 ? (
              <div className="card-box muted">
                Aún no hay arquetipos calculados para el formato <strong>{metaFormat}</strong>. Importa
                torneos o mazos públicos en <code>/v2/tournaments/import</code> y ejecuta{" "}
                <code>shufl-pipeline recompute-meta</code>.
              </div>
            ) : (
              <div className="rec-list">
                {metaData.archetypes.map((a) => (
                  <div key={a.slug} className="rec-item">
                    <div>
                      <strong>{a.name}</strong>
                      <p className="muted small">
                        {a.colors.join(" / ")} · {a.playstyle} · Meta Share{" "}
                        {Math.round(a.metaShare * 100)}% ({a.deckListCount} listas)
                      </p>
                      <p className="small muted">
                        Core: {a.slotCounts.core} · Staple: {a.slotCounts.staple} · Flex:{" "}
                        {a.slotCounts.flex} · Tech: {a.slotCounts.tech}
                      </p>
                    </div>
                    {a.telemetry.winRate !== null && (
                      <span className="pill ok">
                        WR {Math.round(a.telemetry.winRate * 100)}% ({a.telemetry.matches} partidas)
                      </span>
                    )}
                  </div>
                ))}
              </div>
            )}
          </section>
        )}
      </main>
    </div>
  );
};

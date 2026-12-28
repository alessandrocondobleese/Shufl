"""
Archetype discovery using Neo4j GDS (`gds.nodeSimilarity` + `gds.leiden`) with an automatic
pure-Python weighted-Jaccard + modularity clustering fallback for Neo4j AuraDB Free (no GDS plugin).
"""

from __future__ import annotations

import logging
import re
import uuid
from dataclasses import dataclass
from typing import Any

from neo4j import Driver, Session
from neo4j.exceptions import Neo4jError

logger = logging.getLogger("shufl_api.meta.clustering")


def _slugify(text: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "-", text.casefold()).strip("-")
    return slug or "unnamed-archetype"


def infer_playstyle(
    *,
    avg_cost: float,
    avg_level: float,
    unit_count: float,
    command_count: float,
    base_count: float,
    blocker_share: float,
    ramp_share: float,
) -> str:
    """Deterministic Gundam TCG archetype playstyle heuristic."""
    if ramp_share >= 0.12 or avg_level >= 5.0:
        return "Ramp"
    if blocker_share >= 0.16 or (command_count + base_count) >= 16:
        return "Control"
    if avg_cost <= 2.4 and avg_level <= 3.3 and unit_count >= 28:
        return "Aggro"
    if command_count >= 12 and unit_count <= 24:
        return "Combo"
    return "Midrange"


def compute_python_jaccard_clusters(
    deck_vectors: dict[str, dict[str, float]],
    *,
    similarity_cutoff: float = 0.25,
    top_k: int = 15,
) -> tuple[list[dict[str, Any]], dict[str, int]]:
    """
    Pure-Python AuraDB-Free fallback matching GDS weighted Jaccard Node Similarity +
    deterministic weighted label propagation community detection.
    """
    sigs = sorted(deck_vectors.keys())
    if not sigs:
        return [], {}
    if len(sigs) == 1:
        return [], {sigs[0]: 0}

    # 1. Weighted Jaccard similarity (Ruzicka similarity) between every pair of DeckLists
    adj: dict[str, list[tuple[str, float]]] = {s: [] for s in sigs}
    for i, s1 in enumerate(sigs):
        v1 = deck_vectors[s1]
        for s2 in sigs[i + 1 :]:
            v2 = deck_vectors[s2]
            common = set(v1.keys()) & set(v2.keys())
            if not common:
                continue
            inter = sum(min(v1[k], v2[k]) for k in common)
            union = sum(v1.values()) + sum(v2.values()) - inter
            if union <= 0:
                continue
            sim = round(inter / union, 4)
            if sim >= similarity_cutoff:
                adj[s1].append((s2, sim))
                adj[s2].append((s1, sim))

    # Keep top_k strongest neighbors per node and deduplicate undirected edges
    edge_map: dict[tuple[str, str], float] = {}
    pruned_adj: dict[str, list[tuple[str, float]]] = {s: [] for s in sigs}
    for s in sigs:
        neighbors = sorted(adj[s], key=lambda kv: (-kv[1], kv[0]))[:top_k]
        for nb, score in neighbors:
            key = (s, nb) if s < nb else (nb, s)
            edge_map[key] = max(edge_map.get(key, 0.0), score)

    sim_edges: list[dict[str, Any]] = []
    for (s1, s2), score in sorted(edge_map.items()):
        sim_edges.append({"sig1": s1, "sig2": s2, "score": score})
        pruned_adj[s1].append((s2, score))
        pruned_adj[s2].append((s1, score))

    # 2. Deterministic weighted label propagation (converges cleanly on TCG deck similarity graphs)
    labels: dict[str, int] = {s: idx for idx, s in enumerate(sigs)}
    for _ in range(25):
        changed = False
        for s in sigs:
            neighbors = pruned_adj[s]
            if not neighbors:
                continue
            weights_by_label: dict[int, float] = {}
            for nb, score in neighbors:
                lbl = labels[nb]
                weights_by_label[lbl] = weights_by_label.get(lbl, 0.0) + score
            best_label = min(
                weights_by_label.keys(),
                key=lambda lbl: (-weights_by_label[lbl], lbl),
            )
            if best_label != labels[s]:
                labels[s] = best_label
                changed = True
        if not changed:
            break

    # Compact community IDs 0..K-1 deterministically
    remap: dict[int, int] = {}
    community_by_sig: dict[str, int] = {}
    for s in sigs:
        raw_lbl = labels[s]
        if raw_lbl not in remap:
            remap[raw_lbl] = len(remap)
        community_by_sig[s] = remap[raw_lbl]

    return sim_edges, community_by_sig


def _is_gds_available(session: Session) -> bool:
    try:
        row = session.run("RETURN gds.version() AS v").single()
        return bool(row and row["v"])
    except Neo4jError:
        return False


@dataclass
class ClusteringStats:
    format_code: str
    engine: str
    deck_lists_clustered: int
    similarity_edges_written: int
    archetypes_discovered: int
    archetypes: list[dict[str, Any]]


def cluster_archetypes_with_gds(
    driver: Driver,
    database: str,
    *,
    format_code: str = "STANDARD",
    similarity_cutoff: float = 0.25,
    top_k: int = 15,
    leiden_gamma: float = 1.0,
) -> ClusteringStats:
    """
    Discover competitive Gundam TCG archetypes using Neo4j GDS (`gds.nodeSimilarity` + `gds.leiden`)
    when available, or automatically falling back to pure-Python weighted Jaccard + label propagation
    on Neo4j AuraDB Free.
    """
    fmt = format_code.strip().upper()
    run_tag = uuid.uuid4().hex[:8]
    bip_graph = f"shufl_v2_bip_{run_tag}"
    sim_graph = f"shufl_v2_sim_{run_tag}"

    with driver.session(database=database) as session:
        eligible_rows = [
            dict(r)
            for r in session.run(
                """
                MATCH (dl:DeckList)
                WHERE dl.formatCode = $fmt
                  AND dl.isLegal = true
                  AND coalesce(dl.shareForMeta, false) = true
                RETURN dl.signature AS signature
                """,
                fmt=fmt,
            )
        ]
        if not eligible_rows:
            return ClusteringStats(
                format_code=fmt,
                engine="none",
                deck_lists_clustered=0,
                similarity_edges_written=0,
                archetypes_discovered=0,
                archetypes=[],
            )

        session.run(
            "MATCH ()-[r:SIMILAR_LIST {formatCode: $fmt}]->() DELETE r",
            fmt=fmt,
        ).consume()
        session.run(
            """
            MATCH (dl:DeckList {formatCode: $fmt})-[r:CLASSIFIED_AS]->(a:Archetype)
            WHERE coalesce(a.isCurated, false) = false
            DELETE r
            """,
            fmt=fmt,
        ).consume()

        sim_edges: list[dict[str, Any]] = []
        community_by_sig: dict[str, int] = {}
        use_gds = _is_gds_available(session)
        engine_used = "gds_leiden" if use_gds else "python_jaccard_lpa"

        if len(eligible_rows) == 1:
            community_by_sig[eligible_rows[0]["signature"]] = 0
        elif use_gds:
            try:
                session.run(
                    """
                    MATCH (dl:DeckList)-[c:CONTAINS {section: 'main'}]->(card:Card)
                    WHERE dl.formatCode = $fmt
                      AND dl.isLegal = true
                      AND coalesce(dl.shareForMeta, false) = true
                    WITH gds.graph.project(
                        $graphName,
                        dl,
                        card,
                        {
                            sourceNodeLabels: ['DeckList'],
                            targetNodeLabels: ['Card'],
                            relationshipType: 'CONTAINS',
                            relationshipProperties: {qty: toFloat(c.qty)}
                        }
                    ) AS g
                    RETURN g.graphName, g.nodeCount, g.relationshipCount
                    """,
                    fmt=fmt,
                    graphName=bip_graph,
                ).consume()

                sim_edges = [
                    dict(r)
                    for r in session.run(
                        """
                        CALL gds.nodeSimilarity.stream($graphName, {
                            relationshipWeightProperty: 'qty',
                            similarityCutoff: $cutoff,
                            topK: $topK
                        })
                        YIELD node1, node2, similarity
                        WITH gds.util.asNode(node1) AS n1, gds.util.asNode(node2) AS n2, similarity
                        WHERE n1:DeckList AND n2:DeckList AND n1.signature < n2.signature
                        RETURN n1.signature AS sig1, n2.signature AS sig2,
                               round(similarity * 10000) / 10000.0 AS score
                        """,
                        graphName=bip_graph,
                        cutoff=similarity_cutoff,
                        topK=top_k,
                    )
                ]
            finally:
                session.run(
                    "CALL gds.graph.drop($graphName, false) YIELD graphName RETURN graphName",
                    graphName=bip_graph,
                ).consume()

            if sim_edges:
                session.run(
                    """
                    UNWIND $rows AS row
                    MATCH (a:DeckList {signature: row.sig1})
                    MATCH (b:DeckList {signature: row.sig2})
                    MERGE (a)-[r:SIMILAR_LIST {formatCode: $fmt}]->(b)
                    SET r.score = row.score
                    """,
                    rows=sim_edges,
                    fmt=fmt,
                ).consume()

                try:
                    session.run(
                        """
                        MATCH (a:DeckList)-[r:SIMILAR_LIST {formatCode: $fmt}]-(b:DeckList)
                        WITH gds.graph.project(
                            $graphName,
                            a,
                            b,
                            {
                                sourceNodeLabels: ['DeckList'],
                                targetNodeLabels: ['DeckList'],
                                relationshipType: 'SIMILAR_LIST',
                                relationshipProperties: {score: toFloat(r.score)}
                            },
                            {undirectedRelationshipTypes: ['SIMILAR_LIST']}
                        ) AS g
                        RETURN g.graphName, g.nodeCount, g.relationshipCount
                        """,
                        fmt=fmt,
                        graphName=sim_graph,
                    ).consume()

                    leiden_rows = [
                        dict(r)
                        for r in session.run(
                            """
                            CALL gds.leiden.stream($graphName, {
                                relationshipWeightProperty: 'score',
                                gamma: $gamma,
                                randomSeed: 42
                            })
                            YIELD nodeId, communityId
                            RETURN gds.util.asNode(nodeId).signature AS signature,
                                   communityId AS cid
                            """,
                            graphName=sim_graph,
                            gamma=leiden_gamma,
                        )
                    ]
                    for r in leiden_rows:
                        community_by_sig[r["signature"]] = int(r["cid"])
                finally:
                    session.run(
                        "CALL gds.graph.drop($graphName, false) YIELD graphName RETURN graphName",
                        graphName=sim_graph,
                    ).consume()

            next_cid = (max(community_by_sig.values()) + 1) if community_by_sig else 0
            for row in eligible_rows:
                if row["signature"] not in community_by_sig:
                    community_by_sig[row["signature"]] = next_cid
                    next_cid += 1
        else:
            logger.info("Neo4j GDS plugin not detected (AuraDB Free mode): using Python fallback.")
            vec_rows = [
                dict(r)
                for r in session.run(
                    """
                    MATCH (dl:DeckList)-[c:CONTAINS {section: 'main'}]->(card:Card)
                    WHERE dl.formatCode = $fmt
                      AND dl.isLegal = true
                      AND coalesce(dl.shareForMeta, false) = true
                    RETURN dl.signature AS sig, collect({code: card.code, qty: toFloat(c.qty)}) AS cards
                    """,
                    fmt=fmt,
                )
            ]
            deck_vectors = {
                r["sig"]: {item["code"]: float(item["qty"]) for item in r["cards"]}
                for r in vec_rows
            }
            sim_edges, community_by_sig = compute_python_jaccard_clusters(
                deck_vectors,
                similarity_cutoff=similarity_cutoff,
                top_k=top_k,
            )
            if sim_edges:
                session.run(
                    """
                    UNWIND $rows AS row
                    MATCH (a:DeckList {signature: row.sig1})
                    MATCH (b:DeckList {signature: row.sig2})
                    MERGE (a)-[r:SIMILAR_LIST {formatCode: $fmt}]->(b)
                    SET r.score = row.score
                    """,
                    rows=sim_edges,
                    fmt=fmt,
                ).consume()

        clusters: dict[int, list[str]] = {}
        for sig, cid in community_by_sig.items():
            clusters.setdefault(cid, []).append(sig)

        session.run(
            """
            MATCH (a:Archetype {formatCode: $fmt})
            WHERE coalesce(a.isCurated, false) = false
              AND NOT (:Match)-[:AGAINST_ARCHETYPE]->(a)
            DETACH DELETE a
            """,
            fmt=fmt,
        ).consume()

        discovered_summaries: list[dict[str, Any]] = []
        used_slugs: set[str] = set()

        for cid, sigs in sorted(clusters.items(), key=lambda kv: (-len(kv[1]), kv[0])):
            summary = session.run(
                """
                MATCH (dl:DeckList)
                WHERE dl.signature IN $sigs
                WITH collect(dl) AS dls,
                     avg(toFloat(dl.avgCost)) AS avgCost,
                     avg(toFloat(dl.avgLevel)) AS avgLevel,
                     avg(toFloat(dl.unitCount)) AS unitCount,
                     avg(toFloat(dl.commandCount)) AS commandCount,
                     avg(toFloat(dl.baseCount)) AS baseCount
                UNWIND dls AS dl
                MATCH (dl)-[c:CONTAINS {section: 'main'}]->(card:Card)
                WITH dls, avgCost, avgLevel, unitCount, commandCount, baseCount, card,
                     count(DISTINCT dl) AS inDecks, avg(toFloat(c.qty)) AS avgQty
                OPTIONAL MATCH (card)-[:HAS_TRAIT]->(tr:Trait)
                OPTIONAL MATCH (card)-[:HAS_KEYWORD]->(kw:Keyword)
                OPTIONAL MATCH (card)-[:HAS_EFFECT]->(:Effect)-[:USES_MECHANIC]->(m:Mechanic)
                WITH size(dls) AS nDecks, avgCost, avgLevel, unitCount, commandCount, baseCount,
                     card, inDecks, avgQty,
                     collect(DISTINCT tr.name) AS traits,
                     collect(DISTINCT kw.name) AS kws,
                     collect(DISTINCT m.code) AS mechs
                RETURN nDecks, avgCost, avgLevel, unitCount, commandCount, baseCount,
                       collect({
                           code: card.code,
                           name: card.name,
                           color: card.color,
                           level: card.level,
                           types: card.types,
                           inDecks: inDecks,
                           avgQty: avgQty,
                           traits: traits,
                           kws: kws,
                           mechs: mechs
                       }) AS cards
                """,
                sigs=sigs,
            ).single()

            if not summary:
                continue

            cards_data: list[dict[str, Any]] = summary["cards"]
            n_decks = max(int(summary["nDecks"]), 1)

            color_weight: dict[str, float] = {}
            trait_weight: dict[str, float] = {}
            blocker_weight = 0.0
            ramp_weight = 0.0
            total_card_weight = 0.0

            for cd in cards_data:
                w = float(cd["inDecks"]) * float(cd["avgQty"])
                total_card_weight += w
                col = cd.get("color")
                if col and col != "Colorless":
                    color_weight[col] = color_weight.get(col, 0.0) + w
                for tr in cd.get("traits") or []:
                    trait_weight[tr] = trait_weight.get(tr, 0.0) + w
                if "Blocker" in (cd.get("kws") or []):
                    blocker_weight += w
                if set(cd.get("mechs") or []) & {"RAMP_RESOURCE", "RAMP_EX_RESOURCE"}:
                    ramp_weight += w

            dom_colors = [
                c for c, _ in sorted(color_weight.items(), key=lambda kv: -kv[1])[:2]
            ]
            dom_traits = [
                t for t, _ in sorted(trait_weight.items(), key=lambda kv: -kv[1])[:2]
            ]

            playstyle = infer_playstyle(
                avg_cost=float(summary["avgCost"] or 3.0),
                avg_level=float(summary["avgLevel"] or 3.5),
                unit_count=float(summary["unitCount"] or 25.0),
                command_count=float(summary["commandCount"] or 8.0),
                base_count=float(summary["baseCount"] or 4.0),
                blocker_share=blocker_weight / max(total_card_weight, 1.0),
                ramp_share=ramp_weight / max(total_card_weight, 1.0),
            )

            boss_candidates = sorted(
                [
                    cd
                    for cd in cards_data
                    if "UNIT" in (cd.get("types") or []) and (cd["inDecks"] / n_decks) >= 0.5
                ],
                key=lambda x: (-(x["inDecks"] / n_decks), -int(x["level"]), x["code"]),
            )
            boss_codes = [b["code"] for b in boss_candidates[:3]]

            color_prefix = "/".join(dom_colors) if dom_colors else "Colorless"
            theme_label = dom_traits[0] if dom_traits else (
                boss_candidates[0]["name"].split("(")[0].strip() if boss_candidates else "Core"
            )
            arch_name = f"{color_prefix} {theme_label} {playstyle}"
            base_slug = _slugify(f"{fmt}-{arch_name}")
            slug = base_slug
            suffix = 2
            while slug in used_slugs:
                slug = f"{base_slug}-{suffix}"
                suffix += 1
            used_slugs.add(slug)

            session.run(
                """
                MERGE (a:Archetype {slug: $slug})
                SET a.name = $name,
                    a.formatCode = $fmt,
                    a.colors = $colors,
                    a.playstyle = $playstyle,
                    a.coreTraits = $traits,
                    a.bossCardCodes = $bossCodes,
                    a.clusterId = $cid,
                    a.deckListCount = $nDecks,
                    a.isCurated = coalesce(a.isCurated, false),
                    a.updatedAt = datetime()
                WITH a
                UNWIND $sigs AS sig
                MATCH (dl:DeckList {signature: sig})
                MERGE (dl)-[r:CLASSIFIED_AS]->(a)
                SET r.confidence = 0.9,
                    r.method = $method,
                    r.assignedAt = datetime()
                """,
                slug=slug,
                name=arch_name,
                fmt=fmt,
                colors=dom_colors,
                playstyle=playstyle,
                traits=dom_traits,
                bossCodes=boss_codes,
                cid=cid,
                nDecks=n_decks,
                sigs=sigs,
                method=engine_used,
            ).consume()

            discovered_summaries.append(
                {
                    "slug": slug,
                    "name": arch_name,
                    "colors": dom_colors,
                    "playstyle": playstyle,
                    "core_traits": dom_traits,
                    "boss_card_codes": boss_codes,
                    "deck_list_count": n_decks,
                }
            )

    logger.info(
        "Archetype clustering complete (engine=%s, format=%s): %d decklists -> %d SIMILAR_LIST -> %d archetypes",
        engine_used,
        fmt,
        len(eligible_rows),
        len(sim_edges),
        len(discovered_summaries),
    )
    return ClusteringStats(
        format_code=fmt,
        engine=engine_used,
        deck_lists_clustered=len(eligible_rows),
        similarity_edges_written=len(sim_edges),
        archetypes_discovered=len(discovered_summaries),
        archetypes=discovered_summaries,
    )

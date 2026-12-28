// ============================================================================
// ShuflApi Neo4j Knowledge Graph — Stage 4 Deterministic Derived Edges
// Materializes `SYNERGIZES_WITH` and `COUNTERS` purely from verified graph
// structure + closed-taxonomy distilled states/keywords (zero hallucination).
// ============================================================================

// Clean previous derived edges before recomputing
MATCH ()-[r:SYNERGIZES_WITH|COUNTERS]->()
DELETE r;

// 0. Deterministic State Inference Guardrails (close subtle LLM omissions without re-prompting):
//    Any effect dealing effect damage to an enemy Unit always produces ENEMY_DAMAGED.
MATCH (e:Effect)-[m:USES_MECHANIC]->(:Mechanic {code: 'DEAL_EFFECT_DAMAGE'})
WHERE m.targetOwner = 'enemy'
MATCH (s:GameState {code: 'ENEMY_DAMAGED'})
MERGE (e)-[ps:PRODUCES_STATE]->(s)
ON CREATE SET ps.strength = 2;

// 1. State Enabler -> Payoff Synergies (e.g. ENEMY_RESTED -> MULTIPLE_RESTED_BOARD,
//    MILL -> TRASH_POPULATED -> Development, HEAL -> SELF_HEALED, PING -> ENEMY_DAMAGED)
MATCH (a:Card)-[:HAS_EFFECT]->(ea:Effect)-[ps:PRODUCES_STATE]->(s:GameState)
      <-[rs:REQUIRES_STATE]-(eb:Effect)<-[:HAS_EFFECT]-(b:Card)
WHERE a.code <> b.code
  AND a.section = 'main' AND b.section = 'main'
WITH a, b, s,
     max(ps.strength) AS maxStrength,
     any(x IN collect(rs.isHardCondition) WHERE x) AS hasHardCond,
     (a.color = b.color OR a.color = 'Colorless' OR b.color = 'Colorless') AS sameColor
WITH a, b, s, sameColor,
     round((toFloat(maxStrength) * (CASE WHEN sameColor THEN 1.35 ELSE 1.0 END) *
            (CASE WHEN hasHardCond THEN 1.2 ELSE 1.0 END)) * 100) / 100.0 AS score
MERGE (a)-[r:SYNERGIZES_WITH {kind: 'state_enabler', via: s.code}]->(b)
SET r.score = score,
    r.sameColor = sameColor,
    r.reason = 'Produces ' + s.code + ' required by ' + b.name;

// 2. Innate Blocker / Repair / Keyword Enabler -> Payoff States
//    (e.g. innate <Blocker> enables FRIENDLY_BLOCKER_IN_PLAY; innate <Repair> enables SELF_HEALED)
MATCH (a:Card)-[:HAS_KEYWORD]->(k:Keyword {name: 'Blocker'})
MATCH (b:Card)-[:HAS_EFFECT]->(:Effect)-[:REQUIRES_STATE]->(s:GameState {code: 'FRIENDLY_BLOCKER_IN_PLAY'})
WHERE a.code <> b.code AND a.section = 'main' AND b.section = 'main'
WITH a, b, (a.color = b.color) AS sameColor
MERGE (a)-[r:SYNERGIZES_WITH {kind: 'keyword_enabler', via: 'Blocker->FRIENDLY_BLOCKER_IN_PLAY'}]->(b)
SET r.score = CASE WHEN sameColor THEN 2.8 ELSE 2.0 END,
    r.sameColor = sameColor,
    r.reason = 'Innate <Blocker> enables ' + b.name;

MATCH (a:Card)-[:HAS_KEYWORD]->(k:Keyword {name: 'Repair'})
MATCH (b:Card)-[:HAS_EFFECT]->(:Effect)-[:REQUIRES_STATE]->(s:GameState {code: 'SELF_HEALED'})
WHERE a.code <> b.code AND a.section = 'main' AND b.section = 'main'
WITH a, b, (a.color = b.color) AS sameColor
MERGE (a)-[r:SYNERGIZES_WITH {kind: 'keyword_enabler', via: 'Repair->SELF_HEALED'}]->(b)
SET r.score = CASE WHEN sameColor THEN 2.6 ELSE 1.8 END,
    r.sameColor = sameColor,
    r.reason = 'Innate <Repair> enables heal payoff ' + b.name;

// 3. Same-Color Link & Conditional Pair Synergies surfaced directly as high-signal SYNERGIZES_WITH
MATCH (u:Card)-[l:CAN_LINK_WITH]->(p:Card)
WHERE u.section = 'main' AND p.section = 'main'
MERGE (p)-[r:SYNERGIZES_WITH {kind: 'link_partner', via: l.matchedValue}]->(u)
SET r.score = CASE WHEN l.sameColor THEN 4.0 ELSE 3.0 END,
    r.sameColor = l.sameColor,
    r.reason = 'CR 3-2-6-4 Link (' + l.matchType + ': ' + l.matchedValue + ')';

MATCH (u:Card)-[pt:CAN_TRIGGER_PAIR_EFFECT]->(p:Card)
WHERE u.section = 'main' AND p.section = 'main'
MERGE (p)-[r:SYNERGIZES_WITH {kind: 'pair_trigger', via: pt.reason}]->(u)
SET r.score = CASE WHEN pt.sameColor THEN 3.2 ELSE 2.3 END,
    r.sameColor = pt.sameColor,
    r.reason = 'Triggers ' + pt.reason + ' on ' + u.name;

// 4. Explicit Keyword Counters (e.g. GQuuuuuuX anti-Blocker -> Blocker Units; Psycho Zaku -> Repair Units)
MATCH (a:Card)-[:HAS_EFFECT]->(ea:Effect)-[ck:COUNTERS_KEYWORD]->(k:Keyword)<-[:HAS_KEYWORD]-(b:Card)
WHERE a.code <> b.code AND a.section = 'main' AND b.section = 'main'
MERGE (a)-[r:COUNTERS {kind: 'keyword_counter', via: k.name}]->(b)
SET r.mechanism = ck.mechanism,
    r.detail = a.name + ' counters <' + k.name + '> (' + ck.mechanism + ') on ' + b.name;

// 5. Explicit State Counters (e.g. cards countering enemy EX Resource / tokens / damaged board)
MATCH (a:Card)-[:HAS_EFFECT]->(:Effect)-[:COUNTERS_STATE]->(s:GameState)
      <-[:PRODUCES_STATE]-(:Effect)<-[:HAS_EFFECT]-(b:Card)
WHERE a.code <> b.code AND a.section = 'main' AND b.section = 'main'
MERGE (a)-[r:COUNTERS {kind: 'state_counter', via: s.code}]->(b)
SET r.detail = a.name + ' counters ' + s.code + ' engine ' + b.name;

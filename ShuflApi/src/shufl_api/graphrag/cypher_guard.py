"""Strict read-only Cypher validator preventing destructive or unbounded LLM queries."""

from __future__ import annotations

import re

FORBIDDEN_CLAUSE_PATTERN = re.compile(
    r"\b("
    r"CREATE|MERGE|DELETE|DETACH|SET|REMOVE|DROP|ALTER|GRANT|REVOKE|DENY|"
    r"LOAD\s+CSV|FOREACH|STOP|TERMINATE"
    r")\b",
    re.IGNORECASE,
)

FORBIDDEN_PROC_PATTERN = re.compile(
    r"\bCALL\s+(?:dbms\.|apoc\.cypher\.|apoc\.periodic\.|apoc\.refactor\.|apoc\.create\.|"
    r"apoc\.merge\.|apoc\.export\.|apoc\.import\.|gds\.graph\.drop)",
    re.IGNORECASE,
)

LIMIT_PATTERN = re.compile(r"\bLIMIT\s+(\d+)\b", re.IGNORECASE)


class CypherGuardError(ValueError):
    """Raised when a generated Cypher query violates read-only or safety rules."""


def validate_readonly_cypher(cypher: str, *, max_limit: int = 30) -> str:
    """Validate read-only Cypher and enforce a safe upper bound on `LIMIT`."""
    cleaned = cypher.strip().rstrip(";").strip()
    if not cleaned:
        raise CypherGuardError("Empty Cypher query.")
    if ";" in cleaned:
        raise CypherGuardError("Multiple Cypher statements are not allowed.")
    if FORBIDDEN_CLAUSE_PATTERN.search(cleaned):
        raise CypherGuardError("Write/DDL Cypher clauses are strictly forbidden.")
    if FORBIDDEN_PROC_PATTERN.search(cleaned):
        raise CypherGuardError("Privileged or mutating Neo4j procedures are forbidden.")
    if not re.search(r"\bRETURN\b", cleaned, re.IGNORECASE):
        raise CypherGuardError("Read-only Cypher query must include a RETURN clause.")

    limit_match = LIMIT_PATTERN.search(cleaned)
    if limit_match is None:
        return f"{cleaned}\nLIMIT {max_limit}"

    limit_val = int(limit_match.group(1))
    if limit_val > max_limit:
        cleaned = LIMIT_PATTERN.sub(f"LIMIT {max_limit}", cleaned, count=1)
    return cleaned

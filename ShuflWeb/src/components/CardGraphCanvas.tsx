import React from "react";
import type { CardGraphResponse } from "../api";

interface Props {
  data: CardGraphResponse;
  onSelectCard: (code: string) => void;
}

interface NodeItem {
  code: string;
  label: string;
  kind: "link" | "synergy" | "counter";
  detail: string;
  x: number;
  y: number;
}

const COLOR_MAP: Record<NodeItem["kind"], string> = {
  link: "#f59e0b",
  synergy: "#38bdf8",
  counter: "#f43f5e",
};

export const CardGraphCanvas: React.FC<Props> = ({ data, onSelectCard }) => {
  const centerCode = data.card.code;
  const seen = new Set<string>([centerCode]);
  const rawNodes: Array<Omit<NodeItem, "x" | "y">> = [];

  for (const l of data.links.slice(0, 6)) {
    const code = l.unitCode === centerCode ? l.pilotCode : l.unitCode;
    const label = l.unitCode === centerCode ? l.pilotName : l.unitName;
    if (!seen.has(code)) {
      seen.add(code);
      rawNodes.push({ code, label, kind: "link", detail: `Link (${l.matchedValue})` });
    }
  }
  for (const s of data.synergies.slice(0, 8)) {
    const code = s.sourceCode === centerCode ? s.targetCode : s.sourceCode;
    const label = s.sourceCode === centerCode ? s.targetName : s.sourceName;
    if (!seen.has(code)) {
      seen.add(code);
      rawNodes.push({ code, label, kind: "synergy", detail: `${s.via} (${s.score})` });
    }
  }
  for (const c of data.counters.slice(0, 4)) {
    const code = c.sourceCode === centerCode ? c.targetCode : c.sourceCode;
    const label = c.sourceCode === centerCode ? c.targetName : c.sourceName;
    if (!seen.has(code)) {
      seen.add(code);
      rawNodes.push({ code, label, kind: "counter", detail: `Counter (${c.via})` });
    }
  }

  const width = 680;
  const height = 380;
  const cx = width / 2;
  const cy = height / 2;
  const rx = 250;
  const ry = 140;

  const nodes: NodeItem[] = rawNodes.map((n, i) => {
    const angle = (2 * Math.PI * i) / Math.max(rawNodes.length, 1) - Math.PI / 2;
    return {
      ...n,
      x: cx + rx * Math.cos(angle),
      y: cy + ry * Math.sin(angle),
    };
  });

  return (
    <div className="graph-canvas-wrap">
      <svg viewBox={`0 0 ${width} ${height}`} className="graph-svg" role="img" aria-label="Neo4j Card Subgraph">
        {nodes.map((node) => (
          <line
            key={`edge-${node.code}`}
            x1={cx}
            y1={cy}
            x2={node.x}
            y2={node.y}
            stroke={COLOR_MAP[node.kind]}
            strokeOpacity={0.55}
            strokeWidth={node.kind === "link" ? 2.5 : 1.75}
            strokeDasharray={node.kind === "counter" ? "5 4" : undefined}
          />
        ))}

        {/* Center Node */}
        <g>
          <circle cx={cx} cy={cy} r={34} fill="#1e293b" stroke="#60a5fa" strokeWidth={3} />
          <text x={cx} y={cy - 4} textAnchor="middle" fill="#f8fafc" fontSize="11" fontWeight="700">
            {data.card.code}
          </text>
          <text x={cx} y={cy + 11} textAnchor="middle" fill="#94a3b8" fontSize="9">
            {data.card.name.slice(0, 14)}
          </text>
        </g>

        {/* Neighbor Nodes */}
        {nodes.map((node) => (
          <g
            key={node.code}
            className="graph-node-btn"
            onClick={() => onSelectCard(node.code)}
          >
            <title>{`${node.code} ${node.label} — ${node.detail}`}</title>
            <circle
              cx={node.x}
              cy={node.y}
              r={20}
              fill="#0f172a"
              stroke={COLOR_MAP[node.kind]}
              strokeWidth={2.2}
            />
            <text x={node.x} y={node.y + 3} textAnchor="middle" fill="#e2e8f0" fontSize="8.5" fontWeight="600">
              {node.code}
            </text>
            <text
              x={node.x}
              y={node.y + 32}
              textAnchor="middle"
              fill="#cbd5e1"
              fontSize="9"
            >
              {node.label.length > 18 ? `${node.label.slice(0, 17)}…` : node.label}
            </text>
          </g>
        ))}
      </svg>
      <div className="graph-legend">
        <span><i style={{ background: COLOR_MAP.link }} /> Link (CR 3-2-6-4)</span>
        <span><i style={{ background: COLOR_MAP.synergy }} /> Sinergia</span>
        <span><i style={{ background: COLOR_MAP.counter }} /> Counter</span>
        <span className="muted">Haz clic en cualquier nodo para navegar el grafo</span>
      </div>
    </div>
  );
};

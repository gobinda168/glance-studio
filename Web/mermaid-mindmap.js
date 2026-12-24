"use strict";

// Shared by the Glance panel (app.js) and note diagrams (notes/diagram.js): mindmaps in the app's diagram colours.
// A mindmap's branches each get one of these as an accent under the node; the node itself stays the app's card.
const GLANCE_MINDMAP_BRANCHES = ["#e8643c", "#2a8f94", "#d9a441", "#8fd9dc", "#ff9b7a", "#8fd9a0"];

// Mermaid colours a mindmap from its cScale variables, which its own theme darkens by 75% in dark mode (to black, with
// black labels), whatever they're set to. This sheet, after Mermaid's, draws mindmaps in the app's colours instead.
function glanceMindmapCSS(c) {
  const branches = GLANCE_MINDMAP_BRANCHES.map((accent, i) => [
    `.mindmap-node.section-${i} line { stroke: ${accent}; }`,
    `.edge.section-edge-${i} { stroke: ${accent}; opacity: 0.55; }`,
  ].join("\n")).join("\n");
  return `
    .node.mindmap-node rect, .node.mindmap-node path, .node.mindmap-node circle, .node.mindmap-node polygon {
      fill: ${c.node}; stroke: ${c.border}; stroke-width: 1px;
    }
    .node.mindmap-node.section-root rect, .node.mindmap-node.section-root path, .node.mindmap-node.section-root circle,
    .node.mindmap-node.section-root polygon { fill: ${c.hot}; stroke: #e8643c; }
    .node.mindmap-node text { fill: ${c.ink}; }
    .node.mindmap-node .nodeLabel, .node.mindmap-node span, .node.mindmap-node p { color: ${c.ink}; }
    .node.mindmap-node line { stroke-width: 2px; }
    .edge[class*="section-edge"] { stroke: ${c.line}; }
    ${branches}
  `;
}

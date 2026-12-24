// Runs in the prototype's page, for bake.mjs: what the app needs of the 3D pet, as numbers.
import * as THREE from "/design-system/glance/prototype/three/three.min.js";
import { buildBall } from "/design-system/glance/prototype/petball3d.js";
import { dragonShapes, dragonMoments, DRAGON } from "./dragon.js";

const post = (name, body) => fetch(`/save/${name}`, { method: "POST", body });
const REST = { x: 0, y: 0, rot: 0, sx: 1, sy: 1, turn: 0, ears: [0, 0], paws: null }, P = window.Pet, T = window.PetPlay;
const svg = () => document.querySelector("#pet .pet-svg");

// The parts of the ball in the order they hang together (petball3d.js).
function parts(ball) {
  const feet = ball.root.children[0], [head, ...paws] = feet.children, [body, ...eyes] = head.children;
  return { body, eyes, paws };
}

// The moments the app's own sums are held against (PetRigTests). The hop of `waiting` and `done` is left out: the app's is its own.
const TRICK = (id, p) => ({ ...REST, ...T.moves[id].at(p), trick: id, phase: p, face: T.moves[id].face(p) });
export const MOMENTS = [
  ["rest", { ...REST, face: "idle" }, { t: 0 }], ["breath", { ...REST, face: "idle" }, { t: 1.3 }], ["blink", { ...REST, face: "idle" }, { t: 5.044 }],
  ["look", { ...REST, face: "idle" }, { t: 0, look: [0.8, -0.6] }], ["thinking", { ...REST, face: "thinking" }, { t: 0.5 }], ["reading", { ...REST, face: "reading" }, { t: 0 }],
  ["listening", { ...REST, face: "listening" }, { t: 2 }], ["error", { ...REST, face: "error" }, { t: 0 }], ["asleep", { ...REST, face: "sleeping" }, { t: 3 }],
  ["curious", { ...REST, face: "curious" }, { t: 0 }], ["held", { ...REST, rot: 14, sy: 1.05, ears: [9, 9], face: "surprised" }, { t: 0 }],
  ...[["flip", 0.1], ["flip", 0.35], ["flip", 0.6], ["spin", 0.3], ["dance", 0.2], ["dance", 0.56], ["peek", 0.3], ["dead", 0.5], ["wave", 0.45], ["sulk", 0.4]].map(([id, p]) => [`${id} ${p}`, TRICK(id, p), { t: 0 }]),
];

const pack = () => {
  const chunks = []; let at = 0;
  return { put(a) { const u = new Uint8Array(a.buffer, a.byteOffset, a.byteLength).slice(), o = at; chunks.push(u); at += u.length; return o; }, get length() { return at; }, chunks };
};
// "PET1", the header's length, the header (JSON), then the numbers.
const file = (header, blob) => {
  let text = JSON.stringify({ ...header, bytes: blob.length }); text += " ".repeat((4 - (text.length % 4)) % 4);
  const head = new Uint8Array(8); head.set(new TextEncoder().encode("PET1")); new DataView(head.buffer).setUint32(4, text.length, true);
  return new Blob([head, text, ...blob.chunks]);
};
const halves = (a) => Uint16Array.from(a, half);
const F = new Float32Array(1), I = new Uint32Array(F.buffer);
const half = (v) => { F[0] = Math.min(v, 65504); const b = I[0], e = ((b >> 23) & 255) - 112, m = b & 0x7fffff; return e <= 0 ? (e < -10 ? 0 : ((m | 0x800000) >> (14 - e))) : (e << 10) | (m >> 13); };

// The body's skin and the round bead that eyes, paws and toes are made of. A vertex: position, normal, how deep in an ear, its bone, how much of it.
function shapes(blob) {
  const { body, eyes } = parts(buildBall()), mesh = (g, extra) => {
    const p = g.attributes.position.array, n = g.attributes.normal.array, count = p.length / 3, v = new Float32Array(count * 9);
    for (let i = 0; i < count; i++) v.set([p[i * 3], p[i * 3 + 1], p[i * 3 + 2], n[i * 3], n[i * 3 + 1], n[i * 3 + 2], ...extra(i)], i * 9);
    const index = new Uint32Array(g.index.array);
    return { vertices: count, at: blob.put(v), indices: index.length, indexAt: blob.put(index) };
  }, g = body.geometry, w = g.attributes.skinWeight.array, j = g.attributes.skinIndex.array, inner = g.attributes.aInner.array;
  return { body: mesh(g, (i) => [inner[i], j[i * 4 + 1], w[i * 4 + 1]]), bead: mesh(eyes[0].children.at(-1).geometry, () => [0, 0, 0]) };
}

// The light of the room it stands in, as Three.js filtered it for the prototype: a cube with a level for each step of roughness, a quarter of
// the size; and the last level, light with no edges, as nine numbers a colour.
function room(blob) {
  const r = new THREE.WebGLRenderer(), gl = r.getContext(), cube = new THREE.PMREMGenerator(r).fromScene(new THREE.RoomEnvironment(), 0.04).texture;
  const texture = r.properties.get(cube).__webglTexture, frame = gl.createFramebuffer(), side = 64, levels = 5, at = blob.length;
  gl.bindFramebuffer(gl.READ_FRAMEBUFFER, frame);
  let last = null;
  for (let level = 0; level < levels; level++) {
    const n = 256 >> level, m = side >> level; last = [];
    for (let face = 0; face < 6; face++) {
      gl.framebufferTexture2D(gl.READ_FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_CUBE_MAP_POSITIVE_X + face, texture, level);
      if (gl.checkFramebufferStatus(gl.READ_FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) throw new Error("the room's light can't be read");
      const all = new Float32Array(n * n * 4), out = new Float32Array(m * m * 4); gl.readPixels(0, 0, n, n, gl.RGBA, gl.FLOAT, all);
      for (let i = 0; i < n * n; i++) for (let c = 0; c < 4; c++) out[(((i / n) >> 2) * m + ((i % n) >> 2)) * 4 + c] += all[i * 4 + c] / 16;
      blob.put(halves(out)); last.push(all);
    }
  }
  if (gl.getError()) throw new Error("the room's light can't be read");
  const n = 256 >> (levels - 1), soft = Array.from({ length: 9 }, () => [0, 0, 0]);
  last.forEach((all, face) => { for (let i = 0; i < n * n; i++) {
    const u = (((i % n) + 0.5) / n) * 2 - 1, v = ((Math.floor(i / n) + 0.5) / n) * 2 - 1, d = [[1, -v, -u], [-1, -v, u], [u, 1, v], [u, -1, -v], [u, -v, 1], [-u, -v, -1]][face], l = Math.hypot(...d), [x, y, z] = d.map((k) => k / l), a = 4 / (n * n) / l ** 3;
    [0.282095, 0.488603 * y, 0.488603 * z, 0.488603 * x, 1.092548 * x * y, 1.092548 * y * z, 0.315392 * (3 * z * z - 1), 1.092548 * x * z, 0.546274 * (x * x - y * y)].forEach((b, k) => { for (let c = 0; c < 3; c++) soft[k][c] += all[i * 4 + c] * Math.PI * b * a; });
  } });
  return { side, levels, at, soft };
}

// Where each part is in every moment, as Three.js has it: 16 numbers a part, column by column.
function rig() {
  const ball = buildBall(), { body, eyes, paws } = parts(ball), of = (o) => [...o.matrixWorld.elements].map((v) => +v.toFixed(5));
  return MOMENTS.map(([name, q, how]) => {
    P.face(q.face); ball.pose(svg(), { ...q, y: q.y - 6 }, how); ball.root.updateMatrixWorld(true); body.skeleton.update();
    const { face, trick, phase, ...stance } = q;
    return { name, face, trick: trick ?? null, phase: phase ?? 0, stance, t: how.t, look: how.look ?? [0, 0],
      bones: [0, 1, 2].map((i) => [...body.skeleton.boneMatrices.slice(i * 16, i * 16 + 16)].map((v) => +v.toFixed(5))),
      eyes: eyes.filter((e) => e.visible).map((e) => ({ bead: of(e.children.at(-1)), lit: e.children.slice(0, -1).filter((l) => l.visible).map(of) })), paws: paws.filter((p) => p.visible).map(of) };
  });
}

const still = (canvas, side) => { const cv = document.createElement("canvas"); cv.width = cv.height = side; const c = cv.getContext("2d"); c.imageSmoothingQuality = "high"; c.drawImage(canvas, 0, 0, side, side); return new Promise((r) => cv.toBlob(r, "image/png")); };

export default async function ({ pictures }) {
  const blob = pack(), header = { ...shapes(blob), room: room(blob) };
  await post("ball.pet", file(header, blob)); await post("rig.json", JSON.stringify(rig()));
  // The page's own frames have another clock.
  window.requestAnimationFrame = () => 0; await new Promise((r) => setTimeout(r, 100));
  P.size = 240;
  // What the prototype itself shows in each moment, to look at beside the app's.
  if (pictures) {
    const was = T.posed; let clock = 1e6;
    for (const [name, q, how] of MOMENTS) {
      const { face, ...stance } = q; P.over = face; P.face(); was(stance);
      const el = document.getElementById("pet"); el.style.setProperty("--lx", `${(how.look?.[0] ?? 0) * 4}px`); el.style.setProperty("--ly", `${(how.look?.[1] ?? 0) * 3}px`);
      // It eases to where it looks; the time it shows has to be the moment's.
      const wait = 52; clock += wait * 1000; const at = Math.round(clock / (wait * 1000)) * wait * 1000 + how.t * 1000;
      for (let i = 60; i >= 0; i--) window.Pet3D.drawBall(at - i * 100);
      const from = document.querySelector(".pet-ball"); await post(`picture-${name.replace(" ", "-")}.png`, await still(from, from.width));
    }
  }
  const beast = pack(), dragon = await dragonShapes(beast, half);
  await post("dragon.pet", file(dragon, beast));
  // `dragon-…` is the 3D picture by itself, `shown-…` with the light and fire round it.
  await post("dragon.json", JSON.stringify(await dragonMoments(pictures ? (async (name, model, all) => { for (const [kind, canvas] of [["dragon", model], ["shown", all]]) await post(`${kind}-${name.replace(" ", "-")}.png`, await still(canvas, 880)); }) : null)));
  const triangles = ["hide", "solid", "small", "eyes"].reduce((n, k) => n + dragon[k].indices / 3, 0);
  return { ball: { ...header, room: { ...header.room, soft: undefined }, bytes: blob.length, moments: MOMENTS.length }, dragon: { vertices: dragon.vertices, triangles, places: dragon.places, materials: dragon.materials.length, bytes: beast.length, moments: DRAGON.length } };
}

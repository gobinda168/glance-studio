// Runs in the prototype's page, for bake.mjs: the dragon's shapes, and moments of it to hold the app's own sums against.
import * as THREE from "/design-system/glance/prototype/three/three.min.js";

const T3 = (p) => new THREE.Matrix4().makeTranslation(...p), numbers = (m) => [...m.elements].map((v) => +v.toFixed(4));

// Everything on it that moves by itself, in the order PetDragonRig has them: 25 bones, 5 plumes, the head and what moves on it, then each
// wing's sticks, joints, claws and bands. What hangs on one is baked in its own space; on a bone, where it is on the resting body.
function places(dragon) {
  const body = dragon.root.children[0].children[0], bones = body.skeleton.bones, group = (o, n) => o.children.filter((c) => c.type === "Group" && c.children.length >= n);
  const flame = group(bones[12], 5)[0], head = dragon.orb.parent.children[0], jaw = head.children[3], throat = head.children[5], eyes = group(head, 3), wings = group(bones[5], 16);
  if (bones.length !== 25 || flame.children.length !== 5 || jaw.children[0].type !== "Group" || throat.position.y !== -11 || eyes.length !== 2 || wings.length !== 2) throw new Error("petdragon3d.js is built differently now");
  const own = [...flame.children, head, jaw.children[0], throat, ...[0, 1, 2].flatMap((k) => eyes.map((e) => e.children[k])), ...wings.flatMap((w) => w.children.slice(5, 16))];
  const rest = body.skeleton.boneInverses, at = new Map([...bones, ...own].map((o, i) => [o, i]));
  return { body, bones, eyes, wings, head, at, count: at.size, world: () => [...bones.map((b, i) => b.matrixWorld.clone().multiply(rest[i])), ...own.map((o) => o.matrixWorld.clone())] };
}

// A normal goes with the inverse of a squash.
const leaning = (m) => m.clone().setPosition(0, 0, 0).invert().transpose();
const color = (c, k = 1) => [c.r * k, c.g * k, c.b * k];
const pixels = async (canvas) => new Uint8Array(await (await new Promise((r) => canvas.toBlob(r, "image/png"))).arrayBuffer());

// A vertex, 52 bytes: where it is; its normal and material (16-bit); its place on the hide, its colour or its place on the eye; how the hide is
// there; up to three places it goes with, and how much with the second and third.
export async function dragonShapes(blob, half) {
  const dragon = Pet3D.model; dragon.pose(); dragon.root.updateMatrixWorld(true);
  const all = places(dragon), world = all.world(), groups = { hide: [], solid: [], small: [], eyes: [] }, materials = [], known = new Map(), vertices = []; let count = 0;
  const material = (m) => {
    const lit = m.type !== "MeshBasicMaterial", own = [...color(m.vertexColors ? new THREE.Color(1, 1, 1) : m.color), lit ? 0 : 1, m.metalness ?? 0, m.roughness ?? 1, m.clearcoat ?? 0, m.clearcoatRoughness ?? 0, ...(m.emissive ? color(m.emissive, m.emissiveIntensity) : [0, 0, 0]), 0];
    const what = m.flatShading ? "gem" : m === all.head.children[4].material ? "mouth" : !lit && !m.vertexColors ? "glow" : null, key = what ?? own.join();
    if (!known.has(key)) { known.set(key, materials.length); materials.push(own); }
    return known.get(key);
  };
  dragon.root.traverse((o) => {
    if (!o.isMesh || (all.wings.some((w) => w.children.indexOf(o) >= 0 && w.children.indexOf(o) < 5))) return; // sails and ribs are drawn from their joints
    let node = o; while (node && !all.at.has(node)) node = node.parent;
    const g = o.geometry, a = g.attributes, n = a.position.count, skinned = o.isSkinnedMesh, eye = !!o.material.map, hide = !!a.aHide;
    if (dragon.orb.getObjectById(o.id)) return; // the ball, on its way through
    const place = skinned ? 0 : all.at.get(node), rel = skinned ? new THREE.Matrix4() : world[place].clone().invert().multiply(o.matrixWorld), turn = leaning(rel), look = hide || eye ? 0 : material(o.material);
    const data = new ArrayBuffer(n * 52), v = new DataView(data), p = new THREE.Vector3(), q = new THREE.Vector3();
    for (let i = 0; i < n; i++) {
      const at = i * 52; p.fromBufferAttribute(a.position, i).applyMatrix4(rel); q.fromBufferAttribute(a.normal, i).applyMatrix4(turn).normalize();
      [p.x, p.y, p.z].forEach((x, k) => v.setFloat32(at + k * 4, x, true)); [q.x, q.y, q.z].forEach((x, k) => v.setInt16(at + 12 + k * 2, Math.round(x * 32767), true)); v.setInt16(at + 18, look, true);
      const four = hide ? [0, 1, 2, 3].map((k) => a.aHide.getComponent(i, k)) : eye ? [a.uv.getX(i), a.uv.getY(i), 0, 0] : a.color && o.material.vertexColors ? [a.color.getX(i), a.color.getY(i), a.color.getZ(i), 1] : [1, 1, 1, 1];
      four.forEach((x, k) => v.setFloat32(at + 20 + k * 4, x, true)); if (hide) for (let k = 0; k < 4; k++) v.setUint16(at + 36 + k * 2, half(a.aTone.getComponent(i, k)), true);
      const goes = skinned ? [0, 1, 2].map((k) => a.skinIndex.getComponent(i, k)) : [place, 0, 0], much = skinned ? [1, 2].map((k) => a.skinWeight.getComponent(i, k)) : [0, 0];
      goes.forEach((b, k) => v.setUint8(at + 44 + k, b)); much.forEach((w, k) => v.setUint16(at + 48 + k * 2, Math.round(w * 65535), true));
    }
    const to = hide ? groups.hide : eye ? groups.eyes : o.castShadow ? groups.solid : groups.small;
    for (let i = 0, m = g.index?.count ?? n; i < m; i++) to.push(count + (g.index ? g.index.getX(i) : i));
    vertices.push(new Uint8Array(data)); count += n;
  });
  const bytes = new Uint8Array(count * 52); let o = 0; for (const v of vertices) { bytes.set(v, o); o += v.length; }
  const put = (list) => ({ indices: list.length, indexAt: blob.put(Uint32Array.from(list)) }), [web, rib] = all.wings[0].children;
  const eye = all.eyes[0].children[0].children[0].material, pictures = {};
  const strip = document.createElement("canvas"); strip.width = 256; strip.height = 256 * 6;
  [["iris", {}], ["heart", { eye: "heart" }], ["swirl", { eye: "swirl" }], ["shut", { lid: 0 }], ["happy", { eye: "happy" }], ["cross", { eye: "cross" }]].forEach(([, how], i) => { dragon.pose(how); strip.getContext("2d").drawImage(eye.map.image, 0, 256 * i); });
  dragon.pose();
  for (const [name, canvas] of [["eyes", strip], ["wing", web.material.map.image]]) { const png = await pixels(canvas), padded = new Uint8Array(Math.ceil(png.length / 4) * 4); padded.set(png); pictures[name] = { at: blob.put(padded), bytes: png.length }; }
  return { vertices: count, at: blob.put(bytes), places: all.count, ...Object.fromEntries(Object.entries(groups).map(([k, list]) => [k, put(list)])), web: { ...put([...web.geometry.index.array]), vertices: web.geometry.attributes.position.count }, rib: { ...put([...rib.geometry.index.array]), vertices: rib.geometry.attributes.position.count },
    materials, gem: known.get("gem"), mouth: known.get("mouth"), glow: known.get("glow"), horn: material(rib.material), pictures };
}

// What the prototype shows in a moment, and what it is asked for: how far through the change, its face, its trick, the time.
const UP = [0.12, 0.25, 0.36, 0.45, 0.6, 0.72, 0.8, 0.88, 0.97].map((p) => ({ name: `up ${p}`, p, t: 1 + p }));
const IS = [["idle", 1], ["thinking", 2.3], ["reading", 0.4], ["listening", 3], ["error", 1.7], ["sleeping", 2], ["done", 1], ["love", 1.2], ["dizzy", 0.7], ["dead", 1]].map(([face, t]) => ({ name: face, p: 1, face, t }));
const DOES = [["flip", 0.35], ["flip", 0.6], ["spin", 0.3], ["dance", 0.2], ["dance", 0.56], ["peek", 0.3], ["peek", 0.66], ["dead", 0.5], ["wave", 0.45], ["sulk", 0.4], ["laugh", 0.3]].map(([trick, phase]) => ({ name: `${trick} ${phase}`, p: 1, trick, phase, t: 1.4 }));
const LIVES = ["ruffle", "swish", "peer", "knead", "stretch", "yawn", "hover"].flatMap((trick) => [0.15, 0.4, 0.7, 0.9].map((phase) => ({ name: `${trick} ${phase}`, p: 1, trick, phase, t: 1.4 })));
export const DRAGON = [...UP, ...IS, ...DOES, ...LIVES, { name: "yawn right", p: 1, trick: "yawn", phase: 0.45, t: 2, facing: -1 }, { name: "hover right", p: 1, trick: "hover", phase: 0.5, t: 2, facing: -1 }, { name: "speaking", p: 1, face: "speaking", t: 1 }, { name: "blink", p: 1, face: "idle", t: 5.08 }, { name: "right", p: 1, face: "idle", t: 1, facing: -1, look: [0.7, -0.5] }, { name: "turning", p: 1, face: "idle", t: 1, facing: -0.4, look: [0.3, 0.8] }];

export async function dragonMoments(each) {
  const P = Pet, T = PetPlay, G = PetGear, show = Pet3D.dragon, all = places(Pet3D.model), out = [];
  G.on = G.frozen = true;
  for (const m of DRAGON) {
    let asked; Pet3D.dragon = (px, how, stands, dir) => { const mouth = show(px, how, stands, dir); asked = { how: { ...how }, stands: { ...stands }, dir, mouth: [mouth.x, mouth.y].map((v) => v / px * 440 - 160) }; return mouth; };
    G.face = m.facing ?? 1; G.look = m.look ?? [0, 0]; G.p = m.p;
    const trick = T.moves[m.trick], up = T.moves.gearUp;
    P.over = m.p < 1 ? up.face(m.p) : trick ? trick.face(m.phase) ?? "idle" : m.face; P.drawn = null; P.face();
    T.pose(m.p < 1 ? up.at(m.p) : trick ? { ...trick.at(m.phase), trick: m.trick, phase: m.phase } : {}); G.pose(m.p, m.t);
    const { how, stands, dir, mouth } = asked, points = (rib, ring) => [0, 1, 2].map((k) => { let s = 0; for (let j = 0; j < 10; j++) s += rib.geometry.attributes.position.getComponent(ring * 10 + j, k); return +(s / 10).toFixed(4); });
    const ball = Pet3D.model.orb.children[0]?.children[0]?.children[0]?.children[0]; ball?.skeleton.update();
    out.push({ name: m.name, p: m.p, t: m.t, face: P.over, trick: m.trick ?? null, phase: m.phase ?? 0, facing: m.facing ?? 1, look: m.look ?? [0, 0],
      stance: { x: stands.x, y: stands.y, rot: stands.rot, sx: stands.sx, sy: stands.sy, turn: stands.turn, paws: stands.paws, lying: stands.lying ?? 0 },
      how: Object.fromEntries(["wings", "flap", "lift", "nod", "jaw", "paw", "hide", "lid", "wag", "twist", "tail", "pitch", "coil", "knead", "step"].map((k) => [k, +(how[k] ?? 0).toFixed(5)])), fly: how.motion?.fly ?? 0, fire: how.fire, gaze: how.look, dir, mouth,
      places: all.world().map(numbers), orb: numbers(Pet3D.model.orb.matrixWorld), ball: ball ? [0, 1, 2].map((i) => numbers(new THREE.Matrix4().fromArray(ball.skeleton.boneMatrices, i * 16))) : null,
      wings: all.wings.map((w) => w.visible ? { frame: numbers(w.matrixWorld), middles: w.children.slice(1, 5).map((r) => points(r, 8)), tips: w.children.slice(1, 5).map((r) => points(r, 16)) } : null) });
    await each?.(m.name, Pet3D.canvas, document.querySelector(".pet-dragon"));
  }
  Pet3D.dragon = show; G.frozen = false;
  return out;
}

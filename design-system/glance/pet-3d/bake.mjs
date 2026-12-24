// Takes the 3D pet's shapes out of the prototype (../prototype/petball3d.js and petdragon3d.js), which stays the source of its look:
//   node design-system/glance/pet-3d/bake.mjs [folder for pictures]
// writes Web/pet-3d/ball.pet and dragon.pet (what Glance Studio draws), and rig.json and dragon.json here (what the tests compare the app's own
// sums with).
// Needs Playwright's Chromium (npx playwright install chromium-headless-shell). Run it again after a change to the prototype's pet.
import { spawn } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";

// Half of the prototype's detail: at the pet's biggest size nobody can tell them apart, and it is a quarter of the triangles.
const DETAIL = 2;
const HERE = import.meta.dirname, ROOT = path.resolve(HERE, "../../.."), pictures = process.argv[2] && path.resolve(process.argv[2]);
const TYPES = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".json": "application/json", ".m4a": "audio/mp4", ".woff2": "font/woff2" };
const place = (name) => (name.endsWith(".json") ? path.join(HERE, name) : name.endsWith(".png") ? path.join(pictures, name) : path.join(ROOT, "Web/pet-3d", name));

const server = http.createServer((q, s) => {
  const p = path.normalize(decodeURIComponent(new URL(q.url, "http://x").pathname));
  if (q.method === "POST" && p.startsWith("/save/")) {
    const parts = [];
    q.on("data", (d) => parts.push(d)).on("end", () => { const to = place(path.basename(p)); fs.mkdirSync(path.dirname(to), { recursive: true }); fs.writeFileSync(to, Buffer.concat(parts)); s.end(); });
    return;
  }
  const file = /^\/(design-system|Web)\//.test(p) ? path.join(ROOT, p) : null;
  if (!file || !fs.existsSync(file) || fs.statSync(file).isDirectory()) return s.writeHead(404).end();
  s.writeHead(200, { "content-type": TYPES[path.extname(file)] || "application/octet-stream" });
  if (!p.endsWith("/petsculpt.js")) return fs.createReadStream(file).pipe(s);
  const text = fs.readFileSync(file, "utf8"), start = "export function skin(f, lo, hi, h) {";
  if (!text.includes(start)) throw new Error("petsculpt.js: skin() has changed, so its detail can't be set");
  s.end(text.replace(start, `${start} h *= ${DETAIL};`));
});
await new Promise((r) => server.listen(0, "127.0.0.1", r));

const cache = path.join(os.homedir(), "Library/Caches/ms-playwright"), build = fs.readdirSync(cache).filter((d) => d.startsWith("chromium_headless_shell-")).sort().at(-1);
const profile = path.join(os.tmpdir(), "glance-pet-bake"); // the same one each time
const chrome = spawn(path.join(cache, build, "chrome-headless-shell-mac-arm64/chrome-headless-shell"), ["--remote-debugging-port=0", `--user-data-dir=${profile}`, "--use-angle=metal", "--window-size=1400,900", "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
let failed = null;
try {
  const url = await new Promise((r, no) => { let t = ""; chrome.stderr.on("data", (d) => { t += d; const m = t.match(/ws:\/\/\S+/); if (m) r(m[0]); }); setTimeout(() => no(new Error(`no browser: ${t}`)), 15000).unref(); });
  const socket = new WebSocket(url), waiting = new Map(); let id = 0;
  await new Promise((r) => (socket.onopen = r));
  socket.onmessage = (e) => { const m = JSON.parse(e.data); if (m.id) { waiting.get(m.id)?.(m); waiting.delete(m.id); } else if (m.method === "Runtime.exceptionThrown") console.error("page:", m.params.exceptionDetails.exception?.description); };
  const send = (method, params = {}, sessionId) => new Promise((r) => { waiting.set(++id, r); socket.send(JSON.stringify({ id, method, params, sessionId })); });
  const { result: { targetId } } = await send("Target.createTarget", { url: "about:blank" }), { result: { sessionId } } = await send("Target.attachToTarget", { targetId, flatten: true });
  await send("Runtime.enable", {}, sessionId);
  const home = `http://127.0.0.1:${server.address().port}/design-system/glance/`;
  await send("Page.navigate", { url: `${home}prototype/index.html?proto=1&desk=1&play=1&petsize=120` }, sessionId);
  const run = (expression) => send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true }, sessionId);
  for (let i = 0; i < 100 && !(await run("!!window.Pet3D")).result?.result?.value; i++) await new Promise((r) => setTimeout(r, 100));
  const done = await run(`import("${home}pet-3d/page.js").then((m) => m.default({ pictures: ${!!pictures} }))`);
  if (done.result.exceptionDetails) throw new Error(done.result.exceptionDetails.exception?.description);
  console.log(JSON.stringify(done.result.result.value));
  socket.close();
} catch (error) { failed = error; }
chrome.kill(); server.close();
if (failed) { console.error(failed); process.exit(1); }
process.exit(0);

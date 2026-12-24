import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";

test("the themes the extension ships resolve", () => {
  const root = path.join(__dirname, "..", "..");
  const manifest = JSON.parse(fs.readFileSync(path.join(root, "package.json"), "utf8"));
  assert.ok(manifest.contributes.themes.length > 0);
  for (const { path: start } of manifest.contributes.themes as { path: string }[]) {
    // Each theme and every file it includes exists and parses.
    let file: string | undefined = path.join(root, start);
    while (file) {
      const theme = JSON.parse(fs.readFileSync(file, "utf8"));
      file = theme.include ? path.join(path.dirname(file), theme.include) : undefined;
    }
  }
});

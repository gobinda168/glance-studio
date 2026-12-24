/// What Claude's `web_*` tools run in a page (spec 2026-11-24-browser-column-design.md §4), in a content world of its own:
/// the page can't see or change it. Each call sends the whole source; the first one in a document sets it up.
public enum WebAgentScript {
  /// Keep the `WKContentWorld` made from this: WebKit drops one nothing refers to, and every ref with it.
  public static let world = "glance-claude"

  /// `callAsyncJavaScript`'s body; `op` and `args` are its arguments, the result is JSON text.
  public static let body = source + "\nreturn JSON.stringify(await globalThis.__glanceClaude[op](args) ?? null);"

  static let source = #"""
  globalThis.__glanceClaude ??= (() => {
    const byRef = new Map(), refs = new WeakMap(), LIMIT = 40000;
    let next = 1;
    const clean = (s) => (s || "").replace(/\s+/g, " ").trim();
    const NATIVE = new Set(["A", "BUTTON", "INPUT", "SELECT", "TEXTAREA", "SUMMARY"]);
    const ROLES = new Set(["button", "link", "checkbox", "radio", "tab", "menuitem", "menuitemcheckbox", "menuitemradio",
      "option", "switch", "combobox", "textbox", "searchbox", "slider", "treeitem"]);
    const SKIP = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "SVG", "HEAD"]);

    const refOf = (el) => {
      let n = refs.get(el);
      if (!n) { n = next++; refs.set(el, n); byRef.set(n, new WeakRef(el)); }
      return n;
    };
    const find = (n) => { const el = byRef.get(n)?.deref(); return el?.isConnected ? el : null; };
    const editable = (el) => el.isContentEditable && !el.parentElement?.isContentEditable;
    const interactive = (el) => {
      if (el.tagName === "A") return el.hasAttribute("href") || ROLES.has(el.getAttribute("role"));
      if (el.tagName === "INPUT") return el.type !== "hidden";
      return NATIVE.has(el.tagName) || ROLES.has(el.getAttribute("role")) || editable(el) || el.hasAttribute("onclick")
        || (el.hasAttribute("tabindex") && el.tabIndex >= 0);
    };
    const shown = (el) => {
      if (!el.checkVisibility || el.checkVisibility({ checkVisibilityCSS: true })) return true;
      return el.ownerDocument.defaultView.getComputedStyle(el).display === "contents";
    };
    const role = (el) => {
      const given = el.getAttribute("role");
      if (given) return given;
      if (editable(el)) return "textbox";
      if (el.tagName === "INPUT") {
        if (["submit", "button", "reset", "image"].includes(el.type)) return "button";
        return ["checkbox", "radio"].includes(el.type) ? el.type : "input";
      }
      return { A: "link", BUTTON: "button", SELECT: "select", TEXTAREA: "textbox", SUMMARY: "button" }[el.tagName] || "element";
    };
    const name = (el) => {
      const by = (el.getAttribute("aria-labelledby") || "").split(/\s+/).filter(Boolean)
        .map((id) => el.getRootNode().getElementById?.(id)?.textContent).join(" ");
      const field = ["INPUT", "SELECT", "TEXTAREA"].includes(el.tagName);
      const button = el.tagName === "INPUT" && role(el) === "button";
      return clean(by) || clean(el.getAttribute("aria-label"))
        || (button ? clean(el.value || el.alt || (el.type === "submit" ? "Submit" : "")) : "")
        || (field ? clean([...(el.labels || [])].map((l) => l.textContent).join(" ")) : editable(el) ? "" : clean(el.innerText))
        || clean(el.getAttribute("placeholder") || el.getAttribute("aria-placeholder"))
        || clean(el.querySelector?.("img[alt]")?.alt || el.querySelector?.("svg title")?.textContent)
        || clean(el.title) || (field ? clean(el.name) : "");
    };
    const isPassword = (el) => el.tagName === "INPUT" && (el.type === "password" || /password/.test(el.autocomplete || ""));
    const isCard = (el) => el.tagName === "INPUT"
      && (/^cc-(number|csc|exp)/.test(el.autocomplete || "") || /card.?(number|num|no)\b|\bcvc\b|\bcvv\b/i.test(`${el.name} ${el.id} ${name(el)}`));
    const submitsForm = (el) => !!el.form && ((el.tagName === "BUTTON" && el.type === "submit")
      || (el.tagName === "INPUT" && ["submit", "image"].includes(el.type)));
    const facts = (el) => {
      const form = el.form || el.closest?.("form");
      const button = form && [...form.elements].find((e) => submitsForm(e) && !e.disabled);
      return { role: role(el), type: el.type || "", name: name(el).slice(0, 500), submits: submitsForm(el), password: isPassword(el),
        card: isCard(el), multiline: el.tagName === "TEXTAREA" || !!el.isContentEditable, inForm: !!form,
        formButton: button ? name(button).slice(0, 500) : "", formPosts: form?.method === "post",
        disabled: !!el.disabled || el.getAttribute("aria-disabled") === "true", host: el.ownerDocument.location.host };
    };
    const line = (el) => {
      const r = role(el), tag = el.tagName, bits = [`[REF${refOf(el)}] ${r} ${JSON.stringify(name(el).slice(0, 160))}`];
      if (["checkbox", "radio"].includes(el.type)) bits.push(el.checked ? "checked" : "unchecked");
      else if (tag === "SELECT") bits.push("= " + JSON.stringify(clean(el.selectedOptions[0]?.textContent)),
        "options: " + [...el.options].slice(0, 30).map((o) => clean(o.textContent)).join(" | "));
      else if (r === "input" || tag === "TEXTAREA") bits.push(isPassword(el) || isCard(el) ? (el.value ? "= •••" : '= ""')
        : "= " + JSON.stringify(el.value.slice(0, 400)));
      else if (editable(el)) bits.push("= " + JSON.stringify(clean(el.innerText).slice(0, 400)));
      for (const a of ["aria-expanded", "aria-selected", "aria-checked", "aria-pressed"]) {
        if (el.hasAttribute(a)) bits.push(`${a.slice(5)}=${el.getAttribute(a)}`);
      }
      if (tag === "A" && el.href) {
        const same = el.origin === el.ownerDocument.location.origin;
        bits.push("→ " + (same ? el.pathname + el.search + el.hash : el.href).slice(0, 200));
      }
      if (facts(el).disabled) bits.push("(disabled)");
      return bits.join(" ");
    };

    const snapshot = ({ scope, from, tab }) => {
      next = Math.max(next, from || 1);
      const root = scope ? find(scope) : document.body;
      if (!root) return { gone: true, next };
      const lines = [];
      let buffer = "", size = 0, full = false;
      const add = (text) => { if (size + text.length > LIMIT) { full = true; return; } lines.push(text); size += text.length + 1; };
      const flush = () => { const t = clean(buffer); buffer = ""; if (t && t !== "-" && !/^#+$/.test(t)) add(t); };
      const walk = (node) => {
        if (full) return;
        if (node.nodeType === 3) { buffer += node.nodeValue; return; }
        if (node.nodeType !== 1 || SKIP.has(node.tagName.toUpperCase()) || !shown(node)) return;
        const tag = node.tagName;
        if (tag === "IFRAME" || tag === "FRAME") {
          flush();
          let inner = null;
          try { inner = node.contentDocument?.body; } catch {}
          if (inner) { add("frame:"); walk(inner); flush(); } else if (node.src) add(`(a frame from ${URL.parse?.(node.src)?.host || "another site"}: not readable)`);
          return;
        }
        if (tag === "BR") { flush(); return; }
        if (tag === "IMG") { if (clean(node.alt)) buffer += ` (image: ${clean(node.alt)}) `; if (!interactive(node)) return; }
        if (interactive(node)) {
          flush();
          add(line(node).replace("REF", `${tab}.`));
          if (NATIVE.has(tag) || editable(node) || ![...node.querySelectorAll("*")].some(interactive)) return;
        }
        const block = !/^(inline|contents)/.test(node.ownerDocument.defaultView.getComputedStyle(node).display);
        if (block) flush();
        const heading = /^H([1-6])$/.exec(tag);
        if (heading) buffer = "#".repeat(+heading[1]) + " "; else if (tag === "LI") buffer = "- ";
        const children = tag === "SLOT" && node.assignedNodes().length ? node.assignedNodes() : (node.shadowRoot || node).childNodes;
        for (const child of children) walk(child);
        if (block) flush(); else if (/^T[DH]$/.test(tag)) buffer += " | ";
      };
      walk(root);
      flush();
      return { text: lines.join("\n"), truncated: full, next };
    };

    // The element an action is on, unless it went away, is disabled, or isn't what the user was shown.
    const target = ({ ref, expect }) => {
      const el = ref ? find(ref) : active();
      if (!el) return { fail: { gone: true } };
      const now = facts(el);
      if (expect && JSON.stringify(now) !== JSON.stringify(facts2(expect, now))) return { fail: { changed: true } };
      return now.disabled ? { fail: { disabled: true } } : { el };
    };
    // `expect` in this object's key order.
    const facts2 = (expect, now) => Object.fromEntries(Object.keys(now).map((k) => [k, expect[k]]));
    const active = () => {
      let el = document.activeElement;
      for (;;) {
        let inner = el?.shadowRoot?.activeElement;
        try { inner ??= el?.contentDocument?.activeElement; } catch {}
        if (!inner) return el || document.body;
        el = inner;
      }
    };
    const press = (el) => {
      const view = el.ownerDocument.defaultView, box = el.getBoundingClientRect();
      const at = { bubbles: true, cancelable: true, composed: true, view, button: 0, clientX: box.x + box.width / 2, clientY: box.y + box.height / 2 };
      // A link that would open a window stays in this tab, where Claude can follow it.
      const link = el.closest?.("a[target]"), kept = link?.target;
      if (link) link.target = "_self";
      el.dispatchEvent(new view.PointerEvent("pointerdown", { ...at, isPrimary: true, pointerId: 1, buttons: 1 }));
      el.dispatchEvent(new view.MouseEvent("mousedown", { ...at, buttons: 1 }));
      el.focus?.({ preventScroll: true });
      el.dispatchEvent(new view.PointerEvent("pointerup", { ...at, isPrimary: true, pointerId: 1 }));
      el.dispatchEvent(new view.MouseEvent("mouseup", at));
      el.click();
      if (link) setTimeout(() => { link.target = kept; }, 0);
    };
    const click = (args) => {
      const { el, fail } = target(args);
      if (fail) return fail;
      el.scrollIntoView({ block: "center", inline: "nearest", behavior: "instant" });
      const box = el.getBoundingClientRect();
      const top = el.getRootNode().elementFromPoint?.(box.x + box.width / 2, box.y + box.height / 2);
      const covered = top && !el.contains(top) && !top.contains(el) ? name(top).slice(0, 80) || top.tagName.toLowerCase() : null;
      press(el);
      return { ok: true, covered };
    };
    const setValue = (el, value) => {
      const view = el.ownerDocument.defaultView;
      const proto = { INPUT: view.HTMLInputElement, TEXTAREA: view.HTMLTextAreaElement, SELECT: view.HTMLSelectElement }[el.tagName].prototype;
      Object.getOwnPropertyDescriptor(proto, "value").set.call(el, value);
      el.dispatchEvent(new view.InputEvent("input", { bubbles: true, composed: true, inputType: "insertReplacementText", data: value }));
      el.dispatchEvent(new view.Event("change", { bubbles: true }));
    };
    const type = (args) => {
      const { el, fail } = target(args);
      if (fail) return fail;
      el.scrollIntoView({ block: "center", behavior: "instant" });
      el.focus({ preventScroll: true });
      if (el.isContentEditable) {
        el.ownerDocument.getSelection().selectAllChildren(el);
        el.ownerDocument.execCommand(args.text ? "insertText" : "delete", false, args.text);
      } else if (el.tagName === "TEXTAREA" || (el.tagName === "INPUT" && !["file", "checkbox", "radio", "submit", "button", "image", "reset"].includes(el.type))) {
        setValue(el, args.text);
      } else {
        return { error: "That isn't a text field." };
      }
      return args.submit ? key({ key: "Enter" }) : { ok: true };
    };
    const select = (args) => {
      const { el, fail } = target(args);
      if (fail) return fail;
      if (el.tagName !== "SELECT") return { error: "That isn't a select; click it and pick from what opens." };
      const wanted = clean(args.value);
      const option = [...el.options].find((o) => clean(o.textContent) === wanted) || [...el.options].find((o) => o.value === args.value);
      if (!option) return { error: "No such option. It has: " + [...el.options].slice(0, 50).map((o) => clean(o.textContent)).join(" | ") };
      setValue(el, option.value);
      return { ok: true };
    };
    const CODES = { Enter: 13, Escape: 27, Tab: 9, Space: 32, ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, Backspace: 8, PageUp: 33, PageDown: 34, End: 35, Home: 36 };
    const key = (args) => {
      const { el, fail } = target(args);
      if (fail) return fail;
      const parts = args.key.split("+"), code = parts.pop(), view = el.ownerDocument.defaultView, doc = el.ownerDocument;
      const has = (m) => parts.some((p) => p.toLowerCase() === m);
      const init = { key: code === "Space" ? " " : code, code, keyCode: CODES[code], which: CODES[code], bubbles: true, cancelable: true, composed: true, view,
        metaKey: has("meta"), ctrlKey: has("control"), altKey: has("alt"), shiftKey: has("shift") };
      let go = el.dispatchEvent(new view.KeyboardEvent("keydown", init));
      if (go && (code === "Enter" || code === "Space")) go = el.dispatchEvent(new view.KeyboardEvent("keypress", init));
      // What the browser itself does for a real key press.
      if (go) {
        const field = el.tagName === "INPUT" && !["checkbox", "radio", "button", "submit", "reset", "image"].includes(el.type);
        const page = view.innerHeight * 0.9;
        if (code === "Enter") {
          if (field) el.form?.requestSubmit();
          else if (el.isContentEditable) doc.execCommand("insertParagraph");
          else if (el.tagName === "TEXTAREA") doc.execCommand("insertText", false, "\n");
          else if (el !== doc.body) press(el);
        } else if (code === "Space") {
          if (field || el.isContentEditable || el.tagName === "TEXTAREA") doc.execCommand("insertText", false, " ");
          else if (el === doc.body) view.scrollBy(0, page); else press(el);
        } else if (code === "Backspace") {
          if (field || el.isContentEditable || el.tagName === "TEXTAREA") doc.execCommand("delete");
        } else if (code === "Tab") {
          const stops = [...doc.querySelectorAll("*")].filter((e) => interactive(e) && e.tabIndex >= 0 && !e.disabled && shown(e));
          const at = stops.indexOf(el), step = has("shift") ? -1 : 1;
          stops[(at + step + stops.length) % stops.length]?.focus();
        } else if (code === "PageDown") view.scrollBy(0, page);
        else if (code === "PageUp") view.scrollBy(0, -page);
        else if (code === "Home" && el === doc.body) view.scrollTo(0, 0);
        else if (code === "End" && el === doc.body) view.scrollTo(0, doc.documentElement.scrollHeight);
      }
      el.dispatchEvent(new view.KeyboardEvent("keyup", init));
      return { ok: true };
    };
    const scroll = ({ ref, by }) => {
      if (ref) {
        const el = find(ref);
        if (!el) return { gone: true };
        el.scrollIntoView({ block: "center", behavior: "instant" });
        return { ok: true };
      }
      const room = (e) => e.scrollHeight > e.clientHeight + 4;
      const root = document.scrollingElement || document.documentElement;
      // An app whose page itself doesn't scroll: the biggest pane that does.
      const pane = room(root) ? root : [...document.querySelectorAll("*")].filter((e) => room(e)
        && /auto|scroll/.test(getComputedStyle(e).overflowY)).sort((a, b) => b.clientHeight * b.clientWidth - a.clientHeight * a.clientWidth)[0] || root;
      pane.scrollBy({ top: by, behavior: "instant" });
      return { ok: true, top: Math.round(pane.scrollTop), height: pane.scrollHeight, view: pane.clientHeight };
    };
    const box = ({ ref }) => {
      const el = find(ref);
      if (!el) return { gone: true };
      el.scrollIntoView({ block: "center", behavior: "instant" });
      const r = el.getBoundingClientRect();
      let { x, y } = r;
      for (let f = el.ownerDocument.defaultView.frameElement; f; f = f.ownerDocument.defaultView.frameElement) {
        const outer = f.getBoundingClientRect();
        x += outer.x; y += outer.y;
      }
      return { x, y, width: r.width, height: r.height };
    };
    // Current password and card values never go back, as text or inside JSON text.
    const redact = ({ text }) => {
      for (const el of document.querySelectorAll("input")) {
        if (!el.value || !(isPassword(el) || isCard(el))) continue;
        for (const form of [JSON.stringify(el.value).slice(1, -1), el.value]) text = text.replaceAll(form, "•••");
      }
      return { text };
    };
    return { snapshot, click, type, select, key, scroll, box, redact,
      facts: ({ ref }) => { const el = ref ? find(ref) : active(); return el ? { facts: facts(el) } : { gone: true }; },
      hasText: ({ text }) => ({ found: clean(document.body?.innerText).toLowerCase().includes(clean(text).toLowerCase()) }) };
  })();
  """#
}

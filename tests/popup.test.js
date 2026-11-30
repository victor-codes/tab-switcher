import { test } from "node:test";
import assert from "node:assert/strict";
import { clearData, editProblem, loadSettings, openApp, saveSetting, shownShortcuts, NO_APP } from "../extension/core/popup.js";
import { DEFAULT_SETTINGS, normalizeSettings } from "../extension/core/store.js";
import { DEFAULT_SHORTCUTS } from "../extension/core/shortcuts.js";

/** A fake `browser` whose native handler is `onNative(message)`, recording what was sent. */
function fakeApi({ onNative, onMessage, local = {} } = {}) {
  const sent = [];
  const messages = [];
  return {
    sent,
    messages,
    local,
    runtime: {
      async sendNativeMessage(app, message) {
        assert.equal(app, "application.id");
        sent.push(message);
        if (!onNative) throw new Error("no native app");
        return onNative(message);
      },
      async sendMessage(message) {
        messages.push(message);
        return onMessage ? onMessage(message) : undefined;
      },
    },
    storage: {
      local: {
        async get(keys) {
          const out = {};
          for (const k of [].concat(keys)) if (k in local) out[k] = structuredClone(local[k]);
          return out;
        },
        async set(obj) {
          Object.assign(local, structuredClone(obj));
        },
      },
    },
  };
}

const appSettings = { ...DEFAULT_SETTINGS, overlay: false, maxItems: 6 };

test("editProblem: accepts the app's own values and refuses anything it would refuse", () => {
  assert.equal(editProblem({ overlay: false }), "");
  assert.equal(editProblem({ panel: true, previews: false }), "");
  assert.equal(editProblem({ maxItems: 4 }), "");
  assert.equal(editProblem({ maxItems: 12 }), "");
  assert.equal(editProblem({ shortcuts: DEFAULT_SHORTCUTS }), "");
  assert.match(editProblem({}), /Nothing/);
  assert.match(editProblem(null), /Nothing/);
  assert.match(editProblem({ overlay: "yes" }), /true or false/);
  assert.match(editProblem({ maxItems: 3 }), /4 to 12/);
  assert.match(editProblem({ maxItems: 13 }), /4 to 12/);
  assert.match(editProblem({ maxItems: 6.5 }), /4 to 12/);
  assert.match(editProblem({ theme: "dark" }), /Unknown setting/);
  // The extension's own store allows 2–50; the app does not.
  assert.match(editProblem({ maxItems: 20 }), /4 to 12/);
});

test("editProblem: shortcut pairs follow the shared rules", () => {
  const same = { next: DEFAULT_SHORTCUTS.next, prev: DEFAULT_SHORTCUTS.next };
  assert.match(editProblem({ shortcuts: same }), /same shortcut/);
  const noHold = {
    next: { ctrl: true, alt: false, shift: false, meta: false, code: "Tab" },
    prev: { ctrl: false, alt: true, shift: false, meta: false, code: "Tab" },
  };
  assert.match(editProblem({ shortcuts: noHold }), /share Control, Option or Command/);
  assert.match(editProblem({ shortcuts: { next: { code: "Tab" }, prev: DEFAULT_SHORTCUTS.prev } }), /needs Control/);
});

test("loadSettings: shows the app's settings and copies them into storage.local", async () => {
  const api = fakeApi({ onNative: () => ({ settings: appSettings, clearToken: null }), local: { settings: DEFAULT_SETTINGS } });
  const { settings, fromApp } = await loadSettings(api);
  assert.equal(fromApp, true);
  assert.deepEqual(settings, normalizeSettings(appSettings));
  assert.deepEqual(api.local.settings, normalizeSettings(appSettings));
  assert.deepEqual(api.sent, [{ type: "settings:get" }]);
});

test("loadSettings: without the app, shows what the extension last stored", async () => {
  const api = fakeApi({ local: { settings: appSettings } });
  const { settings, fromApp } = await loadSettings(api);
  assert.equal(fromApp, false);
  assert.deepEqual(settings, normalizeSettings(appSettings));
  const empty = await loadSettings(fakeApi({ onNative: () => ({ settings: null, clearToken: null }) }));
  assert.deepEqual(empty, { settings: normalizeSettings(undefined), fromApp: false });
});

test("loadSettings: leaves the clear token to the background", async () => {
  const api = fakeApi({ onNative: () => ({ settings: appSettings, clearToken: "new" }), local: { clearToken: "old" } });
  await loadSettings(api);
  assert.equal(api.local.clearToken, "old");
});

test("saveSetting: sends only the change, then stores what the app saved", async () => {
  const saved = { ...appSettings, previews: false };
  const api = fakeApi({ onNative: () => ({ settings: saved }), local: { settings: appSettings } });
  const result = await saveSetting(api, { previews: false });
  assert.deepEqual(result, { settings: normalizeSettings(saved) });
  assert.deepEqual(api.sent, [{ type: "settings:set", settings: { previews: false } }]);
  assert.deepEqual(api.local.settings, normalizeSettings(saved));
});

test("saveSetting: an invalid change is refused before it reaches the app", async () => {
  const api = fakeApi({ onNative: () => ({ settings: appSettings }) });
  assert.match((await saveSetting(api, { maxItems: 99 })).error, /4 to 12/);
  assert.deepEqual(api.sent, []);
});

test("saveSetting: the app's refusal and an unreachable app are reported; nothing is stored", async () => {
  const refused = fakeApi({ onNative: () => ({ error: "Nope." }), local: { settings: appSettings } });
  assert.deepEqual(await saveSetting(refused, { overlay: true }), { error: "Nope." });
  assert.deepEqual(refused.local.settings, appSettings);
  assert.deepEqual(await saveSetting(fakeApi(), { overlay: true }), { error: NO_APP });
  assert.deepEqual(await saveSetting(fakeApi({ onNative: () => undefined }), { overlay: true }), { error: NO_APP });
  assert.deepEqual(await saveSetting(fakeApi({ onNative: () => ({}) }), { overlay: true }), { error: NO_APP });
});

test("clearData: tells the app, clears in the background, and records the token so it is not cleared twice", async () => {
  const api = fakeApi({
    onNative: (m) => (m.type === "data:clear" ? { clearToken: "t1" } : {}),
    onMessage: (m) => (m.type === "data:clear" ? { ok: true } : undefined),
    local: { clearToken: "t0" },
  });
  assert.deepEqual(await clearData(api), { ok: true });
  assert.deepEqual(api.sent, [{ type: "data:clear" }]);
  assert.deepEqual(api.messages, [{ type: "data:clear" }]);
  assert.equal(api.local.clearToken, "t1");
});

test("clearData: still clears the extension without the app; reports a failed clear", async () => {
  const noApp = fakeApi({ onMessage: () => ({ ok: true }), local: { clearToken: "t0" } });
  assert.deepEqual(await clearData(noApp), { ok: true });
  assert.equal(noApp.local.clearToken, "t0");
  const failed = fakeApi({ onNative: () => ({ clearToken: "t1" }), onMessage: () => ({ ok: false, error: "disk" }), local: {} });
  assert.deepEqual(await clearData(failed), { error: "disk" });
  assert.equal(failed.local.clearToken, undefined);
  assert.match((await clearData(fakeApi({ onNative: () => ({}) }))).error, /Couldn’t clear/);
});

test("openApp: true only when the handler opened it", async () => {
  assert.equal(await openApp(fakeApi({ onNative: (m) => (m.type === "app:open" ? { opened: true } : {}) })), true);
  assert.equal(await openApp(fakeApi({ onNative: () => ({ opened: false }) })), false);
  assert.equal(await openApp(fakeApi()), false);
});

test("shownShortcuts: always a usable pair", () => {
  assert.deepEqual(shownShortcuts(undefined), { next: { ...DEFAULT_SHORTCUTS.next }, prev: { ...DEFAULT_SHORTCUTS.prev } });
  const alt = {
    next: { ctrl: false, alt: true, shift: false, meta: false, code: "KeyQ" },
    prev: { ctrl: false, alt: true, shift: true, meta: false, code: "KeyQ" },
  };
  assert.deepEqual(shownShortcuts({ shortcuts: alt }), alt);
});

// Tab Switcher core/popup.js — what the toolbar popover (popup/popup.js) does, without the DOM.
//
// The settings live in the Tab Switcher app's App Group. The popover reads them through the
// native handler (`settings:get`, as core/appsync.js does) and edits them with
// `{ type: "settings:set", settings: { <only the changed keys> } }`; the handler checks each
// value as the app does, saves, tells the running app, and replies { settings } or { error }.
// The popover then copies the saved settings into storage.local, which the background
// already watches (onStorageChanged), so both sides change at once.
//
// Shortcuts are shown, not recorded: while Safari is in front the app has claimed them
// (ShortcutAgent.swift), so the key presses never reach a page, this one included. The popover
// opens the app to change them (`app:open`).

import { planSync, CLEAR_TOKEN_KEY } from "./appsync.js";
import { SETTINGS_KEY, normalizeSettings } from "./store.js";
import { normalizeShortcuts, pairProblem, normalizeShortcut } from "./shortcuts.js";

export const MAX_ITEMS_MIN = 4;
export const MAX_ITEMS_MAX = 12;
export const NO_APP = "Couldn’t reach the Tab Switcher app. Open it once, then try again.";

const native = (api, message) => api.runtime.sendNativeMessage("application.id", message);

/**
 * Check one change before sending it (the handler checks again). Returns "" when it can be
 * sent, or why not, in the app's words.
 */
export function editProblem(patch) {
  if (!patch || typeof patch !== "object" || Object.keys(patch).length === 0) return "Nothing to change.";
  for (const [key, value] of Object.entries(patch)) {
    if (key === "overlay" || key === "previews" || key === "panel") {
      if (typeof value !== "boolean") return `${key} must be true or false.`;
    } else if (key === "maxItems") {
      if (!Number.isInteger(value) || value < MAX_ITEMS_MIN || value > MAX_ITEMS_MAX) {
        return `Tabs shown must be ${MAX_ITEMS_MIN} to ${MAX_ITEMS_MAX}.`;
      }
    } else if (key === "shortcuts") {
      const problem = pairProblem(normalizeShortcut(value?.next), normalizeShortcut(value?.prev));
      if (problem) return problem;
    } else {
      return `Unknown setting ${key}.`;
    }
  }
  return "";
}

/**
 * The settings to show when the popover opens: the app's (copied into storage.local when they
 * differ, like the background's sync) or, when the app can't be reached, what the extension
 * last stored. Resolves to { settings, fromApp }.
 */
export async function loadSettings(api) {
  const got = (await api.storage.local.get([SETTINGS_KEY]).catch(() => ({}))) || {};
  let reply;
  try {
    reply = await native(api, { type: "settings:get" });
  } catch {
    reply = undefined;
  }
  const plan = planSync(reply, { settings: got[SETTINGS_KEY] });
  if (plan.settings) await api.storage.local.set({ [SETTINGS_KEY]: plan.settings }).catch(() => undefined);
  const fromApp = !!(reply && typeof reply === "object" && reply.settings && typeof reply.settings === "object");
  return { settings: fromApp ? normalizeSettings(reply.settings) : normalizeSettings(got[SETTINGS_KEY]), fromApp };
}

/** Save one change. Resolves to { settings } (what was saved) or { error }. Never rejects. */
export async function saveSetting(api, patch) {
  const problem = editProblem(patch);
  if (problem) return { error: problem };
  let reply;
  try {
    reply = await native(api, { type: "settings:set", settings: patch });
  } catch {
    return { error: NO_APP };
  }
  if (!reply || typeof reply !== "object") return { error: NO_APP };
  if (typeof reply.error === "string") return { error: reply.error };
  if (!reply.settings || typeof reply.settings !== "object") return { error: NO_APP };
  const settings = normalizeSettings(reply.settings);
  try {
    await api.storage.local.set({ [SETTINGS_KEY]: settings });
  } catch {
    // Saved in the app; the background picks it up the next time Safari becomes active.
  }
  return { settings };
}

/** The shortcuts to show (always a usable pair). */
export function shownShortcuts(settings) {
  return normalizeShortcuts(settings?.shortcuts);
}

/**
 * "Clear…": tell the app (it forgets its snapshots and records the request), then have the
 * background delete previews, icons and recent tabs now. Resolves to { ok: true } or { error }.
 */
export async function clearData(api) {
  let token = null;
  try {
    const reply = await native(api, { type: "data:clear" });
    if (reply && typeof reply.clearToken === "string" && reply.clearToken) token = reply.clearToken;
  } catch {
    // No app: the extension's own data can still be cleared.
  }
  let result;
  try {
    result = await api.runtime.sendMessage({ type: "data:clear" });
  } catch {
    result = undefined;
  }
  if (!result || result.ok !== true) return { error: result?.error ? String(result.error) : "Couldn’t clear. Try again." };
  // Done here already: the background must not clear again when it next syncs with the app.
  if (token) await api.storage.local.set({ [CLEAR_TOKEN_KEY]: token }).catch(() => undefined);
  return { ok: true };
}

/** Open the app's window. Resolves to true when the handler did. */
export async function openApp(api) {
  try {
    const reply = await native(api, { type: "app:open" });
    return reply?.opened === true;
  } catch {
    return false;
  }
}

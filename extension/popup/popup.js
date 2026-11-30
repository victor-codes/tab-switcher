// Tab Switcher toolbar popover: the app's settings, editable from Safari.
// The logic (and why shortcuts open the app) is in core/popup.js; this file is the DOM.

import { MAX_ITEMS_MAX, MAX_ITEMS_MIN, NO_APP, clearData, loadSettings, openApp, saveSetting, shownShortcuts } from "../core/popup.js";
import { shortcutParts, shortcutSpoken } from "../core/shortcuts.js";

const api = globalThis.browser ?? globalThis.chrome;
const $ = (id) => document.getElementById(id);
const switches = [...document.querySelectorAll('input[role="switch"]')];
const maxItems = document.querySelector('select[data-key="maxItems"]');
let current = null;

for (let n = MAX_ITEMS_MIN; n <= MAX_ITEMS_MAX; n++) maxItems.add(new Option(String(n), String(n)));

function notice(text, kind = "error") {
  const el = $("notice");
  el.hidden = !text;
  el.textContent = text || "";
  el.classList.toggle("info", kind === "info");
}

function render(settings) {
  current = settings;
  for (const input of switches) {
    input.checked = settings[input.dataset.key] === true;
    input.disabled = false;
  }
  maxItems.value = String(settings.maxItems);
  // An old extension value outside the app's range: show it until it is changed.
  if (maxItems.value !== String(settings.maxItems)) maxItems.add(new Option(String(settings.maxItems), String(settings.maxItems)), 0);
  maxItems.value = String(settings.maxItems);
  maxItems.disabled = false;
  const { next, prev } = shownShortcuts(settings);
  for (const [el, s] of [[$("sc-next"), next], [$("sc-prev"), prev]]) {
    el.textContent = shortcutParts(s).join("");
    el.setAttribute("aria-label", shortcutSpoken(s));
  }
}

async function save(patch, control) {
  control.disabled = true;
  const result = await saveSetting(api, patch);
  if (result.error) {
    notice(result.error);
    render(current); // put the control back
  } else {
    notice("");
    render(result.settings);
  }
}

for (const input of switches) {
  input.addEventListener("change", () => save({ [input.dataset.key]: input.checked }, input));
}
maxItems.addEventListener("change", () => save({ maxItems: Number(maxItems.value) }, maxItems));

$("open-app").addEventListener("click", async () => {
  if (await openApp(api)) window.close();
  else notice(NO_APP);
});

function showConfirm(on) {
  $("clear-row").hidden = on;
  $("clear-confirm").hidden = !on;
  (on ? $("clear-cancel") : $("clear")).focus();
}
$("clear").addEventListener("click", () => showConfirm(true));
$("clear-cancel").addEventListener("click", () => showConfirm(false));
$("clear-go").addEventListener("click", async () => {
  $("clear-go").disabled = true;
  const result = await clearData(api);
  $("clear-go").disabled = false;
  showConfirm(false);
  if (result.error) notice(result.error);
  else {
    notice("");
    $("clear-detail").textContent = "Cleared.";
  }
});

loadSettings(api).then(({ settings, fromApp }) => {
  render(settings);
  if (!fromApp) notice("The Tab Switcher app isn’t answering, so these are the last settings Safari saw. Open the app to change them.", "info");
});

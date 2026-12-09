"use strict";

const extensionAPI = globalThis.browser ?? globalThis.chrome;
const usesPromiseAPI = Boolean(globalThis.browser);
const dynamicRuleStartID = 100000;
const maximumImportedRules = 5000;
const maximumSourceBytes = 1000000;
const metadataKey = "psychoActiveMode";

const ruleFile = document.getElementById("rule-file");
const ruleSource = document.getElementById("rule-source");
const importButton = document.getElementById("import-rules");
const clearButton = document.getElementById("clear-rules");
const status = document.getElementById("status");

function callBrowserAPI(target, method, ...args) {
  if (usesPromiseAPI) {
    return target[method](...args);
  }

  return new Promise((resolve, reject) => {
    target[method](...args, (result) => {
      const error = globalThis.chrome.runtime.lastError;
      if (error) {
        reject(new Error(error.message));
        return;
      }
      resolve(result);
    });
  });
}

function showStatus(message, isError = false) {
  status.textContent = message;
  status.classList.toggle("error", isError);
}

function normalizedDomain(rawDomain) {
  if (typeof rawDomain !== "string") {
    throw new Error("Every domain must be a string.");
  }

  const domain = rawDomain.trim().toLowerCase();
  const allowedCharacters = /^[a-z0-9.-]+$/;
  const labels = domain.split(".");
  const hasValidLabels = labels.every((label) =>
    label.length > 0 &&
    label.length <= 63 &&
    !label.startsWith("-") &&
    !label.endsWith("-")
  );

  if (
    domain.length === 0 ||
    domain.length > 253 ||
    !domain.includes(".") ||
    domain.startsWith(".") ||
    domain.endsWith(".") ||
    domain.includes("..") ||
    !allowedCharacters.test(domain) ||
    !hasValidLabels
  ) {
    throw new Error("Use bare domains with at least one dot, such as example.com.");
  }

  return domain;
}

function parseRuleSource(text) {
  let source;
  try {
    source = JSON.parse(text);
  } catch {
    throw new Error("The export is not valid JSON.");
  }

  if (!source || Array.isArray(source) || typeof source !== "object") {
    throw new Error("The export must be a JSON object.");
  }
  if (source.version !== 1) {
    throw new Error("Only Psycho browser-rule export version 1 is supported.");
  }
  if (!Array.isArray(source.domains)) {
    throw new Error("The export must contain a domains array.");
  }
  if ("modeName" in source && typeof source.modeName !== "string") {
    throw new Error("modeName must be a string when it is present.");
  }

  const domains = [...new Set(source.domains.map(normalizedDomain))].sort();
  if (domains.length > maximumImportedRules) {
    throw new Error("This browser can import at most " + maximumImportedRules + " domains at once.");
  }

  return {
    modeName: source.modeName?.trim() || "",
    domains
  };
}

function dynamicRulesFor(domains) {
  return domains.map((domain, index) => ({
    id: dynamicRuleStartID + index,
    priority: 1,
    action: { type: "block" },
    condition: {
      urlFilter: "||" + domain + "^",
      resourceTypes: ["main_frame", "sub_frame"]
    }
  }));
}

async function replaceImportedRules(source) {
  const dynamicRules = await callBrowserAPI(
    extensionAPI.declarativeNetRequest,
    "getDynamicRules"
  );
  await callBrowserAPI(
    extensionAPI.declarativeNetRequest,
    "updateDynamicRules",
    {
      removeRuleIds: dynamicRules.map((rule) => rule.id),
      addRules: dynamicRulesFor(source.domains)
    }
  );
  await callBrowserAPI(extensionAPI.storage.local, "set", {
    [metadataKey]: {
      modeName: source.modeName,
      domainCount: source.domains.length
    }
  });
}

async function importRules() {
  importButton.disabled = true;
  clearButton.disabled = true;
  try {
    const source = parseRuleSource(ruleSource.value);
    await replaceImportedRules(source);
    const label = source.modeName ? " for " + source.modeName : "";
    showStatus("Imported " + source.domains.length + " blocking rule" + (source.domains.length === 1 ? "" : "s") + label + ".");
  } catch (error) {
    showStatus(error.message || "Could not import the blocking rules.", true);
  } finally {
    importButton.disabled = false;
    clearButton.disabled = false;
  }
}

async function clearImportedRules() {
  importButton.disabled = true;
  clearButton.disabled = true;
  try {
    const dynamicRules = await callBrowserAPI(
      extensionAPI.declarativeNetRequest,
      "getDynamicRules"
    );
    await callBrowserAPI(
      extensionAPI.declarativeNetRequest,
      "updateDynamicRules",
      { removeRuleIds: dynamicRules.map((rule) => rule.id) }
    );
    await callBrowserAPI(extensionAPI.storage.local, "remove", metadataKey);
    showStatus("Cleared imported blocking rules.");
  } catch (error) {
    showStatus(error.message || "Could not clear the blocking rules.", true);
  } finally {
    importButton.disabled = false;
    clearButton.disabled = false;
  }
}

async function loadCurrentStatus() {
  try {
    const [dynamicRules, values] = await Promise.all([
      callBrowserAPI(extensionAPI.declarativeNetRequest, "getDynamicRules"),
      callBrowserAPI(extensionAPI.storage.local, "get", metadataKey)
    ]);
    const metadata = values[metadataKey];
    if (dynamicRules.length === 0) {
      showStatus("No imported blocking rules are active in this browser.");
      return;
    }

    const label = metadata?.modeName ? " for " + metadata.modeName : "";
    showStatus(dynamicRules.length + " imported blocking rule" + (dynamicRules.length === 1 ? "" : "s") + " active" + label + ".");
  } catch (error) {
    showStatus(error.message || "Could not read the current blocking rules.", true);
  }
}

ruleFile.addEventListener("change", async () => {
  const [file] = ruleFile.files;
  if (!file) {
    return;
  }
  if (file.size > maximumSourceBytes) {
    showStatus("The export file is too large.", true);
    return;
  }

  try {
    ruleSource.value = await file.text();
    showStatus("Loaded the local export. Select Import and block to apply it.");
  } catch {
    showStatus("Could not read the selected export file.", true);
  }
});

importButton.addEventListener("click", importRules);
clearButton.addEventListener("click", clearImportedRules);
void loadCurrentStatus();

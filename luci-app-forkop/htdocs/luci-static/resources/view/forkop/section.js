"use strict";
"require form";
"require dom";
"require baseclass";
"require fs";
"require network";
"require ui";
"require uci";
"require view.forkop.local_devices as localDevices";
"require view.forkop.main as main";
"require view.forkop.settings as settings";
"require view.forkop.qrcode as qrcode";

const UCI_PACKAGE = main.FORKOP_UCI_PACKAGE;
const ACTION_PROVIDERS_AVAILABILITY_EVENT =
  main.FORKOP_ACTION_PROVIDERS_AVAILABILITY_EVENT ||
  "forkop:action-providers-availability";
const RULE_SET_ITEM_SETTINGS_KEY = "rule_set_settings";
const ROUTING_ACTIONS = [
  "connection",
  "proxy",
  "outbound",
  "vpn",
  "bypass",
  "block",
  "zapret",
  "zapret2",
  "byedpi",
];
const CONNECTIONS_BLOCKED_INTERFACES = [
  "br-lan",
  "eth0",
  "eth1",
  "wan",
  "phy0-ap0",
  "phy1-ap0",
  "pppoe-wan",
  "lan",
];

function valuesToText(values) {
  if (!values) {
    return "";
  }

  if (Array.isArray(values)) {
    return values.filter(Boolean).join("\n");
  }

  return values ? `${values}` : "";
}

function normalizeOptionValues(value) {
  if (!value) {
    return [];
  }

  if (Array.isArray(value)) {
    return value
      .filter(Boolean)
      .map((item) => `${item}`.trim())
      .filter(Boolean);
  }

  return `${value}`
    .split(/\s+/)
    .map((item) => item.trim())
    .filter(Boolean);
}

function getUciSectionName(section) {
  return section && section[".name"] ? section[".name"] : "";
}

function getUciSectionLabel(section) {
  return (section && section.label) || getUciSectionName(section);
}

function isOutboundDetourTargetSection(section, currentSectionId) {
  const sectionName = getUciSectionName(section);
  const action = (section && section.action) || "";

  return (
    sectionName &&
    sectionName !== currentSectionId &&
    section.enabled !== "0" &&
    ["connection", "proxy", "outbound", "vpn"].includes(action)
  );
}

function getOutboundDetourTargetSections(currentSectionId) {
  return (uci.sections(UCI_PACKAGE, "section") || []).filter((section) =>
    isOutboundDetourTargetSection(section, currentSectionId),
  );
}

function getDefaultOutboundDetourSection(currentSectionId) {
  const targetSections = getOutboundDetourTargetSections(currentSectionId);

  return targetSections.length ? getUciSectionName(targetSections[0]) : "";
}

function savedRoutingEngineIsXray() {
  if (settings.isXrayRoutingEngine(settings.currentRoutingEngine())) {
    return true;
  }
  return settings.isXrayRoutingEngine(
    uci.get(UCI_PACKAGE, "settings", "routing_engine"),
  );
}

function sectionEffectiveProxyCore(section) {
  const core = `${(section && section.proxy_core) || ""}`.trim().toLowerCase();
  if (core === "xray" || core === "xray-core") {
    return "xray";
  }
  if (core === "sing-box" || core === "singbox") {
    return "sing-box";
  }
  return savedRoutingEngineIsXray() ? "xray" : "sing-box";
}

function isXrayFallbackSection(section, currentSectionId) {
  if (!isOutboundDetourTargetSection(section, currentSectionId)) {
    return false;
  }

  return sectionEffectiveProxyCore(section) === "xray";
}

function xrayPlaneSection(option, sectionId) {
  return (
    settings.isXrayRoutingEngine(settings.currentRoutingEngine()) &&
    settings.isXrayRoutingEngine(effectiveSectionEngine(option, sectionId))
  );
}

const SHARED_CHECK_STYLE_ID = "fkp-shared-check-styles";
const sharedCheckBuckets = new Map();

function ensureSharedCheckStyles() {
  if (document.getElementById(SHARED_CHECK_STYLE_ID)) {
    return;
  }

  document.head.appendChild(
    E(
      "style",
      { id: SHARED_CHECK_STYLE_ID },
      `
.fkp-shared-check {
  box-sizing: border-box;
  width: 100%;
  max-width: 100%;
  margin: 0.85rem 0 0.35rem;
  padding: 0.85rem 1rem 0.45rem;
  border: 1px solid #3e8f46;
  border-radius: 8px;
  background: rgba(60, 174, 74, 0.06);
  overflow: visible !important;
}
.fkp-shared-check > .cbi-value:not(.hidden) {
  display: flex !important;
  flex-direction: column !important;
  align-items: stretch !important;
  float: none !important;
  width: 100% !important;
  max-width: 100% !important;
  margin: 0 !important;
  padding: 0.75rem 0 !important;
  border: 0 !important;
  border-bottom: 1px solid var(--border-color-medium, rgba(127, 127, 127, .35)) !important;
  overflow: visible !important;
}
.fkp-shared-check > .cbi-value.hidden {
  display: none !important;
}
.fkp-shared-check > .cbi-value > .cbi-value-title {
  position: static !important;
  display: block !important;
  float: none !important;
  flex: 0 0 auto !important;
  width: auto !important;
  min-width: 0 !important;
  max-width: 100% !important;
  margin: 0 !important;
  padding: 0 0 0.4rem !important;
  text-align: left !important;
  font-weight: 700;
}
.fkp-shared-check > .cbi-value > .cbi-value-field {
  position: relative !important;
  z-index: 2 !important;
  display: block !important;
  float: none !important;
  flex: 0 0 auto !important;
  width: 100% !important;
  min-width: 0 !important;
  max-width: none !important;
  margin: 0 !important;
  padding: 0 !important;
  text-align: left !important;
  overflow: visible !important;
}
.fkp-shared-check > .cbi-value:has(.cbi-dropdown-open),
.fkp-shared-check > .cbi-value:has(.cbi-dropdown[open]) {
  position: relative !important;
  z-index: 40 !important;
}
.fkp-shared-check > .fkp-shared-check__head > .cbi-value-title {
  font-size: 1.15rem;
  line-height: 1.3;
}
.fkp-shared-check .fkp-shared-check__text {
  line-height: 1.45;
  text-align: left;
}
.fkp-shared-check .fkp-shared-check__strategy select,
.fkp-shared-check .fkp-shared-check__strategy .cbi-input-select,
.fkp-shared-check .fkp-shared-check__strategy .cbi-dropdown {
  width: var(--fkp-strategy-width, 100%) !important;
  max-width: 100% !important;
}
.fkp-shared-check > .fkp-shared-check__strategy > .cbi-value-field > .cbi-value-description {
  display: none;
}
.fkp-shared-check > .fkp-shared-check__hint {
  border-bottom: 0 !important;
  padding-top: 0.35rem !important;
  padding-bottom: 0.15rem !important;
}
.fkp-shared-check > .fkp-shared-check__hint > .cbi-value-title {
  display: none !important;
}
.fkp-shared-check.fkp-shared-check--off,
.fkp-shared-check:not(:has(> .cbi-value:not(.hidden))) {
  display: none !important;
}
`,
    ),
  );
}

function sharedCheckBucket(sectionId) {
  const key = `${sectionId || ""}`;
  let bucket = sharedCheckBuckets.get(key);
  if (!bucket) {
    bucket = { head: null, urltest: null, strategy: null, hints: [], probes: [] };
    sharedCheckBuckets.set(key, bucket);
  }
  return bucket;
}

function rememberSharedCheckNode(sectionId, role, node) {
  const bucket = sharedCheckBucket(sectionId);
  if (role === "hint" || role === "probe") {
    const list = role === "hint" ? "hints" : "probes";
    const id = node.id || "";
    bucket[list] = bucket[list].filter(
      (item) => item !== node && item.isConnected && (!id || item.id !== id),
    );
    bucket[list].push(node);
    return;
  }
  bucket[role] = node;
}

function sharedCheckNodes(sectionId) {
  const key = `${sectionId || ""}`;
  const connected = Array.from(
    document.querySelectorAll("[data-fkp-shared-section]"),
  ).filter(
    (node) =>
      node.isConnected && node.getAttribute("data-fkp-shared-section") === key,
  );
  const bucket = sharedCheckBuckets.get(key) || {
    head: null,
    urltest: null,
    strategy: null,
    hints: [],
    probes: [],
  };
  const pick = (role) =>
    connected.find(
      (node) => node.getAttribute("data-fkp-shared-option") === role,
    ) ||
    (bucket[role] && bucket[role].parentNode ? bucket[role] : null);
  const pickList = (role) => {
    const live = connected.filter(
      (node) => node.getAttribute("data-fkp-shared-option") === role,
    );
    if (live.length > 0) {
      return live;
    }
    return (bucket[role === "hint" ? "hints" : "probes"] || []).filter(
      (node) => node && node.parentNode,
    );
  };
  return {
    head: pick("head"),
    urltest: pick("urltest"),
    strategy: pick("strategy"),
    hints: pickList("hint"),
    fallback: pick("fallback"),
    probes: pickList("probe"),
  };
}

function scheduleSharedCheckGroup(sectionId) {
  const key = `${sectionId || ""}`;
  if (!key) {
    return;
  }
  bindSharedCheckWatchers();
  const previous = scheduleSharedCheckGroup.timers.get(key);
  if (previous) {
    clearTimeout(previous.timer);
  }
  let tries = 0;
  const attempt = () => {
    tries += 1;
    if (mountSharedCheckGroup(key) || tries >= 30) {
      scheduleSharedCheckGroup.timers.delete(key);
      return;
    }
    const timer = setTimeout(attempt, tries < 4 ? 0 : 50);
    scheduleSharedCheckGroup.timers.set(key, { timer });
  };
  const timer = setTimeout(attempt, 0);
  scheduleSharedCheckGroup.timers.set(key, { timer });
  [120, 400].forEach((delay) => {
    setTimeout(() => mountSharedCheckGroup(key), delay);
  });
}
scheduleSharedCheckGroup.timers = new Map();

function bindSharedCheckWatchers() {
  if (bindSharedCheckWatchers.done || typeof document === "undefined") {
    return;
  }
  bindSharedCheckWatchers.done = true;
  const kick = (event) => {
    const target = event.target;
    if (!target || typeof target.closest !== "function") {
      return;
    }
    const dropdown = target.closest(".cbi-dropdown, select");
    const id = dropdown && dropdown.id ? dropdown.id : "";
    if (
      !id.endsWith(".action") &&
      !id.endsWith(".proxy_core") &&
      !id.endsWith(".xray_balancer_strategy")
    ) {
      return;
    }
    const marker = `.${UCI_PACKAGE}.`;
    const at = id.indexOf(marker);
    if (at < 0) {
      return;
    }
    const rest = id.slice(at + marker.length);
    const dot = rest.indexOf(".");
    const sectionId = dot < 0 ? rest : rest.slice(0, dot);
    if (!sectionId) {
      return;
    }
    [0, 60, 200].forEach((delay) => {
      setTimeout(() => mountSharedCheckGroup(sectionId), delay);
    });
  };
  document.addEventListener("cbi-dropdown-change", kick, true);
  document.addEventListener("change", kick, true);
}

function watchSharedCheckParent(parent, sectionId) {
  if (!parent || parent._fkpSharedWatch === sectionId || typeof MutationObserver !== "function") {
    return;
  }
  parent._fkpSharedWatch = sectionId;
  const observer = new MutationObserver((mutations) => {
    if (mountSharedCheckGroup.busy) {
      return;
    }
    const dropdownMotion = mutations.some((mutation) => {
      const target = mutation.target;
      if (!target || typeof target.closest !== "function") {
        return false;
      }
      if (target.closest(".cbi-dropdown, select")) {
        return true;
      }
      return (
        target.classList && target.classList.contains("cbi-dropdown-open")
      );
    });
    if (dropdownMotion) {
      return;
    }
    setTimeout(() => mountSharedCheckGroup(sectionId), 0);
  });
  observer.observe(parent, {
    attributes: true,
    subtree: true,
    attributeFilter: ["class"],
  });
}

function dropdownChoice(node) {
  if (!node || typeof node.querySelector !== "function") {
    return "";
  }
  const selected = node.querySelector(
    "li[data-value][selected], li[data-value].selected",
  );
  if (selected) {
    return `${selected.getAttribute("data-value") || ""}`.trim();
  }
  return "";
}

function strategyMenuOpen(strategy) {
  if (!strategy || typeof strategy.querySelector !== "function") {
    return false;
  }
  const dropdown = strategy.querySelector(".cbi-dropdown, select");
  if (!dropdown) {
    return false;
  }
  const menu = dropdown.querySelector("ul");
  if (!menu || typeof window === "undefined" || typeof window.getComputedStyle !== "function") {
    return false;
  }
  const style = window.getComputedStyle(menu);
  return (
    style.display !== "none" &&
    style.visibility !== "hidden" &&
    menu.getBoundingClientRect().height > 0
  );
}

function mountSharedCheckGroup(sectionId) {
  if (mountSharedCheckGroup.busy) {
    return false;
  }
  mountSharedCheckGroup.busy = true;
  try {
    return mountSharedCheckGroupNow(sectionId);
  } finally {
    mountSharedCheckGroup.busy = false;
  }
}

function mountSharedCheckGroupNow(sectionId) {
  const group = sharedCheckNodes(sectionId);
  const head = group.head;
  const strategy = group.strategy;
  if (strategyMenuOpen(strategy)) {
    return true;
  }
  const hints = group.hints;
  const fallback = group.fallback;
  const probes = group.probes;
  const anchor = strategy && strategy.parentNode ? strategy : null;
  if (!anchor) {
    return false;
  }

  ensureSharedCheckStyles();
  const currentParent = anchor.parentNode;
  const parent = currentParent.classList.contains("fkp-shared-check")
    ? currentParent.parentNode
    : currentParent;
  if (!parent) {
    return false;
  }
  watchSharedCheckParent(parent, sectionId);

  let box = currentParent.classList.contains("fkp-shared-check")
    ? currentParent
    : null;
  if (!box) {
    Array.from(parent.children).forEach((node) => {
      if (
        node.classList &&
        node.classList.contains("fkp-shared-check") &&
        node.getAttribute("data-section") === sectionId
      ) {
        box = node;
      }
    });
  }

  const show = sectionShowsSharedCheck(sectionId);
  const hasFields = [head, strategy].some(
    (node) => node && node.classList && !node.classList.contains("hidden"),
  );
  if (!show || !hasFields) {
    if (box && !box.classList.contains("fkp-shared-check--off")) {
      box.classList.add("fkp-shared-check--off");
    }
    return show ? false : true;
  }

  if (!head) {
    return false;
  }

  if (strategy.parentNode === parent) {
    ensureSharedAnchor(parent, sectionId, strategy);
  }
  if (!box) {
    box = E("div", {
      class: "fkp-shared-check",
      "data-section": sectionId,
    });
    parent.appendChild(box);
  }
  if (box.classList.contains("fkp-shared-check--off")) {
    box.classList.remove("fkp-shared-check--off");
  }

  const rows = [head, strategy].concat(hints, [fallback], probes).filter((node) => node && node.parentNode);
  rows.forEach((node) => {
    node.querySelectorAll("label[for]").forEach((label) => {
      label.removeAttribute("for");
    });
  });
  if (rows.some((node) => node.parentNode !== box)) {
    rows.forEach((node) => box.appendChild(node));
  }
  placeSharedCheckCard(box, parent);
  return head.parentNode === box && strategy.parentNode === box;
}

function sharedAnchorMark(sectionId) {
  return `fkp-shared-anchor-${sectionId}`;
}

function findSharedAnchor(parent, sectionId) {
  const mark = sharedAnchorMark(sectionId);
  for (let node = parent.firstChild; node; node = node.nextSibling) {
    if (node.nodeType === 8 && node.nodeValue === mark) {
      return node;
    }
  }
  return null;
}

function ensureSharedAnchor(parent, sectionId, beforeNode) {
  const existing = findSharedAnchor(parent, sectionId);
  if (existing) {
    return existing;
  }

  const anchor = document.createComment(sharedAnchorMark(sectionId));
  if (beforeNode && beforeNode.parentNode === parent) {
    parent.insertBefore(anchor, beforeNode);
  } else {
    parent.appendChild(anchor);
  }
  return anchor;
}

const proxyCoreTouched = new Set();

function savedProxyCore(sectionId) {
  return trimmedUci(sectionId, "proxy_core");
}

function resetUntouchedProxyCore(sectionId) {
  if (!sectionId || proxyCoreTouched.has(sectionId) || savedProxyCore(sectionId)) {
    return;
  }
  const node = document.getElementById(
    `cbid.${UCI_PACKAGE}.${sectionId}.proxy_core`,
  );
  if (!node) {
    return;
  }
  try {
    node.value = "";
  } catch (_error) {}
  if (typeof node.querySelectorAll === "function") {
    node.querySelectorAll("li[data-value]").forEach((item) => {
      if ((item.getAttribute("data-value") || "") === "") {
        item.setAttribute("selected", "selected");
      } else {
        item.removeAttribute("selected");
      }
    });
  }
}

function sectionAction(sectionId) {
  const node =
    typeof document !== "undefined"
      ? document.getElementById(`cbid.${UCI_PACKAGE}.${sectionId}.action`)
      : null;
  const choice = dropdownChoice(node);
  if (choice) {
    return choice;
  }
  const liveAction = liveWidgetValue("action", sectionId);
  if (liveAction != null && liveAction !== "") {
    return liveAction;
  }
  return trimmedUci(sectionId, "action");
}

function sectionShowsSharedCheck(sectionId) {
  if (!settings.isXrayRoutingEngine(effectiveSectionEngine(null, sectionId))) {
    return false;
  }
  return sectionAction(sectionId) === "connection";
}

function releaseSharedUrlTest(sectionId, urltest, box, parent) {
  if (urltest.parentNode !== parent) {
    const anchor = findSharedAnchor(parent, sectionId);
    if (anchor && anchor.parentNode === parent) {
      parent.insertBefore(urltest, anchor.nextSibling);
    } else if (box && box.parentNode === parent) {
      parent.insertBefore(urltest, box);
    } else {
      parent.appendChild(urltest);
    }
  }

  const liveAction = liveWidgetValue("action", sectionId);
  const action =
    liveAction != null && liveAction !== ""
      ? liveAction
      : trimmedUci(sectionId, "action");
  if (!action || action === "connection") {
    urltest.classList.remove("hidden");
  }
  if (box) {
    box.classList.add("fkp-shared-check--off");
  }
}

function placeSharedCheckCard(box, parent) {
  if (box.parentNode !== parent) {
    parent.appendChild(box);
  }

  const apply = () => {
    const row = Array.from(parent.children).find(
      (node) =>
        node !== box &&
        node.classList &&
        node.classList.contains("cbi-value") &&
        !node.classList.contains("hidden") &&
        node.querySelector(".cbi-value-title") &&
        node.querySelector(".cbi-value-field"),
    );
    const title = row && row.querySelector(".cbi-value-title");
    const field = row && row.querySelector(".cbi-value-field");
    const titleBox = title ? title.getBoundingClientRect() : null;
    const fieldBox = field ? field.getBoundingClientRect() : null;
    const sideBySide = Boolean(
      titleBox &&
        fieldBox &&
        fieldBox.width > 40 &&
        fieldBox.left >= titleBox.right - 8 &&
        fieldBox.top < titleBox.bottom,
    );

    if (sideBySide) {
      const parentBox = parent.getBoundingClientRect();
      const offset = Math.max(0, Math.round(fieldBox.left - parentBox.left));
      const fieldWidth = Math.round(fieldBox.width);
      box.style.marginLeft = `${offset}px`;
      box.style.width = `${fieldWidth}px`;
      box.style.maxWidth = `${fieldWidth}px`;
    } else {
      box.style.marginLeft = "0px";
      box.style.width = "100%";
      box.style.maxWidth = "100%";
    }

    const sample = Array.from(
      parent.querySelectorAll("select, .cbi-dropdown"),
    ).find(
      (node) => !box.contains(node) && node.getBoundingClientRect().width > 40,
    );
    if (sideBySide && sample) {
      const width = Math.round(sample.getBoundingClientRect().width);
      if (width > 40) {
        box.style.setProperty("--fkp-strategy-width", `${width}px`);
      }
    } else {
      box.style.setProperty("--fkp-strategy-width", "100%");
    }
  };

  apply();
  if (typeof requestAnimationFrame === "function") {
    requestAnimationFrame(apply);
  }
  if (!box.dataset.fkpAlignBound) {
    box.dataset.fkpAlignBound = "1";
    window.addEventListener("resize", () => apply());
  }
  box._fkpAlign = apply;
}

function tagSharedCheckNode(option, role) {
  const render = option.render;
  option.render = function () {
    const section_id = arguments.length >= 2 ? arguments[1] : arguments[0];
    return Promise.resolve(render.apply(this, arguments)).then((node) => {
      if (node && node.classList) {
        node.classList.add(`fkp-shared-check__${role}`);
        node.setAttribute("data-fkp-shared-option", role);
        node.setAttribute("data-fkp-shared-section", `${section_id || ""}`);
        rememberSharedCheckNode(section_id, role, node);
        scheduleSharedCheckGroup(section_id);
      }
      return node;
    });
  };
  return option;
}

function xrayBalancerStrategyText(strategy) {
  const text = {
    off: _(
      "The balancer is off. Traffic stays on the selected server, or on the first one if none is selected.",
    ),
    auto: _(
      "Xray picks a server at random. Choose Least ping or Least load to test servers first.",
    ),
    random: _("Xray picks a server at random."),
    roundRobin: _("Xray walks the servers in order."),
    leastPing: _(
      "Xray picks the server with the lowest delay. Servers are probed first.",
    ),
    leastLoad: _(
      "Xray picks the most stable servers. Set how many share traffic, the maximum RTT, and how many failed probes are allowed.",
    ),
  };

  return text[strategy] || text.auto;
}

function addXrayBalancerStrategyHint(section, strategy) {
  const hint = restrictSectionEngine(
    section.taboption(
      "settings",
      form.DummyValue,
      `_xray_balancer_hint_${strategy}`,
    ),
    "xray",
  );
  hint.depends({ action: "connection", xray_balancer_strategy: strategy });
  if (strategy === "auto") {
    hint.depends({ action: "connection", xray_balancer_strategy: "" });
  }
  hint.modalonly = true;
  hint.optional = true;
  hint.rmempty = true;
  hint.title = "";
  hint.cfgvalue = function () {
    return xrayBalancerStrategyText(strategy);
  };
  hint.validate = function () {
    return true;
  };
  hint.write = function () {};
  hint.remove = function () {};
  tagSharedCheckNode(hint, "hint");
  return hint;
}

function dependOnObservatoryStrategy(option) {
  ["leastPing", "leastLoad"].forEach((strategy) => {
    option.depends({ action: "connection", xray_balancer_strategy: strategy });
  });
}

function xrayNodeChoices(section) {
  const name = getUciSectionName(section);
  const label = getUciSectionLabel(section);
  if (!name) {
    return Promise.resolve([]);
  }
  return fs
    .read("/var/run/forkop/xray-nodes.json")
    .then((raw) => {
      const all = JSON.parse(raw || "{}");
      const nodes = Array.isArray(all[name]) ? all[name] : [];
      return nodes
        .map((node) => {
          const tag = `${(node && node.tag) || ""}`.trim();
          if (!tag || tag === "__urltest__") {
            return null;
          }
          const serverName = `${(node && node.name) || ""}`.trim() || tag;
          return {
            value: `${name}\t${tag}`,
            label: `${label} — ${serverName}`,
          };
        })
        .filter(Boolean);
    })
    .catch(() => []);
}

function xrayFallbackTargetChoices(sectionId) {
  const sections = (uci.sections(UCI_PACKAGE, "section") || []).filter(
    (section) => isXrayFallbackSection(section, sectionId),
  );

  return Promise.all(
    sections.map((section) => {
      const name = getUciSectionName(section);
      const label = getUciSectionLabel(section);
      return readOutboundMetadataFromSectionCache(name).then((metadata) => {
        const fromCache = Object.entries(plainObject(metadata.names)).map(
          ([tag, serverName]) => ({
            value: `${name}\t${tag}`,
            label: `${label} — ${serverName || tag}`,
          }),
        );
        if (fromCache.length) {
          return fromCache;
        }
        return xrayNodeChoices(section);
      });
    }),
  ).then((groups) => {
    const choices = [];
    sections.forEach((section) => {
      const name = getUciSectionName(section);
      const label = getUciSectionLabel(section);
      if (!name) {
        return;
      }
      choices.push({
        value: `${name}\t__balancer__`,
        label: `${label} — ${_("Section balancer")}`,
      });
    });
    groups.flat().forEach((item) => {
      if (item && item.value && item.label) {
        choices.push(item);
      }
    });
    return choices.sort((left, right) => left.label.localeCompare(right.label));
  });
}

function refreshOutboundDetourSectionOptionValues(option, sectionId) {
  option.keylist = [];
  option.vallist = [];

  getOutboundDetourTargetSections(sectionId).forEach((targetSection) => {
    option.value(
      getUciSectionName(targetSection),
      getUciSectionLabel(targetSection),
    );
  });
}

function isDnsDetourTargetSection(section, currentSectionId) {
  const sectionName = getUciSectionName(section);
  const action = (section && section.action) || "";

  if (
    !sectionName ||
    sectionName === currentSectionId ||
    section.enabled === "0"
  ) {
    return false;
  }

  if (["connection", "proxy", "outbound", "vpn"].includes(action)) {
    return true;
  }
  if (action === "zapret") {
    return isZapretInstalledForUi();
  }
  if (action === "zapret2") {
    return isZapret2InstalledForUi();
  }
  return action === "byedpi" && isByedpiInstalledForUi();
}

function refreshDnsDetourSectionOptionValues(option, sectionId) {
  option.keylist = [];
  option.vallist = [];

  (uci.sections(UCI_PACKAGE, "section") || [])
    .filter((section) => isDnsDetourTargetSection(section, sectionId))
    .forEach((targetSection) => {
      option.value(
        getUciSectionName(targetSection),
        getUciSectionLabel(targetSection),
      );
    });
}

function dependsOnRoutingAction(option) {
  ROUTING_ACTIONS.forEach((action) => option.depends("action", action));
  return option;
}

function dependsOnRuleConditions(option) {
  const routingConditions = [
    "domain",
    "ip_cidr",
    "community_lists",
    "rule_set",
    "domain_ip_lists",
    "ports",
  ];
  ROUTING_ACTIONS.forEach((action) =>
    routingConditions.forEach((condition) =>
      option.depends({ action, [condition]: /\S/ }),
    ),
  );
  ["domain", "community_lists", "_dns_rule_set", "_dns_domain_ip_lists"].forEach(
    (condition) => option.depends({ action: "dns", [condition]: /\S/ }),
  );
  return option;
}

function hideDnsDeviceMatchOnXray(option) {
  const previousDepends = option.checkDepends;
  const previousRemove = option.remove;
  option.checkDepends = function (section_id) {
    if (
      settings.isXrayRoutingEngine(settings.currentRoutingEngine()) &&
      sectionAction(section_id) === "dns"
    ) {
      return false;
    }
    return typeof previousDepends === "function"
      ? previousDepends.call(this, section_id)
      : true;
  };
  option.remove = function (section_id) {
    if (
      settings.isXrayRoutingEngine(settings.currentRoutingEngine()) &&
      sectionAction(section_id) === "dns"
    ) {
      return;
    }
    if (typeof previousRemove === "function") {
      return previousRemove.call(this, section_id);
    }
  };
}

const ZAPRET_LEGACY_DEFAULT_NFQWS_OPT =
  "--filter-tcp=80 <HOSTLIST> --dpi-desync=fake,fakedsplit --dpi-desync-autottl=2 --dpi-desync-fooling=badsum --new --filter-tcp=443 --hostlist=/opt/zapret/ipset/zapret-hosts-google.txt --dpi-desync=fake,multidisorder --dpi-desync-split-pos=1,midsld --dpi-desync-repeats=11 --dpi-desync-fooling=badsum --dpi-desync-fake-tls-mod=rnd,dupsid,sni=www.google.com --new --filter-udp=443 --hostlist=/opt/zapret/ipset/zapret-hosts-google.txt --dpi-desync=fake --dpi-desync-repeats=11 --dpi-desync-fake-quic=/opt/zapret/files/fake/quic_initial_www_google_com.bin --new --filter-udp=443 <HOSTLIST_NOAUTO> --dpi-desync=fake --dpi-desync-repeats=11 --new --filter-tcp=443 <HOSTLIST> --dpi-desync=multidisorder --dpi-desync-split-pos=1,sniext+1,host+1,midsld-2,midsld,midsld+2,endhost-1";

const ZAPRET_DEFAULT_NFQWS_OPT =
  "--filter-tcp=80 --dpi-desync=fake,fakedsplit --dpi-desync-autottl=2 --dpi-desync-fooling=badsum --new --filter-tcp=443 --dpi-desync=fake,multidisorder --dpi-desync-split-pos=1,midsld --dpi-desync-repeats=11 --dpi-desync-fooling=badsum --dpi-desync-fake-tls-mod=rnd,dupsid,sni=www.google.com --new --filter-udp=443 --dpi-desync=fake --dpi-desync-repeats=11 --dpi-desync-fake-quic=/opt/zapret/files/fake/quic_initial_www_google_com.bin";

const ZAPRET2_DEFAULT_NFQWS2_OPT =
  "--filter-tcp=80 --filter-l7=http --payload=http_req --lua-desync=fake:blob=fake_default_http:tcp_md5 --lua-desync=multisplit:pos=method+2 --new --filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5:tcp_seq=-10000 --lua-desync=multidisorder:pos=1,midsld --new --filter-udp=443 --filter-l7=quic --payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=6";

const ZAPRET2_PRESETS = [
  ["Forkop standard", ZAPRET2_DEFAULT_NFQWS2_OPT],
  [
    "TLS fake and multidisorder",
    "--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5 --lua-desync=multidisorder:pos=1,midsld",
  ],
  [
    "TLS multidisorder only",
    "--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=multidisorder:pos=1,midsld",
  ],
  [
    "TLS multisplit only",
    "--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=multisplit:pos=2",
  ],
  [
    "TLS fake with repeats",
    "--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:repeats=6 --lua-desync=multisplit:pos=midsld",
  ],
  [
    "TLS fake with seq shift",
    "--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5:tcp_seq=-10000 --lua-desync=multidisorder:pos=1",
  ],
  [
    "HTTP and TLS",
    "--filter-tcp=80 --filter-l7=http --payload=http_req --lua-desync=fake:blob=fake_default_http:tcp_md5 --lua-desync=multisplit:pos=method+2 --new --filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5 --lua-desync=multisplit:pos=midsld",
  ],
  [
    "TLS and QUIC",
    "--filter-tcp=443 --filter-l7=tls --payload=tls_client_hello --lua-desync=fake:blob=fake_default_tls:tcp_md5 --lua-desync=multidisorder:pos=1,midsld --new --filter-udp=443 --filter-l7=quic --payload=quic_initial --lua-desync=fake:blob=fake_default_quic:repeats=6",
  ],
];

const BYEDPI_DEFAULT_CMD_OPTS = "-o 2 --auto=t,r,a,s -d 2";
const ANNOTATED_TEXTAREA_STYLE_ID = "fkp-annotated-textarea-styles";
const CONNECTIONS_DYNLIST_STYLE_ID = "fkp-connections-dynlist-styles";
const NFQWS_REMOTE_VALIDATION_DEBOUNCE_MS = 500;
const NFQWS_VALIDATION_COMMAND = "/usr/bin/forkop";
const nfqwsRemoteValidationCache = new Map();
const nfqwsRemoteValidationInflight = new Map();
const nfqws2RemoteValidationCache = new Map();
const nfqws2RemoteValidationInflight = new Map();
const byedpiRemoteValidationCache = new Map();
const byedpiRemoteValidationInflight = new Map();
const BYEDPI_LONG_VALUE_OPTIONS = new Set([
  "--max-conn",
  "--conn-ip",
  "--buf-size",
  "--debug",
  "--def-ttl",
  "--auto",
  "--auto-mode",
  "--cache-ttl",
  "--cache-dump",
  "--timeout",
  "--proto",
  "--hosts",
  "--ipset",
  "--pf",
  "--round",
  "--split",
  "--disorder",
  "--oob",
  "--disoob",
  "--fake",
  "--fake-sni",
  "--ttl",
  "--fake-offset",
  "--fake-data",
  "--fake-tls-mod",
  "--oob-data",
  "--mod-http",
  "--tlsrec",
  "--tlsminor",
  "--udp-fake",
]);
const BYEDPI_LONG_FLAG_OPTIONS = new Set([
  "--md5sig",
  "--tfo",
  "--drop-sack",
  "--no-domain",
  "--no-udp",
]);
const BYEDPI_SHORT_VALUE_OPTIONS = new Set([
  "-c",
  "-I",
  "-b",
  "-x",
  "-g",
  "-A",
  "-L",
  "-u",
  "-y",
  "-T",
  "-K",
  "-H",
  "-j",
  "-V",
  "-R",
  "-s",
  "-d",
  "-o",
  "-q",
  "-f",
  "-n",
  "-t",
  "-O",
  "-l",
  "-Q",
  "-e",
  "-M",
  "-r",
  "-m",
  "-a",
]);
const BYEDPI_SHORT_FLAG_OPTIONS = new Set(["-N", "-U", "-F", "-S", "-Y"]);
const NFQWS_OPTIONAL_ARG_OPTIONS = new Set([
  "--comment",
  "--ctrack-disable",
  "--debug",
  "--dpi-desync-any-protocol",
  "--dpi-desync-autottl",
  "--dpi-desync-autottl6",
  "--dpi-desync-skip-nosni",
  "--dpi-desync-tcp-flags-set",
  "--dpi-desync-tcp-flags-unset",
  "--dup-autottl",
  "--dup-autottl6",
  "--dup-replace",
  "--dup-tcp-flags-set",
  "--dup-tcp-flags-unset",
  "--ipcache-hostname",
  "--orig-autottl",
  "--orig-autottl6",
  "--orig-tcp-flags-set",
  "--orig-tcp-flags-unset",
  "--synack-split",
]);
const NFQWS_NO_ARG_OPTIONS = new Set([
  "--bind-fix4",
  "--bind-fix6",
  "--daemon",
  "--domcase",
  "--dry-run",
  "--hostcase",
  "--hostnospace",
  "--methodeol",
  "--new",
  "--skip",
  "--version",
]);
const NFQWS_REQUIRED_ARG_OPTIONS = new Set([
  "--ctrack-timeouts",
  "--dpi-desync",
  "--dpi-desync-badack-increment",
  "--dpi-desync-badseq-increment",
  "--dpi-desync-cutoff",
  "--dpi-desync-fake-dht",
  "--dpi-desync-fake-discord",
  "--dpi-desync-fake-http",
  "--dpi-desync-fake-quic",
  "--dpi-desync-fake-stun",
  "--dpi-desync-fake-syndata",
  "--dpi-desync-fake-tcp-mod",
  "--dpi-desync-fake-tls",
  "--dpi-desync-fake-tls-mod",
  "--dpi-desync-fake-unknown",
  "--dpi-desync-fake-unknown-udp",
  "--dpi-desync-fake-wireguard",
  "--dpi-desync-fakedsplit-mod",
  "--dpi-desync-fakedsplit-pattern",
  "--dpi-desync-fooling",
  "--dpi-desync-fwmark",
  "--dpi-desync-hostfakesplit-midhost",
  "--dpi-desync-hostfakesplit-mod",
  "--dpi-desync-ipfrag-pos-tcp",
  "--dpi-desync-ipfrag-pos-udp",
  "--dpi-desync-repeats",
  "--dpi-desync-split-http-req",
  "--dpi-desync-split-pos",
  "--dpi-desync-split-seqovl",
  "--dpi-desync-split-seqovl-pattern",
  "--dpi-desync-split-tls",
  "--dpi-desync-start",
  "--dpi-desync-ts-increment",
  "--dpi-desync-ttl",
  "--dpi-desync-ttl6",
  "--dpi-desync-udplen-increment",
  "--dpi-desync-udplen-pattern",
  "--dup",
  "--dup-badack-increment",
  "--dup-badseq-increment",
  "--dup-cutoff",
  "--dup-fooling",
  "--dup-ip-id",
  "--dup-start",
  "--dup-ts-increment",
  "--dup-ttl",
  "--dup-ttl6",
  "--filter-l3",
  "--filter-l7",
  "--filter-tcp",
  "--filter-udp",
  "--hostlist",
  "--hostlist-auto",
  "--hostlist-auto-debug",
  "--hostlist-auto-fail-threshold",
  "--hostlist-auto-fail-time",
  "--hostlist-auto-retrans-threshold",
  "--hostlist-domains",
  "--hostlist-exclude",
  "--hostlist-exclude-domains",
  "--hostspell",
  "--ip-id",
  "--ipcache-lifetime",
  "--ipset",
  "--ipset-exclude",
  "--ipset-exclude-ip",
  "--ipset-ip",
  "--orig-mod-cutoff",
  "--orig-mod-start",
  "--orig-ttl",
  "--orig-ttl6",
  "--pidfile",
  "--qnum",
  "--uid",
  "--user",
  "--wsize",
  "--wssize",
  "--wssize-cutoff",
  "--wssize-forced-cutoff",
]);
const NFQWS2_OPTIONAL_ARG_OPTIONS = new Set([
  "--chdir",
  "--comment",
  "--ctrack-disable",
  "--debug",
  "--hostlist-auto-retrans-reset",
  "--intercept",
  "--ipcache-hostname",
  "--new",
  "--payload-disable",
  "--reasm-disable",
  "--server",
  "--template",
  "--writeable",
]);
const NFQWS2_NO_ARG_OPTIONS = new Set([
  "--bind-fix4",
  "--bind-fix6",
  "--daemon",
  "--dry-run",
  "--skip",
  "--version",
]);
const NFQWS2_REQUIRED_ARG_OPTIONS = new Set([
  "--blob",
  "--cookie",
  "--ctrack-timeouts",
  "--filter-l3",
  "--filter-l7",
  "--filter-tcp",
  "--filter-udp",
  "--fwmark",
  "--fuzz",
  "--hostlist",
  "--hostlist-auto",
  "--hostlist-auto-debug",
  "--hostlist-auto-fail-threshold",
  "--hostlist-auto-fail-time",
  "--hostlist-auto-retrans-threshold",
  "--hostlist-domains",
  "--hostlist-exclude",
  "--hostlist-exclude-domains",
  "--import",
  "--in-range",
  "--ipcache-lifetime",
  "--ipset",
  "--ipset-exclude",
  "--ipset-exclude-ip",
  "--ipset-ip",
  "--lua-gc",
  "--lua-init",
  "--lua-desync",
  "--name",
  "--out-range",
  "--payload",
  "--pidfile",
  "--qnum",
  "--uid",
  "--user",
]);
const actionProvidersAvailabilityState = {
  loaded: false,
  zapretInstalled: false,
  zapret2Installed: false,
  byedpiInstalled: false,
};
let actionProvidersAvailabilityPromise = null;
let actionProvidersAvailabilityLoader = null;
let singBoxRealityMlkemAvailable = false;
let realityMlkemAnchor = null;
const outboundNameChoicesCache = new Map();
const outboundNameChoicesInflight = new Map();
const outboundNameSourceOptions = new Map();
const sectionGroupSourceOptions = new Map();
const dashboardFilterChoiceRefreshers = new Map();
const SECTION_CACHE_DIR = "/var/run/forkop/section-cache";
const COUNTRY_CODES =
  "AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ CA CC CD CF CG CH CI CK CL CM CN CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ TC TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG UM US UY UZ VA VC VE VG VI VN VU WF WS YE YT ZA ZM ZW XK".split(
    " ",
  );
const REGION_NAME_FALLBACKS = {
  XK: "Kosovo",
};
let regionDisplayNamesCache = {};

function singBoxVersionSupportsOpenConnect(version) {
  const match = `${version || ""}`.match(/(\d+)\.(\d+)/);
  if (!match) {
    return false;
  }
  const major = Number(match[1]);
  const minor = Number(match[2]);
  return major > 1 || (major === 1 && minor >= 14);
}

function updateActionProvidersAvailabilityState(nextState) {
  if (!nextState) {
    return;
  }

  actionProvidersAvailabilityState.loaded = true;

  if (typeof nextState.zapretInstalled !== "undefined") {
    actionProvidersAvailabilityState.zapretInstalled = Boolean(
      nextState.zapretInstalled,
    );
  }

  if (typeof nextState.zapret2Installed !== "undefined") {
    actionProvidersAvailabilityState.zapret2Installed = Boolean(
      nextState.zapret2Installed,
    );
  }

  if (typeof nextState.byedpiInstalled !== "undefined") {
    actionProvidersAvailabilityState.byedpiInstalled = Boolean(
      nextState.byedpiInstalled,
    );
  }

  if (
    typeof nextState.singBoxOpenConnect !== "undefined" ||
    typeof nextState.singBoxVersion !== "undefined"
  ) {
    if (typeof nextState.singBoxVersion === "string") {
      singBoxInstalledVersion = nextState.singBoxVersion;
    }
    singBoxRealityMlkemAvailable = singBoxExtendedRevisionSupportsRealityMlkem(
      singBoxInstalledVersion,
    );
    singBoxOpenConnectAvailable =
      Boolean(nextState.singBoxOpenConnect) ||
      singBoxVersionSupportsOpenConnect(nextState.singBoxVersion);
    refreshOpenConnectVisibility();
    refreshRealityMlkemVisibility();
  }

  actionProvidersAvailabilityPromise = null;
}

function updateActionProvidersAvailabilityFromSystemInfo(systemInfo) {
  if (!systemInfo || !systemInfo.providerInfoLoaded) {
    return;
  }

  const version = `${systemInfo.sing_box_version || ""}`.trim();
  const versionKnown =
    version !== "" && !/^(loading|unknown|not installed)/i.test(version);
  const openConnectFlag = Number(systemInfo.sing_box_openconnect) === 1;
  const payload = {
    zapretInstalled: Boolean(systemInfo.zapret_installed),
    zapret2Installed: Boolean(systemInfo.zapret2_installed),
    byedpiInstalled: Boolean(systemInfo.byedpi_installed),
  };
  if (versionKnown || openConnectFlag) {
    payload.singBoxVersion = version;
    payload.singBoxOpenConnect = openConnectFlag;
  }
  updateActionProvidersAvailabilityState(payload);
}

function setActionProvidersAvailabilityLoader(loader) {
  actionProvidersAvailabilityLoader =
    typeof loader === "function" ? loader : null;
}

if (typeof window !== "undefined") {
  window.addEventListener(ACTION_PROVIDERS_AVAILABILITY_EVENT, (event) => {
    updateActionProvidersAvailabilityState(event.detail);
  });
}

if (main.store && typeof main.store.subscribe === "function") {
  main.store.subscribe((next, _prev, diff) => {
    if (!diff || diff.diagnosticsSystemInfo) {
      updateActionProvidersAvailabilityFromSystemInfo(
        next.diagnosticsSystemInfo,
      );
    }
  });
}

function getLuciLanguage() {
  if (typeof L !== "undefined" && L.env && L.env.lang) {
    return `${L.env.lang}`.replace("_", "-");
  }

  if (document.documentElement.lang) {
    return document.documentElement.lang;
  }

  return navigator.language || "en";
}

function getRegionDisplayName(code) {
  const normalizedCode = `${code || ""}`.toUpperCase();
  const language = getLuciLanguage();
  const cacheKey = `${language}:${normalizedCode}`;

  if (regionDisplayNamesCache[cacheKey]) {
    return regionDisplayNamesCache[cacheKey];
  }

  try {
    if (typeof Intl !== "undefined" && Intl.DisplayNames) {
      const displayNames = new Intl.DisplayNames([language, "en"], {
        type: "region",
      });
      const displayName = displayNames.of(normalizedCode);
      if (displayName && displayName !== normalizedCode) {
        regionDisplayNamesCache[cacheKey] = displayName;
        return displayName;
      }
    }
  } catch (_error) {
    // Fall through to the static fallback.
  }

  const fallback = REGION_NAME_FALLBACKS[normalizedCode] || normalizedCode;
  regionDisplayNamesCache[cacheKey] = fallback;
  return fallback;
}

function getCountryFlagEmoji(code) {
  const normalizedCode = `${code || ""}`.toUpperCase();

  if (!/^[A-Z]{2}$/.test(normalizedCode)) {
    return "";
  }

  return String.fromCodePoint(
    ...normalizedCode
      .split("")
      .map((char) => 0x1f1e6 + char.charCodeAt(0) - 65),
  );
}

function getCountryOptionLabel(code) {
  return `${getCountryFlagEmoji(code)} ${getRegionDisplayName(code)}`;
}

function validateCountryCode(_section_id, value) {
  const values = Array.isArray(value) ? value : [value];
  const normalizedValues = values
    .filter((item) => item && `${item}`.length)
    .map((item) => `${item}`.toUpperCase());

  if (!normalizedValues.length) {
    return true;
  }

  return normalizedValues.every((item) => COUNTRY_CODES.includes(item))
    ? true
    : _("Unknown country");
}

function plainObject(value) {
  return value && typeof value === "object" && !Array.isArray(value)
    ? value
    : {};
}

function safeCacheSectionName(section_id) {
  return /^[A-Za-z0-9_-]+$/.test(`${section_id || ""}`);
}

function filteredOutboundMetadataFromCache(cache) {
  const metadata = plainObject(plainObject(cache).outboundMetadata);
  const names = plainObject(metadata.names);
  const countries = plainObject(metadata.countries);
  const candidateTags = Array.isArray(cache.urltestCandidateTags)
    ? cache.urltestCandidateTags
    : [];
  const groups = plainObject(cache.urltestGroups);
  const result = {
    names: {},
    countries: {},
  };

  if (candidateTags.length > 0) {
    candidateTags.forEach((tag) => {
      tag = `${tag || ""}`;
      if (!tag) {
        return;
      }
      if (names[tag] != null) {
        result.names[tag] = names[tag];
      }
      if (countries[tag] != null) {
        result.countries[tag] = countries[tag];
      }
    });
    return result;
  }

  Object.entries(names).forEach(([tag, name]) => {
    if (!groups[tag]) {
      result.names[tag] = name;
    }
  });
  Object.entries(countries).forEach(([tag, country]) => {
    if (!groups[tag]) {
      result.countries[tag] = country;
    }
  });

  return result;
}

function readOutboundMetadataFromSectionCache(section_id) {
  if (!safeCacheSectionName(section_id)) {
    return Promise.resolve({ names: {}, countries: {} });
  }

  return fs
    .read(`${SECTION_CACHE_DIR}/${section_id}.json`)
    .then((raw) => filteredOutboundMetadataFromCache(JSON.parse(raw || "{}")))
    .catch(() => ({ names: {}, countries: {} }));
}

function loadOutboundNameChoices(section_id) {
  if (outboundNameChoicesCache.has(section_id)) {
    return Promise.resolve(outboundNameChoicesCache.get(section_id));
  }

  if (outboundNameChoicesInflight.has(section_id)) {
    return outboundNameChoicesInflight.get(section_id);
  }

  const task = readOutboundMetadataFromSectionCache(section_id)
    .then((metadata) => {
      const names = Object.values(plainObject(metadata.names));

      const choices = names
        .filter(Boolean)
        .filter((name, index, values) => values.indexOf(name) === index)
        .sort((a, b) => `${a}`.localeCompare(`${b}`));

      outboundNameChoicesCache.set(section_id, choices);

      return choices;
    })
    .catch(() => [])
    .finally(() => {
      outboundNameChoicesInflight.delete(section_id);
    });

  outboundNameChoicesInflight.set(section_id, task);

  return task;
}

function normalizeDynamicListItems(value) {
  if (!value) {
    return [];
  }

  if (Array.isArray(value)) {
    return value
      .map((item) => `${item || ""}`.trim())
      .filter((item) => item.length);
  }

  const normalized = `${value}`.trim();
  return normalized.length ? [normalized] : [];
}

function uniqueDynamicListItems(value) {
  const seen = new Set();
  const result = [];

  normalizeDynamicListItems(value).forEach((item) => {
    if (!seen.has(item)) {
      seen.add(item);
      result.push(item);
    }
  });

  return result;
}

function readItemSettingsMap(section_id, settingsKey) {
  const raw = uci.get(UCI_PACKAGE, section_id, settingsKey);

  if (!raw) {
    return {};
  }

  try {
    const parsed = JSON.parse(`${raw}`);
    return parsed && typeof parsed === "object" && !Array.isArray(parsed)
      ? parsed
      : {};
  } catch (_error) {
    return {};
  }
}

function compactItemSettings(values) {
  const result = {};

  Object.entries(values || {}).forEach(([key, value]) => {
    if (value === undefined || value === null || value === "") {
      return;
    }

    if (Array.isArray(value)) {
      const items = value
        .map((item) => `${item || ""}`.trim())
        .filter((item) => item.length);

      if (items.length) {
        result[key] = items;
      }
      return;
    }

    result[key] = `${value}`;
  });

  return result;
}

function writeItemSettingsMap(section_id, settingsKey, map) {
  const result = {};

  Object.entries(map || {}).forEach(([item, settings]) => {
    const compact = compactItemSettings(settings);
    if (item && Object.keys(compact).length) {
      result[item] = compact;
    }
  });

  if (Object.keys(result).length) {
    uci.set(UCI_PACKAGE, section_id, settingsKey, JSON.stringify(result));
  } else {
    uci.unset(UCI_PACKAGE, section_id, settingsKey);
  }
}

function cleanupListItemSettings(section_id, settingsKey, values) {
  if (!settingsKey) {
    return;
  }

  const keep = new Set(normalizeDynamicListItems(values));
  const map = readItemSettingsMap(section_id, settingsKey);
  let changed = false;

  Object.keys(map).forEach((item) => {
    if (!keep.has(item)) {
      delete map[item];
      changed = true;
    }
  });

  if (changed) {
    writeItemSettingsMap(section_id, settingsKey, map);
  }
}

function itemSettingsFlag(settings, key, defaultValue) {
  const value = settings ? settings[key] : null;

  if (value === undefined || value === null || value === "") {
    return Boolean(defaultValue);
  }

  return value === true || `${value}` === "1";
}

function ensureConnectionsDynamicListStyles() {
  if (document.getElementById(CONNECTIONS_DYNLIST_STYLE_ID)) {
    return;
  }

  document.head.appendChild(
    E(
      "style",
      { id: CONNECTIONS_DYNLIST_STYLE_ID },
      `
.fkp-connections-dynlist > .item {
  --fkp-dynlist-action-width: 2em;
  padding-right: calc(var(--fkp-dynlist-action-width) * 2);
  position: relative;
}

.fkp-connections-dynlist > .item > .fkp-dynlist-settings {
  align-items: center;
  border: 1px solid var(--border-color-high, currentColor);
  border-right: 0;
  border-radius: 0;
  bottom: -1px;
  color: inherit;
  cursor: pointer;
  display: inline-flex;
  font: inherit;
  font-size: 0.9em;
  justify-content: center;
  line-height: 1;
  min-height: 0;
  min-width: var(--fkp-dynlist-action-width);
  padding: 0;
  pointer-events: auto;
  position: absolute;
  right: calc(var(--fkp-dynlist-action-width) - 1px);
  user-select: none;
  text-decoration: none;
  top: -1px;
  width: var(--fkp-dynlist-action-width);
  z-index: 1;
}

.fkp-connections-dynlist > .item > .fkp-dynlist-settings:hover,
.fkp-connections-dynlist > .item > .fkp-dynlist-settings:focus {
  --focus-color-rgb: 82, 168, 236;
  outline: 0;
  border-color: rgba(var(--focus-color-rgb), 0.8) !important;
  box-shadow: inset 0 1px 3px hsla(var(--border-color-low-hsl), .01), 0 0 8px rgba(var(--focus-color-rgb), 0.6);
  text-decoration: none;
}

.fkp-connections-dynlist > .add-item > .cbi-dropdown {
  width: 100%;
}

.fkp-interface-dynlist-label {
  align-items: center;
  display: inline-flex;
  gap: 0.25em;
  max-width: 100%;
  vertical-align: middle;
}

.fkp-interface-dynlist-label > img {
  flex: 0 0 auto;
  height: 1.35em;
  width: auto;
}

.fkp-interface-dynlist-label > span {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.fkp-button-add-dynlist > .add-item {
  align-items: stretch;
  background: transparent;
  border: 0;
  border-radius: 0;
  box-shadow: none;
  display: flex;
  margin-top: 4px;
  max-width: 100%;
  min-width: 0;
  overflow: visible;
  padding: 0;
  width: var(--fkp-button-add-width, 210px);
}

.fkp-button-add-dynlist > .add-item > input[type="text"] {
  display: none !important;
}

.fkp-button-add-dynlist > .add-item > .cbi-button-add {
  align-items: center !important;
  background: linear-gradient(var(--background-color-high, var(--primary, ButtonFace)) 0%, var(--border-color-low, var(--primary, ButtonFace)) 100%) !important;
  border: 1px solid var(--border-color-high, var(--primary, currentColor)) !important;
  border-radius: 3px !important;
  box-shadow: inset 0 1px 3px hsla(var(--border-color-low-hsl, 0, 0%, 0%), .01) !important;
  box-sizing: border-box !important;
  color: var(--text-color-medium, var(--white, ButtonText)) !important;
  cursor: pointer !important;
  display: flex !important;
  font-size: 13px !important;
  height: 30px !important;
  justify-content: flex-start !important;
  margin-left: 0 !important;
  max-height: 30px !important;
  min-height: 30px !important;
  max-width: 100% !important;
  overflow: hidden !important;
  padding: 0 4px !important;
  text-overflow: ellipsis !important;
  transition: border linear .2s, box-shadow linear .2s !important;
  white-space: nowrap !important;
  width: 100% !important;
}

.fkp-button-add-dynlist > .add-item > .cbi-button-add:hover,
.fkp-button-add-dynlist > .add-item > .cbi-button-add:focus {
  border-color: rgba(82, 168, 236, .8) !important;
  box-shadow: inset 0 1px 3px hsla(var(--border-color-low-hsl, 0, 0%, 0%), .01), 0 0 8px rgba(82, 168, 236, .6) !important;
  outline: 0;
}

body.modal-overlay-active > #modal_overlay > .modal.cbi-modal > .cbi-map.flash {
  animation: none !important;
}

`,
    ),
  );
}

function findDynamicListItemByValue(dl, value) {
  const stringValue = `${value}`;
  const items = dl.querySelectorAll(".item");

  for (let i = 0; i < items.length; i += 1) {
    const hidden = items[i].querySelector('input[type="hidden"]');
    if (
      hidden &&
      hidden.parentNode === items[i] &&
      hidden.value === stringValue
    ) {
      return items[i];
    }
  }

  return null;
}

function dynamicListItemCurrentValue(item, fallback) {
  const hidden = item ? item.querySelector('input[type="hidden"]') : null;
  return hidden && hidden.parentNode === item ? hidden.value : fallback;
}

function dynamicListItemValues(dl) {
  return Array.from(dl.querySelectorAll(".item"))
    .map((item) => {
      const hidden = item.querySelector('input[type="hidden"]');
      return hidden && hidden.parentNode === item ? hidden.value : null;
    })
    .filter((value) => value != null);
}

function updateDynamicListItemLabel(item, label) {
  const labelNode = item ? item.querySelector(".fkp-dynlist-label") : null;
  if (labelNode) {
    labelNode.textContent = `${label || ""}`;
  }
}

function addDynamicListItem(widget, value, text) {
  if (!widget || !widget.node) {
    return null;
  }

  const normalized = `${value || ""}`.trim();
  if (!normalized) {
    return null;
  }

  if (
    typeof widget.options.hasEquivalentValue === "function" &&
    widget.options.hasEquivalentValue(normalized, widget.node)
  ) {
    widget.dispatchCbiDynlistChange(widget.node, normalized);
    return null;
  }

  widget.addItem(widget.node, normalized, text || null, false);
  widget.dispatchCbiDynlistChange(widget.node, normalized);
  updateButtonAddDynamicListLayout(widget.node, widget.options.addButtonLabel);

  return findDynamicListItemByValue(widget.node, normalized);
}

function updateButtonAddDynamicListLayout(dl, label) {
  const addButton = dl ? dl.querySelector(".add-item > .cbi-button-add") : null;
  if (!addButton) {
    return;
  }

  addButton.textContent = label || "+";
  addButton.setAttribute("role", "button");
  addButton.setAttribute("tabindex", "0");
  dl.style.setProperty(
    "--fkp-button-add-width",
    dl.querySelector(".item") ? "100%" : "210px",
  );
}

function setDynamicListItemValue(item, value) {
  const hidden = item ? item.querySelector('input[type="hidden"]') : null;
  if (hidden && hidden.parentNode === item) {
    hidden.value = `${value || ""}`;
  }
}

function parseOutboundJsonObject(value) {
  try {
    const parsed = JSON.parse(`${value || ""}`);
    return parsed && typeof parsed === "object" && !Array.isArray(parsed)
      ? parsed
      : null;
  } catch (_error) {
    return null;
  }
}

function outboundJsonDisplayTag(value) {
  const parsed = parseOutboundJsonObject(value);
  const tag = parsed && typeof parsed.tag === "string" ? parsed.tag.trim() : "";
  return tag || "";
}

function outboundJsonListItemLabel(value) {
  return E(
    "span",
    { class: "fkp-dynlist-label" },
    outboundJsonDisplayTag(value) || _("JSON outbound"),
  );
}

function cleanFormSectionData(sectionData) {
  const result = {};

  Object.entries(sectionData || {}).forEach(([key, value]) => {
    if (!key || key.charAt(0) === ".") {
      return;
    }

    result[key] = Array.isArray(value) ? value.slice() : value;
  });

  return result;
}

const SettingsUIDynamicList = ui.DynamicList.extend({
  render() {
    ensureConnectionsDynamicListStyles();

    const node = ui.DynamicList.prototype.render.apply(this, arguments);
    node.classList.add("fkp-connections-dynlist");
    return node;
  },

  addItem(dl, value, text, flash) {
    if (
      flash &&
      typeof this.options.hasEquivalentValue === "function" &&
      this.options.hasEquivalentValue(value, dl)
    ) {
      this.dispatchCbiDynlistChange(dl, value);
      return;
    }

    const itemText =
      typeof this.options.itemLabel === "function"
        ? this.options.itemLabel(value, text)
        : text;

    ui.DynamicList.prototype.addItem.call(this, dl, value, itemText, flash);

    const item = findDynamicListItemByValue(dl, value);
    const hasSettings =
      typeof this.options.hasSettings === "function"
        ? this.options.hasSettings(value)
        : true;

    if (!item || item.querySelector(".fkp-dynlist-settings") || !hasSettings) {
      return;
    }

    item.appendChild(
      E(
        "span",
        {
          role: "button",
          tabindex: this.options.disabled ? null : "0",
          class: "fkp-dynlist-settings",
          "aria-label": _("Settings"),
          "aria-disabled": this.options.disabled ? "true" : null,
          click: (event) => {
            event.preventDefault();
            event.stopPropagation();

            if (this.options.disabled) {
              return;
            }

            if (typeof this.options.settingsHandler === "function") {
              this.options.settingsHandler(
                dynamicListItemCurrentValue(item, value),
                item,
                this,
                {},
              );
            }
          },
          keydown: (event) => {
            if (event.key !== "Enter" && event.key !== " ") {
              return;
            }

            event.preventDefault();
            event.stopPropagation();

            if (
              !this.options.disabled &&
              typeof this.options.settingsHandler === "function"
            ) {
              this.options.settingsHandler(
                dynamicListItemCurrentValue(item, value),
                item,
                this,
                {},
              );
            }
          },
        },
        "\u2699",
      ),
    );
  },
  handleClick(event) {
    if (event.target.closest(".fkp-dynlist-settings")) {
      return;
    }

    return ui.DynamicList.prototype.handleClick.apply(this, arguments);
  },
});

const ButtonAddSettingsUIDynamicList = SettingsUIDynamicList.extend({
  render() {
    const node = SettingsUIDynamicList.prototype.render.apply(this, arguments);
    node.classList.add("fkp-button-add-dynlist");

    const input = node.querySelector('.add-item > input[type="text"]');
    if (input) {
      input.setAttribute("aria-hidden", "true");
      input.setAttribute("tabindex", "-1");
    }

    updateButtonAddDynamicListLayout(node, this.options.addButtonLabel);

    node.addEventListener("cbi-dynlist-change", () => {
      updateButtonAddDynamicListLayout(node, this.options.addButtonLabel);
    });

    return node;
  },

  addButtonItem() {
    if (typeof this.options.settingsHandler === "function") {
      this.options.settingsHandler("", null, this, { adding: true });
    }
  },

  handleClick(event) {
    if (
      !this.options.disabled &&
      event.target.closest(".add-item > .cbi-button-add")
    ) {
      event.preventDefault();
      event.stopPropagation();
      this.addButtonItem(event.currentTarget);
      return;
    }

    return SettingsUIDynamicList.prototype.handleClick.apply(this, arguments);
  },

  handleKeydown(event) {
    if (
      !this.options.disabled &&
      event.target.closest(".add-item > .cbi-button-add") &&
      (event.key === "Enter" || event.key === " ")
    ) {
      event.preventDefault();
      event.stopPropagation();
      this.addButtonItem(event.currentTarget);
      return;
    }

    return ui.DynamicList.prototype.handleKeydown.apply(this, arguments);
  },
});

const SettingsDynamicList = form.DynamicList.extend({
  childOwner(section_id) {
    return typeof this.childOwnerId === "function"
      ? `${this.childOwnerId(section_id) || ""}`.trim()
      : section_id;
  },

  parentSection(section_id) {
    return typeof this.parentSectionId === "function"
      ? `${this.parentSectionId(section_id) || ""}`.trim()
      : section_id;
  },

  load(section_id) {
    if (this.childType) {
      return getChildItemIds(
        this.childOwner(section_id),
        this.childType,
        this.ownerOption,
      );
    }

    return form.DynamicList.prototype.load.apply(this, arguments);
  },

  renderWidget(section_id, _option_index, cfgvalue) {
    const value = cfgvalue != null ? cfgvalue : this.default;
    const choices = this.transformChoices();
    const WidgetClass = this.buttonAdd
      ? ButtonAddSettingsUIDynamicList
      : SettingsUIDynamicList;
    const widget = new WidgetClass(L.toArray(value), choices, {
      id: this.cbid(section_id),
      sort: this.keylist,
      allowduplicates: this.allowduplicates,
      optional: this.optional || this.rmempty,
      datatype: this.datatype,
      placeholder: this.placeholder,
      validate: L.bind(this.validate, this, section_id),
      disabled: this.readonly != null ? this.readonly : this.map.readonly,
      addButtonLabel:
        typeof this.addButtonLabel === "function"
          ? this.addButtonLabel(section_id)
          : this.addButtonLabel,
      settingsHandler: (itemValue, _item, widget, context) => {
        if (typeof this.renderItemSettingsModal === "function") {
          const ownerId = this.childOwner(section_id);
          this.renderItemSettingsModal(
            ownerId,
            `${itemValue}`,
            this,
            widget,
            _item,
            Object.assign({}, context || {}, {
              parentSectionId: this.parentSection(section_id),
              ownerId,
            }),
          );
        }
      },
      itemLabel: (itemValue, text) => {
        if (typeof this.renderListItemLabel === "function") {
          return this.renderListItemLabel(
            this.childOwner(section_id),
            `${itemValue}`,
            text,
          );
        }

        return text;
      },
      hasSettings: (itemValue) => {
        if (typeof this.hasItemSettings === "function") {
          return this.hasItemSettings(
            this.childOwner(section_id),
            `${itemValue}`,
          );
        }

        if (this.childType) {
          return isExistingChildItem(
            this.childOwner(section_id),
            `${itemValue}`,
            this.childType,
            this.ownerOption,
          );
        }

        return true;
      },
      hasEquivalentValue: (itemValue, dl) => {
        const inputValueForItem = (value) => {
          const ownerId = this.childOwner(section_id);

          if (typeof this.inputValueForItem === "function") {
            return `${this.inputValueForItem(ownerId, `${value || ""}`) || ""}`.trim();
          }

          if (this.childType && this.childValueOption) {
            return childItemInputValue(
              ownerId,
              `${value || ""}`,
              this.childType,
              this.childValueOption,
              this.ownerOption,
            );
          }

          return `${value || ""}`.trim();
        };
        const normalized = inputValueForItem(itemValue);

        return Boolean(
          normalized &&
            dynamicListItemValues(dl).some(
              (existingValue) =>
                inputValueForItem(existingValue) === normalized,
            ),
        );
      },
    });

    const node = widget.render();
    if (typeof this.onListChange === "function") {
      node.addEventListener("cbi-dynlist-change", () => {
        this.onListChange(section_id);
      });
    }

    return node;
  },

  parse(section_id) {
    if (
      this.isActive(section_id) &&
      typeof this.validateItemsOnSave === "function"
    ) {
      const result = this.validateItemsOnSave(
        this.childType ? this.childOwner(section_id) : section_id,
        this.formvalue(section_id),
        this,
        section_id,
      );
      if (result !== true) {
        const title = this.stripTags(this.title).trim();
        return Promise.reject(
          new TypeError(
            `${_('Option "%s" contains an invalid input value.').format(title || this.option)} ${result}`,
          ),
        );
      }
    }

    return form.DynamicList.prototype.parse.apply(this, arguments);
  },

  write(section_id, value) {
    if (this.childType) {
      const ownerId = this.childOwner(section_id);
      const itemIds = materializeChildItems(
        ownerId,
        {
          typeName: this.childType,
          valueOption: this.childValueOption,
          ownerOption: this.ownerOption,
          createId: this.createId,
          defaults: this.childDefaults,
          stagedSettings:
            typeof this.stagedChildSettings === "function"
              ? (itemValue, itemId, created) =>
                  this.stagedChildSettings(ownerId, itemValue, itemId, created)
              : null,
        },
        value,
      );
      cleanupRemovedChildItems(
        ownerId,
        this.childType,
        itemIds,
        this.ownerOption,
      );
      if (typeof this.afterMaterializeChildItems === "function") {
        this.afterMaterializeChildItems(ownerId, itemIds);
      }
      uci.unset(UCI_PACKAGE, section_id, this.option);
      cleanupListItemSettings(ownerId, this.settingsKey, itemIds);
      if (typeof this.clearStagedChildSettings === "function") {
        this.clearStagedChildSettings(ownerId);
      }
      return;
    }

    const result = form.DynamicList.prototype.write.apply(this, arguments);
    cleanupListItemSettings(section_id, this.settingsKey, value);
    return result;
  },

  remove(section_id) {
    if (this.childType) {
      cleanupRemovedChildItems(
        this.childOwner(section_id),
        this.childType,
        [],
        this.ownerOption,
      );
      uci.unset(UCI_PACKAGE, section_id, this.option);
      return;
    }

    if (this.settingsKey) {
      uci.unset(UCI_PACKAGE, section_id, this.settingsKey);
    }

    return form.DynamicList.prototype.remove.apply(this, arguments);
  },
});

const ButtonAddSettingsDynamicList = SettingsDynamicList.extend({
  buttonAdd: true,
});

function configureLiveDynamicListChoices(option, getChoices) {
  option.renderWidget = function (section_id, _option_index, cfgvalue) {
    const values = L.toArray(cfgvalue != null ? cfgvalue : this.default);
    const choices = getChoices(section_id, values);
    const labels = {};
    choices.forEach((choice) => {
      labels[choice.value] = choice.label;
    });
    refreshOptionChoices(this, choices);
    let choiceSignature = JSON.stringify(
      choices.map((choice) => [choice.value, choice.label]),
    );
    // form.DynamicList passes null when there are no choices, which permanently
    // renders a plain input. An empty object keeps the stock combobox alive so
    // later live choices can be added without reopening the modal.
    const widget = new ui.DynamicList(values, labels, {
      id: this.cbid(section_id),
      sort: this.keylist,
      allowduplicates: this.allowduplicates,
      optional: this.optional || this.rmempty,
      datatype: this.datatype,
      placeholder: this.placeholder,
      validate: L.bind(this.validate, this, section_id),
      disabled: this.readonly != null ? this.readonly : this.map.readonly,
    });
    const node = widget.render();
    const refreshChoices = () => {
      if (!node.isConnected) {
        return false;
      }

      const currentValues = widget.getValue();
      const currentChoices = getChoices(section_id, currentValues);
      const currentLabels = {};
      currentChoices.forEach((choice) => {
        currentLabels[choice.value] = choice.label;
      });
      const currentSignature = JSON.stringify(
        currentChoices.map((choice) => [choice.value, choice.label]),
      );

      if (currentSignature === choiceSignature) {
        return;
      }
      choiceSignature = currentSignature;

      refreshOptionChoices(this, currentChoices);
      widget.choices = currentLabels;
      widget.clearChoices();
      widget.addChoices(
        currentChoices.map((choice) => choice.value),
        currentLabels,
      );
      return true;
    };
    const refreshBeforeOpening = (event) => {
      if (event.target && event.target.closest(".add-item")) {
        refreshChoices();
      }
    };
    node.addEventListener("mousedown", refreshBeforeOpening, true);
    node.addEventListener("focusin", refreshBeforeOpening, true);

    if (!dashboardFilterChoiceRefreshers.has(section_id)) {
      dashboardFilterChoiceRefreshers.set(section_id, new Set());
    }
    dashboardFilterChoiceRefreshers.get(section_id).add(refreshChoices);

    return node;
  };
}

function countryChoices() {
  return COUNTRY_CODES.map((code) => ({
    value: code,
    label: getCountryOptionLabel(code),
  })).sort((a, b) => a.label.localeCompare(b.label));
}

function currentOutboundNameChoices(section_id, values) {
  if (!outboundNameChoicesCache.has(section_id)) {
    loadOutboundNameChoices(section_id);
  }

  const seen = new Set();
  const result = [];
  const append = (name) => {
    const value = `${name || ""}`.trim();
    if (!value || seen.has(value)) {
      return;
    }

    seen.add(value);
    result.push({ value, label: value });
  };

  (outboundNameChoicesCache.get(section_id) || []).forEach(append);
  currentDraftOutboundNames(section_id).forEach(append);
  normalizeDynamicListItems(values).forEach(append);

  return result.sort((a, b) => a.label.localeCompare(b.label));
}

function currentSourceOptionValues(section_id, optionName) {
  const liveValues = currentLiveDynamicListValues(section_id, optionName);
  if (liveValues != null) {
    return liveValues;
  }

  const option = outboundNameSourceOptions.get(optionName);

  if (option && typeof option.formvalue === "function") {
    try {
      const value = option.formvalue(section_id);
      if (value != null) {
        return normalizeDynamicListItems(value);
      }
    } catch (_error) {
      // Fall back to the LuCI UCI cache when the section widget is not mounted.
    }
  }

  return getConfigListValues(section_id, optionName);
}

function currentLiveDynamicListValues(section_id, optionName) {
  if (typeof document === "undefined") {
    return null;
  }

  const widget = document.getElementById(
    `cbid.${UCI_PACKAGE}.${section_id}.${optionName}`,
  );
  if (!widget) {
    return null;
  }

  const values = Array.from(
    widget.querySelectorAll('.item > input[type="hidden"]'),
  )
    .map((input) => `${input.value || ""}`.trim())
    .filter(Boolean);
  const pendingInput = widget.querySelector('.add-item > input[type="text"]');
  const pendingValue = `${(pendingInput && pendingInput.value) || ""}`.trim();

  if (
    pendingValue &&
    !pendingInput.classList.contains("cbi-input-invalid") &&
    !values.includes(pendingValue)
  ) {
    values.push(pendingValue);
  }

  return values;
}

function currentDraftOutboundNames(section_id) {
  const names = [];

  currentSourceOptionValues(section_id, "selector_proxy_links").forEach(
    (value, index) => {
      const name = main.getProxyUrlName(`${value || ""}`);
      names.push(name || `${section_id}-${index + 1}-out`);
    },
  );
  currentSourceOptionValues(section_id, "interfaces").forEach((itemId) => {
    const normalized = childItemInputValue(
      section_id,
      itemId,
      "section_interface",
      "name",
    ).trim();
    if (normalized) {
      names.push(normalized);
    }
  });
  currentSourceOptionValues(section_id, "outbound_jsons").forEach((value) => {
    const tag = outboundJsonDisplayTag(value);
    if (tag) {
      names.push(tag);
    }
  });
  currentSourceOptionValues(section_id, "xdrive_outbounds").forEach((value) => {
    const tag = xdriveDisplayName(value);
    if (tag && tag !== _("XDRIVE")) {
      names.push(tag);
    }
  });

  return names;
}

function currentSectionGroupValues(section_id, typeName) {
  const liveValues = currentLiveDynamicListValues(section_id, typeName);
  if (liveValues != null) {
    return liveValues;
  }

  const option = sectionGroupSourceOptions.get(typeName);
  if (option && typeof option.formvalue === "function") {
    try {
      const value = option.formvalue(section_id);
      if (value != null) {
        return normalizeDynamicListItems(value);
      }
    } catch (_error) {
      // Fall back to the child sections when the widget is not mounted.
    }
  }

  return getChildItemIds(section_id, typeName);
}

function sectionGroupDisplayName(section_id, typeName, value) {
  const itemId = `${value || ""}`.trim();
  if (isExistingChildItem(section_id, itemId, typeName)) {
    return `${uci.get(UCI_PACKAGE, itemId, "name") || itemId}`.trim();
  }

  const option = sectionGroupSourceOptions.get(typeName);
  const pending =
    option && option.pendingChildSettings
      ? option.pendingChildSettings[section_id]
      : null;
  const settings = pending && pending[itemId];
  return `${(settings && settings.name) || itemId}`.trim();
}

function currentSectionGroupChoices(section_id, selectedValues = []) {
  const seen = new Set();
  const result = [];
  const append = (typeName, value) => {
    value = `${value || ""}`.trim();
    if (!value) {
      return;
    }

    const name = sectionGroupDisplayName(section_id, typeName, value) || value;
    if (seen.has(name)) {
      return;
    }

    seen.add(name);
    result.push({ value: name, label: name });
  };

  currentSectionGroupValues(section_id, "urltest").forEach((value) =>
    append("urltest", value),
  );
  currentSectionGroupValues(section_id, "priority_group").forEach((value) =>
    append("priority_group", value),
  );
  normalizeDynamicListItems(selectedValues).forEach((value) => {
    value = `${value || ""}`.trim();
    if (value && !seen.has(value)) {
      seen.add(value);
      result.push({ value, label: value });
    }
  });

  return result.sort((left, right) => left.label.localeCompare(right.label));
}

function refreshDashboardFilterChoiceWidgets(section_id) {
  const refreshers = dashboardFilterChoiceRefreshers.get(section_id);
  if (!refreshers) {
    return;
  }

  refreshers.forEach((refresh) => {
    if (refresh() === false) {
      refreshers.delete(refresh);
    }
  });

  if (refreshers.size === 0) {
    dashboardFilterChoiceRefreshers.delete(section_id);
  }
}

function isDownloadThroughTargetSection(section, currentSectionId) {
  const sectionName = getUciSectionName(section);
  const action = (section && section.action) || "";

  if (
    !sectionName ||
    sectionName === currentSectionId ||
    section.enabled === "0"
  ) {
    return false;
  }

  if (["connection", "proxy", "outbound", "vpn"].includes(action)) {
    return true;
  }

  if (action === "zapret") {
    return isZapretInstalledForUi();
  }

  if (action === "zapret2") {
    return isZapret2InstalledForUi();
  }

  if (action === "byedpi") {
    return isByedpiInstalledForUi();
  }

  return false;
}

function subscriptionDownloadTargetChoices(section_id) {
  return (uci.sections(UCI_PACKAGE, "section") || [])
    .filter((section) => isDownloadThroughTargetSection(section, section_id))
    .map((section) => ({
      value: getUciSectionName(section),
      label: getUciSectionLabel(section),
    }));
}

function dnsTypeChoices(includeDoh3, includeDot) {
  const choices = [{ value: "doh", label: _("DNS over HTTPS (DoH)") }];
  if (includeDoh3 !== false) {
    choices.push({ value: "doh3", label: _("DNS over HTTP/3 (DoH3)") });
  }
  choices.push({ value: "doq", label: _("DNS over QUIC (DoQ)") });
  if (includeDot !== false) {
    choices.push({ value: "dot", label: _("DNS over TLS (DoT)") });
  }
  choices.push({ value: "udp", label: "UDP" });
  return choices;
}

function isConnectionNetworkInterfaceAllowed(deviceName, device) {
  if (CONNECTIONS_BLOCKED_INTERFACES.includes(deviceName)) {
    return false;
  }

  if (!device) {
    return true;
  }

  const type = device.getType();
  const isWireless =
    type === "wifi" || type === "wireless" || type.indexOf("wlan") >= 0;

  return !isWireless;
}

function renderNetworkInterfaceChoice(device) {
  const name = device.getName();
  const type = device.getType();

  return E([
    E("img", {
      title: device.getI18n(),
      src: L.resource(
        "icons/%s%s.svg".format(type, device.isUp() ? "" : "_disabled"),
      ),
    }),
    E("span", { class: "hide-open" }, [name]),
    E("span", { class: "hide-close" }, [device.getI18n()]),
  ]);
}

function renderNetworkInterfaceListItem(device, fallbackName) {
  const name = device ? device.getName() : fallbackName;
  const type = device ? device.getType() : "ethernet";
  const up = device ? device.isUp() : false;

  return E("span", { class: "fkp-interface-dynlist-label" }, [
    E("img", {
      title: device ? device.getI18n() : _("Network Interface"),
      src: L.resource("icons/%s%s.svg".format(type, up ? "" : "_disabled")),
    }),
    E("span", {}, [name]),
  ]);
}

function refreshNetworkInterfaceOptionValues(option) {
  option.keylist = [];
  option.vallist = [];
  option.interfaceChoiceMap = {};
  option.interfaceDeviceMap = {};

  (option.devices || []).forEach((device) => {
    const name = device.getName();
    const type = device.getType();

    if (
      name === "lo" ||
      type === "alias" ||
      !isConnectionNetworkInterfaceAllowed(name, device)
    ) {
      return;
    }

    option.value(name, renderNetworkInterfaceChoice(device));
    option.interfaceChoiceMap[name] = true;
    option.interfaceDeviceMap[name] = device;
  });
}

const InterfaceSettingsDynamicList = SettingsDynamicList.extend({
  load(section_id) {
    return network.getDevices().then(
      L.bind(function (devices) {
        this.devices = devices || [];
        refreshNetworkInterfaceOptionValues(this);

        return this.super("load", section_id);
      }, this),
    );
  },

  validate(section_id, value) {
    value = childItemInputValue(section_id, value, "section_interface", "name");

    if (!value || value.length === 0) {
      return true;
    }

    if (!this.interfaceChoiceMap || !this.interfaceChoiceMap[value]) {
      return _("Select an existing network interface");
    }

    return true;
  },

  renderListItemLabel(section_id, value, text) {
    value = childItemInputValue(section_id, value, "section_interface", "name");

    return renderNetworkInterfaceListItem(
      this.interfaceDeviceMap ? this.interfaceDeviceMap[value] : null,
      value || text,
    );
  },
});

function urlTestFilterModeChoices() {
  return [
    { value: "disabled", label: _("All servers") },
    { value: "exclude", label: _("All except selected") },
    { value: "include", label: _("Only selected") },
    { value: "mixed", label: _("Only selected except exclusions") },
  ];
}

function priorityLevelFilterModeChoices() {
  return [
    { value: "disabled", label: _("All remaining servers") },
    { value: "include", label: _("Only selected") },
    { value: "exclude", label: _("All remaining except selected") },
    { value: "mixed", label: _("Only selected except exclusions") },
  ];
}

function serverCountryDetectionChoices() {
  return [
    { value: "flag_emoji", label: _("By flag emoji from name") },
    { value: "country_is", label: _("Via country.is") },
  ];
}

function proxyProtocolChoices() {
  return [
    ["vless", "VLESS"],
    ["vmess", "VMess"],
    ["trojan", "Trojan"],
    ["shadowsocks", "Shadowsocks"],
    ["socks", "SOCKS"],
    ["http", "HTTP"],
    ["hysteria2", "Hysteria2"],
    ["direct", "Direct"],
  ];
}

function proxyTransportChoices() {
  return [
    ["tcp", "TCP"],
    ["ws", "WebSocket"],
    ["grpc", "gRPC"],
    ["http", "HTTP"],
    ["httpupgrade", "HTTPUpgrade"],
    ["xhttp", "XHTTP"],
  ];
}

function proxySecurityChoices() {
  return [
    ["none", "None"],
    ["tls", "TLS"],
    ["reality", "Reality"],
  ];
}

function singBoxOnly(text) {
  return text;
}

const PROXY_CORE_ACTIONS = ["connection", "proxy", "outbound", "vpn"];

function sectionEngineMatches(engine, wanted) {
  const xray = settings.isXrayRoutingEngine(engine);
  return wanted === "xray" ? xray : !xray;
}

function trimmedUci(sectionId, key) {
  const value = uci.get(UCI_PACKAGE, sectionId, key);
  return value == null ? "" : `${value}`.trim();
}

function liveWidgetValue(name, sectionId) {
  if (typeof document === "undefined" || !sectionId) {
    return null;
  }

  const node = document.getElementById(
    `cbid.${UCI_PACKAGE}.${sectionId}.${name}`,
  );
  if (!node) {
    return settings.liveFormValue(name, sectionId);
  }

  const select =
    (typeof node.querySelector === "function" && node.querySelector("select")) ||
    document.getElementById(
      `widget.cbid.${UCI_PACKAGE}.${sectionId}.${name}`,
    );
  if (select && `${select.tagName || ""}`.toUpperCase() === "SELECT") {
    return `${select.value || ""}`.trim();
  }

  if (node.classList && node.classList.contains("cbi-dropdown")) {
    const explicit = node.value != null ? `${node.value}`.trim() : "";
    if (explicit) {
      return explicit;
    }

    const selected =
      typeof node.querySelector === "function"
        ? node.querySelector("li[data-value][selected]")
        : null;
    if (selected) {
      return `${selected.getAttribute("data-value") || ""}`.trim();
    }

    const hidden =
      typeof node.querySelectorAll === "function"
        ? node.querySelectorAll('input[type="hidden"]')
        : [];
    for (let i = 0; i < hidden.length; i++) {
      const value = `${hidden[i].value || ""}`.trim();
      if (value) {
        return value;
      }
    }

    if (hidden.length) {
      return "";
    }

    return "";
  }

  if (node.value != null) {
    return `${node.value}`.trim();
  }

  return settings.liveFormValue(name, sectionId);
}

function forkopSectionIdFrom(startId) {
  let current = `${startId || ""}`.trim();
  const seen = new Set();

  while (current && !seen.has(current)) {
    seen.add(current);
    if (trimmedUci(current, ".type") === "section") {
      return current;
    }

    const next = trimmedUci(current, "group") || trimmedUci(current, "section");
    if (!next || next === current) {
      break;
    }

    current = next;
  }

  return `${startId || ""}`.trim();
}

function effectiveSectionEngine(option, section_id) {
  const hinted =
    option && typeof option.forkopParentSectionId === "function"
      ? `${option.forkopParentSectionId(section_id) || ""}`.trim()
      : "";
  const owner = hinted || forkopSectionIdFrom(section_id);
  if (!owner) {
    return settings.currentRoutingEngine();
  }

  const type = trimmedUci(owner, ".type");
  const liveAction = liveWidgetValue("action", owner);
  const action =
    liveAction != null && liveAction !== ""
      ? liveAction
      : trimmedUci(owner, "action");

  if (type !== "section" && !action) {
    return settings.currentRoutingEngine();
  }

  if (action && PROXY_CORE_ACTIONS.indexOf(action) === -1) {
    return settings.currentRoutingEngine();
  }

  const savedCore = savedProxyCore(owner);
  const liveCore = liveWidgetValue("proxy_core", owner);
  const core = proxyCoreTouched.has(owner)
    ? liveCore != null
      ? liveCore
      : savedCore
    : savedCore;
  return core || settings.currentRoutingEngine();
}

let singBoxOpenConnectAvailable = false;
let singBoxInstalledVersion = "";
let openConnectAnchor = null;

function singBoxExtendedRevisionSupportsRealityMlkem(version) {
  const match = `${version || ""}`.match(/extended-(\d+)\.(\d+)\.(\d+)/i);
  if (!match) {
    return false;
  }
  const major = Number(match[1]);
  const minor = Number(match[2]);
  const patch = Number(match[3]);
  if (major !== 2) {
    return major > 2;
  }
  if (minor !== 7) {
    return minor > 7;
  }
  return patch >= 2;
}

function singBoxVersionAtLeast(majorNeed, minorNeed) {
  const match = `${singBoxInstalledVersion || ""}`.match(/(\d+)\.(\d+)/);
  if (!match) {
    return false;
  }
  const major = Number(match[1]);
  const minor = Number(match[2]);
  return major > majorNeed || (major === majorNeed && minor >= minorNeed);
}

function refreshOpenConnectVisibility() {
  if (!openConnectAnchor || !openConnectAnchor.section) {
    return;
  }

  const ids =
    typeof openConnectAnchor.section.cfgsections === "function"
      ? openConnectAnchor.section.cfgsections()
      : [];
  if (!ids.length) {
    refreshSectionEngineFields(openConnectAnchor, "");
    return;
  }

  ids.forEach((id) => refreshSectionEngineFields(openConnectAnchor, id));
}

function refreshRealityMlkemVisibility() {
  if (!realityMlkemAnchor || !realityMlkemAnchor.section) {
    return;
  }

  const ids =
    typeof realityMlkemAnchor.section.cfgsections === "function"
      ? realityMlkemAnchor.section.cfgsections()
      : [];
  if (!ids.length) {
    refreshSectionEngineFields(realityMlkemAnchor, "");
    return;
  }

  ids.forEach((id) => refreshSectionEngineFields(realityMlkemAnchor, id));
}

function restrictOpenConnect(option) {
  restrictSectionEngine(option, "sing-box");
  const previous = option.checkDepends;
  option.checkDepends = function (section_id) {
    if (!singBoxOpenConnectAvailable) {
      return false;
    }

    return typeof previous === "function"
      ? previous.call(this, section_id)
      : true;
  };
  option.depends("action", "connection");
  option.depends("action", "proxy");
  option.depends("action", "outbound");
  option.depends("action", "vpn");
  if (!openConnectAnchor) {
    openConnectAnchor = option;
  }
  return option;
}

function restrictSectionEngine(option, engine, parentSectionId) {
  if (!option || option.forkopEngineRestrict) {
    return option;
  }

  option.retain = true;
  option.forkopEngineRestrict = engine;
  if (typeof parentSectionId === "function") {
    option.forkopParentSectionId = parentSectionId;
  }

  const previous = option.checkDepends;
  option.checkDepends = function (section_id) {
    if (
      !sectionEngineMatches(
        effectiveSectionEngine(this, section_id),
        this.forkopEngineRestrict,
      )
    ) {
      return false;
    }

    return typeof previous === "function"
      ? previous.call(this, section_id)
      : true;
  };

  return option;
}

function warpLinkLabel(value) {
  const text = `${value || ""}`.trim();
  if (!/^warp:\/\//i.test(text)) {
    return "";
  }
  const hashAt = text.indexOf("#");
  if (hashAt < 0) {
    return "WARP";
  }
  const hash = text.slice(hashAt + 1);
  try {
    return decodeURIComponent(hash).trim() || "WARP";
  } catch (_error) {
    return hash.trim() || "WARP";
  }
}

function connectionUrlSchemeUnsupported(value, engine) {
  const text = `${value || ""}`.trim();
  if (!text) {
    return false;
  }
  const wireguard =
    /^(wireguard|wg|awg|amneziawg|vpn):\/\//i.test(text) ||
    /\[interface\]/i.test(text);
  const tuic = /^tuic:\/\//i.test(text);
  return settings.isXrayRoutingEngine(engine) && (wireguard || tuic);
}

function maskUnsupportedConnectionUrls(root, engine) {
  if (!root || typeof root.querySelectorAll !== "function") {
    return;
  }
  root.querySelectorAll(".item").forEach((item) => {
    const hidden = Array.from(item.children || []).find(
      (child) =>
        child.tagName === "INPUT" &&
        `${child.type || ""}`.toLowerCase() === "hidden",
    );
    if (!hidden) {
      return;
    }
    const hide = connectionUrlSchemeUnsupported(hidden.value, engine);
    item.style.display = hide ? "none" : "";
  });
}

function maskWarpListLabels(root) {
  if (!root || typeof root.querySelectorAll !== "function") {
    return;
  }
  root.querySelectorAll(".item").forEach((item) => {
    const hidden = Array.from(item.children || []).find(
      (child) =>
        child.tagName === "INPUT" &&
        `${child.type || ""}`.toLowerCase() === "hidden",
    );
    if (!hidden) {
      return;
    }
    const label = warpLinkLabel(hidden.value);
    if (!label) {
      return;
    }
    const span = Array.from(item.children || []).find(
      (child) => child.tagName === "SPAN",
    );
    if (span) {
      span.textContent = label;
    }
  });
}

function connectionListNode(sectionId) {
  return document.getElementById(
    `cbid.${UCI_PACKAGE}.${sectionId}.selector_proxy_links`,
  );
}

function sectionFieldText(sectionId, name) {
  const node = document.getElementById(
    `cbid.${UCI_PACKAGE}.${sectionId}.${name}`,
  );
  if (node) {
    const tag = `${node.tagName || ""}`.toUpperCase();
    if (node.value != null && tag !== "DIV" && tag !== "SPAN") {
      return `${node.value}`.trim();
    }
    const input =
      typeof node.querySelector === "function"
        ? node.querySelector("input, textarea, select")
        : null;
    if (input && input.value != null) {
      return `${input.value}`.trim();
    }
  }
  const live = liveWidgetValue(name, sectionId);
  if (live != null) {
    return `${live}`.trim();
  }
  return trimmedUci(sectionId, name);
}

function sectionFlagOn(sectionId, name) {
  const node = document.getElementById(
    `cbid.${UCI_PACKAGE}.${sectionId}.${name}`,
  );
  const box =
    node && node.matches && node.matches('input[type="checkbox"]')
      ? node
      : node && node.querySelector
        ? node.querySelector('input[type="checkbox"]')
        : null;
  if (box) {
    return !!box.checked;
  }
  return sectionFieldText(sectionId, name) === "1";
}

function notifyWarp(message, type) {
  if (ui && typeof ui.addNotification === "function") {
    ui.addNotification(null, E("p", {}, message), type || "info");
  }
}

function cascadeHint(engine) {
  if (settings.isXrayRoutingEngine(engine)) {
    return _(
      "Use another section as an intermediate hop to connect to servers in this section. Does not apply to network interfaces.",
    );
  }
  return _(
    "Use another section as an intermediate hop to connect to servers in this section. Does not apply to network interfaces or JSON outbounds.",
  );
}

function applyCascadeHint(option, sectionId) {
  if (!option) {
    return;
  }
  const text = cascadeHint(effectiveSectionEngine(option, sectionId));
  option.description = text;
  if (typeof document === "undefined" || typeof option.cbid !== "function") {
    return;
  }
  const fieldId = option.cbid(sectionId);
  if (!fieldId || typeof document.querySelectorAll !== "function") {
    return;
  }
  document
    .querySelectorAll(`[data-field="${fieldId}"] .cbi-value-description`)
    .forEach((node) => {
      node.textContent = text;
    });
}

function connectionUrlHint(engine) {
  if (settings.isXrayRoutingEngine(engine)) {
    return _(
      "vless://, vmess://, ss://, trojan://, socks4/5://, hy2/hysteria2:// links.",
    );
  }
  return _(
    "vless://, vmess://, ss://, trojan://, socks4/5://, hy2/hysteria2://, tuic://, wg://, awg://, vpn:// links.",
  );
}

function applyConnectionUrlHint(option, sectionId) {
  if (!option) {
    return;
  }
  const text = connectionUrlHint(effectiveSectionEngine(option, sectionId));
  option.description = text;
  if (typeof document === "undefined" || typeof option.cbid !== "function") {
    return;
  }
  const fieldId = option.cbid(sectionId);
  if (!fieldId || typeof document.querySelectorAll !== "function") {
    return;
  }
  document
    .querySelectorAll(`[data-field="${fieldId}"] .cbi-value-description`)
    .forEach((node) => {
      node.textContent = text;
    });
}

function refreshSectionEngineFields(option, sectionId) {
  const section = option && option.section;
  if (!section || !section.children) {
    return;
  }

  const owner = forkopSectionIdFrom(sectionId) || `${sectionId || ""}`;
  section.children.forEach((child) => {
    if (child && child.forkopConnectionUrls) {
      applyConnectionUrlHint(child, owner);
      maskUnsupportedConnectionUrls(
        connectionListNode(owner),
        effectiveSectionEngine(child, owner),
      );
    }
    if (child && child.forkopCascadeHint) {
      applyCascadeHint(child, owner);
    }
    if (
      !child ||
      child.forkopEngineRestrict == null ||
      typeof child.checkDepends !== "function" ||
      typeof child.cbid !== "function"
    ) {
      return;
    }

    let show = false;
    try {
      show = child.checkDepends(owner) !== false;
    } catch (_error) {
      return;
    }

    const fieldId = child.cbid(owner);
    if (!fieldId || typeof document.querySelectorAll !== "function") {
      return;
    }

    document.querySelectorAll(`[data-field="${fieldId}"]`).forEach((field) => {
      field.classList.toggle("hidden", !show);
    });
  });

  mountSharedCheckGroup(owner);
  scheduleSharedCheckGroup(owner);
  window.setTimeout(() => {
    mountSharedCheckGroup(owner);
    const group = sharedCheckNodes(owner);
    const box =
      group.strategy &&
      group.strategy.parentNode &&
      group.strategy.parentNode.classList.contains("fkp-shared-check")
        ? group.strategy.parentNode
        : null;
    if (box && box.parentNode) {
      placeSharedCheckCard(box, box.parentNode);
    }
  }, 50);
}

function bindSectionEngine(itemSection, engine, parentSectionId) {
  if (!itemSection || itemSection.forkopEngineBound) {
    return;
  }

  itemSection.forkopEngineBound = true;
  const original = itemSection.option;
  itemSection.option = function () {
    return restrictSectionEngine(
      original.apply(this, arguments),
      engine,
      parentSectionId,
    );
  };
}

function addProxyParameterFilterOptions(itemSection, options) {
  const prefix = options.prefix;
  const dependencies = options.dependencies;
  const parentSectionId = options.parentSectionId;

  let o = restrictSectionEngine(
    itemSection.option(
      form.Flag,
      `${prefix}_proxy_parameters`,
      options.toggleLabel,
      singBoxOnly(options.toggleDescription),
    ),
    "sing-box",
    parentSectionId,
  );
  dependencies.forEach((dependency) => o.depends(dependency));
  o.default = "0";
  o.rmempty = false;

  [
    [
      "protocols",
      _("Protocol"),
      options.protocolDescription,
      proxyProtocolChoices(),
    ],
    [
      "transports",
      _("Transport"),
      options.transportDescription,
      proxyTransportChoices(),
    ],
    [
      "securities",
      _("Security"),
      options.securityDescription,
      proxySecurityChoices(),
    ],
  ].forEach(([suffix, label, description, choices]) => {
    const list = restrictSectionEngine(
      itemSection.option(
        form.DynamicList,
        `${prefix}_${suffix}`,
        label,
        singBoxOnly(description),
      ),
      "sing-box",
      parentSectionId,
    );
    dependencies.forEach((dependency) =>
      list.depends(
        Object.assign({}, dependency, {
          [`${prefix}_proxy_parameters`]: "1",
        }),
      ),
    );
    list.rmempty = true;
    choices.forEach(([value, choiceLabel]) => list.value(value, choiceLabel));
    list.placeholder = _("-- Select --");
  });
}

function urlTestUrlChoices() {
  return Array.isArray(main.LATENCY_TEST_URL_OPTIONS)
    ? main.LATENCY_TEST_URL_OPTIONS
    : [main.DEFAULT_LATENCY_TEST_URL || "https://www.gstatic.com/generate_204"];
}

function validateUrlTestTolerance(value) {
  if (!value || `${value}`.length === 0) {
    return _("Must be a number in the range of 0 - 10000");
  }

  const normalized = `${value}`;
  const parsed = parseFloat(normalized);
  if (
    /^[0-9]+$/.test(normalized) &&
    !isNaN(parsed) &&
    isFinite(parsed) &&
    parsed >= 0 &&
    parsed <= 10000
  ) {
    return true;
  }

  return _("Must be a number in the range of 0 - 10000");
}

function validateUrlTestUrl(value) {
  const validation = main.validateUrl(`${value || ""}`.trim());
  return validation.valid ? true : validation.message;
}

function optionMapValue(option, section_id, key) {
  const value =
    option && option.map && option.map.data
      ? option.map.data.get(option.map.config, section_id, key)
      : uci.get(UCI_PACKAGE, section_id, key);

  return value == null ? "" : value;
}

function subscriptionUrlSettingsKeys() {
  return [
    "subscription_update_enabled",
    "subscription_update_interval",
    "download_via_proxy_enabled",
    "download_via_proxy_section",
    "auto_user_agent",
    "user_agent",
    "auto_hwid",
    "hwid",
    "show_dashboard_metadata",
    "prefix_nodes",
    "node_prefix",
    "include_urltest_groups",
    "hide_urltest_group_outbounds",
    "hide_detour_outbounds",
  ];
}

function defaultSubscriptionUrlSettings() {
  return {
    subscription_update_enabled: "1",
    subscription_update_interval: "1h",
    download_via_proxy_enabled: "0",
    download_via_proxy_section: "",
    auto_user_agent: "1",
    user_agent: "",
    auto_hwid: "1",
    hwid: "",
    show_dashboard_metadata: "1",
    prefix_nodes: "0",
    node_prefix: "",
    include_urltest_groups: "1",
    hide_urltest_group_outbounds: "1",
    hide_detour_outbounds: "1",
  };
}

function interfaceSettingsKeys() {
  return [
    "domain_resolver_enabled",
    "domain_resolver_dns_type",
    "domain_resolver_dns_server",
  ];
}

function defaultInterfaceSettings() {
  return {
    domain_resolver_enabled: "0",
    domain_resolver_dns_type: "udp",
    domain_resolver_dns_server: "8.8.8.8",
  };
}

function subscriptionUserAgentChoices() {
  return [
    "sing-box",
    "Happ",
    "v2rayN",
    "v2rayNG",
    "v2RayTun",
    "Incy",
    "Hiddify",
    "HiddifyNext",
    "Clash",
    "Clash.Meta",
    "ClashMetaForAndroid",
    "Mihomo",
    "NekoBox",
    "Karing",
    "Husi",
  ];
}

function urlTestSettingsKeys() {
  return [
    "name",
    "check_interval",
    "tolerance",
    "testing_url",
    "idle_timeout",
    "interrupt_exist_connections",
    "pin_dashboard",
    "filter_mode",
    "detect_server_country",
    "include_countries",
    "include_outbounds",
    "include_regex",
    "include_proxy_parameters",
    "include_protocols",
    "include_transports",
    "include_securities",
    "exclude_countries",
    "exclude_outbounds",
    "exclude_regex",
    "exclude_proxy_parameters",
    "exclude_protocols",
    "exclude_transports",
    "exclude_securities",
  ];
}

function defaultUrlTestSettings(name) {
  return {
    name: "",
    check_interval: "3m",
    tolerance: "50",
    testing_url: "https://www.gstatic.com/generate_204",
    idle_timeout: "30m",
    interrupt_exist_connections: "1",
    pin_dashboard: "1",
    filter_mode: "disabled",
    detect_server_country: "flag_emoji",
  };
}

function urlTestChildDefaults() {
  return {
    check_interval: "3m",
    tolerance: "50",
    testing_url: "https://www.gstatic.com/generate_204",
    idle_timeout: "30m",
    interrupt_exist_connections: "1",
    pin_dashboard: "1",
    filter_mode: "disabled",
    detect_server_country: "flag_emoji",
  };
}

function priorityGroupSettingsKeys() {
  return [
    "name",
    "health_url",
    "active_check_interval",
    "check_timeout",
    "recovery_check_interval",
    "pick_fastest",
    "switch_to_faster_same_priority",
    "fastest_check_interval",
    "interrupt_exist_connections",
    "pin_dashboard",
  ];
}

function defaultPriorityGroupSettings() {
  return {
    name: "",
    health_url: "https://www.gstatic.com/generate_204",
    active_check_interval: "5s",
    check_timeout: "2s",
    recovery_check_interval: "15s",
    pick_fastest: "0",
    switch_to_faster_same_priority: "0",
    fastest_check_interval: "3m",
    interrupt_exist_connections: "1",
    pin_dashboard: "1",
  };
}

function priorityGroupChildDefaults() {
  return {
    health_url: "https://www.gstatic.com/generate_204",
    active_check_interval: "5s",
    check_timeout: "2s",
    recovery_check_interval: "15s",
    pick_fastest: "0",
    switch_to_faster_same_priority: "0",
    fastest_check_interval: "3m",
    interrupt_exist_connections: "1",
    pin_dashboard: "1",
  };
}

function priorityLevelSettingsKeys() {
  return [
    "name",
    "order",
    "direct",
    "filter_mode",
    "detect_server_country",
    "country",
    "server_name",
    "regex",
    "include_proxy_parameters",
    "include_protocols",
    "include_transports",
    "include_securities",
    "exclude_countries",
    "exclude_outbounds",
    "exclude_regex",
    "exclude_proxy_parameters",
    "exclude_protocols",
    "exclude_transports",
    "exclude_securities",
  ];
}

function defaultPriorityLevelSettings() {
  return {
    name: "",
    order: "0",
    direct: "0",
    filter_mode: "include",
    detect_server_country: "flag_emoji",
  };
}

function randomPriorityGroupId() {
  for (let i = 0; i < 100; i += 1) {
    const value = Math.floor(Math.random() * 0xffffffff)
      .toString(16)
      .padStart(8, "0");
    const id = `pg_${value}`;

    if (!uci.get(UCI_PACKAGE, id)) {
      return id;
    }
  }

  return `pg_${Date.now().toString(16)}`;
}

function addSubscriptionUrlItemOptions(itemSection, options = {}) {
  const parentSectionForItem =
    typeof options.parentSectionId === "function"
      ? options.parentSectionId
      : parentSectionIdForItem;

  let o = itemSection.option(
    form.Flag,
    "subscription_update_enabled",
    _("Subscription auto update"),
    _("Update this subscription automatically"),
  );
  o.default = "1";
  o.rmempty = false;

  o = itemSection.option(
    form.Value,
    "subscription_update_interval",
    _("Subscription update interval"),
    _("Use sing-box duration format like 1d, 12h or 30m"),
  );
  o.depends("subscription_update_enabled", "1");
  o.placeholder = "1h";
  o.validate = function (itemId, value) {
    return optionMapValue(this, itemId, "subscription_update_enabled") === "1"
      ? validateRequiredSingBoxDuration(value)
      : validateOptionalSingBoxDuration(value);
  };
  const subscriptionIntervalRender = o.render;
  o.render = function () {
    this.description = settings.isXrayRoutingEngine(settings.currentRoutingEngine())
      ? _("Duration like 1d, 12h or 30m")
      : _("Use sing-box duration format like 1d, 12h or 30m");
    return subscriptionIntervalRender.apply(this, arguments);
  };

  o = itemSection.option(
    form.Flag,
    "download_via_proxy_enabled",
    _("Download subscription through a section"),
    _("Download subscriptions via the selected section"),
  );
  o.default = "0";
  o.rmempty = false;

  o = itemSection.option(
    form.ListValue,
    "download_via_proxy_section",
    _("Download through"),
  );
  o.depends("download_via_proxy_enabled", "1");
  o.load = function (itemId) {
    const sectionId = parentSectionForItem(itemId);
    refreshOptionChoices(this, subscriptionDownloadTargetChoices(sectionId));
    return optionMapValue(this, itemId, "download_via_proxy_section") || "";
  };
  o.validate = function (itemId, value) {
    const sectionId = parentSectionForItem(itemId);
    if (optionMapValue(this, itemId, "download_via_proxy_enabled") !== "1") {
      return true;
    }
    if (!value) {
      return _("Select a section for downloading this subscription");
    }
    if (value === sectionId) {
      return _("Current section cannot download its own subscription");
    }
    return true;
  };

  o = itemSection.option(
    form.Flag,
    "auto_user_agent",
    _("Automatic User-Agent selection"),
    _(
      "Try compatible User-Agent profiles automatically when downloading this subscription",
    ),
  );
  o.default = "1";
  o.rmempty = false;

  o = itemSection.option(
    form.Value,
    "user_agent",
    _("User-Agent"),
    _("Select a common client profile or enter a custom User-Agent"),
  );
  o.depends("auto_user_agent", "0");
  o.placeholder = _("-- Select --");
  o.rmempty = false;
  subscriptionUserAgentChoices().forEach((choice) => o.value(choice));
  o.load = function (itemId) {
    return optionMapValue(this, itemId, "user_agent") || "";
  };
  o.validate = function (itemId, value) {
    if (optionMapValue(this, itemId, "auto_user_agent") !== "0") {
      return true;
    }
    return `${value || ""}`.trim() ? true : _("Select or enter a User-Agent");
  };

  o = itemSection.option(
    form.Flag,
    "auto_hwid",
    _("Auto-generate HWID"),
    _("Generate HWID from router hardware information for this subscription"),
  );
  o.default = "1";
  o.rmempty = false;

  o = itemSection.option(
    form.Value,
    "hwid",
    _("HWID"),
    _("Enter the HWID sent with subscription requests"),
  );
  o.depends("auto_hwid", "0");
  o.rmempty = false;
  o.validate = function (itemId, value) {
    if (optionMapValue(this, itemId, "auto_hwid") !== "0") {
      return true;
    }
    return `${value || ""}`.trim() ? true : _("Enter HWID");
  };

  o = itemSection.option(
    form.Flag,
    "show_dashboard_metadata",
    _("Show metadata on dashboard"),
    _("Show subscription metadata for this source on the dashboard"),
  );
  o.default = "1";
  o.rmempty = false;

  o = itemSection.option(
    form.Flag,
    "prefix_nodes",
    _("Add prefix to nodes"),
    _(
      "Automatically add text to the name of each server from this subscription for convenient filtering.",
    ),
  );
  o.default = "0";
  o.rmempty = false;

  o = itemSection.option(form.Value, "node_prefix", _("Prefix text"));
  o.depends("prefix_nodes", "1");
  o.rmempty = false;

  o = itemSection.option(
    form.Flag,
    "include_urltest_groups",
    _("Import subscription URLTest groups"),
    _("Import URLTest groups returned by this subscription provider."),
  );
  o.default = "1";
  o.rmempty = false;

  o = itemSection.option(
    form.Flag,
    "hide_urltest_group_outbounds",
    _("Hide URLTest group nodes"),
    _(
      "Hide individual nodes that are already included in imported subscription URLTest groups.",
    ),
  );
  o.depends("include_urltest_groups", "1");
  o.default = "1";
  o.rmempty = false;

  o = itemSection.option(
    form.Flag,
    "hide_detour_outbounds",
    _("Hide cascade connection nodes"),
    _("Hide intermediate nodes used as detours by other subscription nodes."),
  );
  o.default = "1";
  o.rmempty = false;
}

function addInterfaceItemOptions(itemSection, options = {}) {
  const parentSectionForItem =
    typeof options.parentSectionId === "function"
      ? options.parentSectionId
      : parentSectionIdForItem;

  let o = restrictSectionEngine(
    itemSection.option(
      form.Flag,
      "domain_resolver_enabled",
      _("Domain Resolver"),
      _("Enable built-in DNS resolver for domains handled by this section."),
    ),
    "sing-box",
    parentSectionForItem,
  );
  o.default = "0";
  o.rmempty = false;

  o = restrictSectionEngine(
    itemSection.option(
      form.ListValue,
      "domain_resolver_dns_type",
      _("DNS protocol"),
      _("DNS protocol used by this interface."),
    ),
    "sing-box",
    parentSectionForItem,
  );
  o.depends("domain_resolver_enabled", "1");
  dnsTypeChoices().forEach((choice) => o.value(choice.value, choice.label));
  o.default = "udp";

  o = restrictSectionEngine(
    itemSection.option(
      form.Value,
      "domain_resolver_dns_server",
      _("DNS server"),
      _("DNS server used by this interface."),
    ),
    "sing-box",
    parentSectionForItem,
  );
  o.depends("domain_resolver_enabled", "1");
  o.default = "8.8.8.8";
  o.validate = function (itemId, value) {
    if (optionMapValue(this, itemId, "domain_resolver_enabled") !== "1") {
      return true;
    }
    const validation = main.validateDNS(value);
    return validation.valid ? true : validation.message;
  };
}

function addUrlTestItemOptions(itemSection, options = {}) {
  const parentSectionForItem =
    typeof options.parentSectionId === "function"
      ? options.parentSectionId
      : parentSectionIdForItem;

  let o = itemSection.option(
    form.Value,
    "name",
    _("Display name"),
    _("Name displayed on the dashboard"),
  );
  o.rmempty = false;
  o.load = function (itemId) {
    return (
      optionMapValue(this, itemId, "name") ||
      optionMapValue(this, itemId, "display_name") ||
      ""
    );
  };
  o.validate = function (_itemId, value) {
    return `${value || ""}`.trim() ? true : _("Enter a display name");
  };

  o = itemSection.option(
    form.Value,
    "check_interval",
    _("Check interval"),
    _("Use sing-box duration format like 1d, 12h or 30m"),
  );
  o.default = "3m";
  o.rmempty = false;
  o.validate = function (_itemId, value) {
    return validateRequiredSingBoxDuration(value);
  };
  const intervalRender = o.render;
  o.render = function () {
    const owner = parentSectionForItem("settings");
    const engine = effectiveSectionEngine(null, owner);
    this.description = settings.isXrayRoutingEngine(engine)
      ? _("Duration like 1d, 12h or 30m")
      : _("Use sing-box duration format like 1d, 12h or 30m");
    return intervalRender.apply(this, arguments);
  };

  o = restrictSectionEngine(
    itemSection.option(
      form.Value,
      "tolerance",
      _("Tolerance"),
      _(
        "Minimum latency difference in milliseconds that triggers switching to a faster server.",
      ),
    ),
    "sing-box",
    parentSectionForItem,
  );
  o.default = "50";
  o.rmempty = false;
  o.validate = function (_itemId, value) {
    return validateUrlTestTolerance(value);
  };

  o = itemSection.option(
    form.Value,
    "testing_url",
    _("Check URL"),
    _("URL used to test server latency"),
  );
  o.default = "https://www.gstatic.com/generate_204";
  o.rmempty = false;
  urlTestUrlChoices().forEach((value) => o.value(value));
  o.validate = function (_itemId, value) {
    return validateUrlTestUrl(value);
  };

  o = restrictSectionEngine(
    itemSection.option(
      form.Value,
      "idle_timeout",
      _("Idle timeout"),
      _(
        "Stop checking when URLTest group is not used. Use sing-box duration format like 1d, 12h or 30m.",
      ),
    ),
    "sing-box",
    parentSectionForItem,
  );
  o.default = "30m";
  o.rmempty = false;
  o.validate = function (_itemId, value) {
    return validateRequiredSingBoxDuration(value);
  };

  o = restrictSectionEngine(
    itemSection.option(
      form.Flag,
      "interrupt_exist_connections",
      _("Interrupt connections"),
      _(
        "Interrupt connections when URLTest switches the selected server.",
      ),
    ),
    "sing-box",
    parentSectionForItem,
  );
  o.default = "1";
  o.rmempty = false;

  o = itemSection.option(
    form.Flag,
    "pin_dashboard",
    _("Pin on dashboard"),
    _("Keep URLTest before latency-sorted servers"),
  );
  o.default = "1";
  o.rmempty = false;

  o = restrictSectionEngine(
    itemSection.option(
      form.ListValue,
      "filter_mode",
      _("Server filtering"),
      _("Allows limiting the list of servers for URLTest."),
    ),
    "sing-box",
    parentSectionForItem,
  );
  urlTestFilterModeChoices().forEach((choice) =>
    o.value(choice.value, choice.label),
  );
  o.default = "disabled";

  o = restrictSectionEngine(
    itemSection.option(
      form.ListValue,
      "detect_server_country",
      _("Detect server country"),
      null,
    ),
    "sing-box",
    parentSectionForItem,
  );
  o.depends("filter_mode", "exclude");
  o.depends("filter_mode", "include");
  o.depends("filter_mode", "mixed");
  serverCountryDetectionChoices().forEach((choice) =>
    o.value(choice.value, choice.label),
  );
  o.default = "flag_emoji";

  const includeProxyParameterOptions = {
    prefix: "include",
    parentSectionId: parentSectionForItem,
    toggleLabel: _("Include by proxy parameters"),
    toggleDescription: _(
      "Additionally filter servers by protocol, transport, and security. Add only servers matching the specified parameters.",
    ),
    dependencies: [{ filter_mode: "include" }, { filter_mode: "mixed" }],
    protocolDescription: _(
      "Test only servers with one of the selected protocols.",
    ),
    transportDescription: _(
      "Test only servers with one of the selected transports.",
    ),
    securityDescription: _(
      "Test only servers with one of the selected security types.",
    ),
  };
  const excludeProxyParameterOptions = {
    prefix: "exclude",
    parentSectionId: parentSectionForItem,
    toggleLabel: _("Exclude by proxy parameters"),
    toggleDescription: _(
      "Additionally exclude servers by protocol, transport, and security. Exclude only servers matching the specified parameters.",
    ),
    dependencies: [{ filter_mode: "exclude" }, { filter_mode: "mixed" }],
    protocolDescription: _(
      "Do not test servers with one of the selected protocols.",
    ),
    transportDescription: _(
      "Do not test servers with one of the selected transports.",
    ),
    securityDescription: _(
      "Do not test servers with one of the selected security types.",
    ),
  };

  [
    [
      "include_countries",
      _("Include countries"),
      _("Test servers only from the specified countries."),
      countryChoices(),
      validateCountryCode,
      ["include", "mixed"],
    ],
    [
      "include_outbounds",
      _("Include servers"),
      _("Test only selected servers."),
      null,
      null,
      ["include", "mixed"],
    ],
    [
      "include_regex",
      _("Include by regular expression"),
      _("Test servers whose names match the expression."),
      null,
      validateRegex,
      ["include", "mixed"],
    ],
    [
      "exclude_countries",
      _("Exclude countries"),
      _("Do not test servers from these countries."),
      countryChoices(),
      validateCountryCode,
      ["exclude", "mixed"],
    ],
    [
      "exclude_outbounds",
      _("Exclude servers"),
      _("Do not test specified servers."),
      null,
      null,
      ["exclude", "mixed"],
    ],
    [
      "exclude_regex",
      _("Exclude by regular expression"),
      _("Do not test servers whose names match the expression."),
      null,
      validateRegex,
      ["exclude", "mixed"],
    ],
  ].forEach(([key, label, description, choices, validator, modes]) => {
    const list = restrictSectionEngine(
      itemSection.option(form.DynamicList, key, label, singBoxOnly(description)),
      "sing-box",
      parentSectionForItem,
    );
    modes.forEach((mode) => list.depends("filter_mode", mode));
    list.rmempty = true;
    if (choices) {
      choices.forEach((choice) => list.value(choice.value, choice.label));
      list.placeholder = _("-- Select --");
    }
    if (key.endsWith("_outbounds")) {
      list.load = function (itemId) {
        const sectionId = parentSectionForItem(itemId);
        const values = normalizeOptionValues(optionMapValue(this, itemId, key));

        return loadOutboundNameChoices(sectionId).then(() => {
          refreshOptionChoices(
            this,
            currentOutboundNameChoices(sectionId, values),
          );
          return values;
        });
      };
      list.placeholder = _("-- Select --");
      configureLiveDynamicListChoices(list, (itemId, values) =>
        currentOutboundNameChoices(parentSectionForItem(itemId), values),
      );
    }
    if (validator) {
      list.validate = function (_itemId, value) {
        return validator(null, value);
      };
    }
    if (key === "include_regex") {
      addProxyParameterFilterOptions(itemSection, includeProxyParameterOptions);
    } else if (key === "exclude_regex") {
      addProxyParameterFilterOptions(itemSection, excludeProxyParameterOptions);
    }
  });
}

function priorityLevelSettingsForValidation(groupId, levelId, option) {
  const store = childPendingSettingsStore(option, groupId);

  if (isExistingChildItem(groupId, levelId, "priority_level", "group")) {
    return readChildSettings(
      levelId,
      priorityLevelSettingsKeys(),
      defaultPriorityLevelSettings(),
    );
  }

  return Object.assign({}, store[levelId] || {});
}

function validatePriorityLevelItemsBeforeSave(groupId, values, option) {
  const normalizedValues = normalizeDynamicListItems(values);

  for (const value of normalizedValues) {
    const levelId = `${value || ""}`;
    const settings = priorityLevelSettingsForValidation(
      groupId,
      levelId,
      option,
    );

    if (!`${settings.name || ""}`.trim()) {
      return _("Enter a level name");
    }
  }

  return true;
}

function addPriorityLevelItemOptions(itemSection, options = {}) {
  const parentSectionForItem =
    typeof options.parentSectionId === "function"
      ? options.parentSectionId
      : parentSectionIdForItem;
  bindSectionEngine(itemSection, "sing-box", parentSectionForItem);

  let o = itemSection.option(
    form.Value,
    "name",
    _("Level name"),
    _("Name shown in the priority level list."),
  );
  o.rmempty = false;
  o.validate = function (_itemId, value) {
    return `${value || ""}`.trim() ? true : _("Enter a level name");
  };

  o = itemSection.option(
    form.Flag,
    "direct",
    _("Direct connection"),
    _("Traffic for this level goes directly."),
  );
  o.default = "0";
  o.rmempty = false;

  o = itemSection.option(
    form.ListValue,
    "filter_mode",
    _("Server filtering"),
    _(
      "All remaining servers means every server not already assigned to a higher-priority level.",
    ),
  );
  priorityLevelFilterModeChoices().forEach((choice) =>
    o.value(choice.value, choice.label),
  );
  o.default = "include";
  o.depends("direct", "0");

  o = itemSection.option(
    form.ListValue,
    "detect_server_country",
    _("Detect server country"),
    null,
  );
  ["exclude", "include", "mixed"].forEach((mode) =>
    o.depends({ direct: "0", filter_mode: mode }),
  );
  serverCountryDetectionChoices().forEach((choice) =>
    o.value(choice.value, choice.label),
  );
  o.default = "flag_emoji";

  const includeProxyParameterOptions = {
    prefix: "include",
    toggleLabel: _("Include by proxy parameters"),
    toggleDescription: _(
      "Additionally filter servers by protocol, transport, and security. Add only servers matching the specified parameters.",
    ),
    dependencies: [
      { direct: "0", filter_mode: "include" },
      { direct: "0", filter_mode: "mixed" },
    ],
    protocolDescription: _("Only servers with one of the selected protocols."),
    transportDescription: _(
      "Only servers with one of the selected transports.",
    ),
    securityDescription: _(
      "Only servers with one of the selected security types.",
    ),
  };
  const excludeProxyParameterOptions = {
    prefix: "exclude",
    toggleLabel: _("Exclude by proxy parameters"),
    toggleDescription: _(
      "Additionally exclude servers by protocol, transport, and security. Exclude only servers matching the specified parameters.",
    ),
    dependencies: [
      { direct: "0", filter_mode: "exclude" },
      { direct: "0", filter_mode: "mixed" },
    ],
    protocolDescription: _(
      "Exclude servers with one of the selected protocols from this level.",
    ),
    transportDescription: _(
      "Exclude servers with one of the selected transports from this level.",
    ),
    securityDescription: _(
      "Exclude servers with one of the selected security types from this level.",
    ),
  };

  [
    [
      "country",
      _("Include countries"),
      _("Only from the specified countries."),
      countryChoices(),
      validateCountryCode,
      ["include", "mixed"],
    ],
    [
      "server_name",
      _("Include servers"),
      _("Only the specified servers."),
      null,
      null,
      ["include", "mixed"],
    ],
    [
      "regex",
      _("Include by regular expression"),
      _("Only servers whose names match the expression."),
      null,
      validateRegex,
      ["include", "mixed"],
    ],
    [
      "exclude_countries",
      _("Exclude countries"),
      _("Remove servers from the specified countries from this level."),
      countryChoices(),
      validateCountryCode,
      ["exclude", "mixed"],
    ],
    [
      "exclude_outbounds",
      _("Exclude servers"),
      _("Remove the specified servers from this level."),
      null,
      null,
      ["exclude", "mixed"],
    ],
    [
      "exclude_regex",
      _("Exclude by regular expression"),
      _("Remove servers whose names match the expression from this level."),
      null,
      validateRegex,
      ["exclude", "mixed"],
    ],
  ].forEach(([key, label, description, choices, validator, modes]) => {
    const list = itemSection.option(form.DynamicList, key, label, singBoxOnly(description));
    modes.forEach((mode) => list.depends({ direct: "0", filter_mode: mode }));
    list.rmempty = true;
    if (choices) {
      choices.forEach((choice) => list.value(choice.value, choice.label));
      list.placeholder = _("-- Select --");
    }
    if (key === "server_name" || key === "exclude_outbounds") {
      list.load = function (itemId) {
        const sectionId = parentSectionForItem(itemId);
        const values = normalizeOptionValues(optionMapValue(this, itemId, key));

        return loadOutboundNameChoices(sectionId).then(() => {
          refreshOptionChoices(
            this,
            currentOutboundNameChoices(sectionId, values),
          );
          return values;
        });
      };
      list.placeholder = _("-- Select --");
      configureLiveDynamicListChoices(list, (itemId, values) =>
        currentOutboundNameChoices(parentSectionForItem(itemId), values),
      );
    }
    if (validator) {
      list.validate = function (_itemId, value) {
        return validator(null, value);
      };
    }
    if (key === "regex") {
      addProxyParameterFilterOptions(itemSection, includeProxyParameterOptions);
    } else if (key === "exclude_regex") {
      addProxyParameterFilterOptions(itemSection, excludeProxyParameterOptions);
    }
  });
}

function addPriorityGroupItemOptions(itemSection, options = {}) {
  const parentSectionForGroup =
    typeof options.parentSectionId === "function"
      ? options.parentSectionId
      : parentSectionIdForItem;
  const ownerId =
    typeof options.ownerId === "function" ? options.ownerId : () => "";
  bindSectionEngine(itemSection, "sing-box", parentSectionForGroup);

  let o = itemSection.option(
    form.Value,
    "name",
    _("Display name"),
    _("Name displayed on the dashboard."),
  );
  o.rmempty = false;
  o.validate = function (_itemId, value) {
    return `${value || ""}`.trim() ? true : _("Enter a display name");
  };

  o = itemSection.option(
    form.Value,
    "health_url",
    _("Check URL"),
    _("URL used to check whether a server is alive."),
  );
  o.default = "https://www.gstatic.com/generate_204";
  o.rmempty = false;
  urlTestUrlChoices().forEach((value) => o.value(value));
  o.validate = function (_itemId, value) {
    return validateUrlTestUrl(value);
  };

  o = itemSection.option(
    form.Value,
    "active_check_interval",
    _("Check interval"),
    _("How often the currently selected server is checked."),
  );
  o.default = "5s";
  o.rmempty = false;
  o.validate = function (_itemId, value) {
    return validateRequiredSingBoxDuration(value);
  };

  o = itemSection.option(
    form.Value,
    "check_timeout",
    _("Unavailability timeout"),
    _("Check timeout after which the server is considered dead."),
  );
  o.default = "2s";
  o.rmempty = false;
  o.validate = function (_itemId, value) {
    return validateRequiredSingBoxDuration(value);
  };

  o = itemSection.option(
    form.Value,
    "recovery_check_interval",
    _("Higher-level check interval"),
    _(
      "How often higher priority levels are checked while a lower level is active.",
    ),
  );
  o.default = "15s";
  o.rmempty = false;
  o.validate = function (_itemId, value) {
    return validateRequiredSingBoxDuration(value);
  };

  o = itemSection.option(
    form.Flag,
    "pick_fastest",
    _("Select the fastest node"),
    _(
      "When switching to another level, test every server and select the fastest instead of the first working one.",
    ),
  );
  o.default = "0";
  o.rmempty = false;

  o = itemSection.option(
    form.Flag,
    "switch_to_faster_same_priority",
    _("Automatically select the fastest node in the current level"),
    _(
      "Periodically check the current level and switch to a faster server even when the current one works.",
    ),
  );
  o.default = "0";
  o.rmempty = false;

  o = itemSection.option(
    form.Value,
    "fastest_check_interval",
    _("Faster server search interval"),
    _("Use sing-box duration format like 1d, 12h or 30m."),
  );
  o.depends("switch_to_faster_same_priority", "1");
  o.default = "3m";
  o.rmempty = false;
  o.validate = function (itemId, value) {
    return optionMapValue(this, itemId, "switch_to_faster_same_priority") ===
      "1"
      ? validateRequiredSingBoxDuration(value)
      : true;
  };

  o = itemSection.option(
    form.Flag,
    "interrupt_exist_connections",
    _("Interrupt connections"),
    _("Interrupt connections when priority failover switches server."),
  );
  o.default = "1";
  o.rmempty = false;

  o = itemSection.option(
    form.Flag,
    "pin_dashboard",
    _("Pin on dashboard"),
    _("Keep Priority before latency-sorted servers."),
  );
  o.default = "1";
  o.rmempty = false;

  o = itemSection.option(
    ButtonAddSettingsDynamicList,
    "priority_level",
    _("Priority levels"),
    _("Top level has the highest priority; lower levels are used as fallback."),
  );
  o.rmempty = true;
  o.modalonly = true;
  o.addButtonLabel = _("+ Add level");
  o.childType = "priority_level";
  o.ownerOption = "group";
  o.childOwnerId = ownerId;
  o.parentSectionId = parentSectionForGroup;
  o.childValueOption = "name";
  o.childDefaults = defaultPriorityLevelSettings();
  o.renderItemSettingsModal = showPriorityLevelSettingsModal;
  o.validateItemsOnSave = function (groupId, values) {
    return validatePriorityLevelItemsBeforeSave(groupId, values, this);
  };
  o.hasItemSettings = function (groupId, value) {
    const normalized = `${value || ""}`.trim();

    if (isExistingChildItem(groupId, normalized, "priority_level", "group")) {
      return true;
    }

    return normalized.length > 0;
  };
  o.inputValueForItem = function (groupId, value) {
    const inputValue = childItemInputValue(
      groupId,
      value,
      "priority_level",
      "name",
      "group",
    );
    const store = childPendingSettingsStore(this, groupId);
    return store[inputValue] && store[inputValue].name
      ? store[inputValue].name
      : inputValue;
  };
  o.stagedChildSettings = function (groupId, value) {
    const id = childItemInputValue(
      groupId,
      value,
      "priority_level",
      "name",
      "group",
    );
    const store = childPendingSettingsStore(this, groupId);
    return store[id] ? Object.assign({}, store[id]) : null;
  };
  o.clearStagedChildSettings = function (groupId) {
    if (this.pendingChildSettings) {
      delete this.pendingChildSettings[groupId];
    }
  };
  o.afterMaterializeChildItems = function (_groupId, itemIds) {
    itemIds.forEach((itemId, index) => {
      uci.set(UCI_PACKAGE, itemId, "order", `${index}`);
    });
  };
  o.renderListItemLabel = function (groupId, itemId) {
    return E(
      "span",
      { class: "fkp-dynlist-label" },
      this.inputValueForItem(groupId, itemId),
    );
  };
}

function addDashboardGroupFilterOption(
  optionSection,
  key,
  label,
  description,
  modes,
) {
  const list = optionSection.option(form.DynamicList, key, label, description);
  modes.forEach((mode) => {
    list.depends({
      action: "connection",
      dashboard_filter_mode: mode,
      urltest: /.+/,
    });
    list.depends({
      action: "connection",
      dashboard_filter_mode: mode,
      priority_group: /.+/,
    });
  });
  list.rmempty = true;
  list.placeholder = _("-- Select --");
  list.load = function (section_id) {
    const values = getConfigListValues(section_id, key);
    const choices = currentSectionGroupChoices(section_id, values);
    refreshOptionChoices(this, choices);
    return values;
  };
  list.validate = function (section_id, value) {
    const selected = new Set(
      currentSectionGroupChoices(section_id).map((choice) => choice.value),
    );
    return normalizeDynamicListItems(value).every((item) => selected.has(item))
      ? true
      : _("Select an existing URLTest or Priority group");
  };
  configureLiveDynamicListChoices(list, currentSectionGroupChoices);
}

function addDashboardServerFilterOptions(section) {
  const optionSection = {
    option: (optionType, ...args) => {
      const option = section.taboption("settings", optionType, ...args);
      option.modalonly = true;
      return restrictSectionEngine(option, "sing-box");
    },
  };
  let o = optionSection.option(
    form.ListValue,
    "dashboard_filter_mode",
    _("Servers on dashboard"),
    _("Filter the servers that will be displayed on the dashboard."),
  );
  urlTestFilterModeChoices().forEach((choice) =>
    o.value(choice.value, choice.label),
  );
  o.default = "disabled";
  o.depends("action", "connection");

  o = optionSection.option(
    form.ListValue,
    "dashboard_detect_server_country",
    _("Detect server country"),
    null,
  );
  ["exclude", "include", "mixed"].forEach((mode) =>
    o.depends({ action: "connection", dashboard_filter_mode: mode }),
  );
  serverCountryDetectionChoices().forEach((choice) =>
    o.value(choice.value, choice.label),
  );
  o.default = "flag_emoji";

  const includeProxyParameterOptions = {
    prefix: "dashboard_include",
    toggleLabel: _("Include by proxy parameters"),
    toggleDescription: _(
      "Additionally show servers by protocol, transport, and security. Add only servers matching the specified parameters.",
    ),
    dependencies: [
      { action: "connection", dashboard_filter_mode: "include" },
      { action: "connection", dashboard_filter_mode: "mixed" },
    ],
    protocolDescription: _(
      "Show only servers with one of the selected protocols.",
    ),
    transportDescription: _(
      "Show only servers with one of the selected transports.",
    ),
    securityDescription: _(
      "Show only servers with one of the selected security types.",
    ),
  };
  const excludeProxyParameterOptions = {
    prefix: "dashboard_exclude",
    toggleLabel: _("Exclude by proxy parameters"),
    toggleDescription: _(
      "Additionally hide servers by protocol, transport, and security. Hide servers matching the specified parameters.",
    ),
    dependencies: [
      { action: "connection", dashboard_filter_mode: "exclude" },
      { action: "connection", dashboard_filter_mode: "mixed" },
    ],
    protocolDescription: _("Hide servers with one of the selected protocols."),
    transportDescription: _(
      "Hide servers with one of the selected transports.",
    ),
    securityDescription: _(
      "Hide servers with one of the selected security types.",
    ),
  };

  [
    [
      "dashboard_include_countries",
      _("Include countries"),
      _("Show servers only from the specified countries."),
      countryChoices(),
      validateCountryCode,
      ["include", "mixed"],
    ],
    [
      "dashboard_include_outbounds",
      _("Include servers"),
      _("Show only selected servers."),
      null,
      null,
      ["include", "mixed"],
    ],
    [
      "dashboard_include_regex",
      _("Include by regular expression"),
      _("Show servers whose names match the expression."),
      null,
      validateRegex,
      ["include", "mixed"],
    ],
    [
      "dashboard_exclude_countries",
      _("Exclude countries"),
      _("Hide servers from the specified countries."),
      countryChoices(),
      validateCountryCode,
      ["exclude", "mixed"],
    ],
    [
      "dashboard_exclude_outbounds",
      _("Exclude servers"),
      _("Hide selected servers."),
      null,
      null,
      ["exclude", "mixed"],
    ],
    [
      "dashboard_exclude_regex",
      _("Exclude by regular expression"),
      _("Hide servers whose names match the expression."),
      null,
      validateRegex,
      ["exclude", "mixed"],
    ],
  ].forEach(([key, label, description, choices, validator, modes]) => {
    const list = optionSection.option(
      form.DynamicList,
      key,
      label,
      singBoxOnly(description),
    );
    modes.forEach((mode) =>
      list.depends({ action: "connection", dashboard_filter_mode: mode }),
    );
    list.rmempty = true;
    if (choices) {
      choices.forEach((choice) => list.value(choice.value, choice.label));
      list.placeholder = _("-- Select --");
    }
    if (key.endsWith("_outbounds")) {
      list.load = function (section_id) {
        const values = getConfigListValues(section_id, key);
        loadOutboundNameChoices(section_id).then(() => {
          refreshDashboardFilterChoiceWidgets(section_id);
        });
        return values;
      };
      list.placeholder = _("-- Select --");
      configureLiveDynamicListChoices(list, currentOutboundNameChoices);
    }
    if (validator) {
      list.validate = function (_section_id, value) {
        return validator(null, value);
      };
    }
    if (key === "dashboard_include_regex") {
      addDashboardGroupFilterOption(
        optionSection,
        "dashboard_include_groups",
        _("Add URLTest / Priority group"),
        _(
          "Show servers from selected groups without repeating their filtering criteria.",
        ),
        ["include", "mixed"],
      );
      addProxyParameterFilterOptions(
        optionSection,
        includeProxyParameterOptions,
      );
    } else if (key === "dashboard_exclude_regex") {
      addDashboardGroupFilterOption(
        optionSection,
        "dashboard_exclude_groups",
        _("Exclude URLTest / Priority group"),
        _(
          "Hide servers from selected groups without repeating their filtering criteria.",
        ),
        ["exclude", "mixed"],
      );
      addProxyParameterFilterOptions(
        optionSection,
        excludeProxyParameterOptions,
      );
    }
  });
}

function settingValueEquals(left, right) {
  const normalize = (value) => {
    if (Array.isArray(value)) {
      return JSON.stringify(value.map((item) => `${item || ""}`));
    }

    return value === undefined || value === null ? "" : `${value}`;
  };

  return normalize(left) === normalize(right);
}

function readChildSettings(itemId, keys, defaults) {
  const result = Object.assign({}, defaults || {});

  keys.forEach((key) => {
    const value = uci.get(UCI_PACKAGE, itemId, key);
    if (value !== null && value !== undefined) {
      result[key] = Array.isArray(value) ? value.slice() : value;
    }
  });

  return result;
}

function changedSettings(base, next, keys) {
  const result = {};

  keys.forEach((key) => {
    if (!settingValueEquals(base ? base[key] : null, next ? next[key] : null)) {
      result[key] = next ? next[key] : null;
    }
  });

  return result;
}

function hasChangedSettings(settings) {
  return Object.keys(settings || {}).length > 0;
}

function childPendingSettingsStore(option, section_id) {
  if (!option.pendingChildSettings) {
    option.pendingChildSettings = {};
  }

  if (!option.pendingChildSettings[section_id]) {
    option.pendingChildSettings[section_id] = {};
  }

  return option.pendingChildSettings[section_id];
}

function pendingChildSettings(option, section_id, value, defaults) {
  value = `${value || ""}`.trim();
  const store = childPendingSettingsStore(option, section_id);

  if (!store[value]) {
    store[value] = Object.assign({}, defaults || {});
  }

  return store[value];
}

function renderStackedJsonSettingsModal(title, map, onSave) {
  const modal = document.querySelector("#modal_overlay > .modal.cbi-modal");
  const activeMap = modal ? modal.querySelector(".cbi-map:not(.hidden)") : null;
  const buttonRow = modal ? modal.querySelector("div.button-row") : null;
  const heading = modal ? modal.querySelector("h4") : null;

  if (!modal || !activeMap || !buttonRow || !heading) {
    return Promise.resolve();
  }

  return map.render().then((nodes) => {
    const titleNode = E("span", title ? ` » ${title}` : "");
    const originalButtonClass = buttonRow.getAttribute("class") || "";
    const originalButtonNodes = Array.from(buttonRow.childNodes);
    let closed = false;
    let saveButton;
    let validationSummary;

    const clearValidationSummary = () => {
      if (validationSummary && validationSummary.parentNode) {
        validationSummary.parentNode.removeChild(validationSummary);
      }
      validationSummary = null;
    };

    const showValidationSummary = (error) => {
      clearValidationSummary();

      const message = error?.message || "";
      validationSummary = E(
        "div",
        {
          class:
            "alert-message warning fkp-stacked-settings-validation-summary",
        },
        [
          E("strong", {}, _("Cannot save settings")),
          E("div", {}, _("Fix the highlighted fields and save again.")),
          message ? E("small", {}, message) : "",
        ],
      );
      buttonRow.parentNode.insertBefore(validationSummary, buttonRow);

      const invalidInput = nodes.querySelector(".cbi-input-invalid");
      if (invalidInput) {
        invalidInput.scrollIntoView({ block: "center", behavior: "smooth" });
        invalidInput.focus({ preventScroll: true });
      }
    };

    const restoreButtonRow = () => {
      buttonRow.textContent = "";
      originalButtonNodes.forEach((node) => buttonRow.appendChild(node));
      buttonRow.setAttribute("class", originalButtonClass);
    };

    const close = () => {
      if (closed) {
        return;
      }

      closed = true;
      clearValidationSummary();

      if (nodes.parentNode) {
        nodes.parentNode.removeChild(nodes);
      }
      if (titleNode.parentNode) {
        titleNode.parentNode.removeChild(titleNode);
      }

      activeMap.classList.remove("hidden");
      restoreButtonRow();
    };

    const save = () => {
      if (saveButton) {
        saveButton.disabled = true;
      }
      clearValidationSummary();

      return map
        .parse()
        .then(() => {
          let nextSettings = cleanFormSectionData(
            map.data.get(map.config, "settings"),
          );
          if (typeof map.forkopMergeSave === "function") {
            nextSettings = map.forkopMergeSave(nextSettings) || nextSettings;
          }
          onSave(nextSettings);
          close();
        })
        .catch((error) => {
          if (saveButton) {
            saveButton.disabled = false;
          }
          showValidationSummary(error);
        });
    };

    buttonRow.textContent = "";
    buttonRow.append(
      E(
        "button",
        {
          class: "btn cbi-button",
          click: close,
        },
        _("Close"),
      ),
      " ",
      (saveButton = E(
        "button",
        {
          class: "btn cbi-button cbi-button-positive important",
          click: save,
        },
        _("Save"),
      )),
    );

    heading.appendChild(titleNode);
    activeMap.classList.add("hidden");
    activeMap.parentNode.insertBefore(nodes, activeMap.nextElementSibling);
  });
}

function showChildItemSettingsModal(section_id, itemValue, option, settings) {
  const value = `${itemValue || ""}`.trim();
  const existing = isExistingChildItem(
    section_id,
    value,
    settings.typeName,
    settings.ownerOption,
  );
  const inputValue = childItemInputValue(
    section_id,
    value,
    settings.typeName,
    settings.valueOption,
    settings.ownerOption,
  );
  const defaults =
    typeof settings.defaults === "function"
      ? settings.defaults(inputValue)
      : Object.assign({}, settings.defaults || {});
  const initialSettings = existing
    ? readChildSettings(value, settings.keys, defaults)
    : Object.assign(
        {},
        pendingChildSettings(option, section_id, inputValue, defaults),
      );
  const data = {
    settings: Object.assign({}, initialSettings),
  };
  const map = new form.JSONMap(data);
  const itemSection = map.section(form.NamedSection, "settings");
  itemSection.anonymous = true;
  itemSection.addremove = false;
  settings.addOptions(itemSection, Object.assign({
    parentSectionId: () => section_id,
    ownerId: () => value || section_id,
    initialSettings,
  }, settings.context || {}));

  if (typeof settings.mergeSave === "function") {
    map.forkopMergeSave = settings.mergeSave;
  }

  return renderStackedJsonSettingsModal(
    settings.title(inputValue),
    map,
    (nextSettings) => {
      if (existing) {
        const diff = changedSettings(
          initialSettings,
          nextSettings,
          settings.keys,
        );
        if (hasChangedSettings(diff)) {
          applyChildItemSettings(value, diff);
        }
        if (typeof settings.afterSave === "function") {
          settings.afterSave(value, inputValue, nextSettings, existing);
        }
        return;
      }

      const nextInputValue =
        `${nextSettings[settings.valueOption] || inputValue || ""}`.trim();
      const store = childPendingSettingsStore(option, section_id);
      if (nextInputValue !== inputValue) {
        delete store[inputValue];
      }
      store[nextInputValue] = nextSettings;
      if (typeof settings.afterSave === "function") {
        settings.afterSave(value, nextInputValue, nextSettings, existing);
      }
    },
  );
}

const WARP_SETTING_KEYS = [
  "name",
  "license",
  "endpoint_port",
  "ipv4_only",
  "private_key",
  "public_key",
  "address_v4",
  "address_v6",
  "endpoint_host",
  "reserved",
  "device_id",
  "access_token",
  "warp_plus",
  "quota",
  "account_type",
  "mtu",
  "keepalive",
  "amnezia_enabled",
  "amnezia_jc",
  "amnezia_jmin",
  "amnezia_jmax",
  "amnezia_i1",
  "amnezia_i2",
  "amnezia_i3",
  "amnezia_i4",
  "amnezia_i5",
  "amnezia_content_padding_addition",
  "amnezia_rekey_after_time",
  "amnezia_rekey_timeout",
  "amnezia_reject_after_time",
  "amnezia_keepalive_timeout",
  "amnezia_max_handshake_attempts",
];

const WARP_AMNEZIA_FIELDS = [
  ["amnezia_jc", "Jc", _("How many junk packets to send."), "count"],
  ["amnezia_jmin", "Jmin", _("Smallest junk packet, in bytes."), "count"],
  ["amnezia_jmax", "Jmax", _("Largest junk packet, in bytes."), "count"],
  [
    "amnezia_i1",
    "I1",
    _("The first packet. Generated as a DNS query so the handshake is not a bare WireGuard packet."),
    "signature",
  ],
  ["amnezia_i2", "I2", _("Optional. Another packet before the handshake."), "signature"],
  ["amnezia_i3", "I3", _("Optional. Another packet before the handshake."), "signature"],
  ["amnezia_i4", "I4", _("Optional. Another packet before the handshake."), "signature"],
  ["amnezia_i5", "I5", _("Optional. Another packet before the handshake."), "signature"],
  [
    "amnezia_content_padding_addition",
    "ContentPaddingAddition",
    _("Extra bytes added to packets. A number or a range, for example 20-40."),
    "range",
  ],
  [
    "amnezia_rekey_after_time",
    "RekeyAfterTime",
    _("When to start a new handshake, in seconds. A number or a range."),
    "range",
  ],
  [
    "amnezia_rekey_timeout",
    "RekeyTimeout",
    _("How long to wait for a handshake answer, in seconds. A number or a range."),
    "range",
  ],
  [
    "amnezia_reject_after_time",
    "RejectAfterTime",
    _("When to drop the session, in seconds. A number or a range."),
    "range",
  ],
  [
    "amnezia_keepalive_timeout",
    "KeepaliveTimeout",
    _("How long to wait for a keepalive answer, in seconds. A number or a range."),
    "range",
  ],
  [
    "amnezia_max_handshake_attempts",
    "MaxHandshakeAttempts",
    _("How many handshake tries to make. A number or a range."),
    "range",
  ],
];

const WARP_AMNEZIA_KEYS = WARP_AMNEZIA_FIELDS.map((field) => field[0]);

const WARP_DNS_SIGNATURE_NAMES = [
  "yandex.ru",
  "vk.com",
  "mail.ru",
  "ok.ru",
  "avito.ru",
  "ozon.ru",
  "google.com",
  "apple.com",
  "icloud.com",
  "microsoft.com",
  "wikipedia.org",
  "github.com",
];

function defaultWarpSettings() {
  return {
    name: "",
    license: "",
    endpoint_port: "2408",
    ipv4_only: "0",
    private_key: "",
    public_key: "",
    address_v4: "",
    address_v6: "",
    endpoint_host: "",
    reserved: "",
    device_id: "",
    access_token: "",
    warp_plus: "0",
    quota: "",
    account_type: "",
    mtu: "1280",
    keepalive: "25",
    amnezia_enabled: "0",
    amnezia_jc: "",
    amnezia_jmin: "",
    amnezia_jmax: "",
    amnezia_i1: "",
    amnezia_i2: "",
    amnezia_i3: "",
    amnezia_i4: "",
    amnezia_i5: "",
    amnezia_content_padding_addition: "",
    amnezia_rekey_after_time: "",
    amnezia_rekey_timeout: "",
    amnezia_reject_after_time: "",
    amnezia_keepalive_timeout: "",
    amnezia_max_handshake_attempts: "",
  };
}

function warpAccountTypeText(value) {
  const kind = `${value || ""}`.trim().toLowerCase();
  if (kind === "free") {
    return _("Free account");
  }
  if (kind === "limited") {
    return _("Limited account");
  }
  if (kind === "unlimited") {
    return _("Unlimited account");
  }
  if (kind === "team") {
    return _("Team account");
  }
  return "";
}

function warpStatusText(draft) {
  const port = `${draft.endpoint_port || "2408"}`.trim() || "2408";
  const portText = `${_("Port")}: ${port}`;
  if (!`${draft.private_key || ""}`.trim()) {
    return `${_("Not registered")}. ${portText}`;
  }
  const plus = draft.warp_plus === "1" || draft.warp_plus === true;
  const parts = [plus ? _("WARP+") : _("Free")];
  const accountType = warpAccountTypeText(draft.account_type);
  if (accountType) {
    parts.push(accountType);
  }
  const quota = `${draft.quota || ""}`.trim();
  if (quota) {
    parts.push(`${_("Quota")}: ${quota}`);
  }
  parts.push(portText);
  if (draft.amnezia_enabled === "1" || draft.amnezia_enabled === true) {
    parts.push(
      `${draft.amnezia_i1 || ""}`.trim()
        ? _("Obfuscation on")
        : _("Obfuscation on, no parameters"),
    );
  }
  if (!`${draft.access_token || ""}`.trim()) {
    parts.push(_("No device token. New address registers this profile again."));
  }
  return parts.join(". ");
}

function warpRandomInt(min, max) {
  return min + Math.floor(Math.random() * (max - min + 1));
}

function warpHexByte(value) {
  return value.toString(16).padStart(2, "0");
}

function warpDnsQuerySignature() {
  const name =
    WARP_DNS_SIGNATURE_NAMES[
      warpRandomInt(0, WARP_DNS_SIGNATURE_NAMES.length - 1)
    ];
  const labels = name
    .split(".")
    .map(
      (label) =>
        warpHexByte(label.length) +
        [...label].map((char) => warpHexByte(char.charCodeAt(0))).join(""),
    )
    .join("");
  return `<r 2><b 0x01000001000000000000${labels}0000010001>`;
}

function generateWarpObfuscation() {
  const jmin = warpRandomInt(40, 89);
  const padding = warpRandomInt(8, 24);
  const rekey = warpRandomInt(100, 120);
  const lastRekey = rekey + warpRandomInt(10, 40);
  const reject = lastRekey + warpRandomInt(30, 60);
  const retry = warpRandomInt(3, 6);
  const keepalive = warpRandomInt(8, 12);
  const attempts = warpRandomInt(15, 25);
  return {
    amnezia_jc: `${warpRandomInt(3, 6)}`,
    amnezia_jmin: `${jmin}`,
    amnezia_jmax: `${jmin + warpRandomInt(50, 250)}`,
    amnezia_i1: warpDnsQuerySignature(),
    amnezia_i2: "",
    amnezia_i3: "",
    amnezia_i4: "",
    amnezia_i5: "",
    amnezia_content_padding_addition: `${padding}-${padding + warpRandomInt(8, 40)}`,
    amnezia_rekey_after_time: `${rekey}-${lastRekey}`,
    amnezia_rekey_timeout: `${retry}-${retry + warpRandomInt(1, 4)}`,
    amnezia_reject_after_time: `${reject}-${reject + warpRandomInt(30, 90)}`,
    amnezia_keepalive_timeout: `${keepalive}-${keepalive + warpRandomInt(2, 8)}`,
    amnezia_max_handshake_attempts: `${attempts}-${attempts + warpRandomInt(5, 25)}`,
  };
}

function warpObfuscationOn(draft) {
  return draft.amnezia_enabled === "1" || draft.amnezia_enabled === true;
}

function setWarpOption(itemSection, key, value) {
  const option = (itemSection.children || []).find(
    (child) => child && child.option === key,
  );
  if (!option || typeof option.getUIElement !== "function") {
    return;
  }
  const node = option.getUIElement("settings");
  if (!node) {
    return;
  }
  const text = value == null ? "" : `${value}`;
  if (typeof node.setValue === "function") {
    node.setValue(node.type === "checkbox" ? value : text);
    return;
  }
  if (node.type === "checkbox") {
    node.checked = value === "1" || value === true;
    return;
  }
  const input =
    typeof node.querySelector === "function"
      ? node.querySelector("input, textarea, select")
      : null;
  const target = input || node;
  if (target && "value" in target) {
    target.value = text;
  }
}

function warpProfileNames(parentId, option) {
  const names = [];
  getChildItemIds(parentId, "warp").forEach((id) => {
    const name = `${uci.get(UCI_PACKAGE, id, "name") || ""}`.trim();
    if (name) {
      names.push(name);
    }
  });
  const pending =
    option && option.pendingChildSettings
      ? option.pendingChildSettings[parentId]
      : null;
  if (pending) {
    Object.keys(pending).forEach((key) => {
      const name = `${(pending[key] && pending[key].name) || ""}`.trim();
      if (name) {
        names.push(name);
      }
    });
  }
  return names;
}

function warpSerialOf(name) {
  const text = `${name || ""}`.trim();
  const labeled = /^WARP\s+(\d+)\s*·\s*[0-9a-f]{4}$/i.exec(text);
  if (labeled) {
    return Number.parseInt(labeled[1], 10);
  }
  const plain = /^WARP\s+(\d+)$/.exec(text);
  if (plain) {
    return Number.parseInt(plain[1], 10);
  }
  return 0;
}

function nextWarpSerial(names, currentName) {
  const own = warpSerialOf(currentName);
  if (own > 0) {
    return `${own}`;
  }
  let max = 0;
  names.forEach((name) => {
    const number = warpSerialOf(name);
    if (number > max) {
      max = number;
    }
  });
  return `${max + 1}`;
}

function liveProxyCore(parentId) {
  if (typeof document === "undefined" || !parentId) {
    return null;
  }
  const node = document.getElementById(
    `cbid.${UCI_PACKAGE}.${parentId}.proxy_core`,
  );
  if (!node || typeof node.querySelector !== "function") {
    const fallback = liveWidgetValue("proxy_core", parentId);
    return fallback == null ? null : `${fallback}`;
  }
  const selected = node.querySelector("li[data-value][selected]");
  if (selected) {
    return `${selected.getAttribute("data-value") || ""}`.trim();
  }
  const hidden = node.querySelector('input[type="hidden"]');
  if (hidden) {
    return `${hidden.value || ""}`.trim();
  }
  return liveWidgetValue("proxy_core", parentId);
}

function warpSectionUsesExtended(parentId) {
  const version = `${singBoxInstalledVersion || ""}`.toLowerCase();
  if (!version.includes("extended")) {
    return false;
  }
  const live = liveProxyCore(parentId);
  if (live != null) {
    const core = `${live}`.trim().toLowerCase();
    if (core === "xray" || core === "xray-core") {
      return false;
    }
    if (core === "sing-box" || core === "singbox") {
      return true;
    }
    return !savedRoutingEngineIsXray();
  }
  const section = (uci.sections(UCI_PACKAGE, "section") || []).find(
    (item) => item && item[".name"] === parentId,
  );
  return sectionEffectiveProxyCore(section) === "sing-box";
}

function warpCascade(parentId) {
  if (!sectionFlagOn(parentId, "outbound_detour_enabled")) {
    return "";
  }
  const detour = sectionFieldText(parentId, "outbound_detour_section");
  if (!detour) {
    notifyWarp(_("Select an intermediate section"), "error");
    return null;
  }
  return detour;
}

function runWarpAccount(payload) {
  let request;
  try {
    request = fs.exec("/usr/bin/forkop", [
      "warp_account",
      JSON.stringify(payload || {}),
    ]);
  } catch (_error) {
    return Promise.reject(_error);
  }
  if (!request || typeof request.then !== "function") {
    return Promise.reject(new Error("exec"));
  }
  return request.then((result) => {
    let body = null;
    try {
      body = JSON.parse(`${(result && result.stdout) || ""}`.trim());
    } catch (_error) {
      body = null;
    }
    const code = result && typeof result.code === "number" ? result.code : 1;
    if (code !== 0 || !body || body.success !== true) {
      throw new Error(
        (body && body.message) ||
          `${(result && result.stderr) || ""}`.trim() ||
          _("Could not register WARP"),
      );
    }
    return body;
  });
}

function rememberWarpProfile(draft, payload) {
  draft.private_key = payload.private_key || "";
  draft.public_key = payload.public_key || "";
  draft.address_v4 = payload.address_v4 || "";
  draft.address_v6 = payload.address_v6 || "";
  draft.endpoint_host = payload.endpoint_host || "";
  draft.endpoint_port = `${payload.endpoint_port || "2408"}`;
  draft.reserved = payload.reserved || "";
  draft.device_id = payload.device_id || "";
  draft.access_token = payload.access_token || "";
  draft.mtu = `${payload.mtu || draft.mtu || "1280"}`;
  draft.keepalive = `${payload.keepalive || draft.keepalive || "25"}`;
  draft.warp_plus = payload.warp_plus ? "1" : "0";
  draft.quota = payload.quota == null ? "" : `${payload.quota}`;
  if (payload.account_type != null) {
    draft.account_type = `${payload.account_type}`;
  }
  if (payload.license != null) {
    draft.license = `${payload.license}`;
  }
  if (payload.name) {
    draft.name = payload.name;
  }
}

function addWarpItemOptions(itemSection, uiState) {
  let option = itemSection.option(form.Value, "name", _("Name"));
  option.rmempty = false;
  option.validate = function (_itemId, value) {
    if (!`${value || ""}`.trim()) {
      return _("Name is required");
    }
    if (!`${uiState.draft.private_key || ""}`.trim()) {
      return _("Get WARP before saving");
    }
    const flag = (itemSection.children || []).find(
      (child) => child && child.option === "amnezia_enabled",
    );
    const flagNode = flag && flag.getUIElement && flag.getUIElement("settings");
    const obfuscation = flag
      ? flagNode
        ? flagNode.checked
        : warpObfuscationOn(uiState.draft)
      : false;
    if (obfuscation) {
      const readField = (key) => {
        const field = (itemSection.children || []).find(
          (child) => child && child.option === key,
        );
        const node = field && field.getUIElement && field.getUIElement("settings");
        if (node && typeof node.getValue === "function") {
          return `${node.getValue() || ""}`.trim();
        }
        if (node && "value" in node) {
          return `${node.value || ""}`.trim();
        }
        return `${uiState.draft[key] || ""}`.trim();
      };
      const jc = readField("amnezia_jc");
      const jmin = readField("amnezia_jmin");
      const jmax = readField("amnezia_jmax");
      const signature = readField("amnezia_i1");
      if (
        !/^[0-9]+$/.test(jc) ||
        !/^[0-9]+$/.test(jmin) ||
        !/^[0-9]+$/.test(jmax) ||
        Number(jmin) > Number(jmax) ||
        !signature
      ) {
        return _("Generate obfuscation parameters");
      }
    }
    return true;
  };

  option = itemSection.option(form.DummyValue, "_status", _("Status"));
  option.renderWidget = function () {
    uiState.statusNode = E("span", {}, warpStatusText(uiState.draft));
    const button = E(
      "button",
      {
        class: "btn cbi-button cbi-button-action",
        style: "margin-left:0.6em",
        type: "button",
        click: (event) => {
          event.preventDefault();
          if (
            !`${uiState.draft.device_id || ""}`.trim() ||
            !`${uiState.draft.access_token || ""}`.trim()
          ) {
            notifyWarp(
              _("This profile has no device token. Use New address once."),
              "warning",
            );
            return;
          }
          const detour = warpCascade(uiState.parentId);
          if (detour == null) {
            return;
          }
          button.disabled = true;
          runWarpAccount({
            action: "status",
            device_id: uiState.draft.device_id,
            access_token: uiState.draft.access_token,
            detour,
          }).then(
            (payload) => {
              button.disabled = false;
              uiState.draft.warp_plus = payload.warp_plus ? "1" : "0";
              uiState.draft.quota = payload.quota == null ? "" : `${payload.quota}`;
              uiState.draft.account_type =
                payload.account_type == null ? "" : `${payload.account_type}`;
              if (uiState.statusNode) {
                uiState.statusNode.textContent = warpStatusText(uiState.draft);
              }
              notifyWarp(
                _("Account status updated. Save this window, then save the section."),
                "info",
              );
            },
            (error) => {
              button.disabled = false;
              notifyWarp(error.message || _("Could not check the WARP account"), "error");
            },
          );
        },
      },
      _("Check account"),
    );
    return E("div", {}, [uiState.statusNode, " ", button]);
  };

  option = itemSection.option(
    form.Value,
    "license",
    _("WARP+ license"),
    _("Optional. Applied to this device without changing its address."),
  );
  option.password = true;
  option.optional = true;
  option.rmempty = true;

  option = itemSection.option(
    form.ListValue,
    "endpoint_port",
    _("Endpoint port"),
    _("UDP port of the Cloudflare server. 2408 is the usual one."),
  );
  ["2408", "500", "1701", "4500"].forEach((port) => option.value(port, port));
  option.default = "2408";
  option.rmempty = false;
  option.onchange = function (_event, _section_id, value) {
    uiState.draft.endpoint_port = `${value || "2408"}`.trim() || "2408";
    if (uiState.statusNode) {
      uiState.statusNode.textContent = warpStatusText(uiState.draft);
    }
  };

  if (!warpSectionUsesExtended(uiState.parentId)) {
    option = itemSection.option(
      form.Flag,
      "ipv4_only",
      _("IPv4 only"),
      _("Do not add the IPv6 address to the tunnel."),
    );
    option.default = "0";
    option.rmempty = true;
    option.onchange = function (_event, _section_id, value) {
      uiState.draft.ipv4_only = value === "1" || value === true ? "1" : "0";
    };
  }

  if (warpSectionUsesExtended(uiState.parentId)) {
    option = itemSection.option(
      form.Flag,
      "amnezia_enabled",
      _("Traffic obfuscation"),
      _(
        "Send extra packets before the WireGuard handshake, starting with one that looks like a DNS query. The handshake itself stays normal WireGuard, so Cloudflare still answers. Needs sing-box-extended. Without this, providers in Russia often block WARP.",
      ),
    );
    option.default = "0";
    option.rmempty = false;
    option.onchange = function (_event, _section_id, value) {
      uiState.draft.amnezia_enabled = value === "1" || value === true ? "1" : "0";
      if (uiState.statusNode) {
        uiState.statusNode.textContent = warpStatusText(uiState.draft);
      }
    };

    option = itemSection.option(form.DummyValue, "_amnezia_core", _("Core"));
    option.depends("amnezia_enabled", "1");
    option.renderWidget = function () {
      const version = `${singBoxInstalledVersion || ""}`.trim();
      if (!version) {
        return E(
          "span",
          {},
          _("The core version is not known yet. Obfuscation is written only by sing-box-extended."),
        );
      }
      if (version.toLowerCase().includes("extended")) {
        return E(
          "span",
          {},
          _("sing-box-extended will write these parameters into the config."),
        );
      }
      return E(
        "span",
        { style: "color:#c0392b" },
        _("This core is not sing-box-extended. Obfuscation will be saved but not written, and WARP will stay recognizable."),
      );
    };

    option = itemSection.option(
      form.DummyValue,
      "_generate_amnezia",
      _("Obfuscation parameters"),
    );
    option.depends("amnezia_enabled", "1");
    option.renderWidget = function () {
      return E(
        "button",
        {
          class: "btn cbi-button cbi-button-action",
          type: "button",
          click: (event) => {
            event.preventDefault();
            const generated = generateWarpObfuscation();
            Object.assign(uiState.draft, generated);
            uiState.draft.amnezia_enabled = "1";
            WARP_AMNEZIA_KEYS.forEach((key) => {
              setWarpOption(itemSection, key, uiState.draft[key]);
            });
            if (uiState.statusNode) {
              uiState.statusNode.textContent = warpStatusText(uiState.draft);
            }
          },
        },
        _("Generate parameters"),
      );
    };

    WARP_AMNEZIA_FIELDS.forEach(([key, label, hint, kind]) => {
      option = itemSection.option(form.Value, key, label, hint);
      option.rmempty = true;
      option.depends("amnezia_enabled", "1");
      if (kind === "count") {
        option.datatype = "uinteger";
      }
      if (kind === "range") {
        option.validate = function (_itemId, value) {
          const text = `${value || ""}`.trim();
          if (!text || /^[0-9]+(-[0-9]+)?$/.test(text)) {
            return true;
          }
          return _("Use a number or a range, for example 20-40");
        };
      }
      option.onchange = function (_event, _section_id, value) {
        uiState.draft[key] = `${value || ""}`.trim();
        if (key === "amnezia_i1" && uiState.statusNode) {
          uiState.statusNode.textContent = warpStatusText(uiState.draft);
        }
      };
    });
  }

  option = itemSection.option(form.DummyValue, "_actions", _("Actions"));
  option.renderWidget = function () {
    const buttons = [];
    const lock = (busy) => {
      buttons.forEach((button) => {
        button.disabled = busy;
      });
    };
    const parentId = uiState.parentId;
    const refresh = () => {
      if (uiState.statusNode) {
        uiState.statusNode.textContent = warpStatusText(uiState.draft);
      }
    };
    const licenseValue = () => {
      const node = itemSection.children
        .find((child) => child.option === "license")
        ?.getUIElement?.("settings");
      return `${(node && node.value) || ""}`.trim();
    };
    const applyProfile = (payload, rename) => {
      const previousName = `${uiState.draft.name || ""}`.trim();
      rememberWarpProfile(uiState.draft, payload);
      if (
        rename &&
        previousName &&
        previousName.indexOf("WARP") !== 0
      ) {
        uiState.draft.name = previousName;
      }
      setWarpOption(itemSection, "name", uiState.draft.name);
      setWarpOption(itemSection, "license", uiState.draft.license);
      setWarpOption(itemSection, "endpoint_port", uiState.draft.endpoint_port);
      refresh();
    };
    const get = E(
      "button",
      {
        class: "btn cbi-button cbi-button-action",
        type: "button",
        click: (event) => {
          event.preventDefault();
          if (`${uiState.draft.private_key || ""}`.trim()) {
            notifyWarp(_("This profile already exists. Use New address."), "warning");
            return;
          }
          const detour = warpCascade(parentId);
          if (detour == null) {
            return;
          }
          lock(true);
          runWarpAccount({
            action: "register",
            license: licenseValue(),
            detour,
            serial: nextWarpSerial(
              warpProfileNames(parentId, uiState.warpOption),
              uiState.draft.name,
            ),
          }).then(
            (payload) => {
              lock(false);
              applyProfile(payload, false);
              notifyWarp(_("WARP registered. Save this window, then save the section."), "info");
            },
            (error) => {
              lock(false);
              notifyWarp(error.message || _("Could not register WARP"), "error");
            },
          );
        },
      },
      _("Get WARP"),
    );
    const apply = E(
      "button",
      {
        class: "btn cbi-button cbi-button-action",
        type: "button",
        click: (event) => {
          event.preventDefault();
          if (!`${uiState.draft.access_token || ""}`.trim()) {
            notifyWarp(_("This profile has no device token. Use New address once."), "warning");
            return;
          }
          const license = licenseValue();
          if (!license) {
            notifyWarp(_("Enter a WARP+ license"), "error");
            return;
          }
          const detour = warpCascade(parentId);
          if (detour == null) {
            return;
          }
          lock(true);
          runWarpAccount({
            action: "license",
            device_id: uiState.draft.device_id,
            access_token: uiState.draft.access_token,
            license,
            detour,
          }).then(
            (payload) => {
              lock(false);
              uiState.draft.license = license;
              uiState.draft.warp_plus = payload.warp_plus ? "1" : "0";
              uiState.draft.quota = payload.quota == null ? "" : `${payload.quota}`;
              if (payload.account_type != null) {
                uiState.draft.account_type = `${payload.account_type}`;
              }
              setWarpOption(itemSection, "license", license);
              refresh();
              notifyWarp(_("License applied. Save this window, then save the section."), "info");
            },
            (error) => {
              lock(false);
              notifyWarp(error.message || _("WARP+ license was rejected"), "error");
            },
          );
        },
      },
      _("Apply key"),
    );
    const renew = E(
      "button",
      {
        class: "btn cbi-button cbi-button-action",
        type: "button",
        click: (event) => {
          event.preventDefault();
          const detour = warpCascade(parentId);
          if (detour == null) {
            return;
          }
          const oldId = `${uiState.draft.device_id || ""}`.trim();
          const oldToken = `${uiState.draft.access_token || ""}`.trim();
          lock(true);
          runWarpAccount({
            action: "register",
            license: licenseValue(),
            detour,
            serial: nextWarpSerial(
              warpProfileNames(parentId, uiState.warpOption),
              uiState.draft.name,
            ),
          }).then(
            (payload) => {
              applyProfile(payload, true);
              if (!oldId || !oldToken || oldId === `${payload.device_id || ""}`) {
                lock(false);
                notifyWarp(_("WARP address replaced. Save this window, then save the section."), "info");
                return;
              }
              runWarpAccount({
                action: "delete",
                device_id: oldId,
                access_token: oldToken,
                detour,
              }).then(
                () => {
                  lock(false);
                  notifyWarp(_("WARP address replaced. Save this window, then save the section."), "info");
                },
                () => {
                  lock(false);
                  notifyWarp(_("New WARP profile is ready, but the old device could not be removed."), "warning");
                },
              );
            },
            (error) => {
              lock(false);
              notifyWarp(error.message || _("Could not register WARP"), "error");
            },
          );
        },
      },
      _("New address"),
    );
    const remove = E(
      "button",
      {
        class: "btn cbi-button cbi-button-negative",
        type: "button",
        click: (event) => {
          event.preventDefault();
          const detour = warpCascade(parentId);
          if (detour == null) {
            return;
          }
          const finishLocal = () => {
            const button = uiState.itemNode && uiState.itemNode.querySelector(".cbi-button-remove");
            if (button) {
              button.click();
            }
            const row = document.querySelector("#modal_overlay > .modal.cbi-modal div.button-row");
            const close = row && row.querySelector(".cbi-button");
            if (close) {
              close.click();
            }
          };
          if (!`${uiState.draft.access_token || ""}`.trim()) {
            finishLocal();
            notifyWarp(_("Removed from the list. Cloudflare still has this device."), "warning");
            return;
          }
          lock(true);
          runWarpAccount({
            action: "delete",
            device_id: uiState.draft.device_id,
            access_token: uiState.draft.access_token,
            detour,
          }).then(
            () => {
              lock(false);
              finishLocal();
              notifyWarp(_("WARP device removed. Save the section."), "info");
            },
            (error) => {
              lock(false);
              notifyWarp(error.message || _("Could not delete the WARP device"), "error");
            },
          );
        },
      },
      _("Delete device"),
    );
    buttons.push(get, apply, renew, remove);
    return E("div", {}, [get, " ", apply, " ", renew, " ", remove]);
  };
}

function showWarpSettingsModal(section_id, itemValue, option, widget, itemNode, context = {}) {
  const value = `${itemValue || ""}`.trim();
  const existing = isExistingChildItem(section_id, value, "warp");
  const inputValue = childItemInputValue(section_id, value, "warp", "name");
  const defaults = defaultWarpSettings();
  const initialSettings = existing
    ? readChildSettings(value, WARP_SETTING_KEYS, defaults)
    : Object.assign({}, pendingChildSettings(option, section_id, inputValue, defaults));
  const uiState = {
    draft: Object.assign({}, initialSettings),
    statusNode: null,
    parentId: context.parentSectionId || section_id,
    warpOption: option,
    itemNode,
  };
  const data = { settings: Object.assign({}, initialSettings) };
  const map = new form.JSONMap(data);
  const itemSection = map.section(form.NamedSection, "settings");
  itemSection.anonymous = true;
  itemSection.addremove = false;
  addWarpItemOptions(itemSection, uiState);

  return renderStackedJsonSettingsModal(
    uiState.draft.name ? `WARP WIREGUARD: ${uiState.draft.name}` : "WARP WIREGUARD",
    map,
    (nextSettings) => {
      const extendedWarp = warpSectionUsesExtended(uiState.parentId);
      const merged = Object.assign({}, uiState.draft, {
        name: `${nextSettings.name || ""}`.trim(),
        license: `${nextSettings.license || ""}`.trim(),
        endpoint_port: `${nextSettings.endpoint_port || "2408"}`.trim(),
      });
      if (!extendedWarp) {
        merged.ipv4_only =
          nextSettings.ipv4_only === "1" || nextSettings.ipv4_only === true ? "1" : "0";
      }
      if (extendedWarp) {
        merged.amnezia_enabled =
          nextSettings.amnezia_enabled === "1" || nextSettings.amnezia_enabled === true
            ? "1"
            : "0";
      }
      WARP_AMNEZIA_KEYS.forEach((key) => {
        if (nextSettings[key] != null) {
          merged[key] = `${nextSettings[key]}`.trim();
        }
      });
      if (existing) {
        const diff = changedSettings(initialSettings, merged, WARP_SETTING_KEYS);
        if (hasChangedSettings(diff)) {
          applyChildItemSettings(value, diff);
        }
        updateDynamicListItemLabel(itemNode, merged.name);
        return;
      }
      const nextInputValue = `${merged.name || inputValue || ""}`.trim();
      const store = childPendingSettingsStore(option, section_id);
      if (nextInputValue !== inputValue) {
        delete store[inputValue];
      }
      store[nextInputValue] = merged;
      if (context.adding) {
        addDynamicListItem(widget, nextInputValue, nextInputValue);
      } else if (itemNode) {
        const hidden = itemNode.querySelector('input[type="hidden"]');
        if (hidden && hidden.parentNode === itemNode) {
          hidden.value = nextInputValue;
        }
        updateDynamicListItemLabel(itemNode, nextInputValue);
      }
    },
  );
}

const MASQUE_SETTING_KEYS = [
  "name",
  "license",
  "endpoint_port",
  "ipv4_only",
  "l4_proxy",
  "handshake_timeout",
  "register_via",
  "use_http2",
  "server_name",
];

function defaultMasqueSettings() {
  return {
    name: "",
    license: "",
    endpoint_port: "443",
    ipv4_only: "1",
    l4_proxy: "0",
    handshake_timeout: "",
    register_via: "",
    use_http2: "0",
    server_name: "",
  };
}

function masqueStatusText(draft) {
  const license = `${draft.license || ""}`.trim();
  const port = `${draft.endpoint_port || "443"}`.trim() || "443";
  const mode = `${draft.use_http2}` === "1" ? "HTTP/2" : "QUIC";
  return [(license ? _("WARP+") : _("Free")), mode, `${_("Port")}: ${port}`].join(". ");
}

function addMasqueItemOptions(itemSection, context) {
  const uiState = {
    draft: Object.assign(defaultMasqueSettings(), (context && context.initialSettings) || {}),
    statusNode: null,
  };
  let option = itemSection.option(form.Value, "name", _("Name"));
  option.rmempty = false;
  option.validate = function (_section_id, value) {
    return `${value || ""}`.trim() ? true : _("Enter a name");
  };

  option = itemSection.option(form.DummyValue, "_status", _("Status"));
  option.renderWidget = function () {
    uiState.statusNode = E("span", {}, masqueStatusText(uiState.draft));
    return uiState.statusNode;
  };

  option = itemSection.option(
    form.Value,
    "license",
    _("WARP+ license"),
    _("Optional. sing-box-extended sends this key when it registers the device. Account type and quota stay unknown: the core registers MASQUE itself."),
  );
  option.password = true;
  option.optional = true;
  option.rmempty = true;
  option.onchange = function (_event, _section_id, value) {
    uiState.draft.license = `${value || ""}`.trim();
    if (uiState.statusNode) {
      uiState.statusNode.textContent = masqueStatusText(uiState.draft);
    }
  };

  option = itemSection.option(
    form.ListValue,
    "endpoint_port",
    _("Endpoint port"),
    _("UDP port of the Cloudflare server. 443 is the usual one and keeps the address chosen by Cloudflare. Another port uses 162.159.198.1, because otherwise the core stays on 443."),
  );
  ["443", "500", "1701", "4500", "4443", "8443", "8095"].forEach((port) => option.value(port, port));
  option.default = "443";
  option.rmempty = false;
  option.onchange = function (_event, _section_id, value) {
    uiState.draft.endpoint_port = `${value || "443"}`.trim() || "443";
    if (uiState.statusNode) {
      uiState.statusNode.textContent = masqueStatusText(uiState.draft);
    }
  };

  option = itemSection.option(
    form.Flag,
    "ipv4_only",
    _("IPv4 only"),
    _("Do not connect to the WARP MASQUE server over IPv6."),
  );
  option.default = "1";
  option.rmempty = false;

  option = itemSection.option(
    form.Flag,
    "l4_proxy",
    _("TCP only (L4)"),
    _(
      "Faster mode for websites over TCP. Client UDP does not go through this profile: QUIC, games and DNS through the tunnel stay on another server in the section. The path to Cloudflare is still UDP. Needs sing-box-extended 2.7.3. On an older core the option is saved but not written into the config.",
    ),
  );
  option.default = "0";
  option.rmempty = false;

  option = itemSection.option(
    form.Flag,
    "use_http2",
    _("HTTP/2"),
    _(
      "Connect with HTTP/2 instead of QUIC. From the outside this looks like ordinary HTTPS.",
    ),
  );
  option.default = "0";
  option.rmempty = false;
  option.onchange = function (_event, _section_id, value) {
    uiState.draft.use_http2 = value === "1" || value === true ? "1" : "0";
    if (uiState.statusNode) {
      uiState.statusNode.textContent = masqueStatusText(uiState.draft);
    }
  };

  option = itemSection.option(
    form.Value,
    "server_name",
    _("SNI"),
    _("Server name for HTTP/2. Leave empty for consumer-masque.cloudflareclient.com."),
  );
  option.depends("use_http2", "1");
  option.rmempty = true;
  option.optional = true;
  option.placeholder = "consumer-masque.cloudflareclient.com";
  option.validate = function (_section_id, value) {
    const raw = `${value || ""}`.trim();
    if (!raw) {
      return true;
    }
    if (!/^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$/.test(raw)) {
      return _("Enter a domain name, or leave empty");
    }
    return true;
  };

  option = itemSection.option(
    form.Value,
    "handshake_timeout",
    _("Handshake timeout, seconds"),
    _(
      "Enter seconds, from 1 to 300. Leave empty for no such limit. QUIC still drops the handshake after 5 seconds without a single packet. Needs sing-box-extended 2.7.3. On an older core the option is saved but not written into the config.",
    ),
  );
  option.rmempty = true;
  option.optional = true;
  option.datatype = "uinteger";
  option.placeholder = _("empty");
  option.validate = function (_section_id, value) {
    const raw = `${value || ""}`.trim();
    if (!raw) {
      return true;
    }
    if (!/^[0-9]+$/.test(raw) || Number(raw) < 1 || Number(raw) > 300) {
      return _("Enter a number from 1 to 300, or leave empty");
    }
    return true;
  };

  option = itemSection.option(
    form.ListValue,
    "register_via",
    _("Register through"),
    _(
      "Only device registration goes through the selected section. The MASQUE tunnel stays direct. Directly means the router registers itself. Leave the section cascade off: that also sends the tunnel through the other section.",
    ),
  );
  option.rmempty = true;
  const parentId = context.parentSectionId();
  refreshOutboundDetourSectionOptionValues(option, parentId);
  const registerKeys = (option.keylist || []).slice();
  const registerLabels = (option.vallist || []).slice();
  option.keylist = [];
  option.vallist = [];
  option.value("", _("Directly"));
  registerKeys.forEach((key, index) => {
    if (key) {
      option.value(key, registerLabels[index]);
    }
  });
}

function showMasqueSettingsModal(
  section_id,
  itemValue,
  option,
  widget,
  itemNode,
  context = {},
) {
  return showChildItemSettingsModal(section_id, itemValue, option, {
    typeName: "masque",
    valueOption: "name",
    keys: MASQUE_SETTING_KEYS,
    defaults: defaultMasqueSettings(),
    addOptions: addMasqueItemOptions,
    title: (name) => (name ? `WARP MASQUE: ${name}` : "WARP MASQUE"),
    afterSave: (_itemId, inputValue, settings, existing) => {
      const displayName = `${settings.name || inputValue || ""}`.trim();
      if (existing) {
        updateDynamicListItemLabel(itemNode, displayName);
        return;
      }
      if (context.adding) {
        addDynamicListItem(widget, displayName, displayName);
        return;
      }
      const hidden = itemNode
        ? itemNode.querySelector('input[type="hidden"]')
        : null;
      if (hidden && hidden.parentNode === itemNode) {
        hidden.value = displayName;
      }
      updateDynamicListItemLabel(itemNode, displayName);
    },
  });
}

function validateMasqueItemsBeforeSave(section_id, values, option) {
  const store = childPendingSettingsStore(option, section_id);
  const names = new Set();
  for (const value of normalizeDynamicListItems(values)) {
    const itemId = `${value || ""}`;
    let fields = {};
    if (isExistingChildItem(section_id, itemId, "masque")) {
      fields = {
        name: uci.get(UCI_PACKAGE, itemId, "name") || "",
      };
    } else if (store[itemId]) {
      fields = store[itemId];
      fields.name = fields.name || itemId;
    } else {
      fields = { name: itemId };
    }
    const name = `${fields.name || ""}`.trim();
    if (!name) {
      return _("Enter a name");
    }
    if (names.has(name)) {
      return _("Use a different name for each WARP MASQUE profile");
    }
    names.add(name);
  }
  return true;
}


function validateWarpItemsBeforeSave(section_id, values, option) {
  const store = childPendingSettingsStore(option, section_id);
  const names = new Set();
  for (const value of normalizeDynamicListItems(values)) {
    const itemId = `${value || ""}`;
    let name = "";
    let privateKey = "";
    if (isExistingChildItem(section_id, itemId, "warp")) {
      name = uci.get(UCI_PACKAGE, itemId, "name") || "";
      privateKey = uci.get(UCI_PACKAGE, itemId, "private_key") || "";
    } else if (store[itemId]) {
      name = store[itemId].name || itemId;
      privateKey = store[itemId].private_key || "";
    } else {
      name = itemId;
    }
    name = `${name || ""}`.trim();
    if (!`${privateKey || ""}`.trim()) {
      return _("Get WARP before saving");
    }
    if (names.has(name)) {
      return _("Use a different name for each WARP profile");
    }
    names.add(name);
  }
  return true;
}

function ruleSetIncludesSubnets(section_id, value) {
  const settings = readItemSettingsMap(section_id, RULE_SET_ITEM_SETTINGS_KEY);
  const itemSettings = settings && settings[value];

  if (
    itemSettings &&
    typeof itemSettings === "object" &&
    itemSettings.include_subnets != null
  ) {
    return itemSettingsFlag(itemSettings, "include_subnets", false);
  }

  return getConfigListValues(section_id, "rule_set_with_subnets").includes(
    value,
  );
}

function showSubscriptionUrlSettingsModal(_section_id, itemValue, option) {
  return showChildItemSettingsModal(_section_id, itemValue, option, {
    typeName: "subscription_url",
    valueOption: "url",
    keys: subscriptionUrlSettingsKeys(),
    defaults: defaultSubscriptionUrlSettings(),
    addOptions: addSubscriptionUrlItemOptions,
    title: () => _("Subscription URL settings"),
  });
}

function showInterfaceSettingsModal(_section_id, itemValue, option) {
  return showChildItemSettingsModal(_section_id, itemValue, option, {
    typeName: "section_interface",
    valueOption: "name",
    keys: interfaceSettingsKeys(),
    defaults: defaultInterfaceSettings(),
    addOptions: addInterfaceItemOptions,
    title: () => _("Network interface settings"),
  });
}

function validOpenConnectDuration(value) {
  const raw = `${value || ""}`.trim();
  if (!raw) {
    return true;
  }
  return /^[0-9]+(ms|s|m|h)$/.test(raw)
    ? true
    : _("Use a duration like 10s, 3m or 1h");
}

function validOpenConnectPem(value, message) {
  const raw = `${value || ""}`.trim();
  if (!raw) {
    return true;
  }
  if (raw.includes("-----BEGIN ") && raw.includes("-----END ")) {
    return true;
  }
  return message;
}

function openConnectSettingsKeys() {
  return [
    "name",
    "server",
    "flavor",
    "username",
    "password",
    "auth_group",
    "server_sha",
    "insecure",
    "advanced",
    "client_certificate",
    "client_key",
    "client_key_password",
    "cookie_auto",
    "cookie",
    "server_name",
    "no_udp",
    "disable_ipv6",
    "mtu",
    "dpd_interval",
    "reconnect_timeout",
    "keepalive",
    "compression_disabled",
    "on_demand",
  ];
}

function defaultOpenConnectSettings() {
  return {
    name: "",
    server: "",
    flavor: "anyconnect",
    username: "",
    password: "",
    auth_group: "",
    server_sha: "",
    insecure: "0",
    advanced: "0",
    client_certificate: "",
    client_key: "",
    client_key_password: "",
    cookie_auto: "1",
    cookie: "",
    server_name: "",
    no_udp: "0",
    disable_ipv6: "0",
    mtu: "",
    dpd_interval: "",
    reconnect_timeout: "",
    keepalive: "0",
    compression_disabled: "0",
    on_demand: "0",
  };
}

function addOpenConnectItemOptions(itemSection) {
  let o = itemSection.option(
    form.Value,
    "name",
    _("Display name"),
    _("Name shown for this client"),
  );
  o.rmempty = false;
  o.validate = function (_itemId, value) {
    return `${value || ""}`.trim() ? true : _("Enter a display name");
  };

  o = itemSection.option(
    form.Value,
    "server",
    _("OpenConnect server"),
    _("HTTPS address of the OpenConnect server"),
  );
  o.rmempty = false;
  o.placeholder = "vpn.example.com";
  o.validate = function (_itemId, value) {
    return `${value || ""}`.trim() ? true : _("Enter the server address");
  };

  o = itemSection.option(
    form.ListValue,
    "flavor",
    _("OpenConnect protocol"),
    _("Which VPN dialect the server speaks"),
  );
  o.value("anyconnect", "AnyConnect");
  o.value("gp", "GlobalProtect");
  o.value("fortinet", "Fortinet");
  o.value("f5", "F5");
  o.value("pulse", "Pulse");
  o.value("nc", "Juniper");
  o.default = "anyconnect";
  o.rmempty = false;

  o = itemSection.option(form.Value, "username", _("Username"));
  o.rmempty = true;

  o = itemSection.option(form.Value, "password", _("Password"));
  o.password = true;
  o.rmempty = true;

  o = itemSection.option(form.Value, "auth_group", _("Auth group"));
  o.rmempty = true;

  o = itemSection.option(
    form.Value,
    "server_sha",
    _("Server certificate SHA hash"),
    _(
      "SHA hash of the VPN server certificate. The same value as OpenConnect --servercert. A sha256: prefix is also accepted.",
    ),
  );
  o.rmempty = true;
  o.placeholder = "AA:BB:CC:…";
  o.validate = function (_itemId, value) {
    const raw = `${value || ""}`.trim();
    if (!raw) {
      return true;
    }
    const compact = raw.replace(/[\s:]/g, "");
    if (/^pin-sha256:.+/i.test(raw.replace(/\s/g, ""))) {
      return true;
    }
    if (/^(sha1|sha256):[0-9a-f]{4,}$/i.test(compact)) {
      return true;
    }
    if (/^[0-9a-f]{4,}$/i.test(compact)) {
      return true;
    }
    return _("Enter a SHA hash of the server certificate");
  };

  o = itemSection.option(
    form.Flag,
    "insecure",
    _("Skip certificate check"),
  );
  o.default = "0";
  o.rmempty = true;

  o = itemSection.option(
    form.Flag,
    "advanced",
    _("Additional"),
    _("Client certificate, session cookie, server name, UDP, IPv6, MTU, connection check, keepalive, compression and on demand."),
  );
  o.default = "0";
  o.rmempty = true;

  o = itemSection.option(
    form.TextValue,
    "client_certificate",
    _("Client certificate"),
    _("PEM certificate. Both the certificate and the key are required."),
  );
  o.rows = 6;
  o.rmempty = true;
  o.retain = true;
  o.depends("advanced", "1");
  o.validate = function (_itemId, value) {
    return validOpenConnectPem(value, _("Paste a PEM certificate"));
  };

  o = itemSection.option(
    form.TextValue,
    "client_key",
    _("Client private key"),
    _("PEM private key that matches the certificate."),
  );
  o.rows = 6;
  o.rmempty = true;
  o.retain = true;
  o.depends("advanced", "1");
  o.validate = function (_itemId, value) {
    return validOpenConnectPem(value, _("Paste a PEM private key"));
  };

  o = itemSection.option(
    form.Value,
    "client_key_password",
    _("Key password"),
    _("Only if the private key is encrypted. Leave empty otherwise."),
  );
  o.password = true;
  o.rmempty = true;
  o.retain = true;
  o.depends("advanced", "1");

  o = itemSection.option(
    form.Flag,
    "cookie_auto",
    _("Obtain cookie automatically"),
    _(
      "When enabled, the session cookie is obtained automatically. The openconnect package is required. When disabled, no cookie is used and sing-box logs in with the username and password. For a cascade this matters: a server that needs a cookie will not connect unless this is enabled.",
    ),
  );
  o.default = "1";
  o.rmempty = false;
  o.retain = true;
  o.depends("advanced", "1");

  o = itemSection.option(
    form.TextValue,
    "cookie",
    _("Session cookie"),
    _("Cookie from a browser login, when a password is not accepted."),
  );
  o.rows = 3;
  o.rmempty = true;
  o.retain = true;
  o.depends("advanced", "1");

  o = itemSection.option(
    form.Value,
    "server_name",
    _("Certificate name"),
    _("Name on the certificate when the server field is an IP address."),
  );
  o.rmempty = true;
  o.retain = true;
  o.placeholder = "vpn.example.com";
  o.depends("advanced", "1");

  o = itemSection.option(
    form.Flag,
    "no_udp",
    _("Disable UDP"),
    _("Use only TCP. Turn this on when UDP through the tunnel does not work."),
  );
  o.default = "0";
  o.rmempty = true;
  o.retain = true;
  o.depends("advanced", "1");

  o = itemSection.option(
    form.Flag,
    "disable_ipv6",
    _("Disable IPv6"),
    _("Do not request an IPv6 address inside the tunnel."),
  );
  o.default = "0";
  o.rmempty = true;
  o.retain = true;
  o.depends("advanced", "1");

  o = itemSection.option(
    form.Value,
    "mtu",
    _("MTU"),
    _("Packet size inside the tunnel. Leave empty for the default."),
  );
  o.rmempty = true;
  o.retain = true;
  o.datatype = "uinteger";
  o.placeholder = "1280";
  o.depends("advanced", "1");
  o.validate = function (_itemId, value) {
    const raw = `${value || ""}`.trim();
    if (!raw) {
      return true;
    }
    if (!/^[0-9]+$/.test(raw)) {
      return _("Enter a number");
    }
    const mtu = Number(raw);
    if (mtu < 576 || mtu > 65535) {
      return _("Enter an MTU from 576 to 65535");
    }
    return true;
  };

  o = itemSection.option(
    form.Value,
    "dpd_interval",
    _("Connection check interval"),
    _("How often the tunnel is checked. Leave empty to use the server value. Example: 30s."),
  );
  o.rmempty = true;
  o.retain = true;
  o.placeholder = "30s";
  o.depends("advanced", "1");
  o.validate = function (_itemId, value) {
    return validOpenConnectDuration(value);
  };

  o = itemSection.option(
    form.Value,
    "reconnect_timeout",
    _("Reconnect timeout"),
    _("How long reconnection attempts may continue after the tunnel drops. Example: 300s."),
  );
  o.rmempty = true;
  o.retain = true;
  o.placeholder = "300s";
  o.depends("advanced", "1");
  o.validate = function (_itemId, value) {
    return validOpenConnectDuration(value);
  };

  o = itemSection.option(
    form.Flag,
    "keepalive",
    _("Keepalive"),
    _("Send TCP keepalive on the connection to the VPN server."),
  );
  o.default = "0";
  o.rmempty = true;
  o.retain = true;
  o.depends("advanced", "1");

  o = itemSection.option(
    form.Flag,
    "compression_disabled",
    _("Disable compression"),
    _("Do not negotiate AnyConnect compression."),
  );
  o.default = "0";
  o.rmempty = true;
  o.retain = true;
  o.depends("advanced", "1");

  if (singBoxVersionAtLeast(1, 15)) {
    o = itemSection.option(
      form.Flag,
      "on_demand",
      _("On demand"),
      _("Disconnect the tunnel when it is idle and bring it back when traffic needs it."),
    );
    o.default = "0";
    o.rmempty = true;
    o.retain = true;
    o.depends("advanced", "1");
  }
}

function showOpenConnectSettingsModal(
  _section_id,
  itemValue,
  option,
  widget,
  itemNode,
  context = {},
) {
  return showChildItemSettingsModal(_section_id, itemValue, option, {
    typeName: "openconnect",
    valueOption: "name",
    keys: openConnectSettingsKeys(),
    defaults: defaultOpenConnectSettings,
    addOptions: addOpenConnectItemOptions,
    title: (name) => {
      const normalized = `${name || ""}`.trim();
      return normalized
        ? `OpenConnect: ${normalized}`
        : "OpenConnect";
    },
    afterSave: (_itemId, inputValue, settings, existing) => {
      const displayName = `${settings.name || inputValue || ""}`.trim();

      if (existing) {
        updateDynamicListItemLabel(itemNode, displayName);
        return;
      }

      if (context.adding) {
        addDynamicListItem(widget, displayName, displayName);
      } else {
        updateDynamicListItemLabel(itemNode, displayName);
      }
    },
  });
}

function validateOpenConnectItemsBeforeSave(section_id, values, option) {
  const store = childPendingSettingsStore(option, section_id);
  const names = new Set();

  for (const value of normalizeDynamicListItems(values)) {
    const itemId = `${value || ""}`;
    let name = "";
    let server = "";

    if (isExistingChildItem(section_id, itemId, "openconnect")) {
      name = uci.get(UCI_PACKAGE, itemId, "name") || "";
      server = uci.get(UCI_PACKAGE, itemId, "server") || "";
    } else if (store[itemId]) {
      name = store[itemId].name || itemId;
      server = store[itemId].server || "";
    } else {
      name = itemId;
    }

    name = `${name || ""}`.trim();
    server = `${server || ""}`.trim();
    if (!name) {
      return _("Enter a display name");
    }
    if (!server) {
      return _("Enter the server address");
    }
    if (names.has(name)) {
      return _("Use a different name for each OpenConnect client");
    }
    names.add(name);
  }

  return true;
}

const OpenVpnConfigText = form.TextValue.extend({
  renderWidget(section_id, option_index, cfgvalue) {
    const area = form.TextValue.prototype.renderWidget.apply(this, [
      section_id,
      option_index,
      cfgvalue,
    ]);
    const input = E("input", {
      type: "file",
      accept: ".ovpn,.conf,.txt,text/plain",
      style: "display:block;margin-top:0.35em",
    });
    const note = E(
      "div",
      { style: "margin-top:0.35em" },
      _("or choose a .ovpn file"),
    );
    const applyText = (text, fileName) => {
      const value = `${text || ""}`.replace(/^\uFEFF/, "");
      this._openvpnApplying = true;
      area.value = value;
      if (!this._openvpnConfigBySection) {
        this._openvpnConfigBySection = {};
      }
      if (!this._openvpnFileChosen) {
        this._openvpnFileChosen = {};
      }
      this._openvpnConfigBySection[section_id] = value;
      this._openvpnFileChosen[section_id] = true;
      try {
        const widget =
          typeof this.getUIElement === "function"
            ? this.getUIElement(section_id)
            : null;
        if (widget && typeof widget.setValue === "function") {
          widget.setValue(value);
        }
      } catch (_error) {
        /* the textarea value above is what the browser shows */
      }
      area.dispatchEvent(new Event("input", { bubbles: true }));
      area.dispatchEvent(new Event("change", { bubbles: true }));
      this._openvpnApplying = false;
      note.textContent = fileName
        ? `${fileName} · ${value.length}`
        : _("or choose a .ovpn file");
    };
    area.addEventListener("input", () => {
      if (this._openvpnApplying || !this._openvpnFileChosen?.[section_id]) {
        return;
      }
      this._openvpnConfigBySection[section_id] = area.value;
    });
    input.addEventListener("change", () => {
      const file = input.files && input.files[0];
      if (!file) {
        return;
      }
      const reader = new FileReader();
      reader.onload = () => applyText(reader.result, file.name);
      reader.onerror = () => {
        note.textContent = _("Could not read the OpenVPN file");
      };
      reader.readAsText(file);
    });
    setTimeout(() => {
      if (!area.parentNode || input.isConnected) {
        return;
      }
      area.insertAdjacentElement("afterend", input);
      input.insertAdjacentElement("beforebegin", note);
    }, 0);
    return area;
  },
  formvalue(section_id) {
    if (this._openvpnFileChosen && this._openvpnFileChosen[section_id]) {
      return this._openvpnConfigBySection[section_id] || "";
    }
    let typed = "";
    try {
      typed = form.TextValue.prototype.formvalue.call(this, section_id);
    } catch (_error) {
      typed = "";
    }
    if (`${typed || ""}`.trim()) {
      return typed;
    }
    return (this._openvpnConfigBySection && this._openvpnConfigBySection[section_id]) || "";
  },
});

function openVpnSettingsKeys() {
  return [
    "name",
    "source",
    "config",
    "server",
    "server_port",
    "network",
    "username",
    "password",
    "ca",
    "client_certificate",
    "client_key",
    "client_key_password",
    "advanced",
    "control_type",
    "control_key",
    "key_direction",
    "data_ciphers",
    "auth",
    "server_name",
    "allow_compression",
    "mtu",
    "ping_interval",
    "ping_restart",
    "on_demand",
  ];
}

function defaultOpenVpnSettings() {
  return {
    name: "",
    source: "config",
    config: "",
    server: "",
    server_port: "1194",
    network: "udp",
    username: "",
    password: "",
    ca: "",
    client_certificate: "",
    client_key: "",
    client_key_password: "",
    advanced: "0",
    control_type: "",
    control_key: "",
    key_direction: "",
    data_ciphers: "",
    auth: "",
    server_name: "",
    allow_compression: "0",
    mtu: "",
    ping_interval: "",
    ping_restart: "",
    on_demand: "0",
  };
}

function addOpenVpnItemOptions(itemSection) {
  let o = itemSection.option(
    form.Value,
    "name",
    _("Display name"),
    _("Name shown for this client"),
  );
  o.rmempty = false;
  o.validate = function (_itemId, value) {
    return `${value || ""}`.trim() ? true : _("Enter a display name");
  };

  o = itemSection.option(
    form.ListValue,
    "source",
    _("Setup"),
    _("Paste a config file or fill the connection fields yourself."),
  );
  o.value("config", _("Config file"));
  o.value("manual", _("Manual"));
  o.default = "config";
  o.rmempty = false;

  o = itemSection.option(
    OpenVpnConfigText,
    "config",
    _("OpenVPN config"),
    _("Paste the contents of the .ovpn file, or choose the file."),
  );
  o.rows = 12;
  o.rmempty = true;
  o.retain = true;
  o.depends("source", "config");
  o.validate = function (_itemId, value) {
    const raw = `${value || ""}`;
    if (!raw.trim()) {
      return true;
    }
    if (!/(^|\n)\s*(remote|secret|port)\b|<ca>|<secret>|<connection>/i.test(raw)) {
      return _("The config must contain a remote server or a static key");
    }
    return true;
  };

  o = itemSection.option(
    form.Value,
    "server",
    _("Server"),
    _("OpenVPN server address"),
  );
  o.rmempty = true;
  o.retain = true;
  o.placeholder = "vpn.example.com";
  o.depends("source", "manual");
  o.validate = function (_itemId, value) {
    return true;
  };

  o = itemSection.option(form.Value, "server_port", _("Port"));
  o.default = "1194";
  o.rmempty = true;
  o.retain = true;
  o.datatype = "port";
  o.depends("source", "manual");

  o = itemSection.option(form.ListValue, "network", _("Protocol"));
  o.value("udp", "UDP");
  o.value("tcp", "TCP");
  o.default = "udp";
  o.rmempty = true;
  o.retain = true;
  o.depends("source", "manual");

  o = itemSection.option(
    form.Value,
    "username",
    _("Username"),
    _("Used when the server asks for a login. Overrides a login inside the config file."),
  );
  o.rmempty = true;
  o.retain = true;
  o.depends("source", "config");
  o.depends("source", "manual");

  o = itemSection.option(form.Value, "password", _("Password"));
  o.password = true;
  o.rmempty = true;
  o.retain = true;
  o.depends("source", "config");
  o.depends("source", "manual");

  o = itemSection.option(
    form.TextValue,
    "ca",
    _("CA certificate"),
    _("PEM certificate of the VPN server."),
  );
  o.rows = 6;
  o.rmempty = true;
  o.retain = true;
  o.depends("source", "manual");
  o.validate = function (_itemId, value) {
    return validOpenConnectPem(value, _("Paste a PEM certificate"));
  };

  o = itemSection.option(
    form.TextValue,
    "client_certificate",
    _("Client certificate"),
    _("PEM certificate. Leave empty if the server uses only a username and password."),
  );
  o.rows = 6;
  o.rmempty = true;
  o.retain = true;
  o.depends("source", "manual");

  o = itemSection.option(
    form.TextValue,
    "client_key",
    _("Client private key"),
    _("PEM private key that matches the client certificate."),
  );
  o.rows = 6;
  o.rmempty = true;
  o.retain = true;
  o.depends("source", "manual");

  o = itemSection.option(
    form.Value,
    "client_key_password",
    _("Key password"),
    _("Only if the private key is encrypted."),
  );
  o.password = true;
  o.rmempty = true;
  o.retain = true;
  o.depends("source", "manual");

  o = itemSection.option(
    form.Flag,
    "advanced",
    _("Additional"),
    _("TLS key, ciphers, certificate name, MTU and on demand."),
  );
  o.default = "0";
  o.rmempty = true;
  o.depends("source", "config");
  o.depends("source", "manual");

  o = itemSection.option(
    form.ListValue,
    "control_type",
    _("TLS control key"),
    _("tls-auth or tls-crypt key, if the server uses one."),
  );
  o.value("", _("None"));
  o.value("tls_auth", "tls-auth");
  o.value("tls_crypt", "tls-crypt");
  o.value("tls_crypt_v2", "tls-crypt-v2");
  o.rmempty = true;
  o.retain = true;
  o.depends({ source: "manual", advanced: "1" });

  o = itemSection.option(
    form.TextValue,
    "control_key",
    _("Control key"),
    _("Contents of the tls-auth or tls-crypt key."),
  );
  o.rows = 6;
  o.rmempty = true;
  o.retain = true;
  o.depends({ source: "manual", advanced: "1" });

  o = itemSection.option(form.ListValue, "key_direction", _("Key direction"));
  o.value("", _("Auto"));
  o.value("client", _("Client"));
  o.value("server", _("Server"));
  o.rmempty = true;
  o.retain = true;
  o.depends({ source: "manual", advanced: "1" });

  o = itemSection.option(
    form.Value,
    "data_ciphers",
    _("Data ciphers"),
    _("From the config line cipher or data-ciphers. Example: AES-256-GCM:AES-128-GCM or AES-256-CBC"),
  );
  o.rmempty = true;
  o.retain = true;
  o.depends("source", "manual");

  o = itemSection.option(
    form.Value,
    "auth",
    _("Auth digest"),
    _("From the config line auth, for example SHA256. Leave empty for the default."),
  );
  o.rmempty = true;
  o.retain = true;
  o.placeholder = "SHA256";
  o.depends("source", "manual");

  o = itemSection.option(
    form.Value,
    "server_name",
    _("Certificate name"),
    _("Name expected in the server certificate."),
  );
  o.rmempty = true;
  o.retain = true;
  o.depends({ source: "manual", advanced: "1" });

  o = itemSection.option(
    form.Flag,
    "allow_compression",
    _("Allow compression"),
    _("Enable if the config has comp-lzo or compress. Otherwise the server may refuse the tunnel."),
  );
  o.default = "0";
  o.rmempty = true;
  o.retain = true;
  o.depends({ source: "manual", advanced: "1" });

  o = itemSection.option(
    form.Value,
    "mtu",
    _("MTU"),
    _("Packet size inside the tunnel. Leave empty for the default."),
  );
  o.rmempty = true;
  o.retain = true;
  o.datatype = "uinteger";
  o.placeholder = "1500";
  o.depends({ advanced: "1" });

  o = itemSection.option(
    form.Value,
    "ping_interval",
    _("Connection check interval"),
    _("How often OpenVPN checks the tunnel. Empty uses the value from the config. Example: 30s."),
  );
  o.rmempty = true;
  o.retain = true;
  o.placeholder = "30s";
  o.depends({ advanced: "1" });
  o.validate = function (_itemId, value) {
    return validOpenConnectDuration(value);
  };

  o = itemSection.option(
    form.Value,
    "ping_restart",
    _("Reply timeout"),
    _("How long to wait for a reply before OpenVPN drops the tunnel. Empty uses the value from the config. Example: 180s."),
  );
  o.rmempty = true;
  o.retain = true;
  o.placeholder = "180s";
  o.depends({ advanced: "1" });
  o.validate = function (_itemId, value) {
    return validOpenConnectDuration(value);
  };

  if (singBoxVersionAtLeast(1, 15)) {
    o = itemSection.option(
      form.Flag,
      "on_demand",
      _("On demand"),
      _("Disconnect the tunnel when it is idle and bring it back when traffic needs it."),
    );
    o.default = "0";
    o.rmempty = true;
    o.retain = true;
    o.depends({ advanced: "1" });
  }
}

function showOpenVpnSettingsModal(
  _section_id,
  itemValue,
  option,
  widget,
  itemNode,
  context = {},
) {
  return showChildItemSettingsModal(_section_id, itemValue, option, {
    typeName: "openvpn",
    valueOption: "name",
    keys: openVpnSettingsKeys(),
    defaults: defaultOpenVpnSettings,
    addOptions: addOpenVpnItemOptions,
    title: (name) => {
      const normalized = `${name || ""}`.trim();
      return normalized ? `${_("OpenVPN")}: ${normalized}` : _("OpenVPN");
    },
    afterSave: (_itemId, inputValue, settings, existing) => {
      const displayName = `${settings.name || inputValue || ""}`.trim();
      if (existing) {
        updateDynamicListItemLabel(itemNode, displayName);
        return;
      }
      if (context.adding) {
        addDynamicListItem(widget, displayName, displayName);
      } else {
        updateDynamicListItemLabel(itemNode, displayName);
      }
    },
  });
}

function validateOpenVpnItemsBeforeSave(section_id, values, option) {
  const store = childPendingSettingsStore(option, section_id);
  const names = new Set();
  for (const value of normalizeDynamicListItems(values)) {
    const itemId = `${value || ""}`;
    let settings = store[itemId] || null;
    if (!settings && isExistingChildItem(section_id, itemId, "openvpn")) {
      settings = {};
      openVpnSettingsKeys().forEach((key) => {
        settings[key] = uci.get(UCI_PACKAGE, itemId, key) || "";
      });
    }
    settings = settings || {};
    const name = `${settings.name || itemId || ""}`.trim();
    if (!name) {
      return _("Enter a display name");
    }
    if (names.has(name)) {
      return _("Use a different name for each OpenVPN client");
    }
    names.add(name);
    const source = `${settings.source || "config"}`;
    if (source === "manual") {
      if (!`${settings.server || ""}`.trim()) {
        return _("Enter the server address");
      }
      if (!`${settings.ca || ""}`.includes("-----BEGIN ")) {
        return _("Paste a PEM certificate");
      }
    } else if (!`${settings.config || ""}`.trim()) {
      return _("Paste an OpenVPN config or choose a file");
    }
  }
  return true;
}

function showUrlTestSettingsModal(
  _section_id,
  itemValue,
  option,
  widget,
  itemNode,
  context = {},
) {
  return showChildItemSettingsModal(_section_id, itemValue, option, {
    typeName: "urltest",
    valueOption: "name",
    keys: urlTestSettingsKeys(),
    defaults: defaultUrlTestSettings,
    addOptions: addUrlTestItemOptions,
    title: (name) => {
      const normalized = `${name || ""}`.trim();
      return !normalized || /^urltest-[a-z0-9]+-\d+$/.test(normalized)
        ? _("URLTest settings")
        : `${_("URLTest settings")}: ${normalized}`;
    },
    afterSave: (itemId, inputValue, settings, existing) => {
      const displayName = `${settings.name || inputValue || ""}`.trim();

      if (existing) {
        uci.unset(UCI_PACKAGE, itemId, "id");
        uci.unset(UCI_PACKAGE, itemId, "display_name");
        updateDynamicListItemLabel(itemNode, displayName);
        return;
      }

      if (context.adding) {
        addDynamicListItem(widget, displayName, displayName);
      } else {
        updateDynamicListItemLabel(itemNode, displayName);
      }
    },
  });
}

function showPriorityLevelSettingsModal(
  groupId,
  itemValue,
  option,
  widget,
  itemNode,
  context = {},
) {
  return showChildItemSettingsModal(groupId, itemValue, option, {
    typeName: "priority_level",
    ownerOption: "group",
    valueOption: "name",
    keys: priorityLevelSettingsKeys(),
    defaults: defaultPriorityLevelSettings(),
    addOptions: (itemSection) =>
      addPriorityLevelItemOptions(itemSection, {
        parentSectionId: () => context.parentSectionId || "",
      }),
    title: (name) => {
      const normalized = `${name || ""}`.trim();
      return normalized
        ? `${_("Priority level settings")}: ${normalized}`
        : _("Priority level settings");
    },
    afterSave: (itemId, inputValue, settings, existing) => {
      const displayName = `${settings.name || inputValue || ""}`.trim();

      if (existing) {
        updateDynamicListItemLabel(itemNode, displayName);
        return;
      }

      if (context.adding) {
        addDynamicListItem(widget, displayName, displayName);
      } else {
        updateDynamicListItemLabel(itemNode, displayName);
      }
    },
  });
}

function createPriorityGroupItem(section_id, groupId, settings) {
  const created = uci.add(UCI_PACKAGE, "priority_group", groupId) || groupId;

  uci.set(UCI_PACKAGE, created, "section", section_id);
  Object.entries(priorityGroupChildDefaults()).forEach(([key, value]) => {
    if (value !== undefined && value !== null && value !== "") {
      uci.set(UCI_PACKAGE, created, key, `${value}`);
    }
  });
  applyChildItemSettings(created, settings);

  return created;
}

function showPriorityGroupSettingsModal(
  section_id,
  itemValue,
  option,
  widget,
  itemNode,
  context = {},
) {
  const groupId = context.adding
    ? randomPriorityGroupId()
    : `${itemValue || ""}`.trim();

  if (!groupId) {
    return null;
  }

  return showChildItemSettingsModal(section_id, groupId, option, {
    typeName: "priority_group",
    valueOption: "name",
    keys: priorityGroupSettingsKeys(),
    defaults: defaultPriorityGroupSettings(),
    addOptions: addPriorityGroupItemOptions,
    title: (name) => {
      if (context.adding) {
        return _("Priority settings");
      }

      const normalized = `${name || ""}`.trim();
      return normalized
        ? `${_("Priority settings")}: ${normalized}`
        : _("Priority settings");
    },
    afterSave: (itemId, inputValue, settings, existing) => {
      const displayName = `${settings.name || inputValue || ""}`.trim();

      if (!existing) {
        const created = createPriorityGroupItem(section_id, groupId, settings);
        const store = childPendingSettingsStore(option, section_id);
        delete store[groupId];
        delete store[inputValue];
        delete store[displayName];
        addDynamicListItem(widget, created, displayName);
        return;
      }

      updateDynamicListItemLabel(itemNode, displayName);
    },
  });
}

function validateUrlTestItemsBeforeSave(section_id, values, option) {
  const store = childPendingSettingsStore(option, section_id);

  for (const value of normalizeDynamicListItems(values)) {
    const itemId = `${value || ""}`;
    let name = "";

    if (isExistingChildItem(section_id, itemId, "urltest")) {
      name =
        uci.get(UCI_PACKAGE, itemId, "name") ||
        uci.get(UCI_PACKAGE, itemId, "display_name") ||
        "";
    } else if (store[itemId]) {
      name = store[itemId].name || "";
    }

    if (!`${name || ""}`.trim()) {
      return _("Enter a display name");
    }
  }

  return true;
}

function validatePriorityGroupItemsBeforeSave(section_id, values) {
  for (const value of normalizeDynamicListItems(values)) {
    const groupId = `${value || ""}`.trim();

    if (!isExistingChildItem(section_id, groupId, "priority_group")) {
      return _("Open priority settings and enter a display name");
    }

    if (!`${uci.get(UCI_PACKAGE, groupId, "name") || ""}`.trim()) {
      return _("Enter a display name");
    }
  }

  return true;
}

function parseXdriveSettings(value) {
  const parsed = parseOutboundJsonObject(value);
  if (!parsed || parsed.service == null) {
    return null;
  }
  const secrets = Array.isArray(parsed.secrets)
    ? parsed.secrets.join("\n")
    : `${parsed.secrets || ""}`;
  return {
    name: `${parsed.name || ""}`,
    service: `${parsed.service || "yandex"}`,
    folder: `${parsed.folder || ""}`,
    uuid: `${parsed.uuid || ""}`,
    encryption: `${parsed.encryption || ""}`,
    login: `${parsed.login || ""}`,
    password: `${parsed.password || ""}`,
    client_id: `${parsed.client_id || ""}`,
    client_secret: `${parsed.client_secret || ""}`,
    refresh_token: `${parsed.refresh_token || ""}`,
    endpoint: `${parsed.endpoint || ""}`,
    region: `${parsed.region || ""}`,
    bucket: `${parsed.bucket || ""}`,
    access_key: `${parsed.access_key || ""}`,
    secret_key: `${parsed.secret_key || ""}`,
    template:
      typeof parsed.template === "string"
        ? parsed.template
        : parsed.template
          ? JSON.stringify(parsed.template, null, 2)
          : "",
    secrets,
    tune: `${parsed.tune || ""}` === "1" ? "1" : "0",
    poll_ms: `${parsed.poll_ms || ""}`,
    poll_max_ms: `${parsed.poll_max_ms || ""}`,
    flush_ms: `${parsed.flush_ms || ""}`,
    segment_kb: `${parsed.segment_kb || ""}`,
    concurrency: `${parsed.concurrency || ""}`,
    eager_ms: `${parsed.eager_ms || ""}`,
    hole_ms: `${parsed.hole_ms || ""}`,
    session_sec: `${parsed.session_sec || ""}`,
  };
}

function xdriveDisplayName(value) {
  const parsed = parseXdriveSettings(value);
  const name = parsed ? `${parsed.name || ""}`.trim() : "";
  return name || _("XDRIVE");
}

function xdriveSettingsValue(settings) {
  const service = `${settings.service || "yandex"}`.trim();
  const stored = {
    name: `${settings.name || ""}`.trim(),
    service,
    folder: `${settings.folder || ""}`.trim(),
    uuid: `${settings.uuid || ""}`.trim(),
    encryption: `${settings.encryption || ""}`.trim(),
  };
  if (service === "yandex" || service === "mail") {
    stored.login = `${settings.login || ""}`.trim();
    stored.password = `${settings.password || ""}`;
  } else if (service === "google") {
    stored.client_id = `${settings.client_id || ""}`.trim();
    stored.client_secret = `${settings.client_secret || ""}`.trim();
    stored.refresh_token = `${settings.refresh_token || ""}`.trim();
  } else if (service === "s3") {
    stored.endpoint = `${settings.endpoint || ""}`.trim();
    stored.region = `${settings.region || ""}`.trim();
    stored.bucket = `${settings.bucket || ""}`.trim();
    stored.access_key = `${settings.access_key || ""}`.trim();
    stored.secret_key = `${settings.secret_key || ""}`.trim();
  } else if (service === "template") {
    stored.template = `${settings.template || ""}`.trim();
    stored.secrets = `${settings.secrets || ""}`
      .split(/\r?\n/)
      .map((item) => item.trim())
      .filter(Boolean);
  }
  if (`${settings.tune || ""}` === "1") {
    stored.tune = "1";
    const keepTune = (key) => {
      const value = `${settings[key] ?? ""}`.trim();
      if (value !== "") {
        stored[key] = value;
      }
    };
    keepTune("poll_ms");
    keepTune("poll_max_ms");
    keepTune("flush_ms");
    keepTune("segment_kb");
    keepTune("concurrency");
    keepTune("eager_ms");
    keepTune("hole_ms");
    keepTune("session_sec");
  }
  return JSON.stringify(stored);
}

function validateXdriveSettings(settings, usedNames) {
  const name = `${settings.name || ""}`.trim();
  if (!name) {
    return _("Enter a display name");
  }
  if ((usedNames || []).includes(name)) {
    return _("This name is already used");
  }
  const uuid = `${settings.uuid || ""}`.trim();
  if (
    !/^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/.test(
      uuid,
    )
  ) {
    return _("Enter a valid UUID");
  }
  const encryption = `${settings.encryption || ""}`.trim();
  if (!encryption || encryption.toLowerCase() === "none") {
    return _("Enter the VLESS encryption string");
  }
  if (!`${settings.folder || ""}`.trim()) {
    return _("Enter a folder");
  }
  const service = `${settings.service || "yandex"}`.trim();
  if (service === "yandex") {
    if (!`${settings.login || ""}`.trim() || !`${settings.password || ""}`) {
      return _("Enter the Yandex Disk login and app password");
    }
  } else if (service === "mail") {
    if (!`${settings.login || ""}`.trim() || !`${settings.password || ""}`) {
      return _("Enter the Mail Cloud login and app password");
    }
  } else if (service === "google") {
    if (
      !`${settings.client_id || ""}`.trim() ||
      !`${settings.client_secret || ""}`.trim() ||
      !`${settings.refresh_token || ""}`.trim()
    ) {
      return _("Enter the three Google Drive keys");
    }
  } else if (service === "s3") {
    if (
      !`${settings.endpoint || ""}`.trim() ||
      !`${settings.bucket || ""}`.trim() ||
      !`${settings.access_key || ""}`.trim() ||
      !`${settings.secret_key || ""}`.trim()
    ) {
      return _("Enter the S3 endpoint, bucket and keys");
    }
  } else if (service === "template") {
    let template = null;
    try {
      template = JSON.parse(`${settings.template || ""}`);
    } catch (_error) {
      template = null;
    }
    const url = (item) =>
      item && typeof item === "object" ? `${item.url || ""}`.trim() : "";
    if (
      !template ||
      typeof template !== "object" ||
      !url(template.put) ||
      !url(template.get) ||
      !url(template.list) ||
      !url(template.delete) ||
      !`${template.list.namesRegex || ""}`.trim()
    ) {
      return _("Template must include put, get, list and delete");
    }
  } else {
    return _("Choose a storage");
  }
  if (`${settings.tune || ""}` === "1") {
    const pollText = `${settings.poll_ms ?? ""}`.trim();
    const pollMaxText = `${settings.poll_max_ms ?? ""}`.trim();
    const poll = xdriveWholeNumber(pollText || "50", 50, 60000);
    const pollMax = xdriveWholeNumber(pollMaxText || "500", 50, 60000);
    const flush = xdriveWholeNumber(settings.flush_ms || "20", 1, 60000);
    const segment = xdriveWholeNumber(settings.segment_kb || "512", 16, 16384);
    const requests = xdriveWholeNumber(settings.concurrency || "8", 1, 64);
    const eager = xdriveWholeNumber(settings.eager_ms || "2000", 100, 600000);
    const hole = xdriveWholeNumber(settings.hole_ms || "30000", 1000, 600000);
    const session = xdriveWholeNumber(settings.session_sec || "300", 30, 86400);
    if (
      poll == null ||
      pollMax == null ||
      flush == null ||
      segment == null ||
      requests == null ||
      eager == null ||
      hole == null ||
      session == null
    ) {
      return _("Enter the request timing as whole numbers");
    }
    if (pollText !== "" && pollMaxText !== "" && pollMax < poll) {
      return _("The longest poll must not be shorter than the shortest");
    }
  }
  return true;
}

function xdriveWholeNumber(value, min, max) {
  const text = `${value ?? ""}`.trim();
  if (!/^[0-9]+$/.test(text)) {
    return null;
  }
  const number = Number(text);
  if (number < min || number > max) {
    return null;
  }
  return number;
}

function xdriveWebdavTemplate(origin) {
  const base = `${origin}/{folder}/{name}`;

  return {
    flatten: true,
    auth: {
      type: "basic",
      username: "{secret0}",
      password: "{secret1}",
    },
    put: { method: "PUT", url: base },
    get: { method: "GET", url: base },
    delete: { method: "DELETE", url: base },
    list: {
      method: "PROPFIND",
      url: `${origin}/{folder}/`,
      headers: { Depth: "1" },
      namesRegex: "<d:href>[^<]*/([^/<]+)</d:href>",
    },
    retry: { status: [429, 500, 502, 503] },
  };
}

function xdriveOptionValue(option) {
  try {
    return option.formvalue("settings");
  } catch (_error) {
    return "";
  }
}

function copyXdriveText(text, button) {
  const mark = () => {
    const previous = button.textContent;

    button.textContent = _("Copied");
    window.setTimeout(() => {
      button.textContent = previous;
    }, 1200);
  };
  const fallback = () => {
    const area = document.createElement("textarea");

    area.value = text;
    area.setAttribute("readonly", "readonly");
    area.style.position = "fixed";
    area.style.top = "0";
    area.style.left = "0";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.focus();
    area.select();
    area.setSelectionRange(0, area.value.length);

    let copied = false;

    try {
      copied = document.execCommand("copy");
    } catch (_error) {
      copied = false;
    }

    document.body.removeChild(area);
    if (copied) {
      mark();
      return;
    }
    if (ui && typeof ui.addNotification === "function") {
      ui.addNotification(null, E("p", {}, _("Could not copy the template")), "warning");
    }
  };

  if (window.isSecureContext && navigator.clipboard && navigator.clipboard.writeText) {
    navigator.clipboard.writeText(text).then(mark, fallback);
    return;
  }

  fallback();
}

function xdriveServerTemplate(settings) {
  const service = `${settings.service || "yandex"}`.trim();
  const folder = `${settings.folder || ""}`.trim();

  if (service === "yandex" || service === "mail") {
    const origin =
      service === "mail" ? "https://webdav.cloud.mail.ru" : "https://webdav.yandex.ru";

    return JSON.stringify(xdriveWebdavTemplate(origin), null, 2);
  }

  if (service === "google") {
    const clientId = `${settings.client_id || ""}`.trim();
    const clientSecret = `${settings.client_secret || ""}`.trim();
    const refreshToken = `${settings.refresh_token || ""}`.trim();

    if (!folder || !clientId || !clientSecret || !refreshToken) {
      return null;
    }

    return JSON.stringify(
      {
        service: "google-drive",
        remoteFolder: folder,
        secrets: [clientId, clientSecret, refreshToken],
      },
      null,
      2,
    );
  }

  if (service === "s3") {
    let endpoint = `${settings.endpoint || ""}`.trim();
    const bucket = `${settings.bucket || ""}`.trim();
    const accessKey = `${settings.access_key || ""}`.trim();
    const secretKey = `${settings.secret_key || ""}`.trim();
    const region = `${settings.region || ""}`.trim() || "us-east-1";

    if (endpoint && !/^[a-z][a-z0-9+.-]*:\/\//i.test(endpoint)) {
      endpoint = `https://${endpoint}`;
    }
    if (!folder || !endpoint || !bucket || !accessKey || !secretKey) {
      return null;
    }

    return JSON.stringify(
      {
        service: "s3",
        remoteFolder: folder,
        secrets: [accessKey, secretKey],
        s3: { endpoint, region, bucket },
      },
      null,
      2,
    );
  }

  if (service === "template") {
    const raw = `${settings.template || ""}`.trim();

    if (!raw) {
      return null;
    }
    try {
      return JSON.stringify(JSON.parse(raw), null, 2);
    } catch (_error) {
      return raw;
    }
  }

  return null;
}

function showXdriveSettingsModal(
  _section_id,
  itemValue,
  _option,
  widget,
  itemNode,
  context = {},
) {
  const current = parseXdriveSettings(itemValue) || {
    service: "yandex",
  };
  const data = { settings: current };
  const map = new form.JSONMap(data);
  const itemSection = map.section(form.NamedSection, "settings");
  itemSection.anonymous = true;
  itemSection.addremove = false;

  const usedNames = () =>
    widget && widget.node
      ? Array.from(widget.node.querySelectorAll(".item"))
          .filter((item) => item !== itemNode)
          .map((item) => xdriveDisplayName(dynamicListItemCurrentValue(item, "")))
          .filter((name) => name && name !== _("XDRIVE"))
      : [];

  const name = itemSection.option(form.Value, "name", _("Display name"));
  name.rmempty = false;
  name.modalonly = true;
  name.validate = function (_id, value) {
    return `${value || ""}`.trim() ? true : _("Enter a display name");
  };

  const service = itemSection.option(form.ListValue, "service", _("Storage"));
  service.value("yandex", _("Yandex Disk"));
  service.value("mail", _("Mail Cloud"));
  service.value("google", _("Google Drive"));
  service.value("s3", _("S3"));
  service.value("template", _("Custom template"));
  service.default = "yandex";
  service.rmempty = false;
  service.modalonly = true;

  const yandexNote = itemSection.option(form.DummyValue, "_yandex_note");
  yandexNote.depends("service", "yandex");
  yandexNote.modalonly = true;
  yandexNote.optional = true;
  yandexNote.rmempty = true;
  yandexNote.title = "";
  yandexNote.cfgvalue = function () {
    return _(
      "Yandex Disk connects only through WebDAV. A Yandex 360 plan and an app password are required, not the account password.",
    );
  };
  yandexNote.validate = function () {
    return true;
  };
  yandexNote.write = function () {};
  yandexNote.remove = function () {};

  const mailNote = itemSection.option(form.DummyValue, "_mail_note");
  mailNote.depends("service", "mail");
  mailNote.modalonly = true;
  mailNote.optional = true;
  mailNote.rmempty = true;
  mailNote.title = "";
  mailNote.cfgvalue = function () {
    return _(
      "Mail Cloud connects through WebDAV. Enter the full mailbox address and an external app password, not the mailbox password.",
    );
  };
  mailNote.validate = function () {
    return true;
  };
  mailNote.write = function () {};
  mailNote.remove = function () {};

  const folder = itemSection.option(
    form.Value,
    "folder",
    _("Folder"),
    _("The same folder must be set on the server"),
  );
  folder.rmempty = false;
  folder.modalonly = true;

  const uuid = itemSection.option(form.Value, "uuid", _("UUID"));
  uuid.rmempty = false;
  uuid.modalonly = true;

  const encryption = itemSection.option(
    form.Value,
    "encryption",
    _("VLESS encryption"),
    _("The encryption string from the server. none does not work."),
  );
  encryption.rmempty = false;
  encryption.modalonly = true;

  const login = itemSection.option(form.Value, "login", _("Login"));
  login.depends("service", "yandex");
  login.depends("service", "mail");
  login.modalonly = true;

  const password = itemSection.option(form.Value, "password", _("App password"));
  password.depends("service", "yandex");
  password.depends("service", "mail");
  password.password = true;
  password.modalonly = true;

  const clientId = itemSection.option(form.Value, "client_id", _("Client ID"));
  clientId.depends("service", "google");
  clientId.modalonly = true;
  const clientSecret = itemSection.option(
    form.Value,
    "client_secret",
    _("Client secret"),
  );
  clientSecret.depends("service", "google");
  clientSecret.password = true;
  clientSecret.modalonly = true;
  const refreshToken = itemSection.option(
    form.Value,
    "refresh_token",
    _("Refresh token"),
  );
  refreshToken.depends("service", "google");
  refreshToken.password = true;
  refreshToken.modalonly = true;

  const endpoint = itemSection.option(form.Value, "endpoint", _("Endpoint"));
  endpoint.depends("service", "s3");
  endpoint.placeholder = "https://s3.example.com";
  endpoint.modalonly = true;
  const region = itemSection.option(form.Value, "region", _("Region"));
  region.depends("service", "s3");
  region.placeholder = "us-east-1";
  region.modalonly = true;
  const bucket = itemSection.option(form.Value, "bucket", _("Bucket"));
  bucket.depends("service", "s3");
  bucket.modalonly = true;
  const accessKey = itemSection.option(form.Value, "access_key", _("Access key"));
  accessKey.depends("service", "s3");
  accessKey.modalonly = true;
  const secretKey = itemSection.option(form.Value, "secret_key", _("Secret key"));
  secretKey.depends("service", "s3");
  secretKey.password = true;
  secretKey.modalonly = true;

  const template = itemSection.option(
    form.TextValue,
    "template",
    _("Template"),
    _("JSON with put, get, list and delete"),
  );
  template.depends("service", "template");
  template.rows = 10;
  template.wrap = "soft";
  template.modalonly = true;
  configureTextareaOption(template);
  const secrets = itemSection.option(
    form.TextValue,
    "secrets",
    _("Secrets"),
    _("One secret per line. The template reads them as {secret0}, {secret1}."),
  );
  secrets.depends("service", "template");
  secrets.rows = 4;
  secrets.wrap = "soft";
  secrets.modalonly = true;
  configureTextareaOption(secrets);

  const tune = itemSection.option(
    form.Flag,
    "tune",
    _("Extra request settings"),
    _(
      "Written only while this box is checked. An empty field stays empty, and Xray keeps its own number. For Yandex Disk, Mail Cloud, S3 and a custom template that is poll 50–500 ms, send after 20 ms and 8 requests. For Google Drive it is poll 50–200 ms, send after 10 ms and 64 requests. The other numbers are a 512 KB piece, an active window of 2000 ms, a missing-piece wait of 30000 ms and a session of 300 s. A filled field replaces only that number. Set the same numbers in the server XDRIVE settings.",
    ),
  );
  tune.modalonly = true;
  tune.default = "0";
  tune.rmempty = true;

  const tuneRange = (option, min, max) => {
    option.depends("tune", "1");
    option.modalonly = true;
    option.rmempty = true;
    option.validate = function (_id, value) {
      if (`${xdriveOptionValue(tune) || ""}` !== "1") {
        return true;
      }
      if (`${value ?? ""}`.trim() === "") {
        return true;
      }
      return xdriveWholeNumber(value, min, max) == null
        ? _("Enter a whole number from %d to %d").format(min, max)
        : true;
    };
  };

  const poll = itemSection.option(
    form.Value,
    "poll_ms",
    _("Poll from, ms"),
    _("How often the folder is checked, shortest pause"),
  );
  poll.placeholder = "50";
  tuneRange(poll, 50, 60000);

  const pollMax = itemSection.option(
    form.Value,
    "poll_max_ms",
    _("Poll up to, ms"),
    _("How often the folder is checked, longest pause"),
  );
  pollMax.placeholder = "500";
  tuneRange(pollMax, 50, 60000);
  const pollMaxValidate = pollMax.validate;
  pollMax.validate = function (id, value) {
    const range = pollMaxValidate.call(this, id, value);
    if (range !== true) {
      return range;
    }
    if (`${xdriveOptionValue(tune) || ""}` !== "1") {
      return true;
    }
    const startText = `${xdriveOptionValue(poll) ?? ""}`.trim();
    const endText = `${value ?? ""}`.trim();
    if (startText === "" || endText === "") {
      return true;
    }
    const start = xdriveWholeNumber(startText, 50, 60000);
    const end = xdriveWholeNumber(endText, 50, 60000);
    if (start != null && end != null && end < start) {
      return _("The longest poll must not be shorter than the shortest");
    }
    return true;
  };

  const flush = itemSection.option(
    form.Value,
    "flush_ms",
    _("Send after, ms"),
    _("Send the collected data after this many milliseconds"),
  );
  flush.placeholder = "20";
  tuneRange(flush, 1, 60000);

  const segment = itemSection.option(
    form.Value,
    "segment_kb",
    _("Piece size, KB"),
    _("Size of one file written to the cloud"),
  );
  segment.placeholder = "512";
  tuneRange(segment, 16, 16384);

  const requests = itemSection.option(
    form.Value,
    "concurrency",
    _("Requests at once"),
    _("How many cloud requests may run at the same time"),
  );
  requests.placeholder = "8";
  tuneRange(requests, 1, 64);

  const applyXdriveTuneHints = (serviceName) => {
    const google =
      `${serviceName ?? xdriveOptionValue(service) ?? current.service ?? ""}` ===
      "google";
    const hints = google
      ? { flush: "10", pollMax: "200", requests: "64" }
      : { flush: "20", pollMax: "500", requests: "8" };
    const paint = (option, text) => {
      option.placeholder = text;
      if (!option.map || !option.map.root || typeof option.getUIElement !== "function") {
        return;
      }
      let widget = null;
      try {
        widget = option.getUIElement("settings");
      } catch (_error) {
        return;
      }
      const node = widget && widget.node ? widget.node : widget;
      if (!node) {
        return;
      }
      const input =
        typeof node.querySelector === "function" ? node.querySelector("input") : null;
      const target = input || node;
      if (target) {
        target.placeholder = text;
      }
    };
    paint(flush, hints.flush);
    paint(pollMax, hints.pollMax);
    paint(requests, hints.requests);
  };
  applyXdriveTuneHints(current.service);
  service.onchange = function (_event, _sectionId, value) {
    applyXdriveTuneHints(value);
  };

  const eager = itemSection.option(
    form.Value,
    "eager_ms",
    _("Active window, ms"),
    _("After traffic, keep the shortest poll for this long"),
  );
  eager.placeholder = "2000";
  tuneRange(eager, 100, 600000);

  const hole = itemSection.option(
    form.Value,
    "hole_ms",
    _("Missing piece wait, ms"),
    _("How long to wait if one file in the series is missing"),
  );
  hole.placeholder = "30000";
  tuneRange(hole, 1000, 600000);

  const session = itemSection.option(
    form.Value,
    "session_sec",
    _("Session, s"),
    _("Delete a quiet session's files after this many seconds"),
  );
  session.placeholder = "300";
  tuneRange(session, 30, 86400);

  const copyTemplate = itemSection.option(form.DummyValue, "_xdrive_copy", _("Server template"));
  copyTemplate.modalonly = true;
  copyTemplate.optional = true;
  copyTemplate.rmempty = true;
  copyTemplate.depends("service", "yandex");
  copyTemplate.depends("service", "mail");
  copyTemplate.cfgvalue = function () {
    return "";
  };
  copyTemplate.validate = function () {
    return true;
  };
  copyTemplate.write = function () {};
  copyTemplate.remove = function () {};
  copyTemplate.renderWidget = function () {
    const button = E(
      "button",
      {
        class: "btn cbi-button cbi-button-action",
        type: "button",
        click: (event) => {
          event.preventDefault();
          const json = xdriveServerTemplate({
            service: xdriveOptionValue(service),
            folder: xdriveOptionValue(folder),
            client_id: xdriveOptionValue(clientId),
            client_secret: xdriveOptionValue(clientSecret),
            refresh_token: xdriveOptionValue(refreshToken),
            endpoint: xdriveOptionValue(endpoint),
            region: xdriveOptionValue(region),
            bucket: xdriveOptionValue(bucket),
            access_key: xdriveOptionValue(accessKey),
            secret_key: xdriveOptionValue(secretKey),
            template: xdriveOptionValue(template),
          });

          if (!json) {
            if (ui && typeof ui.addNotification === "function") {
              ui.addNotification(
                null,
                E("p", {}, _("Fill in the storage fields first")),
                "warning",
              );
            }
            return;
          }
          copyXdriveText(json, button);
        },
      },
      _("Copy for the server"),
    );

    return E("div", {}, [
      button,
      E(
        "div",
        { class: "cbi-value-description" },
        _(
          "Copies the JSON for the selected storage. For Yandex Disk and Mail Cloud, paste it into the server template field. Folder and secrets are entered separately.",
        ),
      ),
    ]);
  };

  map.forkopMergeSave = function (settings) {
    const validation = validateXdriveSettings(settings, usedNames());
    if (validation !== true) {
      throw new Error(validation);
    }
    return settings;
  };

  return renderStackedJsonSettingsModal(_("XDRIVE settings"), map, (settings) => {
    const value = xdriveSettingsValue(settings);
    if (context.adding) {
      addDynamicListItem(widget, value, xdriveDisplayName(value));
      return;
    }
    setDynamicListItemValue(itemNode, value);
    updateDynamicListItemLabel(itemNode, xdriveDisplayName(value));
    if (widget && widget.node) {
      widget.dispatchCbiDynlistChange(widget.node, value);
    }
  });
}

function validateXdriveItemsBeforeSave(_section_id, values) {
  const items = Array.isArray(values) ? values : values ? [values] : [];
  const names = [];
  for (const value of items) {
    const settings = parseXdriveSettings(value);
    if (!settings) {
      return _("XDRIVE settings are invalid");
    }
    const validation = validateXdriveSettings(settings, names);
    if (validation !== true) {
      return validation;
    }
    names.push(`${settings.name || ""}`.trim());
  }
  return true;
}

function outboundJsonHint(sectionId) {
  return settings.isXrayRoutingEngine(effectiveSectionEngine(null, sectionId))
    ? _("Enter a complete Xray outbound object")
    : _("Enter a complete sing-box outbound object");
}

function showOutboundJsonSettingsModal(
  _section_id,
  itemValue,
  _option,
  widget,
  itemNode,
  context = {},
) {
  const data = {
    settings: {
      outbound_json: `${itemValue || ""}`,
    },
  };
  const map = new form.JSONMap(data);
  const itemSection = map.section(form.NamedSection, "settings");
  itemSection.anonymous = true;
  itemSection.addremove = false;

  const jsonOption = itemSection.option(
    form.TextValue,
    "outbound_json",
    _("JSON outbound"),
    outboundJsonHint(_section_id),
  );
  jsonOption.rows = 12;
  jsonOption.wrap = "soft";
  jsonOption.textarea = true;
  jsonOption.modalonly = true;
  jsonOption.rmempty = false;
  jsonOption.validate = function (_itemId, value) {
    const usedTags =
      widget && widget.node
        ? Array.from(widget.node.querySelectorAll(".item"))
            .filter((item) => item !== itemNode)
            .map((item) =>
              outboundJsonDisplayTag(dynamicListItemCurrentValue(item, "")),
            )
            .filter(Boolean)
        : [];
    const validation = main.validateOutboundJson(`${value || ""}`, usedTags);
    return validation.valid ? true : validation.message;
  };
  configureTextareaOption(jsonOption);

  return renderStackedJsonSettingsModal(
    _("JSON outbound settings"),
    map,
    (settings) => {
      const value = `${settings.outbound_json || ""}`.trim();
      if (context.adding) {
        addDynamicListItem(widget, value);
        return;
      }

      setDynamicListItemValue(itemNode, value);
      updateDynamicListItemLabel(itemNode, outboundJsonDisplayTag(value));
      if (widget && widget.node) {
        widget.dispatchCbiDynlistChange(widget.node, value);
      }
    },
  );
}

function validateOutboundJsonItemsBeforeSave(_section_id, values) {
  const items = Array.isArray(values) ? values : values ? [values] : [];
  const tags = [];

  for (const value of items) {
    const validation = main.validateOutboundJson(`${value || ""}`, tags);
    if (!validation.valid) {
      const tag = outboundJsonDisplayTag(value);
      return tag ? `${tag}: ${validation.message}` : validation.message;
    }

    const tag = outboundJsonDisplayTag(value);
    tags.push(tag);
  }

  return true;
}

function showRuleSetSettingsModal(section_id, itemValue, option, widget) {
  const data = {
    settings: {
      include_subnets: ruleSetIncludesSubnets(section_id, itemValue)
        ? "1"
        : "0",
    },
  };
  const map = new form.JSONMap(data);
  const section = map.section(form.NamedSection, "settings");
  section.anonymous = true;
  section.addremove = false;

  const includeSubnets = section.option(
    form.Flag,
    "include_subnets",
    _("Include IP addresses and subnets"),
    _("Subnets from the list will be extracted and added to nftables"),
  );
  includeSubnets.default = "0";
  includeSubnets.rmempty = false;

  return renderStackedJsonSettingsModal(
    _("Rule set settings"),
    map,
    (settings) => {
      const value = settings.include_subnets === "1";
      const refs = uniqueDynamicListItems(
        widget && typeof widget.getValue === "function"
          ? widget.getValue()
          : getCustomRulesetReferences(section_id),
      );
      const subnets = new Set(
        getConfigListValues(section_id, "rule_set_with_subnets").filter((ref) =>
          refs.includes(ref),
        ),
      );

      if (value) {
        subnets.add(itemValue);
      } else {
        subnets.delete(itemValue);
      }

      writeListOption(
        section_id,
        "rule_set",
        refs.filter((ref) => !subnets.has(ref)),
      );
      writeListOption(section_id, "rule_set_with_subnets", [...subnets]);
      if (option && typeof option.getUIElement === "function") {
        option.getUIElement(section_id).setValue(refs);
      }
    },
  );
}

function ensureActionProvidersAvailabilityLoaded() {
  if (actionProvidersAvailabilityState.loaded) {
    return Promise.resolve(actionProvidersAvailabilityState);
  }

  if (actionProvidersAvailabilityPromise) {
    return actionProvidersAvailabilityPromise;
  }

  if (actionProvidersAvailabilityLoader) {
    actionProvidersAvailabilityPromise = actionProvidersAvailabilityLoader()
      .then((capabilities) => {
        updateActionProvidersAvailabilityState({
          zapretInstalled: Boolean(capabilities?.zapretInstalled),
          zapret2Installed: Boolean(capabilities?.zapret2Installed),
          byedpiInstalled: Boolean(capabilities?.byedpiInstalled),
          singBoxOpenConnect: Boolean(capabilities?.singBoxOpenConnect),
          singBoxVersion: capabilities?.singBoxVersion,
        });
        return actionProvidersAvailabilityState;
      })
      .catch(() => {
        actionProvidersAvailabilityLoader = null;
        actionProvidersAvailabilityPromise = null;
        return ensureActionProvidersAvailabilityLoaded();
      })
      .finally(() => {
        actionProvidersAvailabilityPromise = null;
      });

    return actionProvidersAvailabilityPromise;
  }

  actionProvidersAvailabilityPromise = Promise.allSettled([
    main.ForkopShellMethods.checkZapretRuntime(),
    main.ForkopShellMethods.checkZapret2Runtime(),
    main.ForkopShellMethods.checkByedpiRuntime(),
  ])
    .then(([zapretResult, zapret2Result, byedpiResult]) => {
      const zapret =
        zapretResult && zapretResult.status === "fulfilled"
          ? zapretResult.value
          : null;
      const zapret2 =
        zapret2Result && zapret2Result.status === "fulfilled"
          ? zapret2Result.value
          : null;
      const byedpi =
        byedpiResult && byedpiResult.status === "fulfilled"
          ? byedpiResult.value
          : null;

      actionProvidersAvailabilityState.loaded = true;
      actionProvidersAvailabilityState.zapretInstalled = Boolean(
        zapret && zapret.success && zapret.data && zapret.data.zapret_installed,
      );
      actionProvidersAvailabilityState.zapret2Installed = Boolean(
        zapret2 &&
          zapret2.success &&
          zapret2.data &&
          zapret2.data.zapret2_installed,
      );
      actionProvidersAvailabilityState.byedpiInstalled = Boolean(
        byedpi && byedpi.success && byedpi.data && byedpi.data.byedpi_installed,
      );
      return actionProvidersAvailabilityState;
    })
    .catch(() => {
      actionProvidersAvailabilityState.loaded = true;
      actionProvidersAvailabilityState.zapretInstalled = false;
      actionProvidersAvailabilityState.zapret2Installed = false;
      actionProvidersAvailabilityState.byedpiInstalled = false;
      return actionProvidersAvailabilityState;
    })
    .finally(() => {
      actionProvidersAvailabilityPromise = null;
    });

  return actionProvidersAvailabilityPromise;
}

function isZapretInstalledForUi() {
  return actionProvidersAvailabilityState.zapretInstalled;
}

function isZapret2InstalledForUi() {
  return actionProvidersAvailabilityState.zapret2Installed;
}

function isByedpiInstalledForUi() {
  return actionProvidersAvailabilityState.byedpiInstalled;
}

function getRuleConfiguredAction(section_id) {
  const action = uci.get(UCI_PACKAGE, section_id, "action");
  return action ? `${action}` : null;
}

function getRuleResolvedAction(section_id) {
  return getRuleConfiguredAction(section_id) || "connection";
}

function getActionOptionLabel(action) {
  switch (`${action}`) {
    case "block":
      return "Block";
    case "bypass":
      return "Bypass";
    case "connection":
      return "Connection";
    case "dns":
      return "DNS";
    case "vpn":
      return "VPN";
    case "zapret":
      return "Zapret";
    case "zapret2":
      return "Zapret2";
    case "byedpi":
      return "ByeDPI";
    case "home_access":
      return "3x-ui";
    case "outbound":
      return _("JSON outbound");
    case "proxy":
    default:
      return "Proxy";
  }
}

function getRuleActionDisplayValue(section_id) {
  const action = getRuleResolvedAction(section_id);

  if (action === "home_access") {
    return uci.get(UCI_PACKAGE, section_id, "home_access_method") === "vless"
      ? "VLESS"
      : "3x-ui";
  }

  if (action === "zapret") {
    return "Zapret";
  }

  if (action === "zapret2") {
    return "Zapret2";
  }

  if (action === "byedpi") {
    return "ByeDPI";
  }

  return getActionOptionLabel(action);
}

function getRuleActionDisplayMarkup(section_id) {
  return getRuleActionDisplayValue(section_id);
}

function populateActionOptionValues(option) {
  delete option.keylist;
  delete option.vallist;

  option.value("connection", getActionOptionLabel("connection"));
  option.value("bypass", "Bypass");
  option.value("block", "Block");
  option.value("dns", "DNS");
  if (isZapretInstalledForUi()) {
    option.value("zapret", getActionOptionLabel("zapret"));
  }
  if (isZapret2InstalledForUi()) {
    option.value("zapret2", getActionOptionLabel("zapret2"));
  }
  if (isByedpiInstalledForUi()) {
    option.value("byedpi", getActionOptionLabel("byedpi"));
  }
}

function homeAccessSectionIds(sectionRef) {
  const configName = sectionRef.uciconfig || sectionRef.map.config;
  const sections = sectionRef.map.data.sections(configName, "section") || [];
  const ids = [];

  for (let i = 0; i < sections.length; i += 1) {
    const id = sections[i] && sections[i][".name"];
    if (id && uci.get(UCI_PACKAGE, id, "action") === "home_access") {
      ids.push(id);
    }
  }

  return ids;
}

function excludeHomeAccessSections(sectionRef) {
  const original = sectionRef.cfgsections;

  sectionRef.cfgsections = function () {
    const ids = original.apply(this, arguments) || [];
    return ids.filter(
      (id) => uci.get(UCI_PACKAGE, id, "action") !== "home_access",
    );
  };
}

function wrapHomeLinkControl(node) {
  const field =
    node && node.querySelector
      ? node.querySelector("textarea, input") || node
      : node;
  if (field && field.style) {
    field.setAttribute("wrap", "soft");
    field.style.whiteSpace = "pre-wrap";
    field.style.overflowWrap = "anywhere";
    field.style.wordBreak = "break-all";
    field.style.width = "100%";
    field.style.maxWidth = "100%";
    field.style.boxSizing = "border-box";
    field.style.overflowX = "hidden";
  }
  if (node && node.style && node !== field) {
    node.style.maxWidth = "100%";
    node.style.minWidth = "0";
  }
  return node;
}

function copyPhoneLink(text) {
  const mark = () => {
    if (ui && typeof ui.addNotification === "function") {
      ui.addNotification(null, E("p", {}, _("Copied")), "info");
    }
  };
  const fallback = () => {
    const area = document.createElement("textarea");

    area.value = text;
    area.setAttribute("readonly", "readonly");
    area.style.position = "fixed";
    area.style.top = "0";
    area.style.left = "0";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.focus();
    area.select();

    try {
      if (document.execCommand("copy")) {
        mark();
      }
    } catch (_error) {
      /* the link stays in the field */
    }

    document.body.removeChild(area);
  };

  if (window.isSecureContext && navigator.clipboard && navigator.clipboard.writeText) {
    navigator.clipboard.writeText(text).then(mark, fallback);
    return;
  }

  fallback();
}

function paintPhoneLinkCursor(field) {
  if (!field || !field.style) {
    return;
  }
  field.style.cursor = field.readOnly ? "pointer" : "";
  if (field.readOnly) {
    field.title = _("Click to copy");
    return;
  }
  field.removeAttribute("title");
}

function createHomeAccessSectionContent(section) {
  let o;

  section.tab("settings", _("Settings"));

  o = section.taboption("settings", form.Flag, "enabled", _("Enable"));
  o.default = "1";
  o.rmempty = false;
  o.editable = true;
  o.width = "6rem";
  const enabledWrite = o.write;
  o.write = function (section_id, value) {
    uci.set(UCI_PACKAGE, section_id, "action", "home_access");
    return enabledWrite.apply(this, arguments);
  };

  o = section.taboption(
    "settings",
    form.DummyValue,
    "_action_display",
    _("Action"),
  );
  o.modalonly = false;
  o.rawhtml = true;
  o.cfgvalue = function (section_id) {
    return getRuleActionDisplayMarkup(section_id);
  };
  o.textvalue = function (section_id) {
    return getRuleActionDisplayValue(section_id);
  };
  o.width = "7rem";

  o = section.taboption(
    "settings",
    form.Value,
    "label",
    _("Section name"),
    _("Visible name of this section"),
  );
  o.rmempty = false;
  o.modalonly = true;
  o.load = function (section_id) {
    return uci.get(UCI_PACKAGE, section_id, "label") || section_id;
  };

  o = section.taboption(
    "settings",
    form.ListValue,
    "home_access_method",
    _("Where the links come from"),
    _("3x-ui configures the panel. VLESS is for links you already have, from a panel you set up yourself or with a script."),
  );
  o.value("3xui", "3x-ui");
  o.value("vless", "VLESS");
  o.default = "3xui";
  o.rmempty = false;
  o.modalonly = true;
  o.cfgvalue = function (section_id) {
    return uci.get(UCI_PACKAGE, section_id, "home_access_method") || "3xui";
  };
  o.write = function (section_id, value) {
    uci.set(UCI_PACKAGE, section_id, "action", "home_access");
    uci.set(UCI_PACKAGE, section_id, "home_access_method", value || "3xui");
  };
  o.onchange = function (_event, section_id, value) {
    const phone = (this.section.children || []).find(
      (child) => child && child.option === "home_access_phone",
    );
    if (!phone) {
      return;
    }
    let method = `${value || ""}`.trim();
    if (!method) {
      const live = liveWidgetValue("home_access_method", section_id);
      method = live != null ? `${live}`.trim() : "";
    }
    const ownLinks = method === "vless";
    phone.readonly = !ownLinks;
    const node = document.getElementById(phone.cbid(section_id));
    const field = node && node.querySelector
      ? node.querySelector("textarea, input") || node
      : node;
    if (field) {
      field.readOnly = !ownLinks;
      paintPhoneLinkCursor(field);
    }
  };

  o = section.taboption(
    "settings",
    form.Value,
    "home_access_panel",
    _("Panel address"),
    _("The same address as in the browser, including the secret path."),
  );
  o.modalonly = true;
  o.placeholder = "https://203.0.113.10:2053/secret";
  o.rmempty = true;
  o.depends("home_access_method", "3xui");

  o = section.taboption(
    "settings",
    form.Value,
    "home_access_user",
    _("Panel username"),
  );
  o.modalonly = true;
  o.rmempty = true;
  o.depends("home_access_method", "3xui");

  o = section.taboption(
    "settings",
    form.Value,
    "home_access_pass",
    _("Panel password"),
  );
  o.modalonly = true;
  o.password = true;
  o.rmempty = true;
  o.depends("home_access_method", "3xui");

  o = section.taboption(
    "settings",
    form.Value,
    "home_access_otp",
    _("Authenticator code"),
    _("Only if the panel asks for a second factor."),
  );
  o.modalonly = true;
  o.rmempty = true;
  o.depends("home_access_method", "3xui");

  o = section.taboption(
    "settings",
    form.Value,
    "home_access_reality",
    _("Reality domain"),
    _("The target site. Its certificate supplies the SNI list."),
  );
  o.modalonly = true;
  o.placeholder = "example.com";
  o.rmempty = true;
  o.depends("home_access_method", "3xui");

  o = section.taboption(
    "settings",
    form.Value,
    "home_access_router_port",
    _("VPS port for the router"),
  );
  o.modalonly = true;
  o.default = "443";
  o.placeholder = "443";
  o.rmempty = true;
  o.depends("home_access_method", "3xui");

  o = section.taboption(
    "settings",
    form.Value,
    "home_access_phone_port",
    _("VPS port for the phone"),
  );
  o.modalonly = true;
  o.default = "8443";
  o.placeholder = "8443";
  o.rmempty = true;
  o.depends("home_access_method", "3xui");

  o = section.taboption(
    "settings",
    form.Value,
    "home_access_host",
    _("Address in the links"),
    _("IP address or domain clients use to reach the VPS. Empty uses the panel address."),
  );
  o.modalonly = true;
  o.rmempty = true;
  o.depends("home_access_method", "3xui");

  o = section.taboption(
    "settings",
    form.Value,
    "home_access_domain",
    _("Channel name"),
    _("The reverse tag, for example home.lan."),
  );
  o.modalonly = true;
  o.placeholder = "home.lan";
  o.rmempty = false;

  o = section.taboption(
    "settings",
    form.ListValue,
    "home_access_exit",
    _("Where phone traffic goes"),
    _("The router uses this choice. The 3x-ui button writes it on the VPS too. With your own VLESS links, set the same routing on the VPS."),
  );
  o.modalonly = true;
  o.rmempty = false;
  o.default = "all";
  o.value("all", _("Home addresses and the internet"));
  o.value("lan", _("Only home addresses"));

  o = section.taboption("settings", form.DummyValue, "_home_panel_setup", _("Panel"));
  o.modalonly = true;
  o.depends("home_access_method", "3xui");
  o.cfgvalue = function () {
    return "";
  };
  o.write = function () {};
  o.remove = function () {};
  o.renderWidget = function (section_id) {
    const read = (key) => {
      const option = (this.section.children || []).find(
        (child) => child && child.option === key,
      );
      const text = (value) => {
        if (value == null) {
          return "";
        }
        if (Array.isArray(value)) {
          return `${value[0] || ""}`.trim();
        }
        return `${value}`.trim();
      };
      if (option && typeof option.formvalue === "function") {
        try {
          const value = text(option.formvalue(section_id));
          if (value) {
            return value;
          }
        } catch (_error) {
          /* the widget is not mounted yet */
        }
      }
      if (option && typeof option.getUIElement === "function") {
        const widget = option.getUIElement(section_id);
        if (widget && typeof widget.getValue === "function") {
          const value = text(widget.getValue());
          if (value) {
            return value;
          }
        }
      }
      const live = liveWidgetValue(key, section_id);
      if (live != null && text(live)) {
        return text(live);
      }
      return text(uci.get(UCI_PACKAGE, section_id, key));
    };
    const writeField = (key, value) => {
      uci.set(UCI_PACKAGE, section_id, key, value);
      const option = (this.section.children || []).find(
        (child) => child && child.option === key,
      );
      const apply = (target) => {
        if (!target) {
          return;
        }
        if (typeof target.setValue === "function") {
          target.setValue(value);
        }
        const input = target.querySelector
          ? target.querySelector("input, textarea, select")
          : null;
        const field = input || target;
        if (field && "value" in field) {
          field.value = value;
          if (typeof field.dispatchEvent === "function") {
            field.dispatchEvent(new Event("change", { bubbles: true }));
          }
        }
      };
      if (option && typeof option.getUIElement === "function") {
        apply(option.getUIElement(section_id));
      }
      if (option && typeof option.cbid === "function") {
        apply(document.getElementById(option.cbid(section_id)));
      }
    };
    return E(
      "button",
      {
        class: "btn cbi-button cbi-button-action",
        type: "button",
        click: (event) => {
          event.preventDefault();
          const button = event.currentTarget;
          button.disabled = true;
          const finish = (result) => {
            button.disabled = false;
            const stdout = `${(result && result.stdout) || ""}`.trim();
            const stderr = `${(result && result.stderr) || ""}`.trim();
            const thrown = `${(result && result.message) || ""}`.trim();
            const parse = (text) => {
              if (!text) {
                return null;
              }
              try {
                return JSON.parse(text);
              } catch (_error) {
                const start = text.indexOf("{");
                const end = text.lastIndexOf("}");
                if (start >= 0 && end > start) {
                  try {
                    return JSON.parse(text.slice(start, end + 1));
                  } catch (_again) {
                    return null;
                  }
                }
                return null;
              }
            };
            const body = parse(stdout) || parse(stderr);
            if (!body || body.success !== true) {
              const detail =
                (body && body.message) ||
                stderr ||
                (thrown && thrown !== "Command failed" ? thrown : "") ||
                stdout;
              ui.addNotification(null, E("p", {}, detail || _("Could not configure the panel")), "warning");
              return;
            }
            uci.set(UCI_PACKAGE, section_id, "action", "home_access");
            uci.set(UCI_PACKAGE, section_id, "home_access_method", "3xui");
            writeField("home_access_link", body.router_link || "");
            writeField("home_access_phone", body.phone_link || "");
            const root = button.closest ? button.closest(".cbi-modal") || document : document;
            const qr = root.querySelector("[data-forkop-home-qr='1']");
            if (qr && typeof qr.paint === "function") {
              qr.paint(body.phone_link || "");
            }
            ui.addNotification(null, E("p", {}, body.message || _("Panel configured")), "info");
          };
          fs.exec("/usr/bin/forkop", [
            "setup_home_panel",
            JSON.stringify({
              panel: read("home_access_panel"),
              user: read("home_access_user"),
              pass: read("home_access_pass"),
              otp: read("home_access_otp"),
              reality: read("home_access_reality"),
              router_port: read("home_access_router_port") || "443",
              phone_port: read("home_access_phone_port") || "8443",
              host: read("home_access_host"),
              channel: read("home_access_domain") || "home.lan",
              exit: read("home_access_exit") || "all",
            }),
          ]).then(finish, (error) => {
            finish(error || {});
          });
        },
      },
      _("Configure the panel"),
    );
  };

  o = section.taboption(
    "settings",
    form.TextValue,
    "home_access_link",
    _("VLESS link for the router"),
    _("The router keeps the reverse channel with this link. With 3x-ui the button fills it in. With VLESS, paste the link from your panel."),
  );
  o.modalonly = true;
  o.rows = 3;
  o.rmempty = true;
  const renderRouterLink = form.TextValue.prototype.renderWidget;
  o.renderWidget = function () {
    const rendered = renderRouterLink.apply(this, arguments);
    return rendered && typeof rendered.then === "function"
      ? rendered.then(wrapHomeLinkControl)
      : wrapHomeLinkControl(rendered);
  };

  o = section.taboption(
    "settings",
    form.Flag,
    "home_access_detour_enabled",
    _("Cascade connection"),
    _("The router's channel to the VPS goes through the selected section. The phone still connects to the VPS. Works through a tunnel: OpenConnect, WireGuard, WARP, MASQUE. Does not work through a proxy: VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC."),
  );
  o.default = "0";
  o.rmempty = false;
  o.modalonly = true;
  o.write = function (section_id, value) {
    if (value === "1") {
      const currentValue =
        uci.get(UCI_PACKAGE, section_id, "home_access_detour_section") || "";
      const targetSections = getOutboundDetourTargetSections(section_id);
      const currentIsValid = targetSections.some(
        (targetSection) => getUciSectionName(targetSection) === currentValue,
      );
      const selectedValue = currentIsValid
        ? currentValue
        : getDefaultOutboundDetourSection(section_id);
      if (selectedValue) {
        uci.set(
          UCI_PACKAGE,
          section_id,
          "home_access_detour_section",
          selectedValue,
        );
      }
    }
    return form.Flag.prototype.write.apply(this, arguments);
  };

  o = section.taboption(
    "settings",
    form.ListValue,
    "home_access_detour_section",
    _("Connect through"),
    _("Select a transit section"),
  );
  o.rmempty = false;
  o.depends("home_access_detour_enabled", "1");
  o.modalonly = true;
  o.load = function (section_id) {
    refreshOutboundDetourSectionOptionValues(this, section_id);
    return Promise.resolve(
      uci.get(UCI_PACKAGE, section_id, "home_access_detour_section") || "",
    );
  };
  o.validate = function (section_id, value) {
    if (!value) {
      return _("Select an intermediate section");
    }
    if (value === section_id) {
      return _("Current section cannot be used as its own transit section");
    }
    return true;
  };

  o = section.taboption(
    "settings",
    form.TextValue,
    "home_access_phone",
    _("Phone link"),
    _("Optional. The router does not use this link. It is only shown as a QR code. With 3x-ui the button fills it in, and a click copies it. With VLESS, paste the link if you want the QR."),
  );
  o.modalonly = true;
  o.rows = 3;
  o.rmempty = true;
  o.load = function (section_id) {
    const live = liveWidgetValue("home_access_method", section_id);
    const method =
      live != null && `${live}` !== ""
        ? `${live}`
        : uci.get(UCI_PACKAGE, section_id, "home_access_method") || "3xui";
    this.readonly = method !== "vless";
    return form.TextValue.prototype.load.apply(this, arguments);
  };
  const renderPhoneLink = form.TextValue.prototype.renderWidget;
  o.renderWidget = function (section_id, option_index, cfgvalue) {
    const live = liveWidgetValue("home_access_method", section_id);
    const method =
      live != null && `${live}` !== ""
        ? `${live}`
        : uci.get(UCI_PACKAGE, section_id, "home_access_method") || "3xui";
    this.readonly = method !== "vless";
    const rendered = renderPhoneLink.apply(this, arguments);
    const wire = (node) => {
      const field =
        node && node.querySelector
          ? node.querySelector("textarea, input") || node
          : node;
      if (field && typeof field.addEventListener === "function") {
        paintPhoneLinkCursor(field);
        field.addEventListener("click", () => {
          if (!field.readOnly) {
            return;
          }
          const text = `${field.value || ""}`.trim();
          if (!text) {
            return;
          }
          copyPhoneLink(text);
        });
        field.addEventListener("input", () => {
          const root = field.closest ? field.closest(".cbi-modal") || document : document;
          const qr = root.querySelector("[data-forkop-home-qr='1']");
          if (qr && typeof qr.paint === "function") {
            qr.paint(field.value);
          }
        });
      }
      return node;
    };
    return rendered && typeof rendered.then === "function"
      ? rendered.then((node) => wrapHomeLinkControl(wire(node)))
      : wrapHomeLinkControl(wire(rendered));
  };

  o = section.taboption("settings", form.DummyValue, "_home_phone_qr", _("Phone QR"));
  o.modalonly = true;
  o.cfgvalue = function () {
    return "";
  };
  o.write = function () {};
  o.remove = function () {};
  o.renderWidget = function (section_id) {
    const box = E("div", { "data-forkop-home-qr": "1" });
    const paint = (value) => {
      box.innerHTML = "";
      const link = `${value || ""}`.trim();
      if (!link || !qrcode || typeof qrcode.svg !== "function") {
        return;
      }
      const draw = (text) => qrcode.svg(text);
      const withoutPqv = (text) => text
        .replace(/([?&])pqv=[^&#]*/g, "")
        .replace(/&&/g, "&")
        .replace(/\?&/g, "?")
        .replace(/[?&](#|$)/, "$1");
      try {
        box.innerHTML = draw(link);
      } catch (_error) {
        const shorter = withoutPqv(link);
        if (shorter && shorter !== link) {
          try {
            box.innerHTML = draw(shorter);
            box.appendChild(E("div", {}, _("The QR omits the post-quantum key. Use the phone link above for the full key.")));
            return;
          } catch (_again) {
            /* the full link is still shown above the QR */
          }
        }
        box.appendChild(E("div", {}, _("This link is too long for a QR code. Copy the phone link above.")));
      }
    };
    box.paint = paint;
    paint(uci.get(UCI_PACKAGE, section_id, "home_access_phone"));
    return box;
  };
}

function configureHomeAccessSection(sectionRef, options = {}) {
  configureSectionSection(sectionRef, options);
  sectionRef.sortable = false;
  sectionRef.cfgsections = function () {
    return homeAccessSectionIds(this);
  };
  sectionRef.handleAdd = function (_ev, name) {
    const configName = this.uciconfig || this.map.config;
    const sectionId = this.map.data.add(configName, "section", name);
    const mapNode =
      typeof this.getPreviousModalMap === "function"
        ? this.getPreviousModalMap()
        : null;
    const prevMap = mapNode ? dom.findClassInstance(mapNode) : this.map;
    if (prevMap) {
      prevMap.addedSection = sectionId;
    }
    uci.set(UCI_PACKAGE, sectionId, "action", "home_access");
    uci.set(UCI_PACKAGE, sectionId, "home_access_method", "3xui");
    uci.set(UCI_PACKAGE, sectionId, "home_access_exit", "all");
    uci.set(UCI_PACKAGE, sectionId, "home_access_domain", "home.lan");
    return this.renderMoreOptionsModal(sectionId);
  };
}

function getConfigListValues(section_id, key) {
  return normalizeOptionValues(uci.get(UCI_PACKAGE, section_id, key));
}

function stringArraysEqual(left, right) {
  left = normalizeDynamicListItems(left);
  right = normalizeDynamicListItems(right);

  return (
    left.length === right.length &&
    left.every((value, index) => value === right[index])
  );
}

function writeListOption(section_id, key, values) {
  const normalized = normalizeOptionValues(values);

  if (stringArraysEqual(getConfigListValues(section_id, key), normalized)) {
    return;
  }

  if (normalized.length) {
    uci.set(UCI_PACKAGE, section_id, key, normalized);
  } else {
    uci.unset(UCI_PACKAGE, section_id, key);
  }
}

const USER_LIST_PREFIX = "/etc/forkop/user-lists/";

function isUserListPath(value) {
  return `${value || ""}`.indexOf(USER_LIST_PREFIX) === 0;
}

function writeDomainIpLists(section_id, foreign, user) {
  writeListOption(section_id, "domain_ip_lists", []
    .concat(normalizeOptionValues(foreign).filter((item) => !isUserListPath(item)))
    .concat(normalizeOptionValues(user).filter((item) => isUserListPath(item))));
}

function makeDeviceOptionsExclusive(firstOption, secondOption) {
  let changing = false;
  const firstWidgets = {};
  const secondWidgets = {};

  function removeMatches(section_id, value, otherWidgets) {
    if (changing) {
      return;
    }

    const selected = new Set(normalizeOptionValues(value));
    if (!selected.size) {
      return;
    }

    const widget = otherWidgets[section_id];
    if (!widget) {
      return;
    }

    const current = normalizeOptionValues(widget.getValue());
    const filtered = current.filter((item) => !selected.has(item));
    if (stringArraysEqual(current, filtered)) {
      return;
    }

    changing = true;
    try {
      widget.setValue(filtered);
    } finally {
      changing = false;
    }
  }

  firstOption.onDeviceWidgetReady = function (section_id, widget) {
    firstWidgets[section_id] = widget;
  };
  secondOption.onDeviceWidgetReady = function (section_id, widget) {
    secondWidgets[section_id] = widget;
  };
  firstOption.onDeviceListChange = function (section_id, value) {
    removeMatches(section_id, value, secondWidgets);
  };
  secondOption.onDeviceListChange = function (section_id, value) {
    removeMatches(section_id, value, firstWidgets);
  };
}

function childOwnerOption(ownerOption) {
  return ownerOption || "section";
}

function childItemOrder(item) {
  const value = item ? item.order : null;
  const parsed = Number.parseInt(value == null ? "0" : `${value}`, 10);
  return Number.isFinite(parsed) ? parsed : 0;
}

function getChildItemIds(section_id, typeName, ownerOption) {
  const ownerKey = childOwnerOption(ownerOption);
  const items = uci
    .sections(UCI_PACKAGE, typeName)
    .filter((item) => item[ownerKey] === section_id);

  if (typeName === "priority_level") {
    items.sort((a, b) => {
      const orderDiff = childItemOrder(a) - childItemOrder(b);
      if (orderDiff !== 0) {
        return orderDiff;
      }

      return `${a[".name"] || ""}`.localeCompare(`${b[".name"] || ""}`);
    });
  }

  return items.map((item) => item[".name"]).filter(Boolean);
}

function childItemValue(itemId, valueOption, fallback) {
  if (!valueOption) {
    return itemId;
  }

  const value = uci.get(UCI_PACKAGE, itemId, valueOption);
  return value == null || value === "" ? fallback || itemId : `${value}`;
}

function childItemInputValue(
  section_id,
  value,
  typeName,
  valueOption,
  ownerOption,
) {
  const itemId = `${value || ""}`;

  if (isExistingChildItem(section_id, itemId, typeName, ownerOption)) {
    return childItemValue(itemId, valueOption, itemId);
  }

  return itemId;
}

function isExistingChildItem(section_id, itemId, typeName, ownerOption) {
  const ownerKey = childOwnerOption(ownerOption);

  return Boolean(
    itemId &&
      uci.get(UCI_PACKAGE, itemId, ".type") === typeName &&
      uci.get(UCI_PACKAGE, itemId, ownerKey) === section_id,
  );
}

function findChildItemForInput(section_id, options, inputValue) {
  const rawValue = `${inputValue || ""}`.trim();

  if (
    isExistingChildItem(
      section_id,
      rawValue,
      options.typeName,
      options.ownerOption,
    )
  ) {
    return rawValue;
  }

  if (options.valueOption) {
    return getChildItemIds(
      section_id,
      options.typeName,
      options.ownerOption,
    ).find(
      (itemId) =>
        childItemValue(itemId, options.valueOption, itemId) === rawValue,
    );
  }

  return null;
}

function createChildItem(section_id, options, inputValue) {
  const rawValue = `${inputValue || ""}`.trim();
  const existing = findChildItemForInput(section_id, options, rawValue);

  if (existing) {
    return {
      value: existing,
      text: options.valueOption
        ? childItemValue(existing, options.valueOption, existing)
        : existing,
      created: false,
    };
  }

  const requestedId =
    typeof options.createId === "function"
      ? `${options.createId(rawValue, section_id) || ""}`.trim()
      : "";
  const itemId =
    (requestedId && uci.add(UCI_PACKAGE, options.typeName, requestedId)) ||
    requestedId ||
    uci.add(UCI_PACKAGE, options.typeName);

  uci.set(
    UCI_PACKAGE,
    itemId,
    childOwnerOption(options.ownerOption),
    section_id,
  );

  if (options.valueOption) {
    uci.set(UCI_PACKAGE, itemId, options.valueOption, rawValue);
  }

  if (options.defaults && typeof options.defaults === "object") {
    Object.entries(options.defaults).forEach(([key, value]) => {
      value =
        typeof value === "function"
          ? value(rawValue, section_id, itemId)
          : value;
      if (value !== undefined && value !== null && value !== "") {
        uci.set(UCI_PACKAGE, itemId, key, `${value}`);
      }
    });
  }

  return {
    value: itemId,
    text: options.valueOption ? rawValue : itemId,
    created: true,
  };
}

function applyChildItemSettings(itemId, settings) {
  Object.entries(settings || {}).forEach(([key, value]) => {
    if (!key || key.charAt(0) === ".") {
      return;
    }

    if (value === undefined || value === null || value === "") {
      uci.unset(UCI_PACKAGE, itemId, key);
    } else if (Array.isArray(value)) {
      uci.set(
        UCI_PACKAGE,
        itemId,
        key,
        value
          .map((item) => `${item || ""}`.trim())
          .filter((item) => item.length),
      );
    } else {
      uci.set(UCI_PACKAGE, itemId, key, `${value}`);
    }
  });
}

function materializeChildItems(section_id, options, inputValue) {
  const result = [];
  const seen = new Set();

  normalizeDynamicListItems(inputValue).forEach((value) => {
    const createdItem = createChildItem(section_id, options, value);
    const itemId = createdItem.value;
    const stagedSettings =
      createdItem.created && typeof options.stagedSettings === "function"
        ? options.stagedSettings(value, itemId, createdItem.created)
        : null;

    if (stagedSettings) {
      applyChildItemSettings(itemId, stagedSettings);
    }

    if (itemId && !seen.has(itemId)) {
      seen.add(itemId);
      result.push(itemId);
    }
  });

  return result;
}

function cleanupPriorityLevelsForGroup(groupId) {
  getChildItemIds(groupId, "priority_level", "group").forEach((levelId) => {
    uci.remove(UCI_PACKAGE, levelId);
  });
}

function cleanupRemovedChildItems(
  section_id,
  typeName,
  keepValues,
  ownerOption,
) {
  const keep = new Set(normalizeDynamicListItems(keepValues));

  getChildItemIds(section_id, typeName, ownerOption).forEach((itemId) => {
    if (!keep.has(itemId)) {
      if (typeName === "priority_group") {
        cleanupPriorityLevelsForGroup(itemId);
      }
      uci.remove(UCI_PACKAGE, itemId);
    }
  });
}

function parentSectionIdForItem(itemId) {
  return uci.get(UCI_PACKAGE, itemId, "section") || "";
}

function refreshOptionChoices(option, choices) {
  delete option.keylist;
  delete option.vallist;

  (choices || []).forEach((choice) => {
    if (typeof choice === "object") {
      option.value(choice.value, choice.label);
    } else {
      option.value(choice);
    }
  });
}

function validateRegex(_section_id, value) {
  if (!value || !value.length) {
    return true;
  }

  try {
    new RegExp(value);
    return true;
  } catch (_error) {
    return _("Invalid regular expression");
  }
}

function validateKeyword(_section_id, value) {
  if (!value || !value.length) {
    return true;
  }

  if (/[,\s]/.test(value)) {
    return _("Keyword must not contain spaces or commas");
  }

  return true;
}

function isSingBoxDuration(value) {
  return /^(?=.*[1-9])([0-9]+(?:\.[0-9]+)?(?:ns|us|ms|s|m|h|d))+$/.test(value);
}

function writeOptionalDurationOption(section_id, key, value) {
  const normalized = value ? `${value}`.trim() : "";
  const disabledKey = `${key}_disabled`;

  if (normalized.length) {
    uci.set(UCI_PACKAGE, section_id, key, normalized);
    uci.unset(UCI_PACKAGE, section_id, disabledKey);
  } else {
    uci.unset(UCI_PACKAGE, section_id, key);
    uci.set(UCI_PACKAGE, section_id, disabledKey, "1");
  }
}

function validateOptionalSingBoxDuration(value) {
  const normalized = value ? `${value}`.trim() : "";

  if (!normalized.length) {
    return true;
  }

  if (isSingBoxDuration(normalized)) {
    return true;
  }

  return _("Use sing-box duration format like 1d, 12h or 30m");
}

function validateRequiredSingBoxDuration(value) {
  const normalized = value ? `${value}`.trim() : "";

  if (!normalized.length) {
    return _("Use sing-box duration format like 1d, 12h or 30m");
  }

  if (isSingBoxDuration(normalized)) {
    return true;
  }

  return _("Use sing-box duration format like 1d, 12h or 30m");
}

function parseSubscriptionUrlEntry(value) {
  const normalized = value ? `${value}`.trim() : "";

  if (!normalized.length) {
    return { valid: true, url: "" };
  }

  if (normalized.includes("|")) {
    return {
      valid: false,
      message: _("Configure User-Agent in the item settings"),
    };
  }

  return { valid: true, url: normalized };
}

function validateSubscriptionUrlEntry(_section_id, value) {
  if (!value || value.length === 0) {
    return true;
  }

  const parsed = parseSubscriptionUrlEntry(value);
  if (!parsed.valid) {
    return parsed.message;
  }

  const validation = main.validateUrl(parsed.url);
  return validation.valid ? true : validation.message;
}

function getDuplicateTextListErrors(values, normalizeValue, duplicateMessage) {
  const seen = new Set();
  const duplicates = [];

  values.forEach((item) => {
    const normalized = normalizeValue ? normalizeValue(item) : item;

    if (seen.has(normalized)) {
      if (!duplicates.includes(item)) {
        duplicates.push(item);
      }
      return;
    }

    seen.add(normalized);
  });

  return duplicates.map((item) => `${item}: ${duplicateMessage}`);
}

function getValidationHeaderText() {
  return _("Validation errors:");
}

function getDuplicateValueText() {
  return _("Duplicate value");
}

function escapeHtml(value) {
  return `${value}`
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function ensureAnnotatedTextareaStyles() {
  if (
    typeof document === "undefined" ||
    !document.head ||
    document.getElementById(ANNOTATED_TEXTAREA_STYLE_ID)
  ) {
    return;
  }

  document.head.insertAdjacentHTML(
    "beforeend",
    `<style id="${ANNOTATED_TEXTAREA_STYLE_ID}">
      .fkp-annotated-textarea {
        position: relative;
      }

      .fkp-annotated-textarea > textarea {
        position: relative;
        z-index: 1;
        background: transparent !important;
      }

      .fkp-annotated-textarea__overlay {
        position: absolute;
        inset: 0;
        z-index: 0;
        pointer-events: none;
        overflow: hidden;
        box-sizing: border-box;
        color: transparent;
        white-space: pre-wrap;
        word-break: break-word;
        overflow-wrap: break-word;
      }

      .fkp-annotated-textarea__invalid {
        color: transparent;
        text-decoration-line: underline;
        text-decoration-style: wavy;
        text-decoration-color: var(--error-color-medium, #d44);
        text-decoration-thickness: 1.5px;
        text-underline-offset: 2px;
        text-decoration-skip-ink: none;
      }
    </style>`,
  );
}

function applyTextareaInputAttributes(textarea) {
  textarea.setAttribute("spellcheck", "false");
  textarea.setAttribute("autocomplete", "off");
  textarea.setAttribute("autocorrect", "off");
  textarea.setAttribute("autocapitalize", "off");
  textarea.setAttribute("data-gramm", "false");
  textarea.setAttribute("data-gramm_editor", "false");
  textarea.setAttribute("data-enable-grammarly", "false");
  textarea.style.resize = "vertical";
  textarea.style.maxWidth = "100%";

  const getRowsMinHeight = () => {
    const rows = Number.parseInt(textarea.getAttribute("rows") || "0", 10);
    if (!rows || typeof window === "undefined") {
      return 0;
    }

    const style = window.getComputedStyle(textarea);
    const fontSize = Number.parseFloat(style.fontSize) || 16;
    const lineHeight =
      Number.parseFloat(style.lineHeight) || Math.ceil(fontSize * 1.2);
    const verticalPadding =
      (Number.parseFloat(style.paddingTop) || 0) +
      (Number.parseFloat(style.paddingBottom) || 0);
    const verticalBorder =
      (Number.parseFloat(style.borderTopWidth) || 0) +
      (Number.parseFloat(style.borderBottomWidth) || 0);

    return Math.ceil(rows * lineHeight + verticalPadding + verticalBorder);
  };

  const applyMinHeight = () => {
    const storedMinHeight = Number.parseFloat(
      textarea.getAttribute("data-fkp-default-min-height") || "0",
    );
    const nextMinHeight = Math.max(
      storedMinHeight,
      textarea.offsetHeight,
      getRowsMinHeight(),
    );

    if (nextMinHeight > 0) {
      if (storedMinHeight <= 0) {
        textarea.setAttribute(
          "data-fkp-default-min-height",
          `${nextMinHeight}`,
        );
      }

      textarea.style.minHeight = `${nextMinHeight}px`;
      return true;
    }

    return false;
  };

  if (
    !applyMinHeight() &&
    typeof window !== "undefined" &&
    typeof window.requestAnimationFrame === "function"
  ) {
    window.requestAnimationFrame(() => {
      if (!applyMinHeight()) {
        window.setTimeout(applyMinHeight, 0);
      }
    });
  }

  textarea.addEventListener("focus", applyMinHeight);
  textarea.addEventListener("pointerdown", applyMinHeight);
}

function syncAnnotatedTextareaOverlay(textarea, wrapper, overlay) {
  if (
    typeof window === "undefined" ||
    !textarea ||
    !wrapper ||
    !overlay ||
    typeof window.getComputedStyle !== "function"
  ) {
    return;
  }

  const style = window.getComputedStyle(textarea);

  wrapper.style.backgroundColor = style.backgroundColor;
  wrapper.style.borderRadius = style.borderRadius;

  overlay.style.font = style.font;
  overlay.style.lineHeight = style.lineHeight;
  overlay.style.letterSpacing = style.letterSpacing;
  overlay.style.paddingTop = style.paddingTop;
  overlay.style.paddingRight = style.paddingRight;
  overlay.style.paddingBottom = style.paddingBottom;
  overlay.style.paddingLeft = style.paddingLeft;
  overlay.style.borderTopWidth = style.borderTopWidth;
  overlay.style.borderRightWidth = style.borderRightWidth;
  overlay.style.borderBottomWidth = style.borderBottomWidth;
  overlay.style.borderLeftWidth = style.borderLeftWidth;
  overlay.style.borderStyle = "solid";
  overlay.style.borderColor = "transparent";
  overlay.style.textAlign = style.textAlign;
  overlay.style.direction = style.direction;
  overlay.style.tabSize = style.tabSize;
  overlay.style.textIndent = style.textIndent;
  overlay.style.textTransform = style.textTransform;
  overlay.style.boxSizing = style.boxSizing;
  overlay.style.scrollPaddingTop = style.scrollPaddingTop;

  overlay.scrollTop = textarea.scrollTop;
  overlay.scrollLeft = textarea.scrollLeft;
}

function createAnnotationKey(annotation) {
  return `${annotation.start}:${annotation.end}`;
}

function addAnnotationIssue(annotationMap, annotation, message) {
  const key = createAnnotationKey(annotation);
  const existing = annotationMap.get(key);
  if (existing) {
    if (!existing.messages.includes(message)) {
      existing.messages.push(message);
    }
    return;
  }

  annotationMap.set(key, {
    start: annotation.start,
    end: annotation.end,
    messages: [message],
  });
}

function finalizeAnnotations(annotationMap) {
  return Array.from(annotationMap.values())
    .map((annotation) => ({
      start: annotation.start,
      end: annotation.end,
      message: annotation.messages.join("; "),
    }))
    .sort((left, right) => left.start - right.start || left.end - right.end);
}

function renderAnnotatedTextareaOverlay(value, annotations) {
  const text = value ? `${value}` : "";
  const normalizedAnnotations = Array.isArray(annotations) ? annotations : [];

  if (!text.length) {
    return "&#8203;";
  }

  if (!normalizedAnnotations.length) {
    return `${escapeHtml(text)}${text.endsWith("\n") ? "\n " : ""}`;
  }

  let cursor = 0;
  let html = "";

  normalizedAnnotations.forEach((annotation) => {
    if (
      annotation.start < cursor ||
      annotation.start >= annotation.end ||
      annotation.start < 0
    ) {
      return;
    }

    html += escapeHtml(text.slice(cursor, annotation.start));
    html += `<span class="fkp-annotated-textarea__invalid">${escapeHtml(
      text.slice(annotation.start, annotation.end),
    )}</span>`;
    cursor = annotation.end;
  });

  html += escapeHtml(text.slice(cursor));

  if (text.endsWith("\n")) {
    html += "\n ";
  }

  return html;
}

function attachAnnotatedTextarea(textarea, analyzer) {
  if (!textarea || typeof analyzer !== "function") {
    return;
  }

  ensureAnnotatedTextareaStyles();

  if (textarea.__forkopAnnotatedTextareaController) {
    textarea.__forkopAnnotatedTextareaController.analyzer = analyzer;
    textarea.__forkopAnnotatedTextareaController.update();
    return;
  }

  const wrapper = textarea.parentNode;
  if (!wrapper) {
    return;
  }

  wrapper.classList.add("fkp-annotated-textarea");

  const overlay = document.createElement("div");
  overlay.className = "fkp-annotated-textarea__overlay";
  overlay.setAttribute("aria-hidden", "true");
  wrapper.insertBefore(overlay, textarea.nextSibling);

  const controller = {
    analyzer,
    textarea,
    wrapper,
    overlay,
    update() {
      const analysis = this.analyzer(this.textarea.value);
      this.overlay.innerHTML = renderAnnotatedTextareaOverlay(
        this.textarea.value,
        analysis.annotations,
      );
      syncAnnotatedTextareaOverlay(this.textarea, this.wrapper, this.overlay);
    },
  };

  textarea.__forkopAnnotatedTextareaController = controller;

  const updateAnnotatedTextarea = () => controller.update();
  textarea.addEventListener("input", updateAnnotatedTextarea);
  textarea.addEventListener("change", updateAnnotatedTextarea);
  textarea.addEventListener("scroll", updateAnnotatedTextarea, {
    passive: true,
  });
  textarea.addEventListener("keyup", updateAnnotatedTextarea);

  if (typeof ResizeObserver === "function") {
    const resizeObserver = new ResizeObserver(() => controller.update());
    resizeObserver.observe(textarea);
    controller.resizeObserver = resizeObserver;
  }

  controller.update();
}

function refreshAnnotatedTextareaValidation(option, section_id, textarea) {
  if (option && typeof option.triggerValidation === "function") {
    option.triggerValidation(section_id);
  }

  if (
    textarea &&
    textarea.__forkopAnnotatedTextareaController &&
    typeof textarea.__forkopAnnotatedTextareaController.update === "function"
  ) {
    textarea.__forkopAnnotatedTextareaController.update();
  }
}

function attachNfqwsRemoteValidation(option, section_id, textarea) {
  if (!textarea || textarea.__forkopNfqwsRemoteValidationAttached) {
    return;
  }

  textarea.__forkopNfqwsRemoteValidationAttached = true;
  textarea.__forkopNfqwsRemoteValidationRequestId = 0;
  textarea.__forkopNfqwsRemoteValidationTimer = null;

  const runValidation = () => {
    const value = textarea.value;
    const localAnalysis = buildNfqwsLocalAnalysis(value);
    if (!localAnalysis.valid) {
      refreshAnnotatedTextareaValidation(option, section_id, textarea);
      return;
    }

    const requestId =
      (textarea.__forkopNfqwsRemoteValidationRequestId || 0) + 1;
    textarea.__forkopNfqwsRemoteValidationRequestId = requestId;

    validateNfqwsStrategyRemotely(value).then(() => {
      if (textarea.__forkopNfqwsRemoteValidationRequestId !== requestId) {
        return;
      }

      refreshAnnotatedTextareaValidation(option, section_id, textarea);
    });
  };

  const scheduleValidation = (delay = NFQWS_REMOTE_VALIDATION_DEBOUNCE_MS) => {
    if (textarea.__forkopNfqwsRemoteValidationTimer) {
      window.clearTimeout(textarea.__forkopNfqwsRemoteValidationTimer);
    }

    textarea.__forkopNfqwsRemoteValidationTimer = window.setTimeout(() => {
      textarea.__forkopNfqwsRemoteValidationTimer = null;
      runValidation();
    }, delay);
  };

  textarea.addEventListener("input", () => scheduleValidation());
  textarea.addEventListener("change", () => scheduleValidation(0));
  textarea.addEventListener("blur", () => scheduleValidation(0));

  scheduleValidation(0);
}

function attachNfqws2RemoteValidation(option, section_id, textarea) {
  if (!textarea || textarea.__forkopNfqws2RemoteValidationAttached) {
    return;
  }

  textarea.__forkopNfqws2RemoteValidationAttached = true;
  textarea.__forkopNfqws2RemoteValidationRequestId = 0;
  textarea.__forkopNfqws2RemoteValidationTimer = null;

  const runValidation = () => {
    const value = textarea.value;
    const localAnalysis = buildNfqws2LocalAnalysis(value);
    if (!localAnalysis.valid) {
      refreshAnnotatedTextareaValidation(option, section_id, textarea);
      return;
    }

    const requestId =
      (textarea.__forkopNfqws2RemoteValidationRequestId || 0) + 1;
    textarea.__forkopNfqws2RemoteValidationRequestId = requestId;

    validateNfqws2StrategyRemotely(value).then(() => {
      if (textarea.__forkopNfqws2RemoteValidationRequestId !== requestId) {
        return;
      }

      refreshAnnotatedTextareaValidation(option, section_id, textarea);
    });
  };

  const scheduleValidation = (delay = NFQWS_REMOTE_VALIDATION_DEBOUNCE_MS) => {
    if (textarea.__forkopNfqws2RemoteValidationTimer) {
      window.clearTimeout(textarea.__forkopNfqws2RemoteValidationTimer);
    }

    textarea.__forkopNfqws2RemoteValidationTimer = window.setTimeout(() => {
      textarea.__forkopNfqws2RemoteValidationTimer = null;
      runValidation();
    }, delay);
  };

  textarea.addEventListener("input", () => scheduleValidation());
  textarea.addEventListener("change", () => scheduleValidation(0));
  textarea.addEventListener("blur", () => scheduleValidation(0));

  scheduleValidation(0);
}

function parseCommentAwareListTokens(value) {
  const text = value ? `${value}` : "";
  const tokens = [];
  const lines = text.split(/\r\n|\r|\n/);
  const newlines = text.match(/\r\n|\r|\n/g) || [];
  let offset = 0;

  lines.forEach((line, index) => {
    const hashIndex = line.indexOf("#");
    const slashIndex = line.indexOf("//");
    let commentIndex = -1;

    if (hashIndex >= 0 && slashIndex >= 0) {
      commentIndex = Math.min(hashIndex, slashIndex);
    } else if (hashIndex >= 0) {
      commentIndex = hashIndex;
    } else if (slashIndex >= 0) {
      commentIndex = slashIndex;
    }

    const source = commentIndex >= 0 ? line.slice(0, commentIndex) : line;
    const matcher = /[^,\s]+/g;
    let match;

    while ((match = matcher.exec(source)) !== null) {
      tokens.push({
        value: match[0],
        start: offset + match.index,
        end: offset + match.index + match[0].length,
      });
    }

    offset += line.length + (newlines[index] ? newlines[index].length : 0);
  });

  return tokens;
}

function analyzeTextListValue(value, validateItem, emptyMessage, options = {}) {
  const text = value ? `${value}` : "";
  if (!text.length) {
    return { valid: true, message: "", annotations: [] };
  }

  const tokens = parseCommentAwareListTokens(text);
  if (!tokens.length) {
    return { valid: false, message: emptyMessage, annotations: [] };
  }

  const duplicateMessage = options.duplicateMessage || getDuplicateValueText();
  const annotationMap = new Map();
  const errors = [];
  const seen = new Set();

  tokens.forEach((token) => {
    if (typeof validateItem === "function") {
      const validation = validateItem(token.value);
      if (!validation.valid) {
        errors.push(`${token.value}: ${validation.message}`);
        addAnnotationIssue(annotationMap, token, validation.message);
      }
    }

    const normalized = options.normalizeDuplicateValue
      ? options.normalizeDuplicateValue(token.value)
      : token.value;

    if (!normalized) {
      return;
    }

    if (seen.has(normalized)) {
      errors.push(`${token.value}: ${duplicateMessage}`);
      addAnnotationIssue(annotationMap, token, duplicateMessage);
      return;
    }

    seen.add(normalized);
  });

  if (!errors.length) {
    return { valid: true, message: "", annotations: [] };
  }

  return {
    valid: false,
    message: [getValidationHeaderText(), ...errors].join("\n"),
    annotations: finalizeAnnotations(annotationMap),
  };
}

function analyzeDomainSuffixText(value) {
  const validateDomainCondition = (domain) => {
    const normalized = `${domain || ""}`.trim();
    if (normalized.includes("/")) {
      return { valid: false, message: _("Invalid domain address") };
    }

    return main.validateDomain(normalized, true);
  };

  return analyzeTextListValue(
    value,
    (item) => {
      const colonIndex = item.indexOf(":");
      const prefix = colonIndex > 0 ? item.slice(0, colonIndex) : "";
      const body = colonIndex > 0 ? item.slice(colonIndex + 1) : item;

      if (!prefix) {
        return validateDomainCondition(body);
      }

      if (!["full", "keyword", "regex"].includes(prefix)) {
        return {
          valid: false,
          message: _("Allowed domain prefixes are full:, keyword:, and regex:"),
        };
      }

      if (!body.length) {
        return { valid: false, message: _("Value cannot be empty") };
      }

      if (prefix === "full") {
        return validateDomainCondition(body);
      }

      if (prefix === "keyword") {
        const validation = validateKeyword(null, body);
        return validation === true
          ? { valid: true, message: _("Valid") }
          : { valid: false, message: validation };
      }

      if (/[,\s]/.test(body)) {
        return {
          valid: false,
          message: _("Regular expression must not contain spaces or commas"),
        };
      }

      const validation = validateRegex(null, body);
      return validation === true
        ? { valid: true, message: _("Valid") }
        : { valid: false, message: validation };
    },
    _("At least one valid domain must be specified."),
    {
      normalizeDuplicateValue: (item) => `${item}`.toLowerCase(),
    },
  );
}

function domainValuesWithPrefix(section_id, key, prefix) {
  return getConfigListValues(section_id, key).map((value) =>
    prefix ? `${prefix}:${value}` : value,
  );
}

function domainTextValuesWithPrefix(section_id, key, prefix) {
  const legacyText = uci.get(UCI_PACKAGE, section_id, `${key}_text`);
  if (!legacyText) {
    return [];
  }

  return main
    .parseValueList(legacyText)
    .map((value) => (prefix ? `${prefix}:${value}` : value));
}

function uniqueDomainTextValues(values) {
  const seen = new Set();

  return values.filter((value) => {
    const key = `${value}`.toLowerCase();
    if (!key || seen.has(key)) {
      return false;
    }

    seen.add(key);
    return true;
  });
}

function appendUniqueDomainTextValues(textValue, values) {
  const originalText = typeof textValue === "string" ? textValue : "";
  const seen = new Set(
    main.parseValueList(originalText).map((value) => `${value}`.toLowerCase()),
  );
  const additions = uniqueDomainTextValues(values).filter((value) => {
    const key = `${value}`.toLowerCase();
    if (!key || seen.has(key)) {
      return false;
    }

    seen.add(key);
    return true;
  });

  if (!additions.length) {
    return originalText;
  }

  const base = originalText.replace(/\s+$/, "");
  return [base, ...additions].filter(Boolean).join("\n");
}

function loadCombinedDomainText(section_id) {
  const textValue =
    uci.get(UCI_PACKAGE, section_id, "domain") ||
    uci.get(UCI_PACKAGE, section_id, "domain_suffix_text");
  const values = [
    ...domainValuesWithPrefix(section_id, "domain_suffix", ""),
    ...domainValuesWithPrefix(section_id, "domain_keyword", "keyword"),
    ...domainValuesWithPrefix(section_id, "domain_regex", "regex"),
    ...domainTextValuesWithPrefix(section_id, "domain_suffix", ""),
    ...domainTextValuesWithPrefix(section_id, "domain", "full"),
    ...domainTextValuesWithPrefix(section_id, "domain_keyword", "keyword"),
    ...domainTextValuesWithPrefix(section_id, "domain_regex", "regex"),
  ];

  return appendUniqueDomainTextValues(textValue, values);
}

function analyzeIpCidrText(value) {
  return analyzeTextListValue(
    value,
    (item) => main.validateSubnet(item),
    _("At least one valid IP or subnet must be specified."),
    {
      normalizeDuplicateValue: (item) => `${item}`.trim(),
    },
  );
}

function validatePortCondition(_section_id, value) {
  const normalized = value ? `${value}`.trim() : "";

  if (!normalized.length) {
    return true;
  }

  const match = normalized.match(/^(\d+)(?:-(\d+))?$/);
  if (!match) {
    return _("Invalid port or range. Use 80 or 1000-2000");
  }

  const start = Number.parseInt(match[1], 10);
  const end = match[2] ? Number.parseInt(match[2], 10) : start;

  if (start < 1 || start > 65535 || end < 1 || end > 65535) {
    return _("Port must be between 1 and 65535");
  }

  if (start > end) {
    return _("Port range start must be less than or equal to end");
  }

  return true;
}

function getNfqwsOptionArgumentMode(option) {
  if (NFQWS_REQUIRED_ARG_OPTIONS.has(option)) {
    return "required";
  }

  if (NFQWS_OPTIONAL_ARG_OPTIONS.has(option)) {
    return "optional";
  }

  if (NFQWS_NO_ARG_OPTIONS.has(option)) {
    return "none";
  }

  return "unknown";
}

function getNfqws2OptionArgumentMode(option) {
  if (NFQWS2_REQUIRED_ARG_OPTIONS.has(option)) {
    return "required";
  }

  if (NFQWS2_OPTIONAL_ARG_OPTIONS.has(option)) {
    return "optional";
  }

  if (NFQWS2_NO_ARG_OPTIONS.has(option)) {
    return "none";
  }

  return "unknown";
}

function normalizeNfqwsStrategyWhitespace(value) {
  return value ? `${value}`.replace(/\s+/g, " ").trim() : "";
}

function parseNfqwsRuntimeTokens(value) {
  const text = value ? `${value}` : "";
  const tokens = [];
  const matcher = /\S+/g;
  let match;

  while ((match = matcher.exec(text)) !== null) {
    tokens.push({
      value: match[0],
      start: match.index,
      end: match.index + match[0].length,
    });
  }

  return tokens;
}
function normalizeNfqwsStrategyValue(value) {
  const normalized = normalizeNfqwsStrategyWhitespace(value);
  if (!normalized.length) {
    return "";
  }

  return normalized === ZAPRET_LEGACY_DEFAULT_NFQWS_OPT
    ? ZAPRET_DEFAULT_NFQWS_OPT
    : normalized;
}

function getCachedNfqwsRemoteValidation(value) {
  const normalized = normalizeNfqwsStrategyValue(value);
  return normalized.length
    ? nfqwsRemoteValidationCache.get(normalized) || null
    : null;
}

function cacheNfqwsRemoteValidation(value, result) {
  const normalized = normalizeNfqwsStrategyValue(value);
  if (!normalized.length) {
    return result;
  }

  const cached = {
    valid: result && result.valid === true,
    message: result && result.message ? `${result.message}` : "",
    needle: result && result.needle ? `${result.needle}` : "",
    needles:
      result && Array.isArray(result.needles)
        ? result.needles.filter(Boolean).map((item) => `${item}`)
        : result && result.needle
          ? [`${result.needle}`]
          : [],
  };

  nfqwsRemoteValidationCache.set(normalized, cached);
  return cached;
}

function buildNfqwsRemoteValidationFallback(error) {
  const message =
    error && error.message
      ? `${error.message}`
      : _("Unable to validate the NFQWS strategy through the backend parser.");

  return {
    valid: false,
    message: _("Backend validation failed: %s").format(message),
    needle: "",
    needles: [],
  };
}

function validateNfqwsStrategyRemotely(value) {
  const normalized = normalizeNfqwsStrategyValue(value);

  if (!normalized.length) {
    return Promise.resolve({
      valid: true,
      message: "",
      needle: "",
      needles: [],
    });
  }

  if (nfqwsRemoteValidationCache.has(normalized)) {
    return Promise.resolve(nfqwsRemoteValidationCache.get(normalized));
  }

  if (nfqwsRemoteValidationInflight.has(normalized)) {
    return nfqwsRemoteValidationInflight.get(normalized);
  }

  const validationTask = fs
    .exec(NFQWS_VALIDATION_COMMAND, [
      "validate_nfqws_strategy_json",
      normalized,
    ])
    .then((result) => {
      const payload = JSON.parse(
        (result && result.stdout ? result.stdout : "{}").trim() || "{}",
      );
      return cacheNfqwsRemoteValidation(normalized, {
        valid: payload.valid === true,
        message: payload.message || "",
        needle: payload.needle || "",
        needles: Array.isArray(payload.needles)
          ? payload.needles.filter(Boolean)
          : payload.needle
            ? [payload.needle]
            : [],
      });
    })
    .catch((error) =>
      cacheNfqwsRemoteValidation(
        normalized,
        buildNfqwsRemoteValidationFallback(error),
      ),
    )
    .finally(() => {
      nfqwsRemoteValidationInflight.delete(normalized);
    });

  nfqwsRemoteValidationInflight.set(normalized, validationTask);
  return validationTask;
}

function getNfqwsForbiddenTokenInfo(token, index) {
  const configFileMessage = _(
    "External nfqws config files bypass Forkop queue management and explicit validation.",
  );
  const hostSelectionMessage = _(
    "Resource selection by hostname inside nfqws is not supported here; sing-box selects resources before NFQUEUE.",
  );
  const ipSelectionMessage = _(
    "Resource selection by IP or CIDR inside nfqws is not supported here; sing-box selects resources before NFQUEUE.",
  );
  const placeholderMessage = _(
    "Zapret hostlist templates are not supported here because Forkop does not expand them for per-rule NFQWS strategies.",
  );
  const queueMessage = _(
    "The NFQUEUE number is assigned by Forkop for each rule and must not be overridden here.",
  );
  const fwmarkMessage = _(
    "The desync fwmark is managed by Forkop for loop prevention and must not be overridden here.",
  );
  const daemonMessage = _(
    "Forkop manages the nfqws process lifecycle itself, so daemon mode is not allowed here.",
  );
  const dryRunMessage = _(
    "This field must start a working nfqws strategy; --dry-run exits immediately and is not allowed here.",
  );
  const versionMessage = _(
    "This field must start a working nfqws strategy; --version exits immediately and is not allowed here.",
  );

  if (index === 0 && (token.startsWith("@") || token.startsWith("$"))) {
    return {
      reason: configFileMessage,
      captureNextValue: false,
    };
  }

  if (token === "<HOSTLIST>" || token === "<HOSTLIST_NOAUTO>") {
    return {
      reason: placeholderMessage,
      captureNextValue: false,
    };
  }

  if (
    token === "--hostlist" ||
    token.startsWith("--hostlist=") ||
    token === "--hostlist-domains" ||
    token.startsWith("--hostlist-domains=") ||
    token === "--hostlist-exclude" ||
    token.startsWith("--hostlist-exclude=") ||
    token === "--hostlist-exclude-domains" ||
    token.startsWith("--hostlist-exclude-domains=") ||
    token === "--hostlist-auto" ||
    token.startsWith("--hostlist-auto=") ||
    token === "--hostlist-auto-fail-threshold" ||
    token.startsWith("--hostlist-auto-fail-threshold=") ||
    token === "--hostlist-auto-fail-time" ||
    token.startsWith("--hostlist-auto-fail-time=") ||
    token === "--hostlist-auto-retrans-threshold" ||
    token.startsWith("--hostlist-auto-retrans-threshold=") ||
    token === "--hostlist-auto-debug" ||
    token.startsWith("--hostlist-auto-debug=")
  ) {
    return {
      reason: hostSelectionMessage,
      captureNextValue: !token.includes("="),
    };
  }

  if (
    token === "--ipset" ||
    token.startsWith("--ipset=") ||
    token === "--ipset-ip" ||
    token.startsWith("--ipset-ip=") ||
    token === "--ipset-exclude" ||
    token.startsWith("--ipset-exclude=") ||
    token === "--ipset-exclude-ip" ||
    token.startsWith("--ipset-exclude-ip=")
  ) {
    return {
      reason: ipSelectionMessage,
      captureNextValue: !token.includes("="),
    };
  }

  if (token === "--qnum" || token.startsWith("--qnum=")) {
    return {
      reason: queueMessage,
      captureNextValue: !token.includes("="),
    };
  }

  if (
    token === "--dpi-desync-fwmark" ||
    token.startsWith("--dpi-desync-fwmark=")
  ) {
    return {
      reason: fwmarkMessage,
      captureNextValue: !token.includes("="),
    };
  }

  if (token === "--daemon") {
    return {
      reason: daemonMessage,
      captureNextValue: false,
    };
  }

  if (token === "--dry-run") {
    return {
      reason: dryRunMessage,
      captureNextValue: false,
    };
  }

  if (token === "--version") {
    return {
      reason: versionMessage,
      captureNextValue: false,
    };
  }

  return null;
}

function buildNfqwsLocalAnalysis(value) {
  const text = value ? `${value}` : "";
  if (!text.trim().length) {
    return {
      valid: false,
      message: _("NFQWS strategy cannot be empty"),
      annotations: [],
    };
  }

  if (text.trim() === ZAPRET_LEGACY_DEFAULT_NFQWS_OPT) {
    return { valid: true, message: "", annotations: [] };
  }

  const tokens = parseNfqwsRuntimeTokens(text);
  const annotationMap = new Map();
  const errors = [];

  for (let index = 0; index < tokens.length; ) {
    const token = tokens[index];
    const bareToken = token.value.includes("=")
      ? token.value.slice(0, token.value.indexOf("="))
      : token.value;
    const nextToken = tokens[index + 1] || null;

    const forbidden = getNfqwsForbiddenTokenInfo(token.value, index);
    if (forbidden) {
      addAnnotationIssue(annotationMap, token, forbidden.reason);

      let displayToken = token.value;

      if (
        forbidden.captureNextValue &&
        nextToken &&
        !nextToken.value.startsWith("--")
      ) {
        addAnnotationIssue(annotationMap, nextToken, forbidden.reason);
        displayToken = `${displayToken} ${nextToken.value}`;
        index += 2;
      } else {
        index += 1;
      }

      errors.push(`${displayToken}: ${forbidden.reason}`);
      continue;
    }

    if (!token.value.startsWith("--")) {
      const reason = _(
        "Unexpected standalone token. Use explicit flags such as --name or --name=value.",
      );
      addAnnotationIssue(annotationMap, token, reason);
      errors.push(`${token.value}: ${reason}`);
      index += 1;
      continue;
    }

    const mode = getNfqwsOptionArgumentMode(bareToken);
    if (mode === "unknown") {
      const reason = _("Unknown NFQWS flag.");
      addAnnotationIssue(annotationMap, token, reason);
      errors.push(`${token.value}: ${reason}`);
      index += 1;
      continue;
    }

    if (mode === "none") {
      if (token.value.includes("=")) {
        const reason = _("This flag does not accept a value.");
        addAnnotationIssue(annotationMap, token, reason);
        errors.push(`${token.value}: ${reason}`);
      }

      index += 1;
      continue;
    }

    if (mode === "optional") {
      if (
        nextToken &&
        !token.value.includes("=") &&
        !nextToken.value.startsWith("--")
      ) {
        const reason = _(
          "Optional values must be attached with '=' here; a separate token would be ignored by nfqws.",
        );
        addAnnotationIssue(annotationMap, token, reason);
        addAnnotationIssue(annotationMap, nextToken, reason);
        errors.push(`${token.value} ${nextToken.value}: ${reason}`);
        index += 2;
      } else {
        index += 1;
      }

      continue;
    }

    if (!token.value.includes("=")) {
      if (!nextToken || nextToken.value.startsWith("--")) {
        const reason = _("This option requires a value.");
        addAnnotationIssue(annotationMap, token, reason);
        errors.push(`${token.value}: ${reason}`);
        index += 1;
        continue;
      }

      index += 2;
      continue;
    }

    index += 1;
  }

  if (!errors.length) {
    return { valid: true, message: "", annotations: [] };
  }

  return {
    valid: false,
    message: [getValidationHeaderText(), ...errors].join("\n"),
    annotations: finalizeAnnotations(annotationMap),
  };
}

function addNfqwsRemoteValidationNeedleAnnotations(
  annotationMap,
  tokens,
  remoteValidation,
  needle,
) {
  if (!needle.length) {
    return;
  }

  let matched = false;

  tokens.forEach((token) => {
    const tokenValue = token.value || "";
    const optionMatch =
      needle.startsWith("--") &&
      (tokenValue === needle || tokenValue.startsWith(`${needle}=`));
    const valueMatch =
      tokenValue === needle ||
      tokenValue.endsWith(`=${needle}`) ||
      (!needle.startsWith("--") && tokenValue.includes(`=${needle},`)) ||
      (!needle.startsWith("--") && tokenValue.endsWith(`=${needle}`));

    if (optionMatch || valueMatch) {
      addAnnotationIssue(annotationMap, token, remoteValidation.message);
      matched = true;
    }
  });

  if (matched) {
    return;
  }

  if (needle.startsWith("--")) {
    tokens
      .filter((token) => token.value && token.value.startsWith(needle))
      .forEach((token) =>
        addAnnotationIssue(annotationMap, token, remoteValidation.message),
      );
  }
}

function addNfqwsRemoteValidationAnnotations(
  annotationMap,
  tokens,
  remoteValidation,
) {
  const needles =
    remoteValidation &&
    Array.isArray(remoteValidation.needles) &&
    remoteValidation.needles.length
      ? remoteValidation.needles.map((needle) => `${needle}`)
      : remoteValidation && remoteValidation.needle
        ? [`${remoteValidation.needle}`]
        : [];

  needles.forEach((needle) =>
    addNfqwsRemoteValidationNeedleAnnotations(
      annotationMap,
      tokens,
      remoteValidation,
      needle,
    ),
  );
}

function analyzeNfqwsStrategy(value) {
  const localAnalysis = buildNfqwsLocalAnalysis(value);
  if (!localAnalysis.valid) {
    return localAnalysis;
  }

  const remoteValidation = getCachedNfqwsRemoteValidation(value);
  if (!remoteValidation || remoteValidation.valid) {
    return localAnalysis;
  }

  const text = value ? `${value}` : "";
  const tokens = parseNfqwsRuntimeTokens(text);
  const annotationMap = new Map();

  localAnalysis.annotations.forEach((annotation) =>
    addAnnotationIssue(annotationMap, annotation, annotation.message),
  );
  addNfqwsRemoteValidationAnnotations(annotationMap, tokens, remoteValidation);

  return {
    valid: false,
    message: [getValidationHeaderText(), remoteValidation.message].join("\n"),
    annotations: finalizeAnnotations(annotationMap),
  };
}

function normalizeNfqws2StrategyValue(value) {
  const normalized = normalizeNfqwsStrategyWhitespace(value);
  return normalized.length ? normalized : ZAPRET2_DEFAULT_NFQWS2_OPT;
}

function getCachedNfqws2RemoteValidation(value) {
  const normalized = normalizeNfqws2StrategyValue(value);
  return normalized.length
    ? nfqws2RemoteValidationCache.get(normalized) || null
    : null;
}

function cacheNfqws2RemoteValidation(value, result) {
  const normalized = normalizeNfqws2StrategyValue(value);
  if (!normalized.length) {
    return result;
  }

  const cached = {
    valid: result && result.valid === true,
    message: result && result.message ? `${result.message}` : "",
    needle: result && result.needle ? `${result.needle}` : "",
    needles:
      result && Array.isArray(result.needles)
        ? result.needles.filter(Boolean).map((item) => `${item}`)
        : result && result.needle
          ? [`${result.needle}`]
          : [],
  };

  nfqws2RemoteValidationCache.set(normalized, cached);
  return cached;
}

function buildNfqws2RemoteValidationFallback(error) {
  const message =
    error && error.message
      ? `${error.message}`
      : _("Unable to validate the NFQWS2 strategy through the backend parser.");

  return {
    valid: false,
    message: _("Backend validation failed: %s").format(message),
    needle: "",
    needles: [],
  };
}

function validateNfqws2StrategyRemotely(value) {
  const normalized = normalizeNfqws2StrategyValue(value);

  if (!normalized.length) {
    return Promise.resolve({
      valid: true,
      message: "",
      needle: "",
      needles: [],
    });
  }

  if (nfqws2RemoteValidationCache.has(normalized)) {
    return Promise.resolve(nfqws2RemoteValidationCache.get(normalized));
  }

  if (nfqws2RemoteValidationInflight.has(normalized)) {
    return nfqws2RemoteValidationInflight.get(normalized);
  }

  const validationTask = fs
    .exec(NFQWS_VALIDATION_COMMAND, [
      "validate_nfqws2_strategy_json",
      normalized,
    ])
    .then((result) => {
      const payload = JSON.parse(
        (result && result.stdout ? result.stdout : "{}").trim() || "{}",
      );
      return cacheNfqws2RemoteValidation(normalized, {
        valid: payload.valid === true,
        message: payload.message || "",
        needle: payload.needle || "",
        needles: Array.isArray(payload.needles)
          ? payload.needles.filter(Boolean)
          : payload.needle
            ? [payload.needle]
            : [],
      });
    })
    .catch((error) =>
      cacheNfqws2RemoteValidation(
        normalized,
        buildNfqws2RemoteValidationFallback(error),
      ),
    )
    .finally(() => {
      nfqws2RemoteValidationInflight.delete(normalized);
    });

  nfqws2RemoteValidationInflight.set(normalized, validationTask);
  return validationTask;
}

function getNfqws2ForbiddenTokenInfo(token, index, nextToken) {
  const configFileMessage = _(
    "External nfqws2 config files bypass Forkop queue management and explicit validation.",
  );
  const hostSelectionMessage = _(
    "Resource selection by hostname inside nfqws2 is not supported here; sing-box selects resources before NFQUEUE.",
  );
  const ipSelectionMessage = _(
    "Resource selection by IP or CIDR inside nfqws2 is not supported here; sing-box selects resources before NFQUEUE.",
  );
  const placeholderMessage = _(
    "Zapret2 hostlist templates are not supported here because Forkop does not expand them for per-rule NFQWS2 strategies.",
  );
  const queueMessage = _(
    "The NFQUEUE number is assigned by Forkop for each rule and must not be overridden here.",
  );
  const fwmarkMessage = _(
    "The desync fwmark is managed by Forkop for loop prevention and must not be overridden here.",
  );
  const fuzzMessage = _(
    "Fuzzing is not supported here because Forkop needs deterministic runtime validation.",
  );
  const interceptMessage = _(
    "Disabling interception is incompatible with action=zapret2 because Forkop sends matched traffic through NFQUEUE.",
  );
  const daemonMessage = _(
    "Forkop manages the nfqws2 process lifecycle itself, so daemon mode is not allowed here.",
  );
  const dryRunMessage = _(
    "This field must start a working nfqws2 strategy; --dry-run exits immediately and is not allowed here.",
  );
  const versionMessage = _(
    "This field must start a working nfqws2 strategy; --version exits immediately and is not allowed here.",
  );

  if (index === 0 && (token.startsWith("@") || token.startsWith("$"))) {
    return {
      reason: configFileMessage,
      captureNextValue: false,
    };
  }

  if (token === "<HOSTLIST>" || token === "<HOSTLIST_NOAUTO>") {
    return {
      reason: placeholderMessage,
      captureNextValue: false,
    };
  }

  if (
    token === "--hostlist" ||
    token.startsWith("--hostlist=") ||
    token === "--hostlist-domains" ||
    token.startsWith("--hostlist-domains=") ||
    token === "--hostlist-exclude" ||
    token.startsWith("--hostlist-exclude=") ||
    token === "--hostlist-exclude-domains" ||
    token.startsWith("--hostlist-exclude-domains=") ||
    token === "--hostlist-auto" ||
    token.startsWith("--hostlist-auto=") ||
    token === "--hostlist-auto-fail-threshold" ||
    token.startsWith("--hostlist-auto-fail-threshold=") ||
    token === "--hostlist-auto-fail-time" ||
    token.startsWith("--hostlist-auto-fail-time=") ||
    token === "--hostlist-auto-retrans-threshold" ||
    token.startsWith("--hostlist-auto-retrans-threshold=") ||
    token === "--hostlist-auto-debug" ||
    token.startsWith("--hostlist-auto-debug=") ||
    token === "--hostlist-auto-retrans-reset" ||
    token.startsWith("--hostlist-auto-retrans-reset=")
  ) {
    return {
      reason: hostSelectionMessage,
      captureNextValue: !token.includes("="),
    };
  }

  if (
    token === "--ipset" ||
    token.startsWith("--ipset=") ||
    token === "--ipset-ip" ||
    token.startsWith("--ipset-ip=") ||
    token === "--ipset-exclude" ||
    token.startsWith("--ipset-exclude=") ||
    token === "--ipset-exclude-ip" ||
    token.startsWith("--ipset-exclude-ip=")
  ) {
    return {
      reason: ipSelectionMessage,
      captureNextValue: !token.includes("="),
    };
  }

  if (token === "--qnum" || token.startsWith("--qnum=")) {
    return {
      reason: queueMessage,
      captureNextValue: !token.includes("="),
    };
  }

  if (
    token === "--fwmark" ||
    token.startsWith("--fwmark=") ||
    token === "--dpi-desync-fwmark" ||
    token.startsWith("--dpi-desync-fwmark=")
  ) {
    return {
      reason: fwmarkMessage,
      captureNextValue: !token.includes("="),
    };
  }

  if (token === "--fuzz" || token.startsWith("--fuzz=")) {
    return {
      reason: fuzzMessage,
      captureNextValue: !token.includes("="),
    };
  }

  if (
    token === "--intercept=0" ||
    token === "--intercept=false" ||
    token === "--intercept=no" ||
    (token === "--intercept" && nextToken && nextToken.value === "0")
  ) {
    return {
      reason: interceptMessage,
      captureNextValue: token === "--intercept",
    };
  }

  if (token === "--daemon") {
    return {
      reason: daemonMessage,
      captureNextValue: false,
    };
  }

  if (token === "--dry-run") {
    return {
      reason: dryRunMessage,
      captureNextValue: false,
    };
  }

  if (token === "--version") {
    return {
      reason: versionMessage,
      captureNextValue: false,
    };
  }

  return null;
}

function buildNfqws2LocalAnalysis(value) {
  const text = value ? `${value}` : "";
  if (!text.trim().length) {
    return {
      valid: false,
      message: _("NFQWS2 strategy cannot be empty"),
      annotations: [],
    };
  }

  const tokens = parseNfqwsRuntimeTokens(text);
  const annotationMap = new Map();
  const errors = [];

  for (let index = 0; index < tokens.length; ) {
    const token = tokens[index];
    const bareToken = token.value.includes("=")
      ? token.value.slice(0, token.value.indexOf("="))
      : token.value;
    const nextToken = tokens[index + 1] || null;

    const forbidden = getNfqws2ForbiddenTokenInfo(
      token.value,
      index,
      nextToken,
    );
    if (forbidden) {
      addAnnotationIssue(annotationMap, token, forbidden.reason);

      let displayToken = token.value;

      if (
        forbidden.captureNextValue &&
        nextToken &&
        !nextToken.value.startsWith("--")
      ) {
        addAnnotationIssue(annotationMap, nextToken, forbidden.reason);
        displayToken = `${displayToken} ${nextToken.value}`;
        index += 2;
      } else {
        index += 1;
      }

      errors.push(`${displayToken}: ${forbidden.reason}`);
      continue;
    }

    if (!token.value.startsWith("--")) {
      const reason = _(
        "Unexpected standalone token. Use explicit flags such as --name or --name=value.",
      );
      addAnnotationIssue(annotationMap, token, reason);
      errors.push(`${token.value}: ${reason}`);
      index += 1;
      continue;
    }

    const mode = getNfqws2OptionArgumentMode(bareToken);
    if (mode === "unknown") {
      const reason = _("Unknown NFQWS2 flag.");
      addAnnotationIssue(annotationMap, token, reason);
      errors.push(`${token.value}: ${reason}`);
      index += 1;
      continue;
    }

    if (mode === "none") {
      if (token.value.includes("=")) {
        const reason = _("This flag does not accept a value.");
        addAnnotationIssue(annotationMap, token, reason);
        errors.push(`${token.value}: ${reason}`);
      }

      index += 1;
      continue;
    }

    if (mode === "optional") {
      if (
        nextToken &&
        !token.value.includes("=") &&
        !nextToken.value.startsWith("--")
      ) {
        const reason = _(
          "Optional values must be attached with '=' here; a separate token would be ignored by nfqws2.",
        );
        addAnnotationIssue(annotationMap, token, reason);
        addAnnotationIssue(annotationMap, nextToken, reason);
        errors.push(`${token.value} ${nextToken.value}: ${reason}`);
        index += 2;
      } else {
        index += 1;
      }

      continue;
    }

    if (!token.value.includes("=")) {
      if (!nextToken || nextToken.value.startsWith("--")) {
        const reason = _("This option requires a value.");
        addAnnotationIssue(annotationMap, token, reason);
        errors.push(`${token.value}: ${reason}`);
        index += 1;
        continue;
      }

      index += 2;
      continue;
    }

    index += 1;
  }

  if (!errors.length) {
    return { valid: true, message: "", annotations: [] };
  }

  return {
    valid: false,
    message: [getValidationHeaderText(), ...errors].join("\n"),
    annotations: finalizeAnnotations(annotationMap),
  };
}

function analyzeNfqws2Strategy(value) {
  const localAnalysis = buildNfqws2LocalAnalysis(value);
  if (!localAnalysis.valid) {
    return localAnalysis;
  }

  const remoteValidation = getCachedNfqws2RemoteValidation(value);
  if (!remoteValidation || remoteValidation.valid) {
    return localAnalysis;
  }

  const text = value ? `${value}` : "";
  const tokens = parseNfqwsRuntimeTokens(text);
  const annotationMap = new Map();

  localAnalysis.annotations.forEach((annotation) =>
    addAnnotationIssue(annotationMap, annotation, annotation.message),
  );
  addNfqwsRemoteValidationAnnotations(annotationMap, tokens, remoteValidation);

  return {
    valid: false,
    message: [getValidationHeaderText(), remoteValidation.message].join("\n"),
    annotations: finalizeAnnotations(annotationMap),
  };
}

function normalizeByedpiStrategyWhitespace(value) {
  return value ? `${value}`.replace(/\s+/g, " ").trim() : "";
}

function normalizeByedpiStrategyValue(value) {
  const normalized = normalizeByedpiStrategyWhitespace(value);
  return normalized.length ? normalized : BYEDPI_DEFAULT_CMD_OPTS;
}

function getCachedByedpiRemoteValidation(value) {
  const normalized = normalizeByedpiStrategyValue(value);
  return normalized.length
    ? byedpiRemoteValidationCache.get(normalized) || null
    : null;
}

function cacheByedpiRemoteValidation(value, result) {
  const normalized = normalizeByedpiStrategyValue(value);
  if (!normalized.length) {
    return result;
  }

  const cached = {
    valid: result && result.valid === true,
    message: result && result.message ? `${result.message}` : "",
    needle: result && result.needle ? `${result.needle}` : "",
    needles:
      result && Array.isArray(result.needles)
        ? result.needles.filter(Boolean).map((item) => `${item}`)
        : result && result.needle
          ? [`${result.needle}`]
          : [],
  };

  byedpiRemoteValidationCache.set(normalized, cached);
  return cached;
}

function buildByedpiRemoteValidationFallback(error) {
  const message =
    error && error.message
      ? `${error.message}`
      : _("Unable to validate the ByeDPI strategy through the backend parser.");

  return {
    valid: false,
    message: _("Backend validation failed: %s").format(message),
    needle: "",
    needles: [],
  };
}

function validateByedpiStrategyRemotely(value) {
  const normalized = normalizeByedpiStrategyValue(value);

  if (!normalized.length) {
    return Promise.resolve({
      valid: true,
      message: "",
      needle: "",
      needles: [],
    });
  }

  if (byedpiRemoteValidationCache.has(normalized)) {
    return Promise.resolve(byedpiRemoteValidationCache.get(normalized));
  }

  if (byedpiRemoteValidationInflight.has(normalized)) {
    return byedpiRemoteValidationInflight.get(normalized);
  }

  const validationTask = fs
    .exec(NFQWS_VALIDATION_COMMAND, [
      "validate_byedpi_strategy_json",
      normalized,
    ])
    .then((result) => {
      const payload = JSON.parse(
        (result && result.stdout ? result.stdout : "{}").trim() || "{}",
      );
      return cacheByedpiRemoteValidation(normalized, {
        valid: payload.valid === true,
        message: payload.message || "",
        needle: payload.needle || "",
        needles: Array.isArray(payload.needles)
          ? payload.needles.filter(Boolean)
          : payload.needle
            ? [payload.needle]
            : [],
      });
    })
    .catch((error) =>
      cacheByedpiRemoteValidation(
        normalized,
        buildByedpiRemoteValidationFallback(error),
      ),
    )
    .finally(() => {
      byedpiRemoteValidationInflight.delete(normalized);
    });

  byedpiRemoteValidationInflight.set(normalized, validationTask);
  return validationTask;
}

function getByedpiShortOptionName(token) {
  return token.length > 2 ? token.slice(0, 2) : token;
}

function byedpiTokenLooksLikeOption(token) {
  return /^--.+/.test(token) || /^-[A-Za-z].*/.test(token);
}

function getByedpiControlledTokenInfo(token) {
  const listenMessage = _(
    "ByeDPI listen address and port are assigned by Forkop and must not be set in the strategy.",
  );
  const transparentMessage = _(
    "Transparent proxy mode is incompatible with action=byedpi because Forkop connects to ciadpi through SOCKS.",
  );
  const daemonMessage = _(
    "Forkop manages the ciadpi process lifecycle itself, so daemon mode is not allowed here.",
  );
  const pidfileMessage = _(
    "Forkop manages ciadpi pid files itself, so pidfile options are not allowed here.",
  );
  const exitMessage = _(
    "This field must start a working ciadpi strategy; help/version options exit immediately and are not allowed here.",
  );

  if (
    token === "--ip" ||
    token.startsWith("--ip=") ||
    token === "-i" ||
    /^-i.+/.test(token) ||
    token === "--port" ||
    token.startsWith("--port=") ||
    token === "-p" ||
    /^-p.+/.test(token)
  ) {
    return {
      reason: listenMessage,
      captureNextValue:
        token === "--ip" ||
        token === "-i" ||
        token === "--port" ||
        token === "-p",
    };
  }

  if (token === "--transparent" || token === "-E" || /^-E.+/.test(token)) {
    return {
      reason: transparentMessage,
      captureNextValue: false,
    };
  }

  if (token === "--daemon" || token === "-D" || /^-D.+/.test(token)) {
    return {
      reason: daemonMessage,
      captureNextValue: false,
    };
  }

  if (
    token === "--pidfile" ||
    token.startsWith("--pidfile=") ||
    token === "-w" ||
    /^-w.+/.test(token)
  ) {
    return {
      reason: pidfileMessage,
      captureNextValue: token === "--pidfile" || token === "-w",
    };
  }

  if (
    token === "--help" ||
    token === "-h" ||
    /^-h.+/.test(token) ||
    token === "--version" ||
    token === "-v" ||
    /^-v.+/.test(token)
  ) {
    return {
      reason: exitMessage,
      captureNextValue: false,
    };
  }

  return null;
}

function validateByedpiStrategyToken(token, nextToken) {
  const controlled = getByedpiControlledTokenInfo(token);
  if (controlled) {
    return {
      valid: false,
      reason: controlled.reason,
      captureNextValue: controlled.captureNextValue,
    };
  }

  if (/^--[^=]+=/.test(token)) {
    const base = token.split("=", 1)[0];
    const value = token.slice(base.length + 1);

    if (BYEDPI_LONG_VALUE_OPTIONS.has(base)) {
      return value.length
        ? { valid: true, consumeNext: false }
        : {
            valid: false,
            reason: _("ByeDPI option requires a value: %s").format(base),
            captureNextValue: false,
          };
    }

    if (BYEDPI_LONG_FLAG_OPTIONS.has(base)) {
      return {
        valid: false,
        reason: _("ByeDPI option does not accept a value: %s").format(base),
        captureNextValue: false,
      };
    }

    return {
      valid: false,
      reason: _("Unknown ByeDPI option: %s").format(base),
      captureNextValue: false,
    };
  }

  if (/^--.+/.test(token)) {
    if (BYEDPI_LONG_VALUE_OPTIONS.has(token)) {
      return nextToken && !byedpiTokenLooksLikeOption(nextToken)
        ? { valid: true, consumeNext: true }
        : {
            valid: false,
            reason: _("ByeDPI option requires a value: %s").format(token),
            captureNextValue: false,
          };
    }

    if (BYEDPI_LONG_FLAG_OPTIONS.has(token)) {
      return { valid: true, consumeNext: false };
    }

    return {
      valid: false,
      reason: _("Unknown ByeDPI option: %s").format(token),
      captureNextValue: false,
    };
  }

  if (/^-./.test(token)) {
    if (token === "-") {
      return {
        valid: false,
        reason: _("Unexpected ByeDPI strategy argument: %s").format(token),
        captureNextValue: false,
      };
    }

    const short = getByedpiShortOptionName(token);
    const compactValue = token.slice(short.length);

    if (BYEDPI_SHORT_VALUE_OPTIONS.has(short)) {
      if (token === short) {
        return nextToken && !byedpiTokenLooksLikeOption(nextToken)
          ? { valid: true, consumeNext: true }
          : {
              valid: false,
              reason: _("ByeDPI option requires a value: %s").format(short),
              captureNextValue: false,
            };
      }

      return compactValue.length
        ? { valid: true, consumeNext: false }
        : {
            valid: false,
            reason: _("ByeDPI option requires a value: %s").format(short),
            captureNextValue: false,
          };
    }

    if (BYEDPI_SHORT_FLAG_OPTIONS.has(short)) {
      return token === short
        ? { valid: true, consumeNext: false }
        : {
            valid: false,
            reason: _(
              "ByeDPI option does not accept a compact value: %s",
            ).format(short),
            captureNextValue: false,
          };
    }

    return {
      valid: false,
      reason: _("Unknown ByeDPI option: %s").format(short),
      captureNextValue: false,
    };
  }

  return {
    valid: false,
    reason: _("Unexpected ByeDPI strategy argument: %s").format(token),
    captureNextValue: false,
  };
}

function buildByedpiLocalAnalysis(value) {
  const text = value ? `${value}` : "";
  if (!text.trim().length) {
    return {
      valid: false,
      message: _("ByeDPI strategy cannot be empty"),
      annotations: [],
    };
  }

  const tokens = parseNfqwsRuntimeTokens(text);
  const annotationMap = new Map();
  const errors = [];

  for (let index = 0; index < tokens.length; ) {
    const token = tokens[index];
    const nextToken = tokens[index + 1] || null;
    const tokenValidation = validateByedpiStrategyToken(
      token.value,
      nextToken ? nextToken.value : null,
    );

    if (tokenValidation.valid) {
      index += tokenValidation.consumeNext ? 2 : 1;
      continue;
    }

    addAnnotationIssue(annotationMap, token, tokenValidation.reason);
    let displayToken = token.value;

    if (
      tokenValidation.captureNextValue &&
      nextToken &&
      !nextToken.value.startsWith("-")
    ) {
      addAnnotationIssue(annotationMap, nextToken, tokenValidation.reason);
      displayToken = `${displayToken} ${nextToken.value}`;
      index += 2;
    } else {
      index += 1;
    }

    errors.push(`${displayToken}: ${tokenValidation.reason}`);
  }

  if (!errors.length) {
    return { valid: true, message: "", annotations: [] };
  }

  return {
    valid: false,
    message: [getValidationHeaderText(), ...errors].join("\n"),
    annotations: finalizeAnnotations(annotationMap),
  };
}

function analyzeByedpiStrategy(value) {
  const localAnalysis = buildByedpiLocalAnalysis(value);
  if (!localAnalysis.valid) {
    return localAnalysis;
  }

  const remoteValidation = getCachedByedpiRemoteValidation(value);
  if (!remoteValidation || remoteValidation.valid) {
    return localAnalysis;
  }

  const text = value ? `${value}` : "";
  const tokens = parseNfqwsRuntimeTokens(text);
  const annotationMap = new Map();

  localAnalysis.annotations.forEach((annotation) =>
    addAnnotationIssue(annotationMap, annotation, annotation.message),
  );
  addNfqwsRemoteValidationAnnotations(annotationMap, tokens, remoteValidation);

  return {
    valid: false,
    message: [getValidationHeaderText(), remoteValidation.message].join("\n"),
    annotations: finalizeAnnotations(annotationMap),
  };
}

function zapret2Choice(items) {
  return items[Math.floor(Math.random() * items.length)];
}

function zapret2Maybe(chance, value) {
  return Math.random() < chance ? value : "";
}

function zapret2Shuffle(items) {
  const copy = items.slice();
  for (let index = copy.length - 1; index > 0; index -= 1) {
    const swap = Math.floor(Math.random() * (index + 1));
    const current = copy[index];
    copy[index] = copy[swap];
    copy[swap] = current;
  }
  return copy;
}

function zapret2Fake(blob, extra) {
  const parts = [`fake:blob=${blob}`];
  extra.forEach((part) => {
    if (part) {
      parts.push(part);
    }
  });
  return parts.join(":");
}

function zapret2TcpCut(positions, pattern, withHost) {
  const kinds = [
    "multisplit",
    "multidisorder",
    "fakedsplit",
    "fakeddisorder",
    "tcpseg",
  ];
  if (withHost) {
    kinds.push("hostfakesplit");
  }
  const kind = zapret2Choice(kinds);
  if (kind === "hostfakesplit") {
    return `hostfakesplit:host=${zapret2Choice(["com", "vk.com"])}:midhost=midsld`;
  }
  if (kind === "tcpseg") {
    const range = withHost
      ? zapret2Choice(["1,midsld", "host,endhost"])
      : zapret2Choice(["1,midsld", "1,sniext+1"]);
    return `tcpseg:pos=${range}`;
  }
  const single = positions.filter((pos) => !pos.includes(","));
  const pos =
    kind === "fakedsplit" || kind === "fakeddisorder"
      ? zapret2Choice(single.length ? single : ["2"])
      : zapret2Choice(positions);
  const parts = [`${kind}:pos=${pos}`];
  if (kind === "multisplit" || kind === "multidisorder") {
    const fool = zapret2Maybe(0.45, "tcp_md5");
    if (fool) {
      parts.push(fool);
    }
    if (Math.random() < 0.35) {
      parts.push(`seqovl=${zapret2Choice(["1", "2", "5"])}`);
      if (pattern && Math.random() < 0.5) {
        parts.push("seqovl_pattern=0x1603030000");
      }
    }
  }
  return parts.join(":");
}

function zapret2TlsProfile() {
  const early = [];
  if (Math.random() < 0.35) {
    early.push(
      `wssize:wsize=${zapret2Choice(["1", "2"])}:scale=${zapret2Choice(["2", "6"])}`,
    );
  }
  if (Math.random() < 0.35) {
    early.push(
      zapret2Fake("fake_default_tls", [
        zapret2Maybe(0.5, "tcp_md5"),
        `tls_mod=${zapret2Choice(["rnd", "rnd,rndsni"])}`,
      ]).replace(/^fake:/, "syndata:"),
    );
  }
  if (Math.random() < 0.25) {
    early.push(`oob:char=${zapret2Choice(["a", "Z"])}`);
  }
  const flags = ["--filter-tcp=443"];
  if (!early.length) {
    flags.push("--filter-l7=tls");
  }
  early.forEach((call) => {
    flags.push(`--lua-desync=${call}`);
  });
  flags.push("--payload=tls_client_hello");
  const tlsFake = zapret2Maybe(
    0.8,
    zapret2Fake("fake_default_tls", [
      zapret2Maybe(0.7, "tcp_md5"),
      zapret2Maybe(
        0.4,
        zapret2Choice(["tcp_seq=-10000", "tcp_seq=-2000", "tcp_ack=-66000"]),
      ),
      zapret2Maybe(0.35, `repeats=${zapret2Choice(["6", "11", "12"])}`),
      zapret2Maybe(0.3, "badsum"),
      zapret2Maybe(0.25, "tcp_flags_unset=ack"),
      zapret2Maybe(0.2, "ip6_hopbyhop"),
      zapret2Maybe(
        0.5,
        `tls_mod=${zapret2Choice([
          "rnd",
          "rnd,dupsid",
          "rnd,rndsni",
          "rnd,rndsni,dupsid",
          "rnd,rndsni,dupsid,padencap",
        ])}`,
      ),
    ]),
  );
  if (tlsFake) {
    flags.push(`--lua-desync=${tlsFake}`);
  }
  flags.push(
    `--lua-desync=${zapret2TcpCut(["2", "midsld", "1,midsld", "1,sniext+1", "sniext+1"], true, true)}`,
  );
  return flags.join(" ");
}

function zapret2HttpProfile() {
  const early = Math.random() < 0.3;
  const flags = ["--filter-tcp=80"];
  if (!early) {
    flags.push("--filter-l7=http");
  } else {
    flags.push(
      `--lua-desync=wssize:wsize=${zapret2Choice(["1", "2"])}:scale=6`,
    );
  }
  flags.push("--payload=http_req");
  if (Math.random() < 0.4) {
    flags.push(
      `--lua-desync=http_hostcase:spell=${zapret2Choice(["hOsT", "HoSt", "HOST"])}`,
    );
  }
  if (Math.random() < 0.3) {
    flags.push("--lua-desync=http_domcase");
  }
  flags.push(
    `--lua-desync=${zapret2Fake("fake_default_http", [
      zapret2Maybe(0.7, "tcp_md5"),
      zapret2Maybe(0.3, `repeats=${zapret2Choice(["6", "11"])}`),
      zapret2Maybe(0.25, "badsum"),
    ])}`,
  );
  flags.push(
    `--lua-desync=${zapret2TcpCut(["method+2", "host", "host+1", "midsld"], false, true)}`,
  );
  if (Math.random() < 0.25) {
    flags.push("--lua-desync=http_methodeol");
  }
  return flags.join(" ");
}

function zapret2QuicProfile() {
  const flags = [
    "--filter-udp=443",
    "--filter-l7=quic",
    "--payload=quic_initial",
    `--lua-desync=${zapret2Fake("fake_default_quic", [
      zapret2Maybe(0.7, `repeats=${zapret2Choice(["6", "11"])}`),
      zapret2Maybe(0.4, "ip_ttl=1:ip6_ttl=1"),
      zapret2Maybe(0.25, "ip6_hopbyhop"),
    ])}`,
  ];
  if (Math.random() < 0.45) {
    flags.push(
      `--lua-desync=udplen:increment=${zapret2Choice(["-2", "2", "4"])}`,
    );
  }
  return flags.join(" ");
}

function generateZapret2Strategy() {
  const parts = [zapret2TlsProfile()];
  if (Math.random() < 0.7) {
    parts.push(zapret2HttpProfile());
  }
  if (Math.random() < 0.5) {
    parts.push(zapret2QuicProfile());
  }
  return zapret2Shuffle(parts).join(" --new ");
}

function zapret2PresetIndex(value) {
  const text = normalizeNfqwsStrategyWhitespace(value);
  for (let index = 0; index < ZAPRET2_PRESETS.length; index += 1) {
    if (normalizeNfqwsStrategyWhitespace(ZAPRET2_PRESETS[index][1]) === text) {
      return String(index);
    }
  }
  return "custom";
}

function zapret2StrategyProfiles(value) {
  const text = String(value || "").trim();
  if (!text) {
    return [];
  }
  return text.split(/\s+--new\s+/).map((chunk) => {
    const l7 = (chunk.match(/--filter-l7=([a-z0-9_]+)/) || [])[1] || "";
    const tcp = (chunk.match(/--filter-tcp=(\d+)/) || [])[1] || "";
    const udp = (chunk.match(/--filter-udp=(\d+)/) || [])[1] || "";
    let proto = l7 === "tls" || l7 === "http" || l7 === "quic" ? l7 : "";
    if (!proto) {
      if (tcp === "80") {
        proto = "http";
      } else if (tcp === "443") {
        proto = "tls";
      } else if (udp === "443") {
        proto = "quic";
      }
    }
    const kinds = [];
    const pattern = /--lua-desync=([a-z0-9_]+)/g;
    let found = pattern.exec(chunk);
    while (found) {
      kinds.push(found[1]);
      found = pattern.exec(chunk);
    }
    const has = (name) => kinds.indexOf(name) >= 0;
    return {
      proto,
      fake: has("fake"),
      cut:
        has("multisplit") ||
        has("multidisorder") ||
        has("fakedsplit") ||
        has("hostfakesplit"),
      udplen: has("udplen"),
      wsize: has("wssize"),
      syndata: has("syndata"),
      httpcase: has("http_hostcase") || has("http_domcase"),
      outside: has("oob"),
    };
  });
}

function zapret2JoinList(parts) {
  if (parts.length <= 1) {
    return parts[0] || "";
  }
  const last = parts[parts.length - 1];
  const head = parts.slice(0, -1).join(", ");
  return _("%s and %s").replace("%s", head).replace("%s", last);
}

function zapret2ExtraSentence(parts, hasMain) {
  if (!parts.length) {
    return "";
  }
  const body = zapret2JoinList(parts);
  if (hasMain) {
    return _("Also %s.").replace("%s", body);
  }
  return body.charAt(0).toUpperCase() + body.slice(1) + ".";
}

function describeZapret2Strategy(value) {
  const flags = { tls: null, http: null, quic: null };
  let sawWindow = false;
  let sawFirstPacket = false;
  let sawHttpCase = false;
  let sawOutside = false;
  zapret2StrategyProfiles(value).forEach((profile) => {
    sawWindow = sawWindow || profile.wsize;
    sawFirstPacket = sawFirstPacket || profile.syndata;
    sawHttpCase = sawHttpCase || profile.httpcase;
    sawOutside = sawOutside || profile.outside;
    if (!profile.proto || !flags.hasOwnProperty(profile.proto)) {
      return;
    }
    const current = flags[profile.proto] || {
      fake: false,
      cut: false,
      udplen: false,
    };
    current.fake = current.fake || profile.fake;
    current.cut = current.cut || profile.cut;
    current.udplen = current.udplen || profile.udplen;
    flags[profile.proto] = current;
  });
  const tls = flags.tls;
  const http = flags.http;
  const quic = flags.quic;
  const tlsCut = tls && tls.fake && tls.cut;
  const httpCut = http && http.fake && http.cut;
  let main = "";
  if (tlsCut && httpCut && quic && quic.fake) {
    main = _(
      "Fakes and cuts both a plain HTTP request and TLS. Also sends a fake for QUIC.",
    );
  } else if (tlsCut && httpCut && !quic) {
    main = _("Fakes and cuts both a plain HTTP request and TLS.");
  } else if (tlsCut && quic && quic.fake && !http) {
    main = _("Fakes TLS and cuts it. Also sends a fake for QUIC.");
  } else {
    const parts = [];
    if (tlsCut) {
      parts.push(_("Fakes the first TLS message and cuts it into pieces."));
    } else if (tls && tls.cut) {
      parts.push(_("Cuts the first TLS message into pieces."));
    } else if (tls && tls.fake) {
      parts.push(_("Fakes the first TLS message."));
    }
    if (httpCut) {
      parts.push(_("Fakes and cuts a plain HTTP request."));
    } else if (http && http.cut) {
      parts.push(_("Cuts a plain HTTP request."));
    } else if (http && http.fake) {
      parts.push(_("Fakes a plain HTTP request."));
    }
    if (quic && quic.fake) {
      parts.push(
        parts.length
          ? _("Also sends a fake for QUIC.")
          : _("Sends a fake for QUIC."),
      );
    } else if (quic && quic.udplen) {
      parts.push(_("Changes the QUIC packet length."));
    }
    main = parts.join(" ");
  }
  if (main && quic && quic.fake && quic.udplen) {
    main = main + " " + _("Also changes the QUIC packet length.");
  }
  const extras = [];
  if (sawWindow) {
    extras.push(_("changes the TCP window"));
  }
  if (sawFirstPacket) {
    extras.push(_("puts data in the first packet"));
  }
  if (sawHttpCase) {
    extras.push(_("changes the HTTP letter case"));
  }
  if (sawOutside) {
    extras.push(_("adds a letter outside the packet"));
  }
  const extra = zapret2ExtraSentence(extras, !!main);
  if (main && extra) {
    return main + " " + extra;
  }
  return main || extra || _("Could not tell what this strategy does.");
}

function syncZapret2StrategySelect(select, textarea) {
  select.value = zapret2PresetIndex(textarea.value);
}

function setZapret2StrategyText(textarea, value) {
  textarea.value = value;
  textarea.dispatchEvent(new Event("input", { bubbles: true }));
  textarea.dispatchEvent(new Event("change", { bubbles: true }));
}

function mountZapret2StrategyField(node) {
  const textarea =
    node && typeof node.querySelector === "function"
      ? node.querySelector("textarea")
      : null;
  if (!node || !textarea || textarea.dataset.z2tools === "1") {
    return node;
  }
  textarea.dataset.z2tools = "1";

  if (!document.getElementById("fkp-z2-tools-style")) {
    const style = E("style", { id: "fkp-z2-tools-style" });
    style.textContent =
      ".fkp-z2-tools{display:flex;flex-wrap:wrap;gap:8px;margin:0 0 8px;align-items:center}" +
      ".fkp-z2-tools select{flex:1 1 220px;font-weight:normal;max-width:100%}" +
      ".fkp-z2-hint{margin:6px 0 0}";
    document.head.appendChild(style);
  }

  const select = E("select", { class: "cbi-input-select" });
  select.appendChild(E("option", { value: "custom" }, _("Custom strategy")));
  ZAPRET2_PRESETS.forEach((preset, index) => {
    select.appendChild(E("option", { value: String(index) }, _(preset[0])));
  });
  select.addEventListener("change", () => {
    if (!/^\d+$/.test(select.value)) {
      syncZapret2StrategySelect(select, textarea);
      return;
    }
    const preset = ZAPRET2_PRESETS[Number(select.value)];
    if (!preset) {
      syncZapret2StrategySelect(select, textarea);
      return;
    }
    setZapret2StrategyText(textarea, preset[1]);
  });
  textarea.addEventListener("input", () => {
    syncZapret2StrategySelect(select, textarea);
    hint.textContent = describeZapret2Strategy(textarea.value);
  });
  syncZapret2StrategySelect(select, textarea);
  const hint = E("div", { class: "cbi-value-description fkp-z2-hint" });
  hint.textContent = describeZapret2Strategy(textarea.value);

  const button = E(
    "button",
    {
      class: "cbi-button cbi-button-action",
      type: "button",
      click: (event) => {
        event.preventDefault();
        setZapret2StrategyText(textarea, generateZapret2Strategy());
      },
    },
    _("Generate a strategy"),
  );

  // The textarea must stay the first child of LuCI's widget node.
  // Save reads that node; moving the field out makes the value look empty.
  return E("div", {}, [
    E("div", { class: "fkp-z2-tools" }, [select, button]),
    node,
    hint,
  ]);
}

function configureTextareaOption(option, analyzer, remoteValidationAttacher) {
  const originalRenderWidget = option.renderWidget;

  option.renderWidget = function (section_id, option_index, cfgvalue) {
    const node = originalRenderWidget.call(
      this,
      section_id,
      option_index,
      cfgvalue,
    );
    const textarea =
      node && typeof node.querySelector === "function"
        ? node.querySelector("textarea")
        : node;

    if (textarea) {
      applyTextareaInputAttributes(textarea);
      textarea.addEventListener("input", () => {
        node.dispatchEvent(new CustomEvent("widget-change", { bubbles: true }));
      });
      if (typeof analyzer === "function") {
        attachAnnotatedTextarea(textarea, analyzer);
      }
      if (typeof remoteValidationAttacher === "function") {
        remoteValidationAttacher(this, section_id, textarea);
      }
    }

    return node;
  };
}

function getOptionTextarea(option, section_id) {
  const field =
    typeof option.map.findElement === "function"
      ? option.map.findElement("data-field", option.cbid(section_id))
      : null;

  if (field && typeof field.querySelector === "function") {
    return field.querySelector("textarea");
  }

  const elem =
    typeof option.getUIElement === "function"
      ? option.getUIElement(section_id)
      : null;
  const node = elem && elem.node ? elem.node : null;

  if (node && node.nodeName === "TEXTAREA") {
    return node;
  }

  return node && typeof node.querySelector === "function"
    ? node.querySelector("textarea")
    : null;
}

function rejectStrategyValidation(option, section_id, message) {
  const title = option.stripTags(option.title).trim();
  const error = message || option.getValidationError(section_id) || "";

  return Promise.reject(
    new TypeError(
      `${_('Option "%s" contains an invalid input value.').format(title || option.option)} ${error}`,
    ),
  );
}

function parseStrategyWithRemoteValidation(section_id, config) {
  const active = this.isActive(section_id);

  if (active) {
    if (typeof this.triggerValidation === "function") {
      this.triggerValidation(section_id);
    }

    if (!this.isValid(section_id)) {
      return rejectStrategyValidation(
        this,
        section_id,
        this.getValidationError(section_id),
      );
    }

    const cval = this.cfgvalue(section_id);
    const fval = this.formvalue(section_id);
    const cvalString = cval == null ? "" : `${cval}`;
    const fvalString = fval == null ? "" : `${fval}`;
    const shouldWrite = this.forcewrite || cvalString !== fvalString;

    if (!shouldWrite) {
      return Promise.resolve();
    }

    return config.remoteValidate(fvalString).then((result) => {
      const textarea = getOptionTextarea(this, section_id);

      if (textarea) {
        refreshAnnotatedTextareaValidation(this, section_id, textarea);
      }

      if (typeof this.triggerValidation === "function") {
        this.triggerValidation(section_id);
      }

      if (!result || result.valid !== true) {
        return rejectStrategyValidation(
          this,
          section_id,
          result && result.message ? result.message : config.invalidMessage,
        );
      }

      return Promise.resolve(this.write(section_id, fvalString));
    });
  }

  if (!this.retain) {
    return Promise.resolve(this.remove(section_id));
  }

  return Promise.resolve();
}

function parseNfqwsStrategyOnSave(section_id) {
  return parseStrategyWithRemoteValidation.call(this, section_id, {
    remoteValidate: validateNfqwsStrategyRemotely,
    invalidMessage: _(
      "Unable to validate the NFQWS strategy through the backend parser.",
    ),
  });
}

function parseNfqws2StrategyOnSave(section_id) {
  return parseStrategyWithRemoteValidation.call(this, section_id, {
    remoteValidate: validateNfqws2StrategyRemotely,
    invalidMessage: _(
      "Unable to validate the NFQWS2 strategy through the backend parser.",
    ),
  });
}

function addDynamicConditionField(section, config) {
  const o = section.taboption(
    "conditions",
    form.DynamicList,
    config.key,
    config.label,
    config.description,
  );

  o.modalonly = true;
  if (config.placeholder) {
    o.placeholder = config.placeholder;
  }
  if (config.dynamicValidate) {
    o.validate = config.dynamicValidate;
  }

  o.load = function (section_id) {
    const values = getConfigListValues(section_id, config.key);
    if (values.length) {
      return values;
    }

    const legacyText = uci.get(UCI_PACKAGE, section_id, `${config.key}_text`);
    return legacyText ? main.parseValueList(legacyText) : [];
  };

  o.write = function (section_id, value) {
    writeListOption(section_id, config.key, value);
    uci.unset(UCI_PACKAGE, section_id, `${config.key}_text`);
    uci.unset(UCI_PACKAGE, section_id, `${config.key}_text_mode`);
  };

  return o;
}

function addLocalDeviceSubnetDynamicField(section, config) {
  const o = section.taboption(
    "conditions",
    form.DynamicList,
    config.key,
    config.label,
    config.description,
  );

  o.modalonly = true;
  o.placeholder = _("Device or IP");
  o.validate = function (_section_id, value) {
    if (!value || value.length === 0) {
      return true;
    }

    const resolved = localDevices.resolveLocalDeviceListValue(value);
    const validation = main.validateSubnet(resolved);
    return validation.valid ? true : validation.message;
  };
  o.load = function (section_id) {
    const values = getConfigListValues(section_id, config.key);
    if (values.length) {
      return values;
    }

    const legacyText = uci.get(UCI_PACKAGE, section_id, `${config.key}_text`);
    return legacyText ? main.parseValueList(legacyText) : [];
  };
  o.write = function (section_id, value) {
    const resolved = [];
    const seen = {};
    normalizeOptionValues(value).forEach((item) => {
      localDevices.resolveLocalDeviceListValues(item).forEach((ip) => {
        if (!ip || seen[ip]) {
          return;
        }
        seen[ip] = true;
        resolved.push(ip);
      });
    });
    writeListOption(section_id, config.key, resolved);
    uci.unset(UCI_PACKAGE, section_id, `${config.key}_text`);
    uci.unset(UCI_PACKAGE, section_id, `${config.key}_text_mode`);
  };
  o.renderWidget = function (section_id, _option_index, cfgvalue) {
    return localDevices.createLocalDeviceDynamicListWidget(
      this,
      section_id,
      cfgvalue,
    );
  };

  return o;
}

function addTextConditionField(section, config) {
  const optionName = config.optionName || `${config.key}_text`;
  const legacyTextOptionName =
    config.legacyTextOptionName || `${config.key}_text`;
  const o = section.taboption(
    "conditions",
    form.TextValue,
    optionName,
    config.label,
    config.description,
  );

  o.rows = 8;
  o.wrap = "soft";
  o.textarea = true;
  o.modalonly = true;
  if (config.textAnalyze) {
    o.validate = function (_section_id, value) {
      const analysis = config.textAnalyze(value);
      return analysis.valid ? true : analysis.message;
    };
  } else if (config.textValidate) {
    o.validate = config.textValidate;
  }
  configureTextareaOption(o, config.textAnalyze);

  o.load = function (section_id) {
    if (typeof config.loadText === "function") {
      return config.loadText(section_id);
    }

    const textValue =
      uci.get(UCI_PACKAGE, section_id, optionName) ||
      uci.get(UCI_PACKAGE, section_id, legacyTextOptionName);
    if (textValue) {
      return valuesToText(textValue);
    }

    return valuesToText(uci.get(UCI_PACKAGE, section_id, config.key));
  };

  o.write = function (section_id, value) {
    const normalized = value ? `${value}`.trim() : "";

    if (normalized.length) {
      uci.set(UCI_PACKAGE, section_id, optionName, normalized);
    } else {
      uci.unset(UCI_PACKAGE, section_id, optionName);
    }

    if (config.key !== optionName) {
      uci.unset(UCI_PACKAGE, section_id, config.key);
    }
    if (legacyTextOptionName !== optionName) {
      uci.unset(UCI_PACKAGE, section_id, legacyTextOptionName);
    }
    uci.unset(UCI_PACKAGE, section_id, `${config.key}_text_mode`);

    if (typeof config.afterWrite === "function") {
      config.afterWrite(section_id);
    }
  };

  return o;
}

function loadRulesetValues(option) {
  delete option.keylist;
  delete option.vallist;

  Object.entries(main.DOMAIN_LIST_OPTIONS).forEach(([key, label]) => {
    option.value(key, _(label));
  });
}

function isBuiltinRulesetValue(value) {
  return Object.prototype.hasOwnProperty.call(main.DOMAIN_LIST_OPTIONS, value);
}

function normalizeReferenceForExtensionCheck(value) {
  return `${value || ""}`.split(/[?#]/, 1)[0].toLowerCase();
}

function hasAllowedReferenceExtension(value, extensions) {
  const normalized = normalizeReferenceForExtensionCheck(value);
  return extensions.some((extension) => normalized.endsWith(extension));
}

function validateFileReference(value, extensions, errorMessage, options = {}) {
  if (!value || value.length === 0) {
    return true;
  }

  if (value.startsWith("http://") || value.startsWith("https://")) {
    const validation = main.validateUrl(value);
    if (
      validation.valid &&
      (options.allowRemoteWithoutExtension ||
        hasAllowedReferenceExtension(value, extensions))
    ) {
      return true;
    }

    return errorMessage;
  }

  if (value.startsWith("/")) {
    const validation = main.validatePath(value);
    if (validation.valid && hasAllowedReferenceExtension(value, extensions)) {
      return true;
    }

    return errorMessage;
  }

  return errorMessage;
}

function validateCustomRulesetReference(value) {
  return validateFileReference(
    value,
    [".srs", ".json"],
    _("Rule set must be an HTTP(S) URL or a local .srs / .json path"),
    { allowRemoteWithoutExtension: true },
  );
}

function validatePlainListReference(value) {
  return validateFileReference(
    value,
    [".lst"],
    _("List must be an HTTP(S) URL or a local .lst path"),
    { allowRemoteWithoutExtension: true },
  );
}

function getRulesetReferences(section_id) {
  return getConfigListValues(section_id, "rule_set");
}

function getBuiltInRulesetReferences(section_id) {
  const values = getConfigListValues(section_id, "community_lists").filter(
    (value) => isBuiltinRulesetValue(value),
  );

  return values.filter(
    (value, index, values) =>
      isBuiltinRulesetValue(value) && values.indexOf(value) === index,
  );
}

function getCustomRulesetReferences(section_id) {
  return uniqueDynamicListItems([
    ...getRulesetReferences(section_id).filter(
      (value) => !isBuiltinRulesetValue(value),
    ),
    ...getConfigListValues(section_id, "rule_set_with_subnets"),
  ]);
}

function writeBuiltInRulesetReferences(section_id, values) {
  const refs = normalizeDynamicListItems(values).filter((value) =>
    isBuiltinRulesetValue(value),
  );
  writeListOption(section_id, "community_lists", refs);
}

function writeCustomRulesetReferences(section_id, values) {
  const refs = uniqueDynamicListItems(values);
  if (getRuleResolvedAction(section_id) === "dns") {
    writeDnsRulesetReferences(section_id, refs);
    return;
  }
  const subnetRefs = getConfigListValues(
    section_id,
    "rule_set_with_subnets",
  ).filter((value) => refs.includes(value));
  const subnetRefSet = new Set(subnetRefs);

  writeListOption(
    section_id,
    "rule_set",
    refs.filter((value) => !subnetRefSet.has(value)),
  );
  writeListOption(section_id, "rule_set_with_subnets", subnetRefs);
  uci.unset(UCI_PACKAGE, section_id, RULE_SET_ITEM_SETTINGS_KEY);
}

function writeDnsRulesetReferences(section_id, values) {
  writeListOption(section_id, "rule_set", uniqueDynamicListItems(values));
  uci.unset(UCI_PACKAGE, section_id, "rule_set_with_subnets");
  uci.unset(UCI_PACKAGE, section_id, RULE_SET_ITEM_SETTINGS_KEY);
}

function createSectionContent(section) {
  let o;

  section.tab("settings", _("Settings"));
  section.tab("conditions", _("Conditions"));

  o = section.taboption("settings", form.Flag, "enabled", _("Enable"));
  o.default = "1";
  o.rmempty = false;
  o.editable = true;
  o.width = "6rem";

  o = section.taboption(
    "settings",
    form.DummyValue,
    "_action_display",
    _("Action"),
  );
  o.modalonly = false;
  o.rawhtml = true;
  o.cfgvalue = function (section_id) {
    return getRuleActionDisplayMarkup(section_id);
  };
  o.textvalue = function (section_id) {
    return getRuleActionDisplayValue(section_id);
  };
  o.width = "7rem";

  o = section.taboption(
    "settings",
    form.Value,
    "label",
    _("Section name"),
    _("Visible name of this section"),
  );
  o.rmempty = false;
  o.modalonly = true;
  o.load = function (section_id) {
    return uci.get(UCI_PACKAGE, section_id, "label") || section_id;
  };

  o = section.taboption(
    "settings",
    form.ListValue,
    "action",
    _("Action"),
    _("What Forkop should do when this section matches"),
  );
  populateActionOptionValues(o);
  o.default = "connection";
  o.rmempty = false;
  o.modalonly = true;
  o.cfgvalue = function (section_id) {
    return getRuleConfiguredAction(section_id);
  };
  o.load = function (section_id) {
    return ensureActionProvidersAvailabilityLoaded().then(() => {
      populateActionOptionValues(this);
      return this.cfgvalue(section_id);
    });
  };
  o.onchange = function (_event, section_id) {
    resetUntouchedProxyCore(section_id);
    refreshSectionEngineFields(this, section_id);
    scheduleSharedCheckGroup(section_id);
  };

  o = section.taboption(
    "settings",
    form.ListValue,
    "proxy_core",
    _("Proxy core"),
    _(
      "Which core handles this section. Empty follows Settings → Routing engine. The other core is reached through a local SOCKS sidecar. Neither core is bundled; install from Components.",
    ),
  );
  o.value("", _("Same as routing engine"));
  o.value("sing-box", "sing-box");
  o.value("xray", "Xray");
  o.default = "";
  o.rmempty = true;
  o.modalonly = true;
  o.depends("action", "connection");
  o.depends("action", "proxy");
  o.depends("action", "outbound");
  o.depends("action", "vpn");
  o.onchange = function (_event, section_id) {
    proxyCoreTouched.add(section_id);
    refreshSectionEngineFields(this, section_id);
    window.setTimeout(() => refreshSectionEngineFields(this, section_id), 0);
  };
  const proxyCoreRender = o.render;
  o.render = function () {
    const section_id = arguments.length >= 2 ? arguments[1] : arguments[0];
    return Promise.resolve(proxyCoreRender.apply(this, arguments)).then((node) => {
      if (node && node.addEventListener && !node.dataset.fkpEngineRefresh) {
        node.dataset.fkpEngineRefresh = "1";
        node.addEventListener("widget-change", () => {
          refreshSectionEngineFields(this, section_id);
          window.setTimeout(
            () => refreshSectionEngineFields(this, section_id),
            0,
          );
        });
      }
      return node;
    });
  };

  function addSpeedLimitFields() {
    const downKey = "speed_limit_down_mbit";
    const upKey = "speed_limit_up_mbit";
    const speedActions = [
      "connection",
      "proxy",
      "outbound",
      "vpn",
      "zapret",
      "zapret2",
      "byedpi",
    ];
    const speedConfigured = function (section_id) {
      return [downKey, upKey, "speed_limit_mbit"].some((key) => {
        return `${uci.get(UCI_PACKAGE, section_id, key) || ""}`.trim() !== "";
      });
    };
    const enabled = section.taboption(
      "settings",
      form.Flag,
      "speed_limit_enabled",
      _("Speed limit"),
      _("The fields below open when this is on."),
    );
    enabled.modalonly = true;
    enabled.rmempty = true;
    enabled.default = "0";
    speedActions.forEach((action) => enabled.depends("action", action));
    enabled.cfgvalue = function (section_id) {
      const stored = `${uci.get(UCI_PACKAGE, section_id, "speed_limit_enabled") ?? ""}`.trim();
      if (stored === "1" || stored === "0") {
        return stored;
      }
      return speedConfigured(section_id) ? "1" : "0";
    };
    enabled.write = function (section_id, value) {
      if (`${value || ""}` === "1") {
        uci.set(UCI_PACKAGE, section_id, "speed_limit_enabled", "1");
      } else {
        uci.unset(UCI_PACKAGE, section_id, "speed_limit_enabled");
      }
    };
    enabled.remove = function (section_id) {
      uci.unset(UCI_PACKAGE, section_id, "speed_limit_enabled");
    };
    const speedPlaceText = function (value) {
      if (`${value || ""}` === "egress") {
        return _(
          "On exit limits everything this section takes, including domains. A fallback server or balancer is another section's exit: this limit stops, and that section's limit is used if it has one. If this section connects through another section, this limit also stops, and only the last section's exit limit is used. A ByeDPI section set to on exit limits every ByeDPI section, and the strictest number is used.",
        );
      }
      return _(
        "On entry limits addresses, ports and fully routed devices. Domain lists are not limited. A fallback server or balancer from another section does not remove this limit.",
      );
    };
    const readSpeedPlace = function (option, sectionId, explicit) {
      if (explicit != null) {
        const given = Array.isArray(explicit) ? explicit[0] : explicit;
        return `${given == null ? "" : given}`;
      }
      try {
        const widget =
          option && typeof option.getUIElement === "function"
            ? option.getUIElement(sectionId)
            : null;
        if (widget && typeof widget.getValue === "function") {
          const current = widget.getValue();
          const picked = Array.isArray(current) ? current[0] : current;
          if (picked != null) {
            return `${picked}`;
          }
        }
      } catch (_error) {
        /* the saved value is used until the list widget exists */
      }
      if (typeof document !== "undefined" && option && typeof option.cbid === "function") {
        const root = document.getElementById(option.cbid(sectionId));
        const choice =
          root && typeof root.querySelector === "function"
            ? root.querySelector("li[data-value][selected], li.selected[data-value]")
            : null;
        if (choice) {
          return `${choice.getAttribute("data-value") || ""}`;
        }
        if (root && (root.tagName === "SELECT" || root.tagName === "INPUT")) {
          return `${root.value || ""}`;
        }
      }
      return `${uci.get(UCI_PACKAGE, sectionId, "speed_limit_place") || ""}`;
    };
    const applySpeedPlaceHint = function (option, sectionId, explicit) {
      const text = speedPlaceText(readSpeedPlace(option, sectionId, explicit));
      option.description = text;
      if (
        typeof document === "undefined" ||
        typeof document.querySelectorAll !== "function" ||
        typeof option.cbid !== "function"
      ) {
        return;
      }
      const fieldId = option.cbid(sectionId);
      if (!fieldId) {
        return;
      }
      document
        .querySelectorAll(`[data-field="${fieldId}"] .cbi-value-description`)
        .forEach((node) => {
          node.textContent = text;
        });
    };
    const place = section.taboption(
      "settings",
      form.ListValue,
      "speed_limit_place",
      _("Where to limit"),
      speedPlaceText("ingress"),
    );
    place.modalonly = true;
    place.rmempty = true;
    place.value("ingress", _("On entry"));
    place.value("egress", _("On exit"));
    place.default = "ingress";
    speedActions.forEach((action) =>
      place.depends({ action: action, speed_limit_enabled: "1" }),
    );
    place.onchange = function (_event, section_id, value) {
      applySpeedPlaceHint(this, section_id, value);
    };
    const placeRender = place.render;
    place.render = function () {
      const section_id = arguments.length >= 2 ? arguments[1] : arguments[0];
      this.description = speedPlaceText(
        uci.get(UCI_PACKAGE, section_id, "speed_limit_place"),
      );
      return Promise.resolve(placeRender.apply(this, arguments)).then((node) => {
        applySpeedPlaceHint(this, section_id);
        if (node && node.addEventListener && !node.dataset.fkpSpeedPlace) {
          node.dataset.fkpSpeedPlace = "1";
          node.addEventListener("widget-change", () => {
            applySpeedPlaceHint(this, section_id);
          });
          node.addEventListener("change", (event) => {
            const target = event && event.target;
            if (!target) {
              return;
            }
            const tag = target.tagName;
            if (tag === "SELECT" || tag === "INPUT") {
              applySpeedPlaceHint(this, section_id, target.value);
            }
          });
        }
        return node;
      });
    };
    const field = section.taboption(
      "settings",
      form.Value,
      downKey,
      "\u00a0",
      _(
        "Download is megabits per second toward the devices. Upload is megabits per second from the devices to the internet. Extra traffic is dropped. Empty means no limit. Local traffic is not limited. Where the limit applies is chosen above.",
      ),
    );
    field.modalonly = true;
    field.rmempty = false;
    speedActions.forEach((action) =>
      field.depends({ action: action, speed_limit_enabled: "1" }),
    );
    const directionText = function (section_id, key) {
      const own = `${uci.get(UCI_PACKAGE, section_id, key) || ""}`.trim();
      if (own) {
        return own;
      }
      const otherKey = key === downKey ? upKey : downKey;
      const other = `${uci.get(UCI_PACKAGE, section_id, otherKey) || ""}`.trim();
      if (other) {
        return "";
      }
      return `${uci.get(UCI_PACKAGE, section_id, "speed_limit_mbit") || ""}`.trim();
    };
    const acceptLimit = function (value) {
      const text = `${value || ""}`.trim();
      if (!text) {
        return true;
      }
      if (!/^[0-9]+$/.test(text) || Number(text) < 1 || Number(text) > 10000) {
        return _("Use a whole number from 1 to 10000, or leave empty");
      }
      return true;
    };
    field.formvalue = function (section_id) {
      const node = document.getElementById(this.cbid(section_id));
      return node ? `${node.value || ""}`.trim() : null;
    };
    field.load = function (section_id) {
      return directionText(section_id, downKey);
    };
    field.renderWidget = function (section_id) {
      const box = function (id, value, caption, widgetId) {
        return E(
          "label",
          {
            style:
              "flex:1 1 8rem; display:flex; flex-direction:column; gap:0.25rem;",
          },
          [
            E("span", {}, caption),
            E("input", {
              id: id,
              "data-widget-id": widgetId,
              type: "text",
              class: "cbi-input-text",
              placeholder: _("No limit"),
              value: value,
            }),
          ],
        );
      };
      const downId = this.cbid(section_id);
      return E(
        "div",
        {
          style:
            "display:flex; gap:0.75rem; flex-wrap:wrap; align-items:flex-end;",
        },
        [
          box(
            downId,
            directionText(section_id, downKey),
            _("Download rate"),
            `widget.${downId}`,
          ),
          box(
            `${downId}-up`,
            directionText(section_id, upKey),
            _("Upload rate"),
            `widget.${downId}-up`,
          ),
        ],
      );
    };
    const saveLimit = function (section_id, key, value) {
      const text = `${value || ""}`.trim();
      if (text) {
        uci.set(UCI_PACKAGE, section_id, key, text);
      } else {
        uci.unset(UCI_PACKAGE, section_id, key);
      }
    };
    field.parse = function (section_id) {
      if (!this.isActive(section_id)) {
        return this.retain
          ? Promise.resolve()
          : Promise.resolve(this.remove(section_id));
      }
      const downNode = document.getElementById(this.cbid(section_id));
      const upNode = document.getElementById(`${this.cbid(section_id)}-up`);
      const down = downNode ? `${downNode.value || ""}`.trim() : "";
      const up = upNode ? `${upNode.value || ""}`.trim() : "";
      const downResult = acceptLimit(down);
      const upResult = acceptLimit(up);
      if (downResult !== true || upResult !== true) {
        const message = downResult !== true ? downResult : upResult;
        return Promise.reject(
          new TypeError(
            `${_("Option \"%s\" contains an invalid input value.").format(_("Speed limit"))} ${message}`,
          ),
        );
      }
      saveLimit(section_id, downKey, down);
      saveLimit(section_id, upKey, up);
      uci.unset(UCI_PACKAGE, section_id, "speed_limit_mbit");
      return Promise.resolve();
    };
    field.remove = function (section_id) {
      uci.unset(UCI_PACKAGE, section_id, downKey);
      uci.unset(UCI_PACKAGE, section_id, upKey);
      uci.unset(UCI_PACKAGE, section_id, "speed_limit_mbit");
    };
    return field;
  }

  addSpeedLimitFields();

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Flag,
      "reality_new_xray",
      _("Post-quantum key, X25519MLKEM768"),
      _(
        "Needed for REALITY servers on Xray 26.9 and newer: without it, sing-box extended cannot connect to them. On servers before Xray 25.5, turn this off or they stop answering.",
      ),
    ),
    "sing-box",
  );
  o.default = "0";
  o.rmempty = true;
  o.modalonly = true;
  o.depends("action", "connection");
  o.depends("action", "proxy");
  o.depends("action", "outbound");
  o.depends("action", "vpn");
  {
    const previousDepends = o.checkDepends;
    o.checkDepends = function (section_id) {
      if (!singBoxRealityMlkemAvailable) {
        return false;
      }
      return typeof previousDepends === "function"
        ? previousDepends.call(this, section_id)
        : true;
    };
  }
  realityMlkemAnchor = o;

  o = section.taboption(
    "settings",
    form.ListValue,
    "dns_type",
    _("DNS protocol"),
    _("DNS protocol used by the resolver"),
  );
  o.depends("action", "dns");
  dnsTypeChoices().forEach((choice) => o.value(choice.value, choice.label));
  o.default = "udp";
  o.rmempty = false;
  o.modalonly = true;
  const renderSectionDnsType = o.renderWidget;
  o.renderWidget = function (section_id, option_index, cfgvalue) {
    const xray = settings.isXrayRoutingEngine(settings.currentRoutingEngine());
    const choices = dnsTypeChoices(!xray, !xray);
    this.keylist = [];
    this.vallist = [];
    choices.forEach((choice) => this.value(choice.value, choice.label));
    let selected = cfgvalue != null ? `${cfgvalue}`.trim() : "";
    if (xray && selected === "doh3") {
      selected = "doh";
    }
    return renderSectionDnsType.call(
      this,
      section_id,
      option_index,
      selected,
    );
  };

  o = settings.restrictRoutingEngine(
    section.taboption("settings", form.DummyValue, "_xray_doq_direct", _("DoQ")),
    "xray",
  );
  o.depends({ action: "dns", dns_type: "doq" });
  o.modalonly = true;
  o.rawhtml = true;
  o.cfgvalue = function () {
    return (
      '<span style="color:#c62828">' +
      _(
        "DoQ does not go through a section. Xray dials it directly from the router.",
      ) +
      "</span>"
    );
  };
  o.write = function () {};
  o.remove = function () {};

  o = section.taboption(
    "settings",
    form.Value,
    "dns_server",
    _("DNS server"),
    _("DNS server used by the resolver"),
  );
  o.depends("action", "dns");
  o.rmempty = false;
  o.modalonly = true;
  o.validate = function (_section_id, value) {
    const normalized = `${value || ""}`.trim();
    if (!normalized) {
      return _("DNS server address cannot be empty");
    }
    const validation = main.validateDNS(normalized);
    return validation.valid ? true : _("Enter a valid DNS server address");
  };

  o = section.taboption(
    "settings",
    form.Value,
    "dns_server_name",
    _("DNS server certificate name"),
    _(
      "Name on the certificate when the server is a custom IP, for example dns.example.net. A hostname or a preset from the list does not need this.",
    ),
  );
  o.depends({ action: "dns", dns_type: "doq" });
  o.depends({ action: "dns", dns_type: "doh3" });
  o.depends({ action: "dns", dns_type: "doh" });
  o.depends({ action: "dns", dns_type: "dot" });
  o.rmempty = true;
  o.modalonly = true;
  o.validate = function (_section_id, value) {
    const name = `${value || ""}`.trim();
    if (!name) {
      return true;
    }
    return main.validateDomain(name).valid
      ? true
      : _("Certificate name must be a domain, for example dns.example.net");
  };

  o = section.taboption(
    "settings",
    form.ListValue,
    "dns_answer",
    _("DNS answer"),
    _(
      "Real address: the device gets the address from this DNS, and the connection bypasses sections below. Through sections below: the device gets a fake address, sections below route the connection, and this DNS is used when the tunnel opens the site.",
    ),
  );
  o.depends("action", "dns");
  o.value("real", _("Real address"));
  o.value("route", _("Through sections below"));
  o.default = "real";
  o.rmempty = false;
  o.modalonly = true;

  o = section.taboption(
    "settings",
    form.Flag,
    "dns_detour_enabled",
    _("DNS through section"),
    _("Route requests to this DNS server through another section."),
  );
  o.depends("action", "dns");
  o.default = "0";
  o.rmempty = false;
  o.modalonly = true;

  o = section.taboption(
    "settings",
    form.ListValue,
    "dns_detour_section",
    _("DNS requests through section"),
  );
  o.depends({ action: "dns", dns_detour_enabled: "1" });
  o.rmempty = false;
  o.modalonly = true;
  o.load = function (section_id) {
    refreshDnsDetourSectionOptionValues(this, section_id);
    return uci.get(UCI_PACKAGE, section_id, "dns_detour_section") || "";
  };
  o.validate = function (_section_id, value) {
    return value ? true : _("Select a section");
  };

  o = section.taboption(
    "settings",
    form.TextValue,
    "nfqws_opt",
    _("NFQWS Strategy"),
  );
  o.depends("action", "zapret");
  o.rows = 6;
  o.wrap = "soft";
  o.textarea = true;
  o.modalonly = true;
  o.load = function (section_id) {
    const value = uci.get(UCI_PACKAGE, section_id, "nfqws_opt");
    if (!value || value === ZAPRET_LEGACY_DEFAULT_NFQWS_OPT) {
      return ZAPRET_DEFAULT_NFQWS_OPT;
    }

    return value;
  };
  o.write = function (section_id, value) {
    const normalized = normalizeNfqwsStrategyValue(value);
    const nextValue =
      !normalized.length || normalized === ZAPRET_LEGACY_DEFAULT_NFQWS_OPT
        ? ZAPRET_DEFAULT_NFQWS_OPT
        : normalized;

    return validateNfqwsStrategyRemotely(nextValue).then((result) => {
      if (!result || result.valid !== true) {
        throw new TypeError(
          result && result.message
            ? result.message
            : _(
                "Unable to validate the NFQWS strategy through the backend parser.",
              ),
        );
      }

      uci.set(UCI_PACKAGE, section_id, "nfqws_opt", nextValue);
    });
  };
  o.validate = function (_section_id, value) {
    const analysis = analyzeNfqwsStrategy(value);
    return analysis.valid ? true : analysis.message;
  };
  o.parse = parseNfqwsStrategyOnSave;
  configureTextareaOption(o, analyzeNfqwsStrategy, attachNfqwsRemoteValidation);

  o = section.taboption(
    "settings",
    form.TextValue,
    "nfqws2_opt",
    _("NFQWS2 Strategy"),
  );
  o.depends("action", "zapret2");
  o.rows = 6;
  o.wrap = "soft";
  o.textarea = true;
  o.modalonly = true;
  o.load = function (section_id) {
    return (
      uci.get(UCI_PACKAGE, section_id, "nfqws2_opt") ||
      ZAPRET2_DEFAULT_NFQWS2_OPT
    );
  };
  o.write = function (section_id, value) {
    const normalized = normalizeNfqws2StrategyValue(value);

    return validateNfqws2StrategyRemotely(normalized).then((result) => {
      if (!result || result.valid !== true) {
        throw new TypeError(
          result && result.message
            ? result.message
            : _("Invalid NFQWS2 strategy"),
        );
      }

      uci.set(UCI_PACKAGE, section_id, "nfqws2_opt", normalized);
    });
  };
  o.validate = function (_section_id, value) {
    const analysis = analyzeNfqws2Strategy(value);
    return analysis.valid ? true : analysis.message;
  };
  o.parse = parseNfqws2StrategyOnSave;
  configureTextareaOption(
    o,
    analyzeNfqws2Strategy,
    attachNfqws2RemoteValidation,
  );
  const renderNfqws2Strategy = o.renderWidget;
  o.renderWidget = function () {
    return mountZapret2StrategyField(
      renderNfqws2Strategy.apply(this, arguments),
    );
  };

  o = section.taboption(
    "settings",
    form.TextValue,
    "byedpi_cmd_opts",
    _("ByeDPI Strategy"),
  );
  o.depends("action", "byedpi");
  o.rows = 6;
  o.wrap = "soft";
  o.textarea = true;
  o.modalonly = true;
  o.load = function (section_id) {
    return (
      uci.get(UCI_PACKAGE, section_id, "byedpi_cmd_opts") ||
      BYEDPI_DEFAULT_CMD_OPTS
    );
  };
  o.write = function (section_id, value) {
    const normalized = normalizeByedpiStrategyValue(value);

    return validateByedpiStrategyRemotely(normalized).then((result) => {
      if (!result || result.valid !== true) {
        throw new TypeError(
          result && result.message
            ? result.message
            : _("Invalid ByeDPI strategy"),
        );
      }

      uci.set(UCI_PACKAGE, section_id, "byedpi_cmd_opts", normalized);
    });
  };
  o.validate = function (_section_id, value) {
    const analysis = analyzeByedpiStrategy(value);
    return analysis.valid ? true : analysis.message;
  };
  configureTextareaOption(o, analyzeByedpiStrategy);

  o = section.taboption(
    "settings",
    form.DynamicList,
    "selector_proxy_links",
    _("Connection URL"),
    _(
      "vless://, vmess://, ss://, trojan://, socks4/5://, hy2/hysteria2://, tuic://, wg://, awg://, vpn:// links.",
    ),
  );
  o.forkopConnectionUrls = true;
  o.depends("action", "connection");
  o.rmempty = true;
  o.modalonly = true;
  const connectionUrlRender = o.render;
  o.render = function () {
    const section_id = arguments.length >= 2 ? arguments[1] : arguments[0];
    applyConnectionUrlHint(this, section_id);
    return Promise.resolve(connectionUrlRender.apply(this, arguments)).then(
      (node) => {
        maskWarpListLabels(node);
        maskUnsupportedConnectionUrls(
          node,
          effectiveSectionEngine(this, section_id),
        );
        if (node && node.addEventListener && !node.dataset.fkpWarpMask) {
          node.dataset.fkpWarpMask = "1";
          node.addEventListener("cbi-dynlist-change", () => {
            maskWarpListLabels(node);
            maskUnsupportedConnectionUrls(
              node,
              effectiveSectionEngine(this, section_id),
            );
          });
        }
        return node;
      },
    );
  };
  o.validate = function (_section_id, value) {
    if (value == null || value === "") {
      return true;
    }
    if (Array.isArray(value)) {
      for (let i = 0; i < value.length; i++) {
        const result = this.validate(_section_id, value[i]);
        if (result !== true) {
          return result;
        }
      }
      return true;
    }
    const text = `${value}`.trim();
    if (!text) {
      return true;
    }
    if (connectionUrlSchemeUnsupported(text, effectiveSectionEngine(this, _section_id))) {
      return true;
    }
    const validation = main.validateProxyUrl(
      text,
      effectiveSectionEngine(this, _section_id),
    );
    return validation.valid ? true : validation.message;
  };
  o.onchange = function (_event, section_id) {
    refreshDashboardFilterChoiceWidgets(section_id);
  };
  outboundNameSourceOptions.set("selector_proxy_links", o);
  const connectionUrlWrite = o.write;
  o.write = function (section_id, value) {
    const engine = effectiveSectionEngine(this, section_id);
    const incoming = Array.isArray(value) ? value.slice() : value ? [value] : [];
    const stored = uci.get(UCI_PACKAGE, section_id, "selector_proxy_links");
    const previous = Array.isArray(stored) ? stored : stored ? [stored] : [];
    previous.forEach((item) => {
      const text = `${item || ""}`.trim();
      if (
        text &&
        connectionUrlSchemeUnsupported(text, engine) &&
        incoming.indexOf(item) < 0 &&
        incoming.indexOf(text) < 0
      ) {
        incoming.push(item);
      }
    });
    return connectionUrlWrite.call(this, section_id, incoming);
  };
  const connectionUrlRemove = o.remove;
  o.remove = function (section_id) {
    const engine = effectiveSectionEngine(this, section_id);
    const stored = uci.get(UCI_PACKAGE, section_id, "selector_proxy_links");
    const previous = Array.isArray(stored) ? stored : stored ? [stored] : [];
    const kept = previous.filter((item) =>
      connectionUrlSchemeUnsupported(`${item || ""}`.trim(), engine),
    );
    if (!kept.length) {
      return connectionUrlRemove.call(this, section_id);
    }
    uci.set(UCI_PACKAGE, section_id, "selector_proxy_links", kept);
  };

  o = section.taboption(
    "settings",
    SettingsDynamicList,
    "subscription_url",
    _("Subscription URL"),
    _("Enter the subscription URL"),
  );
  o.depends("action", "connection");
  o.rmempty = true;
  o.modalonly = true;
  o.childType = "subscription_url";
  o.childValueOption = "url";
  o.childDefaults = defaultSubscriptionUrlSettings();
  o.renderItemSettingsModal = showSubscriptionUrlSettingsModal;
  o.hasItemSettings = function (section_id, value) {
    const normalized = `${value || ""}`.trim();
    if (isExistingChildItem(section_id, normalized, "subscription_url")) {
      return true;
    }

    return this.validate(section_id, normalized) === true;
  };
  o.stagedChildSettings = function (section_id, value) {
    const inputValue = childItemInputValue(
      section_id,
      value,
      "subscription_url",
      "url",
    );
    const store = childPendingSettingsStore(this, section_id);
    return store[inputValue] ? Object.assign({}, store[inputValue]) : null;
  };
  o.clearStagedChildSettings = function (section_id) {
    if (this.pendingChildSettings) {
      delete this.pendingChildSettings[section_id];
    }
  };
  o.renderListItemLabel = function (section_id, itemId) {
    return childItemInputValue(section_id, itemId, "subscription_url", "url");
  };
  o.validate = validateSubscriptionUrlEntry;
  o.validate = function (section_id, value) {
    return validateSubscriptionUrlEntry(
      section_id,
      childItemInputValue(section_id, value, "subscription_url", "url"),
    );
  };

  o = section.taboption(
    "settings",
    InterfaceSettingsDynamicList,
    "interfaces",
    _("Network Interface"),
    _("Select network interface for VPN connection"),
  );
  o.depends("action", "connection");
  o.rmempty = true;
  o.modalonly = true;
  o.placeholder = _("Select a network interface");
  o.childType = "section_interface";
  o.childValueOption = "name";
  o.childDefaults = defaultInterfaceSettings();
  o.renderItemSettingsModal = showInterfaceSettingsModal;
  o.hasItemSettings = function (section_id, value) {
    if (effectiveSectionEngine(this, section_id) === "xray") {
      return false;
    }
    const normalized = `${value || ""}`.trim();
    if (isExistingChildItem(section_id, normalized, "section_interface")) {
      return true;
    }

    return this.validate(section_id, normalized) === true;
  };
  o.stagedChildSettings = function (section_id, value) {
    const inputValue = childItemInputValue(
      section_id,
      value,
      "section_interface",
      "name",
    );
    const store = childPendingSettingsStore(this, section_id);
    return store[inputValue] ? Object.assign({}, store[inputValue]) : null;
  };
  o.clearStagedChildSettings = function (section_id) {
    if (this.pendingChildSettings) {
      delete this.pendingChildSettings[section_id];
    }
  };
  o.onListChange = refreshDashboardFilterChoiceWidgets;
  outboundNameSourceOptions.set("interfaces", o);

  o = restrictOpenConnect(
    section.taboption(
      "settings",
      ButtonAddSettingsDynamicList,
      "openconnect",
      "OpenConnect",
      _("Add one or more OpenConnect clients. Available only on sing-box 1.14 or newer."),
    ),
  );
  o.rmempty = true;
  o.modalonly = true;
  o.addButtonLabel = _("+ Add OpenConnect");
  o.childType = "openconnect";
  o.childValueOption = "name";
  o.childDefaults = {
    flavor: "anyconnect",
    insecure: "0",
  };
  o.renderItemSettingsModal = showOpenConnectSettingsModal;
  o.validateItemsOnSave = function (section_id, values) {
    return validateOpenConnectItemsBeforeSave(section_id, values, this);
  };
  o.hasItemSettings = function (section_id, value) {
    const normalized = `${value || ""}`.trim();
    if (isExistingChildItem(section_id, normalized, "openconnect")) {
      return true;
    }
    return normalized.length > 0;
  };
  o.inputValueForItem = function (section_id, value) {
    const inputValue = childItemInputValue(
      section_id,
      value,
      "openconnect",
      "name",
    );
    const store = childPendingSettingsStore(this, section_id);
    return store[inputValue] && store[inputValue].name
      ? store[inputValue].name
      : inputValue;
  };
  o.stagedChildSettings = function (section_id, value) {
    const id = childItemInputValue(section_id, value, "openconnect", "name");
    const store = childPendingSettingsStore(this, section_id);
    return store[id] ? Object.assign({}, store[id]) : null;
  };
  o.clearStagedChildSettings = function (section_id) {
    if (this.pendingChildSettings) {
      delete this.pendingChildSettings[section_id];
    }
  };
  o.renderListItemLabel = function (section_id, itemId) {
    return this.inputValueForItem(section_id, itemId);
  };
  outboundNameSourceOptions.set("openconnect", o);

  o = restrictOpenConnect(
    section.taboption(
      "settings",
      ButtonAddSettingsDynamicList,
      "openvpn",
      _("OpenVPN"),
      _("Add one or more OpenVPN clients. Available only on sing-box 1.14 or newer."),
    ),
  );
  o.rmempty = true;
  o.modalonly = true;
  o.addButtonLabel = _("+ Add OpenVPN");
  o.childType = "openvpn";
  o.childValueOption = "name";
  o.childDefaults = defaultOpenVpnSettings();
  o.renderItemSettingsModal = showOpenVpnSettingsModal;
  o.validateItemsOnSave = function (section_id, values) {
    return validateOpenVpnItemsBeforeSave(section_id, values, this);
  };
  o.hasItemSettings = function (section_id, value) {
    const normalized = `${value || ""}`.trim();
    if (isExistingChildItem(section_id, normalized, "openvpn")) {
      return true;
    }
    return normalized.length > 0;
  };
  o.inputValueForItem = function (section_id, value) {
    const inputValue = childItemInputValue(section_id, value, "openvpn", "name");
    const store = childPendingSettingsStore(this, section_id);
    return store[inputValue] && store[inputValue].name
      ? store[inputValue].name
      : inputValue;
  };
  o.stagedChildSettings = function (section_id, value) {
    const id = childItemInputValue(section_id, value, "openvpn", "name");
    const store = childPendingSettingsStore(this, section_id);
    return store[id] ? Object.assign({}, store[id]) : null;
  };
  o.clearStagedChildSettings = function (section_id) {
    if (this.pendingChildSettings) {
      delete this.pendingChildSettings[section_id];
    }
  };
  o.renderListItemLabel = function (section_id, itemId) {
    return this.inputValueForItem(section_id, itemId);
  };
  outboundNameSourceOptions.set("openvpn", o);

  o = section.taboption(
    "settings",
    ButtonAddSettingsDynamicList,
    "warp",
    _("WARP WIREGUARD"),
    _("Cloudflare WARP over WireGuard. The row shows the name. Open it for the license, port, and buttons. If a cascade is enabled in this section, it is used for registration."),
  );
  o.depends("action", "connection");
  o.rmempty = true;
  o.modalonly = true;
  o.addButtonLabel = _("+ Add WARP WIREGUARD");
  o.childType = "warp";
  o.childValueOption = "name";
  o.childDefaults = defaultWarpSettings();
  o.renderItemSettingsModal = showWarpSettingsModal;
  o.validateItemsOnSave = function (section_id, values) {
    return validateWarpItemsBeforeSave(section_id, values, this);
  };
  o.hasItemSettings = function (section_id, value) {
    const normalized = `${value || ""}`.trim();
    if (isExistingChildItem(section_id, normalized, "warp")) {
      return true;
    }
    return normalized.length > 0;
  };
  o.inputValueForItem = function (section_id, value) {
    const inputValue = childItemInputValue(section_id, value, "warp", "name");
    const store = childPendingSettingsStore(this, section_id);
    return store[inputValue] && store[inputValue].name
      ? store[inputValue].name
      : inputValue;
  };
  o.stagedChildSettings = function (section_id, value) {
    const id = childItemInputValue(section_id, value, "warp", "name");
    const store = childPendingSettingsStore(this, section_id);
    return store[id] ? Object.assign({}, store[id]) : null;
  };
  o.clearStagedChildSettings = function (section_id) {
    if (this.pendingChildSettings) {
      delete this.pendingChildSettings[section_id];
    }
  };
  o.renderListItemLabel = function (section_id, itemId) {
    return this.inputValueForItem(section_id, itemId);
  };
  o.onListChange = refreshDashboardFilterChoiceWidgets;
  outboundNameSourceOptions.set("warp", o);

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      ButtonAddSettingsDynamicList,
      "masque",
      _("WARP MASQUE"),
      _(
        "Cloudflare WARP over MASQUE for sing-box-extended. The core registers the device itself and stores it in the cache. If the cache file is in RAM, the device is created again after a router reboot, after the cache is deleted, or after a sing-box version change. This is a limitation of sing-box-extended. A WARP+ key is optional.",
      ),
    ),
    "sing-box",
  );
  o.depends("action", "connection");
  o.rmempty = true;
  o.modalonly = true;
  o.addButtonLabel = _("+ Add WARP MASQUE");
  o.childType = "masque";
  o.childValueOption = "name";
  o.childDefaults = defaultMasqueSettings();
  o.renderItemSettingsModal = showMasqueSettingsModal;
  o.validateItemsOnSave = function (section_id, values) {
    return validateMasqueItemsBeforeSave(section_id, values, this);
  };
  o.hasItemSettings = function (section_id, value) {
    const normalized = `${value || ""}`.trim();
    if (isExistingChildItem(section_id, normalized, "masque")) {
      return true;
    }
    return normalized.length > 0;
  };
  o.inputValueForItem = function (section_id, value) {
    const inputValue = childItemInputValue(section_id, value, "masque", "name");
    const store = childPendingSettingsStore(this, section_id);
    return store[inputValue] && store[inputValue].name
      ? store[inputValue].name
      : inputValue;
  };
  o.stagedChildSettings = function (section_id, value) {
    const id = childItemInputValue(section_id, value, "masque", "name");
    const store = childPendingSettingsStore(this, section_id);
    return store[id] ? Object.assign({}, store[id]) : null;
  };
  o.clearStagedChildSettings = function (section_id) {
    if (this.pendingChildSettings) {
      delete this.pendingChildSettings[section_id];
    }
  };
  o.renderListItemLabel = function (section_id, itemId) {
    return this.inputValueForItem(section_id, itemId);
  };
  o.onListChange = refreshDashboardFilterChoiceWidgets;
  outboundNameSourceOptions.set("masque", o);

  o = section.taboption(
    "settings",
    ButtonAddSettingsDynamicList,
    "outbound_jsons",
    _("JSON outbound"),
    _("Custom outbound configurations in JSON format"),
  );
  o.depends("action", "connection");
  o.rmempty = true;
  o.modalonly = true;
  o.addButtonLabel = _("+ Add JSON outbound");
  o.renderItemSettingsModal = showOutboundJsonSettingsModal;
  o.renderListItemLabel = function (_section_id, value) {
    return outboundJsonListItemLabel(value);
  };
  o.validateItemsOnSave = validateOutboundJsonItemsBeforeSave;
  o.validate = function (_section_id, value) {
    if (value == null || value === "") {
      return true;
    }
    if (Array.isArray(value)) {
      const tags = [];
      for (let i = 0; i < value.length; i++) {
        const item = value[i];
        if (item == null || item === "") {
          continue;
        }
        const validation = main.validateOutboundJson(item, tags);
        if (!validation.valid) {
          return validation.message;
        }
        const parsedTag = outboundJsonDisplayTag(item);
        if (parsedTag) {
          tags.push(parsedTag);
        }
      }
      return true;
    }

    const validation = main.validateOutboundJson(value);
    return validation.valid ? true : validation.message;
  };
  o.onListChange = refreshDashboardFilterChoiceWidgets;
  outboundNameSourceOptions.set("outbound_jsons", o);

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      ButtonAddSettingsDynamicList,
      "xdrive_outbounds",
      _("XDRIVE"),
      _("VLESS through cloud storage. The same folder and keys must be set on the server."),
    ),
    "xray",
  );
  o.depends("action", "connection");
  o.rmempty = true;
  o.modalonly = true;
  o.addButtonLabel = _("+ Add XDRIVE");
  o.renderItemSettingsModal = showXdriveSettingsModal;
  o.renderListItemLabel = function (_section_id, value) {
    return E("span", { class: "fkp-dynlist-label" }, xdriveDisplayName(value));
  };
  o.validateItemsOnSave = validateXdriveItemsBeforeSave;
  o.validate = function (_section_id, value) {
    if (value == null || value === "") {
      return true;
    }
    const items = Array.isArray(value) ? value : [value];
    const names = [];
    for (let i = 0; i < items.length; i += 1) {
      if (items[i] == null || items[i] === "") {
        continue;
      }
      const settings = parseXdriveSettings(items[i]);
      if (!settings) {
        return _("XDRIVE settings are invalid");
      }
      const validation = validateXdriveSettings(settings, names);
      if (validation !== true) {
        return validation;
      }
      names.push(`${settings.name || ""}`.trim());
    }
    return true;
  };
  o.onListChange = refreshDashboardFilterChoiceWidgets;
  outboundNameSourceOptions.set("xdrive_outbounds", o);

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      ButtonAddSettingsDynamicList,
      "urltest",
      _("URLTest"),
      _("Server group for automatic lowest-latency selection"),
    ),
    "sing-box",
  );
  o.depends("action", "connection");
  o.rmempty = true;
  o.modalonly = true;
  o.addButtonLabel = _("+ Add URLTest");
  o.childType = "urltest";
  o.childValueOption = "name";
  o.childDefaults = urlTestChildDefaults();
  o.renderItemSettingsModal = showUrlTestSettingsModal;
  o.validateItemsOnSave = function (section_id, values) {
    return validateUrlTestItemsBeforeSave(section_id, values, this);
  };
  o.hasItemSettings = function (section_id, value) {
    const normalized = `${value || ""}`.trim();

    if (isExistingChildItem(section_id, normalized, "urltest")) {
      return true;
    }

    return normalized.length > 0;
  };
  o.inputValueForItem = function (section_id, value) {
    const inputValue = childItemInputValue(
      section_id,
      value,
      "urltest",
      "name",
    );
    const store = childPendingSettingsStore(this, section_id);
    return store[inputValue] && store[inputValue].name
      ? store[inputValue].name
      : inputValue;
  };
  o.stagedChildSettings = function (section_id, value) {
    const id = childItemInputValue(section_id, value, "urltest", "name");
    const store = childPendingSettingsStore(this, section_id);
    return store[id] ? Object.assign({}, store[id]) : null;
  };
  o.clearStagedChildSettings = function (section_id) {
    if (this.pendingChildSettings) {
      delete this.pendingChildSettings[section_id];
    }
  };
  o.renderListItemLabel = function (section_id, itemId) {
    return E(
      "span",
      { class: "fkp-dynlist-label" },
      this.inputValueForItem(section_id, itemId),
    );
  };
  o.onListChange = refreshDashboardFilterChoiceWidgets;
  sectionGroupSourceOptions.set("urltest", o);

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      ButtonAddSettingsDynamicList,
      "priority_group",
      _("Priority"),
      _("Server group for priority failover."),
    ),
    "sing-box",
  );
  o.depends("action", "connection");
  o.rmempty = true;
  o.modalonly = true;
  o.addButtonLabel = _("+ Add priority");
  o.childType = "priority_group";
  o.childValueOption = "name";
  o.childDefaults = priorityGroupChildDefaults();
  o.createId = () => randomPriorityGroupId();
  o.renderItemSettingsModal = showPriorityGroupSettingsModal;
  o.validateItemsOnSave = validatePriorityGroupItemsBeforeSave;
  o.hasItemSettings = function (section_id, value) {
    const normalized = `${value || ""}`.trim();

    if (isExistingChildItem(section_id, normalized, "priority_group")) {
      return true;
    }

    return normalized.length > 0;
  };
  o.inputValueForItem = function (section_id, value) {
    return childItemInputValue(section_id, value, "priority_group", "name");
  };
  o.renderListItemLabel = function (section_id, itemId) {
    return E(
      "span",
      { class: "fkp-dynlist-label" },
      this.inputValueForItem(section_id, itemId),
    );
  };
  o.onListChange = refreshDashboardFilterChoiceWidgets;
  sectionGroupSourceOptions.set("priority_group", o);

  o = settings.restrictRoutingEngine(
    restrictSectionEngine(
      section.taboption("settings", form.DummyValue, "_xray_shared_check"),
      "xray",
    ),
    "xray",
  );
  o.depends("action", "connection");
  o.modalonly = true;
  o.optional = true;
  o.rmempty = true;
  o.title = _("One server check");
  o.cfgvalue = function () {
    return _(
      "Least ping and Least load test servers with one observatory check. The address and interval below are that check. Auto, Random and Round robin do not test servers.",
    );
  };
  o.validate = function () {
    return true;
  };
  o.formvalue = function () {
    return "";
  };
  o.write = function () {};
  o.remove = function () {};
  o.renderWidget = function (section_id, _option_index, cfgvalue) {
    return E("div", { class: "fkp-shared-check__text", id: this.cbid(section_id) }, cfgvalue);
  };
  tagSharedCheckNode(o, "head");

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.ListValue,
      "xray_balancer_strategy",
      _("Balancer strategy"),
      _("How Xray picks a server in this section."),
    ),
    "xray",
  );
  o.depends("action", "connection");
  o.modalonly = true;
  o.rmempty = true;
  o.value("auto", _("Auto"));
  o.value("random", "Random");
  o.value("roundRobin", "Round robin");
  o.value("leastPing", "Least ping");
  o.value("leastLoad", "Least load");
  o.value("off", _("Off"));
  o.default = "auto";
  ["off", "auto", "random", "roundRobin", "leastPing", "leastLoad"].forEach(
    (strategy) => addXrayBalancerStrategyHint(section, strategy),
  );
  tagSharedCheckNode(o, "strategy");

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_probe_url",
      _("Probe address"),
      _("URL Xray uses to test servers."),
    ),
    "xray",
  );
  dependOnObservatoryStrategy(o);
  o.modalonly = true;
  o.rmempty = true;
  o.default = "https://www.gstatic.com/generate_204";
  urlTestUrlChoices().forEach((value) => o.value(value));
  o.validate = function (_section_id, value) {
    if (value == null || `${value}`.trim() === "") {
      return true;
    }
    return validateUrlTestUrl(value);
  };
  tagSharedCheckNode(o, "probe");

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_probe_interval",
      _("Probe interval"),
      _("How often Xray tests servers, for example 10s, 3m or 1h."),
    ),
    "xray",
  );
  dependOnObservatoryStrategy(o);
  o.modalonly = true;
  o.rmempty = true;
  o.default = "3m";
  o.placeholder = "3m";
  o.validate = function (_section_id, value) {
    if (value == null || `${value}`.trim() === "") {
      return true;
    }
    return /^[0-9]+(ms|s|m|h)$/.test(`${value}`.trim())
      ? true
      : _("Use a duration like 10s, 3m or 1h");
  };
  tagSharedCheckNode(o, "probe");

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Flag,
      "xray_probe_concurrency",
      _("Probe in parallel"),
      _("Test servers at the same time instead of one after another."),
    ),
    "xray",
  );
  dependOnObservatoryStrategy(o);
  o.modalonly = true;
  o.default = "1";
  o.rmempty = false;
  tagSharedCheckNode(o, "probe");

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_leastload_expected",
      _("Least load group size"),
      _("How many stable servers share new connections."),
    ),
    "xray",
  );
  o.depends({ action: "connection", xray_balancer_strategy: "leastLoad" });
  o.modalonly = true;
  o.rmempty = true;
  o.default = "1";
  o.placeholder = "1";
  o.datatype = "uinteger";
  o.validate = function (_section_id, value) {
    if (value == null || `${value}`.trim() === "") {
      return true;
    }
    const parsed = parseInt(value, 10);
    if (!isNaN(parsed) && parsed >= 1 && parsed <= 16) {
      return true;
    }
    return _("Use a number from 1 to 16");
  };
  tagSharedCheckNode(o, "probe");

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_leastload_max_rtt",
      _("Least load max RTT"),
      _("Slowest accepted probe, such as 1s or 500ms."),
    ),
    "xray",
  );
  o.depends({ action: "connection", xray_balancer_strategy: "leastLoad" });
  o.modalonly = true;
  o.rmempty = true;
  o.default = "1s";
  o.placeholder = "1s";
  o.validate = function (_section_id, value) {
    if (value == null || `${value}`.trim() === "") {
      return true;
    }
    return /^[0-9]+(ms|s|m|h)$/.test(`${value}`.trim())
      ? true
      : _("Use a duration like 500ms or 1s");
  };
  tagSharedCheckNode(o, "probe");

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_leastload_tolerance",
      _("Least load tolerance"),
      _("Accepted share of failed probes, from 0 to 1."),
    ),
    "xray",
  );
  o.depends({ action: "connection", xray_balancer_strategy: "leastLoad" });
  o.modalonly = true;
  o.rmempty = true;
  o.default = "0.5";
  o.placeholder = "0.5";
  o.validate = function (_section_id, value) {
    if (value == null || `${value}`.trim() === "") {
      return true;
    }
    const parsed = Number(value);
    if (!isNaN(parsed) && parsed >= 0 && parsed <= 1) {
      return true;
    }
    return _("Use a number from 0 to 1");
  };
  tagSharedCheckNode(o, "probe");

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.ListValue,
      "xray_fallback_target",
      _("Fallback server"),
      _("One server or the balancer of another Xray section, used when the rest are dead. Only Xray sections can be selected. Available only with Least ping and Least load."),
    ),
    "xray",
  );
  o.modalonly = true;
  o.rmempty = true;
  o.value("", _("None"));
  dependOnObservatoryStrategy(o);
  tagSharedCheckNode(o, "fallback");
  o.load = function (section_id) {
    const saved = uci.get(UCI_PACKAGE, section_id, "xray_fallback_target") || "";
    this.keylist = [];
    this.vallist = [];
    this.value("", _("None"));
    return xrayFallbackTargetChoices(section_id).then((choices) => {
      choices.forEach((choice) => this.value(choice.value, choice.label));
      if (saved && !this.keylist.includes(saved)) {
        this.value(saved, saved);
      }
      return saved;
    });
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Flag,
      "xray_mux_enabled",
      _("Mux"),
      _(
        "Pack many site connections into one TCP channel. VLESS Vision and Hysteria2 stay unchanged.",
      ),
    ),
    "xray",
  );
  o.default = "0";
  o.rmempty = false;
  o.modalonly = true;
  o.depends("action", "connection");

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_mux_concurrency",
      _("Connections per channel"),
      _("How many connections share one channel. From 1 to 128."),
    ),
    "xray",
  );
  o.default = "8";
  o.rmempty = false;
  o.modalonly = true;
  o.datatype = "uinteger";
  o.depends({ action: "connection", xray_mux_enabled: "1" });
  o.validate = function (_section_id, value) {
    const count = Number.parseInt(value, 10);
    if (!Number.isFinite(count) || count < 1 || count > 128) {
      return _("Use a number from 1 to 128");
    }
    return true;
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Flag,
      "xray_mux_xudp",
      _("XUDP"),
      _("Carry UDP inside the same channel. On Xray newer than 26.11.9, turning this off does not send UDP around Mux. Turn Mux off for separate UDP."),
    ),
    "xray",
  );
  o.default = "1";
  o.rmempty = false;
  o.modalonly = true;
  o.depends({ action: "connection", xray_mux_enabled: "1" });

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.ListValue,
      "xray_mux_udp443",
      _("UDP/443 through Mux"),
      _("QUIC and some video traffic use UDP on port 443."),
    ),
    "xray",
  );
  o.default = "reject";
  o.rmempty = false;
  o.modalonly = true;
  o.value("reject", _("Do not send"));
  o.value("allow", _("Send"));
  o.value("skip", _("Bypass Mux"));
  o.depends({
    action: "connection",
    xray_mux_enabled: "1",
    xray_mux_xudp: "1",
  });

  o = section.taboption(
    "settings",
    form.Flag,
    "outbound_detour_enabled",
    _("Cascade connection"),
    _(
      "Use another section as an intermediate hop to connect to servers in this section. Does not apply to network interfaces or JSON outbounds.",
    ),
  );
  o.forkopCascadeHint = true;
  o.default = "0";
  o.rmempty = false;
  o.depends("action", "connection");
  o.modalonly = true;
  const cascadeHintRender = o.render;
  o.render = function () {
    const section_id = arguments.length >= 2 ? arguments[1] : arguments[0];
    applyCascadeHint(this, section_id);
    return cascadeHintRender.apply(this, arguments);
  };
  o.write = function (section_id, value) {
    if (value === "1") {
      const currentValue =
        uci.get(UCI_PACKAGE, section_id, "outbound_detour_section") || "";
      const targetSections = getOutboundDetourTargetSections(section_id);
      const currentIsValid = targetSections.some(
        (targetSection) => getUciSectionName(targetSection) === currentValue,
      );
      const selectedValue = currentIsValid
        ? currentValue
        : getDefaultOutboundDetourSection(section_id);

      if (selectedValue) {
        uci.set(
          UCI_PACKAGE,
          section_id,
          "outbound_detour_section",
          selectedValue,
        );
      }
    }

    return form.Flag.prototype.write.apply(this, arguments);
  };

  o = section.taboption(
    "settings",
    form.ListValue,
    "outbound_detour_section",
    _("Connect through"),
    _("Select a transit section"),
  );
  o.rmempty = false;
  o.depends({ action: "connection", outbound_detour_enabled: "1" });
  o.modalonly = true;
  o.load = function (section_id) {
    refreshOutboundDetourSectionOptionValues(this, section_id);
    return Promise.resolve(
      uci.get(UCI_PACKAGE, section_id, "outbound_detour_section") || "",
    );
  };
  o.validate = function (section_id, value) {
    if (!value) {
      return _("Select an intermediate section");
    }
    if (value === section_id) {
      return _("Current section cannot be used as its own transit section");
    }
    return true;
  };

  o = section.taboption(
    "settings",
    form.Flag,
    "sort_by_latency",
    _("Sort by latency"),
    _("Sorts servers in this section by lowest latency in the dashboard."),
  );
  o.default = "0";
  o.rmempty = false;
  o.depends("action", "connection");
  o.modalonly = true;

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Flag,
      "mixed_proxy_enabled",
      _("Enable Mixed Proxy"),
      _("Expose this section as a local HTTP+SOCKS proxy."),
    ),
    "sing-box",
  );
  o.default = "0";
  o.rmempty = false;
  o.depends("action", "connection");
  o.depends("action", "byedpi");
  o.depends("action", "zapret");
  o.depends("action", "zapret2");
  o.modalonly = true;

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "mixed_proxy_port",
      _("Mixed Proxy Port"),
      _("Port for the local mixed proxy of this section."),
    ),
    "sing-box",
  );
  o.rmempty = false;
  o.depends({ action: "connection", mixed_proxy_enabled: "1" });
  o.depends({ action: "byedpi", mixed_proxy_enabled: "1" });
  o.depends({ action: "zapret", mixed_proxy_enabled: "1" });
  o.depends({ action: "zapret2", mixed_proxy_enabled: "1" });
  o.modalonly = true;
  o.validate = function (_section_id, value) {
    if (!value || value.length === 0) {
      return _("Port cannot be empty");
    }

    const parsed = parseInt(value, 10);
    if (!isNaN(parsed) && parsed >= 1 && parsed <= 65535) {
      return true;
    }

    return _("Invalid port number. Must be between 1 and 65535");
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Flag,
      "mixed_proxy_auth_enabled",
      _("Enable Mixed Proxy Authentication"),
      _("Require a username and password for the local mixed proxy."),
    ),
    "sing-box",
  );
  o.default = "0";
  o.rmempty = false;
  o.depends({ action: "connection", mixed_proxy_enabled: "1" });
  o.depends({ action: "byedpi", mixed_proxy_enabled: "1" });
  o.depends({ action: "zapret", mixed_proxy_enabled: "1" });
  o.depends({ action: "zapret2", mixed_proxy_enabled: "1" });
  o.modalonly = true;

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "mixed_proxy_username",
      _("Mixed Proxy Username"),
      null,
    ),
    "sing-box",
  );
  o.rmempty = false;
  o.depends({
    action: "connection",
    mixed_proxy_enabled: "1",
    mixed_proxy_auth_enabled: "1",
  });
  o.depends({
    action: "byedpi",
    mixed_proxy_enabled: "1",
    mixed_proxy_auth_enabled: "1",
  });
  o.depends({
    action: "zapret",
    mixed_proxy_enabled: "1",
    mixed_proxy_auth_enabled: "1",
  });
  o.depends({
    action: "zapret2",
    mixed_proxy_enabled: "1",
    mixed_proxy_auth_enabled: "1",
  });
  o.modalonly = true;
  o.validate = function (_section_id, value) {
    if (!value || value.length === 0) {
      return _("Username cannot be empty");
    }

    return true;
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "mixed_proxy_password",
      _("Mixed Proxy Password"),
      null,
    ),
    "sing-box",
  );
  o.rmempty = false;
  o.depends({
    action: "connection",
    mixed_proxy_enabled: "1",
    mixed_proxy_auth_enabled: "1",
  });
  o.depends({
    action: "byedpi",
    mixed_proxy_enabled: "1",
    mixed_proxy_auth_enabled: "1",
  });
  o.depends({
    action: "zapret",
    mixed_proxy_enabled: "1",
    mixed_proxy_auth_enabled: "1",
  });
  o.depends({
    action: "zapret2",
    mixed_proxy_enabled: "1",
    mixed_proxy_auth_enabled: "1",
  });
  o.modalonly = true;
  o.validate = function (_section_id, value) {
    if (!value || value.length === 0) {
      return _("Password cannot be empty");
    }

    return true;
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Flag,
      "resolve_real_ip_for_routing",
      _("Resolve real IP for routing"),
      _(
        "Resolve domain names before routing so sing-box can use real destination IPs.",
      ),
    ),
    "sing-box",
  );
  o.default = "0";
  o.rmempty = false;
  o.depends("action", "connection");
  o.modalonly = true;
  o.cfgvalue = function (section_id) {
    const value = uci.get(
      UCI_PACKAGE,
      section_id,
      "resolve_real_ip_for_routing",
    );
    if (value !== null && value !== undefined && value !== "") {
      return value;
    }

    return getRuleResolvedAction(section_id) === "byedpi" ? "1" : "0";
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Flag,
      "xray_finalmask",
      _("FinalMask"),
      _(
        "Split the TLS handshake toward servers in this section. The server does not need the same setting.",
      ),
    ),
    "xray",
  );
  o.default = "0";
  o.rmempty = false;
  o.depends("action", "connection");
  o.depends("action", "proxy");
  o.depends("action", "outbound");
  o.depends("action", "vpn");
  o.modalonly = true;

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_finalmask_length",
      _("FinalMask length"),
      _("Byte size of each piece, for example 100-200."),
    ),
    "xray",
  );
  o.default = "100-200";
  o.rmempty = false;
  o.modalonly = true;
  o.depends({ action: "connection", xray_finalmask: "1" });
  o.depends({ action: "proxy", xray_finalmask: "1" });
  o.depends({ action: "outbound", xray_finalmask: "1" });
  o.depends({ action: "vpn", xray_finalmask: "1" });
  o.validate = function (_section_id, value) {
    return /^\d+(-\d+)?$/.test(`${value || ""}`.trim())
      ? true
      : _("Use a number or a range like 100-200");
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_finalmask_interval",
      _("FinalMask interval"),
      _("Pause between pieces, in milliseconds, for example 10-20."),
    ),
    "xray",
  );
  o.default = "10-20";
  o.rmempty = false;
  o.modalonly = true;
  o.depends({ action: "connection", xray_finalmask: "1" });
  o.depends({ action: "proxy", xray_finalmask: "1" });
  o.depends({ action: "outbound", xray_finalmask: "1" });
  o.depends({ action: "vpn", xray_finalmask: "1" });
  o.validate = function (_section_id, value) {
    return /^\d+(-\d+)?$/.test(`${value || ""}`.trim())
      ? true
      : _("Use a number or a range like 10-20");
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.ListValue,
      "xray_finalmask_packets",
      _("FinalMask packets"),
      _(
        "tlshello splits the TLS handshake. 1-3 splits the first TCP writes.",
      ),
    ),
    "xray",
  );
  o.value("tlshello", _("TLS handshake"));
  o.value("1-3", _("First TCP writes (1-3)"));
  o.default = "tlshello";
  o.rmempty = false;
  o.modalonly = true;
  o.depends({ action: "connection", xray_finalmask: "1" });
  o.depends({ action: "proxy", xray_finalmask: "1" });
  o.depends({ action: "outbound", xray_finalmask: "1" });
  o.depends({ action: "vpn", xray_finalmask: "1" });

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_finalmask_max_split",
      _("FinalMask max split"),
      _(
        "How many pieces one packet may be split into, for example 100-200. Use 0 for no limit.",
      ),
    ),
    "xray",
  );
  o.default = "100-200";
  o.rmempty = false;
  o.modalonly = true;
  o.depends({ action: "connection", xray_finalmask: "1" });
  o.depends({ action: "proxy", xray_finalmask: "1" });
  o.depends({ action: "outbound", xray_finalmask: "1" });
  o.depends({ action: "vpn", xray_finalmask: "1" });
  o.validate = function (_section_id, value) {
    return /^\d+(-\d+)?$/.test(`${value || ""}`.trim())
      ? true
      : _("Use a number or a range like 100-200");
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Flag,
      "xray_finalmask_noise",
      _("FinalMask noise"),
      _(
        "Send extra bytes before the data. Xray applies this noise to UDP. The server does not need the same setting.",
      ),
    ),
    "xray",
  );
  o.default = "0";
  o.rmempty = false;
  o.modalonly = true;
  o.depends({ action: "connection", xray_finalmask: "1" });
  o.depends({ action: "proxy", xray_finalmask: "1" });
  o.depends({ action: "outbound", xray_finalmask: "1" });
  o.depends({ action: "vpn", xray_finalmask: "1" });

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.ListValue,
      "xray_finalmask_noise_type",
      _("Noise type"),
    ),
    "xray",
  );
  o.value("rand", _("Random bytes"));
  o.value("str", _("Text"));
  o.value("hex", _("Hex"));
  o.value("base64", _("Base64"));
  o.default = "rand";
  o.rmempty = false;
  o.modalonly = true;
  o.depends({ action: "connection", xray_finalmask: "1", xray_finalmask_noise: "1" });
  o.depends({ action: "proxy", xray_finalmask: "1", xray_finalmask_noise: "1" });
  o.depends({ action: "outbound", xray_finalmask: "1", xray_finalmask_noise: "1" });
  o.depends({ action: "vpn", xray_finalmask: "1", xray_finalmask_noise: "1" });

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_finalmask_noise_rand",
      _("Noise length"),
      _("Random byte length, for example 10-20."),
    ),
    "xray",
  );
  o.default = "10-20";
  o.rmempty = false;
  o.modalonly = true;
  o.depends({ action: "connection", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "rand" });
  o.depends({ action: "proxy", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "rand" });
  o.depends({ action: "outbound", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "rand" });
  o.depends({ action: "vpn", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "rand" });
  o.validate = function (_section_id, value) {
    return /^\d+(-\d+)?$/.test(`${value || ""}`.trim())
      ? true
      : _("Use a number or a range like 10-20");
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_finalmask_noise_rand_range",
      _("Noise byte range"),
      _("Value of each random byte, for example 0-255."),
    ),
    "xray",
  );
  o.default = "0-255";
  o.rmempty = false;
  o.modalonly = true;
  o.depends({ action: "connection", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "rand" });
  o.depends({ action: "proxy", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "rand" });
  o.depends({ action: "outbound", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "rand" });
  o.depends({ action: "vpn", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "rand" });
  o.validate = function (_section_id, value) {
    return /^\d+(-\d+)?$/.test(`${value || ""}`.trim())
      ? true
      : _("Use a number or a range like 0-255");
  };

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_finalmask_noise_packet",
      _("Noise packet"),
      _("Fixed noise data. Text, hex or base64, matching the type."),
    ),
    "xray",
  );
  o.modalonly = true;
  o.depends({ action: "connection", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "str" });
  o.depends({ action: "proxy", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "str" });
  o.depends({ action: "outbound", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "str" });
  o.depends({ action: "vpn", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "str" });
  o.depends({ action: "connection", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "hex" });
  o.depends({ action: "proxy", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "hex" });
  o.depends({ action: "outbound", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "hex" });
  o.depends({ action: "vpn", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "hex" });
  o.depends({ action: "connection", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "base64" });
  o.depends({ action: "proxy", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "base64" });
  o.depends({ action: "outbound", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "base64" });
  o.depends({ action: "vpn", xray_finalmask: "1", xray_finalmask_noise: "1", xray_finalmask_noise_type: "base64" });

  o = restrictSectionEngine(
    section.taboption(
      "settings",
      form.Value,
      "xray_finalmask_noise_delay",
      _("Noise delay"),
      _("Pause after the noise, in milliseconds, for example 10-16."),
    ),
    "xray",
  );
  o.default = "10-16";
  o.rmempty = false;
  o.modalonly = true;
  o.depends({ action: "connection", xray_finalmask: "1", xray_finalmask_noise: "1" });
  o.depends({ action: "proxy", xray_finalmask: "1", xray_finalmask_noise: "1" });
  o.depends({ action: "outbound", xray_finalmask: "1", xray_finalmask_noise: "1" });
  o.depends({ action: "vpn", xray_finalmask: "1", xray_finalmask_noise: "1" });
  o.validate = function (_section_id, value) {
    return /^\d+(-\d+)?$/.test(`${value || ""}`.trim())
      ? true
      : _("Use a number or a range like 10-20");
  };

  addTextConditionField(section, {
    key: "domain_suffix",
    optionName: "domain",
    legacyTextOptionName: "domain_suffix_text",
    label: _("Domains"),
    description: _(
      "The rule applies to the domain and all its subdomains. Use full:, keyword:, or regex: prefixes for exact match, keyword match, or regular expression.",
    ),
    textAnalyze: analyzeDomainSuffixText,
    loadText: loadCombinedDomainText,
    afterWrite: function (section_id) {
      [
        "domain_suffix",
        "domain_suffix_text",
        "domain_suffix_text_mode",
        "domain_keyword",
        "domain_regex",
        "domain_text",
        "domain_keyword_text",
        "domain_regex_text",
        "domain_text_mode",
        "domain_keyword_text_mode",
        "domain_regex_text_mode",
      ].forEach((key) => {
        uci.unset(UCI_PACKAGE, section_id, key);
      });
    },
  });

  const ipConditionOption = addTextConditionField(section, {
    key: "ip_cidr",
    optionName: "ip_cidr",
    legacyTextOptionName: "ip_cidr_text",
    label: _("IPs"),
    description: _("Match destination IPs or subnets"),
    textAnalyze: analyzeIpCidrText,
  });
  dependsOnRoutingAction(ipConditionOption);

  const builtInRulesetOption = section.taboption(
    "conditions",
    form.MultiValue,
    "community_lists",
    _("Built-in rule sets"),
    _("Tick every predefined list you need. Selected lists are added together."),
  );
  builtInRulesetOption.modalonly = true;
  builtInRulesetOption.create = false;
  builtInRulesetOption.placeholder = _("Service lists");
  builtInRulesetOption.load = function (section_id) {
    loadRulesetValues(this);
    return getBuiltInRulesetReferences(section_id);
  };
  builtInRulesetOption.write = function (section_id, values) {
    writeBuiltInRulesetReferences(section_id, values);
  };
  builtInRulesetOption.remove = function (section_id) {
    uci.unset(UCI_PACKAGE, section_id, "community_lists");
  };

  const ruleSetOption = section.taboption(
    "conditions",
    SettingsDynamicList,
    "rule_set",
    _("Rule sets"),
    _(
      "Add URLs or local paths to .srs / .json lists. Subnets are ignored by default.",
    ),
  );
  ruleSetOption.modalonly = true;
  // Both widgets map to rule_set, so neither inactive view may erase shared storage.
  ruleSetOption.retain = true;
  dependsOnRoutingAction(ruleSetOption);
  ruleSetOption.renderItemSettingsModal = showRuleSetSettingsModal;
  ruleSetOption.load = function (section_id) {
    return getCustomRulesetReferences(section_id);
  };
  ruleSetOption.write = function (section_id, value) {
    writeCustomRulesetReferences(section_id, value);
  };
  ruleSetOption.remove = function (section_id) {
    uci.unset(UCI_PACKAGE, section_id, "rule_set");
    uci.unset(UCI_PACKAGE, section_id, "rule_set_with_subnets");
    uci.unset(UCI_PACKAGE, section_id, RULE_SET_ITEM_SETTINGS_KEY);
  };
  ruleSetOption.validate = function (section_id, value) {
    return validateCustomRulesetReference(value);
  };

  const dnsRuleSetOption = section.taboption(
    "conditions",
    form.DynamicList,
    "_dns_rule_set",
    _("Rule sets"),
    _(
      "Add URLs or local paths to .srs / .json lists. Only domain rules are supported.",
    ),
  );
  dnsRuleSetOption.depends("action", "dns");
  dnsRuleSetOption.modalonly = true;
  dnsRuleSetOption.retain = true;
  dnsRuleSetOption.load = function (section_id) {
    return getCustomRulesetReferences(section_id);
  };
  dnsRuleSetOption.write = function (section_id, value) {
    writeDnsRulesetReferences(section_id, value);
  };
  dnsRuleSetOption.remove = function (section_id) {
    writeDnsRulesetReferences(section_id, []);
  };
  dnsRuleSetOption.validate = function (_section_id, value) {
    return validateCustomRulesetReference(value);
  };

  const domainIpListsOption = section.taboption(
    "conditions",
    form.DynamicList,
    "domain_ip_lists",
    _("Domain and IP lists"),
    _(
      "Add URLs or local paths to .lst lists containing domains and subnets.",
    ),
  );
  domainIpListsOption.modalonly = true;
  // Both widgets map to domain_ip_lists, so neither inactive view may erase shared storage.
  domainIpListsOption.retain = true;
  dependsOnRoutingAction(domainIpListsOption);
  domainIpListsOption.load = function (section_id) {
    return getConfigListValues(section_id, "domain_ip_lists").filter((item) => !isUserListPath(item));
  };
  domainIpListsOption.write = function (section_id, value) {
    const user = getConfigListValues(section_id, "domain_ip_lists").filter(isUserListPath);
    writeDomainIpLists(section_id, value, user);
  };
  domainIpListsOption.validate = function (_section_id, value) {
    return validatePlainListReference(value);
  };

  const dnsDomainListsOption = section.taboption(
    "conditions",
    form.DynamicList,
    "_dns_domain_ip_lists",
    _("Domain lists"),
    _(
      "Add URLs or local paths to .lst lists containing domains. IP entries are ignored.",
    ),
  );
  dnsDomainListsOption.depends("action", "dns");
  dnsDomainListsOption.modalonly = true;
  dnsDomainListsOption.retain = true;
  dnsDomainListsOption.load = function (section_id) {
    return getConfigListValues(section_id, "domain_ip_lists").filter((item) => !isUserListPath(item));
  };
  dnsDomainListsOption.write = function (section_id, value) {
    const user = getConfigListValues(section_id, "domain_ip_lists").filter(isUserListPath);
    writeDomainIpLists(section_id, value, user);
  };
  dnsDomainListsOption.remove = function (section_id) {
    const user = getConfigListValues(section_id, "domain_ip_lists").filter(isUserListPath);
    writeDomainIpLists(section_id, [], user);
  };
  dnsDomainListsOption.validate = function (_section_id, value) {
    return validatePlainListReference(value);
  };

  const userListsOption = section.taboption(
    "conditions",
    form.MultiValue,
    "_user_lists",
    _("Your lists"),
    _("Lists you created on the information panel. Tick the ones this section should use."),
  );
  userListsOption.modalonly = true;
  userListsOption.rmempty = true;
  userListsOption.retain = true;
  userListsOption.placeholder = _("Your lists");
  dependsOnRoutingAction(userListsOption);
  userListsOption.depends("action", "dns");
  userListsOption.load = function (section_id) {
    const selected = getConfigListValues(section_id, "domain_ip_lists").filter(isUserListPath);
    this.keylist = [];
    this.vallist = [];
    const applyChoices = (items) => {
      const known = new Set();
      (items || []).forEach((item) => {
        if (!item || !item.path) {
          return;
        }
        known.add(item.path);
        this.value(item.path, item.name || item.path);
      });
      selected.forEach((path) => {
        if (!known.has(path)) {
          this.value(path, path);
        }
      });
      return selected;
    };
    return fs
      .exec("/usr/bin/forkop", ["user_list_catalog"])
      .then((result) => {
        let items = [];
        try {
          items = JSON.parse(result.stdout || "[]");
        } catch (_error) {
          items = [];
        }
        return applyChoices(Array.isArray(items) ? items : []);
      })
      .catch(() => applyChoices([]));
  };
  userListsOption.transformChoices = function () {
    const choices = form.MultiValue.prototype.transformChoices.call(this);
    return choices || {};
  };
  userListsOption.write = function (section_id, value) {
    const foreign = getConfigListValues(section_id, "domain_ip_lists").filter((item) => !isUserListPath(item));
    writeDomainIpLists(section_id, foreign, value);
  };
  userListsOption.remove = function (section_id) {
    const current = getConfigListValues(section_id, "domain_ip_lists");
    if (!current.some(isUserListPath)) {
      return;
    }
    writeDomainIpLists(
      section_id,
      current.filter((item) => !isUserListPath(item)),
      [],
    );
  };

  const sourceIpOption = addLocalDeviceSubnetDynamicField(section, {
    key: "source_ip_cidr",
    label: _("Device filter"),
    description: _(
      "Apply section rules only to the specified local IP addresses",
    ),
  });
  dependsOnRuleConditions(sourceIpOption);
  hideDnsDeviceMatchOnXray(sourceIpOption);

  const fullyRoutedOption = addLocalDeviceSubnetDynamicField(section, {
    key: "fully_routed_ips",
    label: _("Forced device routing"),
    description: _(
      "All traffic from these IP addresses will be routed through the section unconditionally, ignoring all other conditions.",
    ),
  });
  dependsOnRoutingAction(fullyRoutedOption);
  fullyRoutedOption.depends("action", "dns");
  hideDnsDeviceMatchOnXray(fullyRoutedOption);
  makeDeviceOptionsExclusive(sourceIpOption, fullyRoutedOption);

  const excludedSourceOption = addLocalDeviceSubnetDynamicField(section, {
    key: "excluded_source_ips",
    label: _("Excluded devices"),
    description: _(
      "Do not apply this section to the specified local IP addresses or subnets. Other sections still apply.",
    ),
  });
  dependsOnRoutingAction(excludedSourceOption);
  excludedSourceOption.depends("action", "dns");

  const portsOption = addDynamicConditionField(section, {
    key: "ports",
    label: _("Ports"),
    description: _("Match destination ports. Use a single port or a range"),
    dynamicValidate: validatePortCondition,
  });
  dependsOnRoutingAction(portsOption);

  addDashboardServerFilterOptions(section);
}

function loadSectionTableOptions(sectionRef) {
  const sectionIds = sectionRef.cfgsections();
  const tasks = [];

  for (let i = 0; i < sectionIds.length; i += 1) {
    const sectionId = sectionIds[i];

    for (let j = 0; j < sectionRef.children.length; j += 1) {
      const option = sectionRef.children[j];

      if (option.disable || option.modalonly) {
        continue;
      }

      tasks.push(
        Promise.resolve(option.load.call(option, sectionId)).then((value) => {
          option.cfgvalue(sectionId, value);
        }),
      );
    }
  }

  return Promise.all(tasks);
}

const SECTION_COPY_CHILD_TYPES = [
  "subscription_url",
  "section_interface",
  "openconnect",
  "openvpn",
  "warp",
  "masque",
  "urltest",
  "priority_group",
];

function uciSectionRecord(typeName, sectionId) {
  return (uci.sections(UCI_PACKAGE, typeName) || []).find(
    (item) => item && item[".name"] === sectionId,
  );
}

function uciIdTaken(id) {
  const types = ["section", "server", "settings"].concat(
    SECTION_COPY_CHILD_TYPES,
    ["priority_level"],
  );
  return types.some((typeName) => Boolean(uciSectionRecord(typeName, id)));
}

function uniqueUciId(base) {
  let stem = `${base || "section"}`.replace(/[^A-Za-z0-9_]/g, "");
  if (!stem || !/^[A-Za-z]/.test(stem)) {
    stem = `s${stem}`;
  }
  stem = stem.slice(0, 24);
  let candidate = `${stem}_copy`;
  let number = 2;
  while (uciIdTaken(candidate)) {
    candidate = `${stem}_copy${number}`;
    number += 1;
  }
  return candidate;
}

function sectionLabels() {
  const labels = new Set();
  (uci.sections(UCI_PACKAGE, "section") || []).forEach((item) => {
    const id = item && item[".name"];
    if (!id) {
      return;
    }
    labels.add(`${uci.get(UCI_PACKAGE, id, "label") || id}`.trim());
  });
  return labels;
}

function uniqueCopyLabel(sourceId) {
  const current = `${uci.get(UCI_PACKAGE, sourceId, "label") || sourceId}`.trim();
  const labels = sectionLabels();
  let candidate = _("Copy of %s").format(current);
  let number = 2;
  while (labels.has(candidate)) {
    candidate = _("Copy of %s").format(`${current} ${number}`);
    number += 1;
  }
  return candidate;
}

function copyUciOptions(typeName, sourceId, destId, overrides) {
  const source = uciSectionRecord(typeName, sourceId) || {};
  Object.keys(source).forEach((key) => {
    if (!key || key.charAt(0) === ".") {
      return;
    }
    const value = source[key];
    if (Array.isArray(value)) {
      uci.set(
        UCI_PACKAGE,
        destId,
        key,
        value.map((item) => `${item}`),
      );
    } else if (value != null && typeof value !== "object") {
      uci.set(UCI_PACKAGE, destId, key, `${value}`);
    }
  });
  Object.keys(overrides || {}).forEach((key) => {
    uci.set(UCI_PACKAGE, destId, key, overrides[key]);
  });
}

function cloneOwnedItem(typeName, sourceId, ownerKey, ownerId) {
  const destId = uniqueUciId(sourceId);
  uci.add(UCI_PACKAGE, typeName, destId);
  copyUciOptions(typeName, sourceId, destId, { [ownerKey]: ownerId });
  return destId;
}

function cloneRoutingSection(sourceId) {
  if (!sourceId || !uciSectionRecord("section", sourceId)) {
    return "";
  }

  const destId = uniqueUciId(sourceId);
  uci.add(UCI_PACKAGE, "section", destId);
  copyUciOptions("section", sourceId, destId, {
    label: uniqueCopyLabel(sourceId),
  });

  SECTION_COPY_CHILD_TYPES.forEach((typeName) => {
    getChildItemIds(sourceId, typeName).forEach((childId) => {
      const copiedId = cloneOwnedItem(typeName, childId, "section", destId);
      if (typeName !== "priority_group") {
        return;
      }
      getChildItemIds(childId, "priority_level", "group").forEach((levelId) => {
        cloneOwnedItem("priority_level", levelId, "group", copiedId);
      });
    });
  });

  return destId;
}

function configureSectionSection(sectionRef, options = {}) {
  setActionProvidersAvailabilityLoader(options.loadActionProvidersAvailability);

  const handleRemove = sectionRef.handleRemove;
  sectionRef.handleRemove = function (section_id) {
    cleanupRemovedChildItems(section_id, "subscription_url", []);
    cleanupRemovedChildItems(section_id, "section_interface", []);
    cleanupRemovedChildItems(section_id, "openconnect", []);
    cleanupRemovedChildItems(section_id, "openvpn", []);
    cleanupRemovedChildItems(section_id, "urltest", []);
    cleanupRemovedChildItems(section_id, "priority_group", []);
    return handleRemove.apply(this, arguments);
  };

  sectionRef.handleAdd = function (_ev, name) {
    const configName = this.uciconfig || this.map.config;
    const sectionId = this.map.data.add(configName, this.sectiontype, name);
    const mapNode =
      typeof this.getPreviousModalMap === "function"
        ? this.getPreviousModalMap()
        : null;
    const prevMap = mapNode ? dom.findClassInstance(mapNode) : this.map;
    if (prevMap) {
      prevMap.addedSection = sectionId;
    }

    return ensureActionProvidersAvailabilityLoaded().then(() => {
      if (singBoxRealityMlkemAvailable) {
        uci.set(UCI_PACKAGE, sectionId, "reality_new_xray", "1");
      }
      return this.renderMoreOptionsModal(sectionId);
    });
  };

  sectionRef.load = function () {
    // The table renders only non-modal fields; the cloned Add/Edit modal loads
    // action/provider details when the user opens it.
    return loadSectionTableOptions(this);
  };
}

const EntryPoint = {
  configureSectionSection,
  createSectionContent,
  createHomeAccessSectionContent,
  configureHomeAccessSection,
  excludeHomeAccessSections,
  setActionProvidersAvailabilityLoader,
  cloneRoutingSection,
};

return baseclass.extend(EntryPoint);

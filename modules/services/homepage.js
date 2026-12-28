const STORAGE_KEY = "homepageEdits";
const ADDRESSES_KEY = "homepageAddresses";
const OTHER_SECTION = "other";
const COLUMN_WIDTH = 260;
const GAP = 16;

const sections = [
  ...window.HOMEPAGE.hosts.map(({ host, entries }) => ({
    key: `host:${host}`,
    title: host,
    entries,
  })),
  { key: OTHER_SECTION, title: "Other", entries: window.HOMEPAGE.other },
];
const sectionKeys = new Set(sections.map((section) => section.key));

// Keep only the changes of the user, so that new entries of the configuration also show.
function loadEdits() {
  try {
    const saved = JSON.parse(localStorage.getItem(STORAGE_KEY));
    if (saved) {
      return {
        added: saved.added || [],
        removed: saved.removed || [],
        moved: saved.moved || {},
        order: saved.order || {},
      };
    }
  } catch {}
  return { added: [], removed: [], moved: {}, order: {} };
}

function saveEdits() {
  localStorage.setItem(STORAGE_KEY, JSON.stringify(edits));
}

// A page that was opened at an address most likely has no name service.
function loadShowAddresses() {
  const saved = localStorage.getItem(ADDRESSES_KEY);
  return saved === null ? /^[\d.]+$/.test(location.hostname) : saved === "true";
}

const addresses = window.HOMEPAGE_ADDRESSES || {};
const addressesKnown = Object.keys(addresses).length > 0;
let showAddresses = addressesKnown && loadShowAddresses();

function urlOf(entry) {
  if (!showAddresses) return entry.url;
  if (entry.addressUrl) return entry.addressUrl;
  const address = entry.service && addresses[entry.service.host];
  return address
    ? `http://${address}:${entry.service.port}${entry.service.path}`
    : entry.url;
}

const edits = loadEdits();
let editMode = false;
let dragKey = null;
let renderedWidth = 0;
const iconCache = JSON.parse(localStorage.getItem("iconCache") || "{}");

const addedKey = (entry) => `added:${entry.id}`;

function allEntries() {
  return [
    ...sections.flatMap((section) =>
      section.entries.map((entry) => {
        const key = `page:${section.key}:${entry.name}`;
        const moved = edits.moved[key];
        return {
          ...entry,
          url: urlOf(entry),
          key,
          home: section.key,
          section: sectionKeys.has(moved) ? moved : section.key,
        };
      }),
    ),
    ...edits.added.map((entry) => ({
      ...entry,
      key: addedKey(entry),
      section: sectionKeys.has(entry.section) ? entry.section : OTHER_SECTION,
    })),
  ].filter((entry) => !edits.removed.includes(entry.key));
}

function entriesOf(sectionKey, entries) {
  const order = edits.order[sectionKey] || [];
  const rank = (entry) => {
    const index = order.indexOf(entry.key);
    return index === -1 ? order.length : index;
  };
  return entries
    .filter((entry) => entry.section === sectionKey)
    .sort((a, b) => rank(a) - rank(b));
}

function removeEntry(entry) {
  const index = edits.added.findIndex((added) => addedKey(added) === entry.key);
  if (index === -1) {
    edits.removed.push(entry.key);
  } else {
    edits.added.splice(index, 1);
  }
  saveEdits();
  render();
}

function moveEntry(key, target, anchorKey = null, after = false) {
  const entries = allEntries();
  const entry = entries.find((candidate) => candidate.key === key);
  const added = edits.added.find((candidate) => addedKey(candidate) === key);
  if (added) {
    added.section = target;
  } else if (target === entry.home) {
    delete edits.moved[key];
  } else {
    edits.moved[key] = target;
  }

  const keys = entriesOf(target, entries)
    .map((candidate) => candidate.key)
    .filter((candidate) => candidate !== key);
  const index =
    anchorKey === null
      ? keys.length
      : keys.indexOf(anchorKey) + (after ? 1 : 0);
  keys.splice(index, 0, key);
  edits.order[target] = keys;
  saveEdits();
  render();
}

async function fetchFavicon(url) {
  try {
    const domain = new URL(url).origin;
    if (iconCache[domain] && Date.now() - iconCache[domain].ts < 86400000) {
      return iconCache[domain].icon;
    }
    const faviconUrl = domain + "/favicon.ico";
    await fetch(faviconUrl, { mode: "no-cors" });
    iconCache[domain] = { icon: faviconUrl, ts: Date.now() };
    localStorage.setItem("iconCache", JSON.stringify(iconCache));
    return faviconUrl;
  } catch {
    return null;
  }
}

function clearDropMarks() {
  document
    .querySelectorAll(".drop-before, .drop-after, .drop-target")
    .forEach((el) => {
      el.classList.remove("drop-before", "drop-after", "drop-target");
    });
}

const isLowerHalf = (e, el) => {
  const rect = el.getBoundingClientRect();
  return e.clientY > rect.top + rect.height / 2;
};

function createIconEl(entry) {
  const el = document.createElement("span");
  el.className = "icon";
  el.textContent = entry.name[0].toUpperCase();
  if (entry.kind === "link") {
    fetchFavicon(entry.url).then((favicon) => {
      if (favicon) {
        const img = new Image();
        img.alt = "";
        img.onload = () => el.replaceChildren(img);
        img.src = favicon;
      }
    });
  }
  return el;
}

function createUrlEl(url) {
  const el = document.createElement("span");
  el.className = "url";
  el.dataset.text = url.replace(/^https?:\/\//, "");
  el.textContent = el.dataset.text;
  return el;
}

const measure = document.createElement("canvas").getContext("2d");

// Shorten a long URL in the middle, so that the host and the end both show.
function fitUrl(el) {
  const text = el.dataset.text;
  const style = getComputedStyle(el);
  measure.font = `${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
  const fits = (value) => measure.measureText(value).width <= el.clientWidth;
  if (fits(text)) {
    el.textContent = text;
    return;
  }
  const tail = text.slice(-Math.min(14, Math.floor(text.length / 2)));
  let head = text.length - tail.length;
  while (head > 0 && !fits(`${text.slice(0, head)}…${tail}`)) head--;
  el.textContent = `${text.slice(0, head)}…${tail}`;
}

function createSvgIcon(path) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("viewBox", "0 0 20 20");
  svg.setAttribute("aria-hidden", "true");
  const shape = document.createElementNS("http://www.w3.org/2000/svg", "path");
  shape.setAttribute("d", path);
  svg.appendChild(shape);
  return svg;
}

function createDeleteEl(entry) {
  const el = document.createElement("button");
  el.className = "delete-btn";
  el.title = `Delete ${entry.name}`;
  el.setAttribute("aria-label", el.title);
  el.appendChild(createSvgIcon("M6 6l8 8M14 6l-8 8"));
  el.addEventListener("click", () => removeEntry(entry));
  return el;
}

function addDragHandlers(el, entry) {
  el.draggable = true;

  el.addEventListener("dragstart", (e) => {
    dragKey = entry.key;
    el.classList.add("dragging");
    e.dataTransfer.effectAllowed = "move";
    e.dataTransfer.setData("text/plain", entry.url);
  });

  el.addEventListener("dragend", () => {
    el.classList.remove("dragging");
    clearDropMarks();
    dragKey = null;
  });

  el.addEventListener("dragover", (e) => {
    if (dragKey === null || dragKey === entry.key) return;
    e.preventDefault();
    e.stopPropagation();
    e.dataTransfer.dropEffect = "move";
    clearDropMarks();
    el.classList.add(isLowerHalf(e, el) ? "drop-after" : "drop-before");
  });

  el.addEventListener("drop", (e) => {
    if (dragKey === null || dragKey === entry.key) return;
    e.preventDefault();
    e.stopPropagation();
    moveEntry(dragKey, entry.section, entry.key, isLowerHalf(e, el));
  });
}

function createEntryEl(entry) {
  const isLink = entry.kind === "link";
  const navigates = isLink && !editMode;
  const el = document.createElement(navigates ? "a" : "div");
  el.className = isLink ? "entry" : "entry address";
  el.dataset.key = entry.key;
  el.title = entry.url;
  if (navigates) el.href = entry.url;

  const text = document.createElement("span");
  text.className = "text";
  const name = document.createElement("span");
  name.className = "name";
  name.textContent = entry.name;
  text.appendChild(name);
  if (!isLink) text.appendChild(createUrlEl(entry.url));

  el.append(createIconEl(entry), text);
  if (editMode) {
    el.appendChild(createDeleteEl(entry));
  } else {
    addDragHandlers(el, entry);
  }
  return el;
}

function createCardEl(section, entries) {
  const el = document.createElement("section");
  el.className = "card";
  el.dataset.section = section.key;

  const title = document.createElement("h2");
  title.className = "card-title";
  title.textContent = section.title;
  el.append(title, ...entries.map(createEntryEl));

  el.addEventListener("dragover", (e) => {
    if (dragKey === null) return;
    e.preventDefault();
    e.dataTransfer.dropEffect = "move";
    clearDropMarks();
    el.classList.add("drop-target");
  });

  el.addEventListener("dragleave", (e) => {
    if (!el.contains(e.relatedTarget)) el.classList.remove("drop-target");
  });

  el.addEventListener("drop", (e) => {
    if (dragKey === null) return;
    e.preventDefault();
    moveEntry(dragKey, section.key);
  });

  return el;
}

// Split the cards, in their order, into columns of about the same height.
function balance(heights, count) {
  const prefix = [0];
  heights.forEach((height) => prefix.push(prefix[prefix.length - 1] + height));
  const cost = (from, to) => (prefix[to] - prefix[from]) ** 2;
  const best = [[0, ...heights.map(() => Infinity)]];
  const split = [[]];
  for (let column = 1; column <= count; column++) {
    best.push(prefix.map(() => Infinity));
    split.push(prefix.map(() => 0));
    for (let to = column; to <= heights.length; to++) {
      for (let from = column - 1; from < to; from++) {
        const value = best[column - 1][from] + cost(from, to);
        if (value < best[column][to]) {
          best[column][to] = value;
          split[column][to] = from;
        }
      }
    }
  }
  const groups = [];
  for (let column = count, to = heights.length; column > 0; column--) {
    const from = split[column][to];
    groups.unshift(heights.map((_, i) => i).slice(from, to));
    to = from;
  }
  return groups;
}

function layout(cards) {
  const columnsEl = document.getElementById("columns");
  renderedWidth = columnsEl.clientWidth;
  const fit = Math.max(
    1,
    Math.floor((renderedWidth + GAP) / (COLUMN_WIDTH + GAP)),
  );
  columnsEl.style.setProperty(
    "--column-width",
    `${(renderedWidth - (fit - 1) * GAP) / fit}px`,
  );

  const columns = Array.from({ length: Math.min(fit, cards.length) }, () => {
    const column = document.createElement("div");
    column.className = "column";
    return column;
  });
  columnsEl.replaceChildren(...columns);
  if (columns.length === 0) return;

  columns[0].append(...cards);
  const heights = cards.map((card) => card.offsetHeight + GAP);
  balance(heights, columns.length).forEach((group, i) =>
    columns[i].append(...group.map((index) => cards[index])),
  );
  columnsEl.querySelectorAll(".url").forEach(fitUrl);
}

function render() {
  const entries = allEntries();
  layout(
    sections.flatMap((section) => {
      const own = entriesOf(section.key, entries);
      return own.length ? [createCardEl(section, own)] : [];
    }),
  );
}

new ResizeObserver(() => {
  if (document.getElementById("columns").clientWidth !== renderedWidth) {
    render();
  }
}).observe(document.getElementById("columns"));

const addressSwitch = document.getElementById("addressSwitch");
addressSwitch.checked = showAddresses;
addressSwitch.disabled = !addressesKnown;
if (!addressesKnown) {
  document.getElementById("addressLabel").title =
    "The addresses of the hosts are not available";
}
addressSwitch.addEventListener("change", () => {
  showAddresses = addressSwitch.checked;
  localStorage.setItem(ADDRESSES_KEY, showAddresses);
  render();
});

// Edit mode toggle
const editBtn = document.getElementById("editBtn");
editBtn.addEventListener("click", () => {
  editMode = !editMode;
  editBtn.classList.toggle("active", editMode);
  render();
});

// Modal
const modal = document.getElementById("modal");
const inputName = document.getElementById("inputName");
const inputUrl = document.getElementById("inputUrl");
const inputSection = document.getElementById("inputSection");
const inputKind = document.getElementById("inputKind");

sections.forEach((section) =>
  inputSection.appendChild(new Option(section.title, section.key)),
);

document.getElementById("addBtn").addEventListener("click", () => {
  inputName.value = "";
  inputUrl.value = "";
  inputSection.value = OTHER_SECTION;
  inputKind.value = "link";
  modal.classList.add("show");
  inputName.focus();
});

document.getElementById("btnCancel").addEventListener("click", () => {
  modal.classList.remove("show");
});

document.getElementById("btnSave").addEventListener("click", () => {
  const name = inputName.value.trim();
  const url = inputUrl.value.trim();
  if (name && url) {
    edits.added.push({
      id: Date.now().toString(36),
      section: inputSection.value,
      name,
      url,
      kind: inputKind.value,
    });
    saveEdits();
    render();
    modal.classList.remove("show");
  }
});

modal.addEventListener("click", (e) => {
  if (e.target === modal) modal.classList.remove("show");
});

render();

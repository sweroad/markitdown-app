import { askPermission, download, folderSupported, permission, pickFolder, rememberedFolder, save } from "./folder.js";

const SUPPORTED = new Set("pdf docx pptx xlsx xls msg epub html htm csv txt md json xml ipynb zip".split(" "));
const HINTS = {
  doc: "Äldre Word-format stöds inte. Spara filen som .docx först.",
  ppt: "Äldre PowerPoint-format stöds inte. Spara filen som .pptx först.",
};
for (const ext of ["png", "jpg", "jpeg", "gif", "tif", "tiff", "bmp", "webp", "heic"]) HINTS[ext] = "Bilder stöds inte, eftersom det kräver OCR.";
const MAX_BYTES = 200 * 1024 * 1024;

const $ = (id) => document.getElementById(id);
let items = [];
let nextId = 1;
let current = null;
let worker = null;
let engineReady = false;
let engineFailed = false;
let folder = null;
let folderState = "none"; // none | prompt | ok | download
let folderNote = "";
let saving = Promise.resolve();

// ---- Konverteringsmotorn ----

function startWorker() {
  worker?.terminate();
  engineReady = false;
  worker = new Worker("./worker.js", { type: "module" });
  worker.onmessage = ({ data }) => {
    if (data.type === "ready") {
      engineReady = true;
      $("engine").textContent = "Redo att konvertera.";
      pump();
    } else if (data.type === "fatal") {
      engineBroken(data.error);
    } else if (current && data.id === current.id) {
      const item = current;
      current = null;
      if (data.type === "crashed") {
        fail(item, "Konverteringen kraschade. Filen kan vara för stor för webbläsarens minne.", data.error);
        restartWorker();
      } else if (data.error) {
        fail(item, data.error, data.detail);
      } else {
        item.markdown = data.markdown;
        item.warning = data.warning;
        item.file = null;
        store(item);
      }
      pump();
    }
  };
  worker.onerror = (e) => engineBroken(e.message);
}

function restartWorker() {
  $("engine").textContent = "Startar om konverteringen…";
  startWorker();
}

function engineBroken(detail) {
  console.error(detail);
  engineFailed = true;
  engineReady = false;
  $("engine").textContent = "Konverteringen kunde inte starta. Ladda om sidan, och kontrollera att servern går att nå.";
  for (const item of items) if (item.status === "queued" || item.status === "running") fail(item, "Konverteringen kunde inte starta.");
  current = null;
}

async function pump() {
  if (!engineReady || current) return;
  const item = items.find((i) => i.status === "queued");
  if (!item) return;
  current = item;
  update(item, "running");
  try {
    const buffer = await item.file.arrayBuffer();
    if (current === item) worker.postMessage({ id: item.id, name: item.name, buffer }, [buffer]);
  } catch (e) {
    if (current !== item) return;
    current = null;
    fail(item, "Filen gick inte att läsa. Den kan ha flyttats eller vara låst av ett annat program.", e);
    pump();
  }
}

// ---- Kön ----

function add(name, file, problem) {
  const ext = name.includes(".") ? name.split(".").pop().toLowerCase() : "";
  const item = { id: nextId++, name, file, status: "queued" };
  items.push(item);
  if (!problem && !SUPPORTED.has(ext)) problem = HINTS[ext] ?? "Filtypen stöds inte.";
  if (!problem && file.size > MAX_BYTES) problem = "Filen är större än 200 MB.";
  if (!problem && engineFailed) problem = "Konverteringen kunde inte starta.";
  if (problem) fail(item, problem);
  else update(item, "queued");
}

function fail(item, note, detail) {
  if (detail) console.warn(item.name, detail);
  item.file = null;
  update(item, "failed", note);
}

function remove(item) {
  items = items.filter((i) => i !== item);
  item.row?.remove();
  if (current === item) {
    current = null;
    restartWorker(); // Enda sättet att avbryta en pågående konvertering.
  }
  summarize();
}

// ---- Spara ----

function store(item) {
  update(item, "saving");
  saving = saving.then(() => storeNow(item));
}

async function storeNow(item) {
  if (!items.includes(item)) return;
  if (folderState === "download") return downloadItem(item);
  if (folderState !== "ok") return update(item, "waiting", folder ? "Klar. Tillåt mappen för att spara." : "Klar. Välj en mapp för att spara.");
  try {
    const saved = await save(folder, item.name, item.markdown);
    item.markdown = null;
    const wanted = item.name.replace(/(?!^)\.[^.]*$/, "") + ".md";
    update(item, "saved", saved === wanted ? `Sparad som ${saved}` : `Sparad som ${saved}, eftersom ${wanted} redan fanns`);
  } catch (e) {
    console.warn(item.name, e);
    if (e.name === "NotAllowedError") {
      folderState = "prompt";
      update(item, "waiting", "Klar. Tillåt mappen för att spara.");
    } else if (e.name === "NotFoundError") {
      folder = null;
      folderState = "none";
      folderNote = "Den tidigare mappen finns inte längre.";
      update(item, "waiting", "Klar. Välj en mapp för att spara.");
    } else {
      update(item, "waiting", "Kunde inte sparas i mappen. Kontrollera diskutrymme och behörighet.");
    }
    renderFolder();
  }
}

function downloadItem(item) {
  const name = download(item.name, item.markdown);
  item.markdown = null;
  update(item, "saved", `Nedladdad som ${name}`);
}

function storeWaiting() {
  for (const item of items) if (item.status === "waiting") store(item);
}

// ---- Mappen ----

function renderFolder() {
  const [title, note, pick] = {
    none: ["Ingen mapp vald", folderNote || "Välj var .md-filerna ska hamna, gärna en egen undermapp i Dokument.", "Välj mapp"],
    prompt: [`Mapp: ${folder?.name}`, "Webbläsaren behöver ditt godkännande igen.", "Byt mapp"],
    ok: [`Sparas i mappen ${folder?.name}`, "Befintliga filer skrivs aldrig över.", "Byt mapp"],
    download: ["Filerna laddas ner", folderNote || "Den här webbläsaren kan inte spara direkt i en vald mapp. Använd Edge eller Chrome för det.", "Försök välja mapp"],
  }[folderState];
  $("folder-title").textContent = title;
  $("folder-note").textContent = note;
  $("folder-pick").textContent = pick;
  $("folder-pick").hidden = !folderSupported();
  $("folder-pick").classList.toggle("primary", folderState === "none");
  $("folder-allow").hidden = folderState !== "prompt";
  $("folder-download").hidden = folderState !== "none";
}

$("folder-pick").onclick = async () => {
  try {
    folder = await pickFolder();
    folderState = "ok";
    folderNote = "";
  } catch (e) {
    if (e.name === "AbortError") {
      // Dialogen stängdes, men en spärr från IT kan ge samma fel. Behåll en tidigare vald mapp.
      if (folderState === "none") folderNote = "Ingen mapp valdes. Går det inte att välja en kan du ladda ner filerna i stället.";
      return renderFolder();
    }
    console.warn(e);
    folderState = "download";
    folderNote = "Webbläsaren tillåter inte mappval här. IT kan ha stängt av det.";
  }
  renderFolder();
  storeWaiting();
};

$("folder-download").onclick = () => {
  folderState = "download";
  folderNote = "De hamnar i webbläsarens vanliga nedladdningsmapp.";
  renderFolder();
  storeWaiting();
};

$("folder-allow").onclick = async () => {
  if ((await askPermission(folder)) !== "granted") return;
  folderState = "ok";
  renderFolder();
  storeWaiting();
};

// ---- Visning ----

const LABELS = { queued: "Väntar", running: "Konverterar…", saving: "Sparar…" };

function button(label, onclick) {
  return Object.assign(document.createElement("button"), { type: "button", textContent: label, onclick });
}

function text(className, value) {
  return Object.assign(document.createElement("div"), { className, textContent: value });
}

function update(item, status, note = LABELS[status]) {
  item.status = status;
  if (!items.includes(item)) return;
  if (!item.row) $("list").append((item.row = document.createElement("li")));
  item.row.dataset.status = status;
  const info = document.createElement("div");
  info.append(text("name", item.name), text("status", note));
  if (item.warning) info.append(text("warning", item.warning));
  const actions = text("actions", "");
  if (status === "waiting") {
    if (folderState === "ok") actions.append(button("Försök igen", () => store(item)));
    actions.append(button("Ladda ner", () => downloadItem(item)));
  }
  if (status === "queued" || status === "running") actions.append(button("Avbryt", () => { remove(item); pump(); }));
  item.row.replaceChildren(info, actions);
  summarize();
}

function summarize() {
  const count = (...s) => items.filter((i) => s.includes(i.status)).length;
  const parts = [
    [count("queued", "running", "saving"), "kvar"],
    [count("waiting"), "ej sparade"],
    [count("saved"), "klara"],
    [count("failed"), "misslyckade"],
  ];
  $("summary").textContent = parts.filter(([n]) => n).map(([n, label]) => `${n} ${label}`).join(", ");
  $("queue").hidden = !items.length;
  $("clear").hidden = !count("saved", "failed");
}

$("clear").onclick = () => {
  for (const item of items.filter((i) => i.status === "saved" || i.status === "failed")) remove(item);
};

// ---- Lägga till filer ----

$("browse").onclick = () => $("files").click();
$("files").onchange = (e) => {
  for (const file of e.target.files) add(file.name, file);
  e.target.value = "";
  pump();
};

// Hela sidan tar emot filer, så att ett missat släpp inte öppnar filen i webbläsaren.
const hasFiles = (e) => e.dataTransfer?.types.includes("Files");
addEventListener("dragover", (e) => {
  if (!hasFiles(e)) return;
  e.preventDefault();
  e.dataTransfer.dropEffect = "copy";
  document.body.classList.add("dragging");
});
addEventListener("dragleave", (e) => {
  if (!e.relatedTarget) document.body.classList.remove("dragging");
});
addEventListener("drop", (e) => {
  document.body.classList.remove("dragging");
  if (!hasFiles(e)) return;
  e.preventDefault();
  for (const entry of e.dataTransfer.items) {
    if (entry.kind !== "file") continue;
    const file = entry.getAsFile();
    const directory = entry.webkitGetAsEntry?.();
    if (directory?.isDirectory) add(directory.name, null, "Det här är en mapp. Dra in filerna i stället.");
    else if (file) add(file.name, file);
  }
  pump();
});

addEventListener("beforeunload", (e) => {
  if (items.some((i) => ["queued", "running", "saving", "waiting"].includes(i.status))) e.preventDefault();
});

// ---- Start ----

startWorker();
if (folderSupported()) {
  folder = (await rememberedFolder()) ?? null;
  if (folder) folderState = (await permission(folder)) === "granted" ? "ok" : "prompt";
} else {
  folderState = "download";
}
renderFolder();
storeWaiting();

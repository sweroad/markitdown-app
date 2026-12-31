// Utmappen: välja, komma ihåg mellan besök och spara utan att skriva över.
export const folderSupported = () => "showDirectoryPicker" in window;

function store(mode, run) {
  return new Promise((resolve, reject) => {
    const open = indexedDB.open("till-markdown", 1);
    open.onupgradeneeded = () => open.result.createObjectStore("settings");
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const tx = open.result.transaction("settings", mode);
      const request = run(tx.objectStore("settings"));
      tx.oncomplete = () => { open.result.close(); resolve(request.result); };
      tx.onabort = () => { open.result.close(); reject(tx.error); };
    };
  });
}

// Om webbläsaren vägrar lagring fungerar sidan ändå, men mappen måste väljas om nästa gång.
export const rememberedFolder = () => store("readonly", (s) => s.get("folder")).catch(() => undefined);
const remember = (dir) => store("readwrite", (s) => s.put(dir, "folder")).catch(() => {});

export async function pickFolder() {
  const dir = await window.showDirectoryPicker({ id: "till-markdown", mode: "readwrite" });
  await remember(dir);
  return dir;
}

export const permission = (dir) => dir.queryPermission({ mode: "readwrite" });
export const askPermission = (dir) => dir.requestPermission({ mode: "readwrite" });

export const stem = (name) => name.replace(/(?!^)\.[^.]*$/, "");

async function freeName(dir, base) {
  for (let n = 1; ; n++) {
    const name = n === 1 ? `${base}.md` : `${base} (${n}).md`;
    try {
      await dir.getFileHandle(name);
    } catch (e) {
      if (e.name === "NotFoundError") return name;
      if (e.name !== "TypeMismatchError") throw e; // TypeMismatch: en mapp har redan namnet.
    }
  }
}

// Låset gör att två öppna flikar inte kan välja samma lediga namn.
export function save(dir, sourceName, markdown) {
  return navigator.locks.request("till-markdown-save", async () => {
    const name = await freeName(dir, stem(sourceName));
    const handle = await dir.getFileHandle(name, { create: true });
    try {
      const out = await handle.createWritable();
      await out.write(markdown);
      await out.close();
    } catch (e) {
      await dir.removeEntry(name).catch(() => {}); // Vår egen tomma fil, skapad raden ovanför.
      throw e;
    }
    return name;
  });
}

// Sidan ser inte vad som redan ligger i nedladdningsmappen, men ger aldrig två egna filer samma namn.
const downloaded = new Set();

export function download(sourceName, markdown) {
  const base = stem(sourceName);
  let name = `${base}.md`;
  for (let n = 2; downloaded.has(name.toLowerCase()); n++) name = `${base} (${n}).md`;
  downloaded.add(name.toLowerCase());
  const url = URL.createObjectURL(new Blob([markdown], { type: "text/markdown" }));
  const a = Object.assign(document.createElement("a"), { href: url, download: name });
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 60_000);
  return name;
}

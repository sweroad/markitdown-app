// Låtsat mappval för automatiska prov. Mappen är riktig men ligger i webbläsarens privata lagring.
window.pickMode = "ok"; // ok | cancel | policy
window.testDir = async () => (await navigator.storage.getDirectory()).getDirectoryHandle("ut", { create: true });
window.showDirectoryPicker = async () => {
  if (window.pickMode === "cancel") throw new DOMException("avbruten", "AbortError");
  if (window.pickMode === "policy") throw new DOMException("policy", "NotAllowedError");
  localStorage.permission = "granted";
  return window.testDir();
};
FileSystemHandle.prototype.queryPermission = async () => localStorage.permission ?? "prompt";
FileSystemHandle.prototype.requestPermission = async () => (localStorage.permission = "granted");
window.dropFiles = async (names) => {
  const dt = new DataTransfer();
  for (const n of names) {
    const file = typeof n === "string" ? new File([await (await fetch("/__test/file/" + encodeURIComponent(n))).arrayBuffer()], n) : n;
    dt.items.add(file);
  }
  dispatchEvent(new DragEvent("drop", { dataTransfer: dt, cancelable: true, bubbles: true }));
};
window.rows = () => [...document.querySelectorAll("#list li")].map((li) => `${li.dataset.status} | ${li.querySelector(".name").textContent} | ${li.querySelector(".status").textContent}${li.querySelector(".warning") ? " | ! " + li.querySelector(".warning").textContent : ""} | ${[...li.querySelectorAll("button")].map((b) => b.textContent)}`);
window.outFiles = async () => { const o = {}; for await (const [n, h] of (await testDir()).entries()) o[n] = h.kind === "file" ? (await (await h.getFile()).text()).slice(0, 60) : "(mapp)"; return o; };
window.settled = async (max = 40000) => { const end = Date.now() + max; await new Promise((r) => setTimeout(r, 200)); while (Date.now() < end && document.querySelector('li[data-status=queued],li[data-status=running],li[data-status=saving]')) await new Promise((r) => setTimeout(r, 100)); };

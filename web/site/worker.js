// Kör markitdown via Pyodide. Tar emot en fil i taget och svarar med markdown.
import { loadPyodide } from "./pyodide/pyodide.mjs";

async function get(path) {
  const response = await fetch(path);
  if (!response.ok) throw new Error(`${path}: ${response.status}`);
  return response;
}

const ready = (async () => {
  const base = new URL("./pyodide/", import.meta.url).href;
  const py = await loadPyodide({ indexURL: base });
  const wheels = await (await get("./pyodide/wheels.json")).json();
  await py.loadPackage(wheels.map((w) => `${base}wheels/${w}`), { checkIntegrity: false, messageCallback: () => {} });
  return py.runPythonAsync(await (await get("./convert.py")).text());
})();
ready.then(() => postMessage({ type: "ready" }), (e) => postMessage({ type: "fatal", error: String(e) }));

onmessage = async ({ data: { id, name, buffer } }) => {
  const convert = await ready;
  try {
    postMessage({ type: "result", id, ...JSON.parse(convert(name, new Uint8Array(buffer))) });
  } catch (e) {
    // convert() fångar vanliga fel själv. Hit kommer vi när motorn kraschat, till exempel vid minnesbrist.
    postMessage({ type: "crashed", id, error: String(e) });
  }
};

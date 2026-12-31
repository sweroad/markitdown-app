#!/bin/bash
# Hämtar Pyodide och Python-paketen till site/pyodide och kontrollerar varje fil mot pyodide.sha256.
# Kräver Python 3 med pip, curl och tar.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=314.0.8
DEST=site/pyodide

cp ../engine/convert.py site/convert.py # Samma konvertering som i Mac-appen.

check() { (cd "$DEST" && if command -v sha256sum >/dev/null; then sha256sum --quiet -c ../../pyodide.sha256; else shasum -a 256 --quiet -c ../../pyodide.sha256; fi); }

if [ -d "$DEST" ] && check >/dev/null 2>&1; then
  echo "Pyodide finns redan."
else
  rm -rf "$DEST" && mkdir -p "$DEST/wheels"
  curl -sSfL "https://registry.npmjs.org/pyodide/-/pyodide-$VERSION.tgz" | tar xz -C "$DEST" --strip-components 1 \
    package/pyodide.mjs package/pyodide.asm.mjs package/pyodide.asm.wasm package/python_stdlib.zip package/pyodide-lock.json

  # Paket med C-kod finns färdigbyggda för webbläsaren hos Pyodide.
  for name in cffi-2.0.0-cp314-cp314 cryptography-47.0.0-cp314-abi3 lxml-6.1.3-cp314-cp314 numpy-2.4.6-cp314-cp314 pandas-3.0.2-cp314-cp314 pillow-12.2.0-cp314-cp314; do
    curl -sSfL --output-dir "$DEST/wheels" -O "https://cdn.jsdelivr.net/pyodide/v$VERSION/full/$name-pyemscripten_2026_0_wasm32.whl"
  done
  python3 -m pip download -q --disable-pip-version-check --no-deps --only-binary=:all: --python-version 3.14 \
    --platform pyemscripten_2026_0_wasm32 -d "$DEST/wheels" -r requirements.txt
  # Den rena Python-varianten är den som är testad, inte den plattformsspecifika.
  python3 -m pip download -q --disable-pip-version-check --no-deps --only-binary=:all: --python-version 3.14 \
    --platform any --implementation py --abi none -d "$DEST/wheels" charset-normalizer==3.5.3
  check
fi

(cd "$DEST/wheels" && python3 -c "import glob, json; json.dump(sorted(glob.glob('*.whl')), open('../wheels.json', 'w'))")
echo "Klar. Webbsidan ligger i $PWD/site"

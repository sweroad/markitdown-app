"""Startas av appen: python3.14 -I -B engine.py fil... Skriver en JSON-rad per fil på stdout."""
import json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "site-packages")]

from convert import _convert


def blank_pages(raw):
    """Sidnummer (från 0) utan textlager. Appen läser dem med macOS textigenkänning."""
    import pypdfium2

    pdf = pypdfium2.PdfDocument(raw)
    try:
        return [i for i in range(len(pdf)) if not pdf[i].get_textpage().get_text_range().strip()]
    finally:
        pdf.close()


for path in sys.argv[1:]:
    try:
        with open(path, "rb") as f:
            raw = f.read()
        result = _convert(os.path.basename(path), raw)
        if path.lower().endswith(".pdf"):
            try:
                result["blank"] = blank_pages(raw)
            except Exception:
                pass  # Lösenordsskyddad eller trasig: _convert har redan gett ett begripligt fel.
    except OSError as e:
        result = {"error": f"Filen gick inte att läsa: {e.strerror}."}
    result["path"] = path
    print(json.dumps(result), flush=True)  # Ren ASCII, så att varje rad är exakt ett svar.

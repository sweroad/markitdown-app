"""Anropar markitdown och rättar det som ofta blir fel för svenska filer.

convert(namn, bytes) -> JSON med markdown, warning eller error. Fungerar även i webbläsaren via Pyodide.
"""
import csv, io, json, re, sys, types
from pathlib import PurePath

# magika kräver onnxruntime, cirka 100 MB som inte behövs här. markitdown använder den bara
# för att gissa filtyp och faller tillbaka på filändelsen när gissningen inte är "ok".
class _Magika:
    def identify_stream(self, stream):
        return types.SimpleNamespace(status="unavailable")

_stub = types.ModuleType("magika")
_stub.Magika = _Magika
sys.modules["magika"] = _stub

from markitdown import MarkItDown, StreamInfo

_md = MarkItDown(enable_plugins=False)

_OLE = b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"
_TEXT = {".csv", ".txt", ".html", ".htm", ".xml", ".json", ".md"}
_WESTERN = set("åäöÅÄÖæøÆØéèêëÉÈÊËáàâãÁÀÂÃíìîïÍóòôõÓÒúùûÚüÜñÑçÇßýÝðþ§°´¨¸·•…–—‘’‚“”„«»‹›€£¥©®™±×÷½¼¾¹²³µ¿¡ªº\xa0\xad")

ERRORS = {
    "password": "Filen är lösenordsskyddad. Ta bort lösenordet och försök igen.",
    "encrypted": "Filen är krypterad, med lösenord eller en känslighetsetikett, eller sparad i ett äldre Office-format.",
    "empty": "Ingen läsbar text hittades. Filen är troligen skannad och behöver OCR.",
    "empty_other": "Filen innehåller ingen text.",
    "limit": "Filen är för stor eller komplex för att konverteras.",
    "failed": "Filen kunde inte läsas. Den kan vara skadad eller ha fel filändelse.",
}


def _charset(raw):
    """markitdown gissar ofta cp1250 för svensk text i cp1252 (å blir ĺ). Säg ifrån bara när vi är säkra."""
    if raw.startswith((b"\xff\xfe", b"\xfe\xff")) or re.search(rb"(charset|encoding)\s*=", raw[:2048], re.I):
        return None
    try:
        raw.decode("utf-8")
        return None
    except UnicodeDecodeError:
        pass
    try:
        text = raw.decode("cp1252")
    except UnicodeDecodeError:
        return None
    return "cp1252" if all(c < "\x80" or c in _WESTERN for c in text) else None


def _comma_csv(raw, charset):
    """Svenska Excel skriver CSV med semikolon, markitdown läser bara komma. Skriv om vid behov."""
    try:
        text = raw.decode("utf-16" if raw.startswith((b"\xff\xfe", b"\xfe\xff")) else charset or "utf-8-sig")
    except UnicodeDecodeError:
        return None
    first, _, rest = text.partition("\n")
    declared = re.fullmatch(r"sep=(.)\s*", first)
    if declared:
        text, first = rest, rest.partition("\n")[0]
    unquoted = re.sub(r'"[^"]*"', "", first)
    sep = declared[1] if declared else max(",;\t", key=unquoted.count)
    if sep == "," and not declared:
        return None
    out = io.StringIO()
    csv.writer(out).writerows(csv.reader(io.StringIO(text, newline=""), delimiter=sep))
    return out.getvalue().encode("utf-8")


def _pages_without_text(raw):
    import pypdfium2

    pdf = pypdfium2.PdfDocument(raw)
    try:
        total = len(pdf)
        blank = 0
        for i in range(total):
            page = pdf[i]
            text = page.get_textpage()
            blank += not text.get_text_range().strip()
            text.close()
            page.close()
        return blank, total
    finally:
        pdf.close()


def _convert(name, raw):
    ext = PurePath(name).suffix.lower()
    if ext in {".docx", ".xlsx", ".pptx"} and raw.startswith(_OLE):
        return {"error": ERRORS["encrypted"]}

    charset = _charset(raw) if ext in _TEXT else None
    if ext == ".csv" and (rewritten := _comma_csv(raw, charset)) is not None:
        raw, charset = rewritten, "utf-8"

    info = StreamInfo(extension=ext, filename=name, charset=charset)
    try:
        markdown = _md.convert_stream(io.BytesIO(raw), stream_info=info).markdown
    except Exception as e:
        kind = f"{type(e).__name__} {e}"
        code = "password" if "PDFPassword" in kind else "limit" if "ResourceLimit" in kind else "failed"
        return {"error": ERRORS[code], "detail": kind[-500:]}

    if not markdown.strip():
        return {"error": ERRORS["empty" if ext == ".pdf" else "empty_other"]}
    result = {"markdown": markdown}
    if ext == ".pdf":
        try:
            blank, total = _pages_without_text(raw)
        except Exception:
            blank = 0  # Kontrollen är bara en varning och får aldrig stoppa en lyckad konvertering.
        if blank:
            result["warning"] = f"{blank} av {total} sidor saknar läsbar text och kan vara skannade."
    return result


def convert(name, data):
    raw = data.to_bytes() if hasattr(data, "to_bytes") else data
    return json.dumps(_convert(name, raw), ensure_ascii=False)


convert

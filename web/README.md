# Till Markdown som webbsida

Samma konvertering som i Mac-appen, men helt i webbläsaren. Bra på en dator där man inte får installera program.

Python och [markitdown](https://github.com/microsoft/markitdown) körs på besökarens egen dator med [Pyodide](https://pyodide.org). **Dokumenten skickas aldrig till servern**, som bara levererar statiska filer. Sidans säkerhetsregler (CSP) hindrar den från att anropa andra servrar, och nginx nekar uppladdningar.

## Använda sidan

1. Välj en mapp där `.md`-filerna ska hamna. Webbläsaren minns den till nästa gång.
2. Släpp en eller flera filer på sidan.

Befintliga filer skrivs aldrig över, och originalen ligger kvar. I Chrome och Edge sparas filerna direkt i mappen. Webbläsare utan den funktionen, som Firefox och Safari, laddar ner dem i stället.

Första besöket hämtar cirka 30 MB. Därefter tar det några sekunder innan sidan är redo.

**Skillnader mot Mac-appen:** skannade sidor och bilder kan inte läsas, och filer får vara högst 200 MB.

## Köra den själv

Du behöver Docker samt Python 3 med pip för att hämta biblioteken.

```bash
git clone https://github.com/sweroad/markitdown-app.git
cd markitdown-app/web
./build.sh
docker compose up -d
```

`build.sh` hämtar Pyodide och Python-paketen till `site/pyodide` och jämför varje fil med `pyodide.sha256`.

Sidan svarar på `http://127.0.0.1:8310`, bara från samma dator. För att nå den från andra datorer behövs en proxy eller tunnel med **HTTPS**, annars tillåter webbläsaren inte mappvalet. Lägg i så fall proxyn framför port 8310 eller ändra porten i `docker-compose.yaml`.

## Utveckling

| Fil | Innehåll |
|---|---|
| `site/app.js` | Kö, drag and drop och visning |
| `site/folder.js` | Utmapp och sparande |
| `site/worker.js` | Kör markitdown i en egen tråd |
| `../engine/convert.py` | Konverteringen, delad med Mac-appen. Kopieras in av `build.sh` |

Testa utan Docker:

```bash
python3 tests/server.py
```

Öppna sedan `http://localhost:8765`. På `/__test/ui` finns sidan med ett låtsat mappval för automatiska prov.

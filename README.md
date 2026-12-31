<img src="icon.svg" width="96" alt="">

# Till Markdown

En liten menyradsapp för Mac som gör om dokument till Markdown. Dra en fil till ikonen och få en `.md`-fil som är enkel att ge till Claude eller en annan AI, ofta med färre tokens än originalet.

Allt körs lokalt på datorn. Konverteringen görs av [markitdown](https://github.com/microsoft/markitdown) från Microsoft, och skannade sidor läses med textigenkänningen i macOS.

Kan du inte installera program finns samma konvertering som [webbsida](web/README.md). Även där stannar filerna på din egen dator.

## Använda appen

| Sätt | Gör så här |
|---|---|
| Dra och släpp | Dra filer till ikonen i menyraden |
| Kortkommando | Markera filer i Finder och tryck <kbd>⌃</kbd><kbd>⌥</kbd><kbd>M</kbd> |
| Högerklick | Högerklicka i Finder och välj *Till Markdown* under Tjänster eller Snabbåtgärder |
| Menyn | Klicka på ikonen och välj *Välj filer…* |

`.md`-filen sparas bredvid originalet eller i en mapp du väljer. Befintliga filer skrivs aldrig över: finns `rapport.md` redan heter den nya `rapport (2).md`. Resultatet läggs också i urklipp, och en notis visar ungefär hur många tokens texten tar.

**Klistra in i Claude** tar fram Claude-appen och klistrar in filen i den chatt som är öppen. Du trycker själv på skicka. I menyn kan du slå på att det sker direkt efter varje konvertering.

## Filer som stöds

- **Dokument:** PDF, Word (`.docx`), PowerPoint (`.pptx`), Excel (`.xlsx`, `.xls`), Outlook (`.msg`) och EPUB
- **Text och data:** HTML, CSV, TXT, Markdown, JSON, XML, Jupyter (`.ipynb`) och ZIP
- **Bilder och skannade PDF:er:** PNG, JPEG, HEIC, TIFF, BMP, GIF och WebP läses med textigenkänning

Utöver det markitdown gör själv rättar appen två saker som är vanliga i svenska filer: `å` i äldre Windows-textfiler och CSV med semikolon.

### Begränsningar

- Textavläsning kan ge fel. Kontrollera viktiga siffror.
- Tabeller i skannade filer blir vanlig text.
- I en PDF där bara vissa sidor är skannade hamnar de avlästa sidorna sist.
- Bilder och diagram följer inte med.
- Äldre `.doc` och `.ppt`, lösenordsskyddade och krypterade filer stöds inte.

## Installera

Det finns ingen färdig nedladdning, utan appen byggs på din egen dator. Du behöver en Mac med Apple-processor, [Homebrew](https://brew.sh) och Xcode eller dess kommandoradsverktyg (`xcode-select --install`).

```bash
brew install python@3.14
git clone https://github.com/sweroad/markitdown-app.git
cd markitdown-app
./build.sh
cp -R "build/Till Markdown.app" /Applications/
open "/Applications/Till Markdown.app"
```

Appen använder Homebrews Python även när den körs, så `python@3.14` måste finnas kvar. Den är byggd för macOS 14 eller senare men bara testad på macOS 27.

### Behörigheter

macOS frågar första gången något behövs:

- **Finder (Automatisering)** för att kortkommandot ska se vilka filer du har markerat
- **Hjälpmedel** för att klistra in i Claude. Utan den ligger filen i urklipp och du trycker <kbd>⌘</kbd><kbd>V</kbd> själv
- **Notiser** och åtkomst till mappar som Dokument och Skrivbord

Appen är signerad lokalt, så macOS kan fråga om Hjälpmedel igen när du har byggt om den.

### Om något inte fungerar

- **Ikonen syns inte:** den kan ligga bakom kamerahacket eller vara avstängd under Systeminställningar → Menyrad.
- **Första textavläsningen är långsam:** macOS förbereder sin modell efter en ny installation, vilket kan ta en dryg minut.

## Utveckling

| Fil | Innehåll |
|---|---|
| `Sources/App.swift` | Ikon, meny, kortkommando, notiser och Claude |
| `Sources/Converter.swift` | Kör motorn, textigenkänning och sparar filer |
| `engine/convert.py` | Anropet till markitdown och rättningarna för svenska filer |
| `engine/requirements.txt` | Python-paketen, med låsta versioner |
| `web/` | [Webbversionen](web/README.md) |

Konvertera utan gränssnitt:

```bash
"build/Till Markdown.app/Contents/MacOS/Till Markdown" --convert utmapp fil1.pdf fil2.docx
```

Testa menyn och släppfunktionen:

```bash
swiftc -swift-version 5 Sources/App.swift Sources/Converter.swift tests/ui.swift -o build/uitest && build/uitest
```

## Licens

[MIT](LICENSE). Markitdown, Pyodide och övriga bibliotek hämtas när du bygger och har egna licenser.

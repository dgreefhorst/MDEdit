# MDEdit — native macOS-app (SwiftUI)

Document-gebaseerde Mac-app: SwiftUI `DocumentGroup` + `FileDocument` voor het bestandsbeheer, en een WKWebView met de WYSIWYG-editor voor het bewerken.

## Bouwen
Vereist macOS 13+ en de Xcode Command Line Tools (`xcode-select --install`).

    ./build.sh
    open "build/MDEdit.app"

Het script bouwt een universal app (Apple Silicon + Intel), maakt het icoon en ondertekent de app ad-hoc.

## Native functies (van macOS zelf)
- Bestand-menu: Nieuw, Openen, Recent geopend, Opslaan, Opslaan als… (schrijft naar een nieuwe locatie en gaat daar verder), Dupliceer, Wijzig naam…, Verplaats naar…, Vorige versie
- Automatisch opslaan in het bestand zelf, met versiegeschiedenis
- Meerdere vensters en tabbladen, "Open met…" in Finder, `.md` en `.mmd` worden aan deze app gekoppeld
- Titelbalk met bestandsnaam en bewerkt-markering, Spotlight/QuickLook blijven werken
- Lichte/donkere weergave volgt het systeem; Weergave-menu met Cmd+Option+1/2/3
- Zoeken-menu (Cmd+F, Cmd+G, Shift+Cmd+G) met een zoekbalk in de editor
- In-/uitzoomen van de tekst met Cmd+= en Cmd+-, terug naar 100% met Cmd+0 (ook in het Weergave-menu); de gekozen grootte wordt onthouden
- Knop in de werkbalk die de breedte in drie standen zet: standaard leesbreedte, volledige schermbreedte en halverwege daartussen; de keuze wordt onthouden
- Ongedaan maken/opnieuw in het Wijzig-menu met Cmd+Z en Shift+Cmd+Z, plus de knoppen in de werkbalk
- Help-menu met ingebouwde Nederlandstalige hulp (Cmd+? of Help > MDEdit Help)
- Werkt volledig offline (marked, turndown en mermaid zijn meegeleverd)

## Diagrammen (Mermaid)
- Een ` ```mermaid `-blok in een `.md`-bestand wordt direct als diagram getekend; klik op het diagram om het te vergroten (zoomen met de knoppen of knijpen, slepen om te verschuiven) en gebruik **Bron bewerken** of Option-klik om de Mermaid-bron aan te passen
- Een los `.mmd`-bestand opent als diagram (Editor-weergave) met de bron in de Markdown-weergave; opslaan schrijft de ruwe Mermaid-bron terug
- Het thema (licht/donker) wordt op de diagrammen toegepast
- Een nog onvolledige Mermaid-bron geeft geen groot foutblok: het laatst getekende diagram blijft gedimd staan met een kleine melding erbij (met regelnummer). In het venster **Mermaid-bron** verschijnt de foutmelding als één regel onder het tekstveld. Mermaid's eigen foutdiagram wordt onderdrukt, en tijdens het typen in de Markdown-weergave wordt pas getekend als je even stopt
- Het venster **Mermaid-bron** heeft regelnummers; de regel waar de fout zit wordt rood gemarkeerd. Met de knop **Cheatsheet** klap je een korte snelreferentie open voor het diagramtype dat bovenaan staat (flowchart, sequence, class, ER, Gantt, enz.)
- De knop **Diagram invoegen** in de werkbalk opent een keuzelijst met diagramtypen en een basis­sjabloon dat je eerst kunt aanpassen; het diagram wordt als `mermaid`-blok in het document gezet (of als fenced block op de cursor in de Markdown-weergave)

## Ongedaan maken
De editor houdt een eigen geschiedenis bij van de Markdown-bron. Cmd+Z maakt ongedaan, Shift+Cmd+Z (of Cmd+Y) doet opnieuw; de knoppen ↶ en ↷ in de werkbalk doen hetzelfde en zijn uitgeschakeld als er niets is om terug of vooruit te gaan. Snel getypte tekens worden tot één stap gebundeld, en bij het openen van een document begint een nieuwe geschiedenis.

De standaard undo van de webweergave wordt hiervoor niet gebruikt: die is onbetrouwbaar omdat de editor de inhoud bij elke wijziging opnieuw opbouwt.

## Zoeken en vervangen
Cmd+F opent de zoekbalk onder de werkbalk. Alle treffers worden in de editor gemarkeerd en de huidige treffer springt in beeld; met Enter, Cmd+G en Shift+Cmd+G ga je naar de volgende of vorige treffer, Esc sluit de balk. In de Markdown-weergave wordt de treffer in de tekst geselecteerd en naar de juiste regel gescrold. Zoeken is niet hoofdlettergevoelig.

Met de knop **Vervangen** (of Shift+Cmd+F) klap je een vervangveld open voor de huidige treffer (Enter) of alle treffers tegelijk (Shift+Cmd+Enter). Dit werkt in de editor, de gesplitste weergave en de Markdown-bron.

## Documentoverzicht
De knop **Documentoverzicht** in de werkbalk, of **Documentoverzicht** in het Weergave-menu (Cmd+Option+O), toont een zijbalk met alle koppen van het document. Klikken op een kop springt naar de bijbehorende plek in de huidige weergave (editor, gesplitst of Markdown-bron) en zet de kop bovenaan. De stand van de knop wordt onthouden. Koppen in codeblokken en front matter tellen niet mee.

## Mappen
Via **Bestand > Open map…** (Shift+Cmd+O) of de knop **Open map…** op het startscherm open je een map. Links verschijnt een boomweergave met mappen en bestanden; klikken op een `.md`- of `.mmd`-bestand opent het in de editor. De boomweergave blijft zichtbaar en klap je dicht met de knop rechtsboven in de werkbalk, het pijltje in de kop van de zijbalk of **Weergave > Zijbalk** (Option+Cmd+B). Klik je op een ander bestand terwijl er nog niet-opgeslagen wijzigingen zijn, dan wordt eerst gevraagd of je die wilt opslaan.

## Invoegen-menu
Het menu **Invoegen** bevat opdrachten voor een link (Cmd+K), afbeelding, tabel, diagram, voetnoot, front matter (Cmd+Option+F), kop 1 t/m 6, citaat, codeblok, inline code, opsomming, genummerde lijst, takenlijst en horizontale lijn. Ze werken in de editor, de gesplitste weergave en de Markdown-bron.

## Tabellen
Zodra de cursor in een tabelcel staat, verschijnt een tabelbalk met **Rij +**, **Rij −**, **Kolom +**, **Kolom −** en een keuze voor de kolomuitlijning (links, midden, rechts). De koprij kan niet worden verwijderd en een tabel houdt altijd minstens één rij en één kolom. De uitlijning wordt als GFM-notatie (`:---`, `:---:`, `---:`) in de Markdown-bron opgeslagen en bij het openen weer toegepast.

## Grote documenten
Bij grote bestanden worden zware bewerkingen uitgesteld tot je even stopt met typen: de editor synchroniseert de Markdown-bron en de app dan alsnog, en de woordtelling wordt daarna bijgewerkt. De undo-geschiedenis is op geheugengrootte begrensd en de lokale browseropslag wordt in de app overgeslagen. In de Markdown-bron worden regelnummers en syntaxkleuring boven circa 60.000 tekens tijdens het typen tijdelijk verborgen en daarna bijgewerkt; boven circa 200.000 tekens schakelt de bronweergave over op een snelle tekstweergave zonder regelnummers en kleuring.

## Markdown-bron
In de Markdown-weergave en de gesplitste weergave tonen regelnummers de regels van de bron en is de Markdown gesyntax-highlight: koppen, opmaak, code, links, citaten, lijsten, front matter en voetnoten krijgen een eigen kleur. De regelnummers en highlighting blijven uitgelijnd bij zachte regelafbreking, scrollen en tekstzoom.

## Voetnoten
Voetnoten met `[^1]` en definities als `[^1]: tekst` worden als superscriptverwijzing en genummerde notenlijst onderaan het document getoond. Klik op een verwijzing om naar de bijbehorende noot te springen. Klik op de notenlijst om de definities aan te passen; meerdere regels per noot (ingesprongen) worden ondersteund. Bij opslaan gaan verwijzingen en definities weer als Markdown terug.

## Overige opmaak
Koppen tot en met niveau 6 zijn beschikbaar in de werkbalk en via de `#`-sneltoets tijdens typen. Inline HTML-opmaak zoals `<mark>`, `<sub>`, `<sup>` en `<kbd>` wordt getoond en blijft bij opslaan behouden.

## Exporteren
Via de werkbalk exporteer je het document naar een zelfstandige HTML-pagina of naar een echt MS Word-bestand (`.docx`, OOXML met opmaak, koppen, lijsten, tabellen, links en ingebedde afbeeldingen). De export opent het standaard macOS-opslaanpaneel. Afbeeldingen (data-URL's en URL's) worden als media in het docx-bestand opgenomen; in de app worden remote afbeeldingen via de native kant opgehaald.

Met **PDF** exporteer je het document als A4-PDF met paginering (alleen de inhoud, zonder werkbalk). Een donker thema wordt voor de PDF tijdelijk licht, zodat tekst en diagrammen leesbaar blijven.

Mermaid-diagrammen gaan in het `.docx` als **afbeelding** mee (op drievoudige resolutie). Word's eigen SVG-weergave geeft mermaid's uitvoer niet goed weer — ook niet als je de SVG handmatig invoegt — dus een SVG in het docx levert hokken zonder tekst of ontbrekende randen op.

Open je een los `.mmd`-bestand, dan verschijnt er een extra knop:
- **SVG** — het diagram zelf als vector-SVG, op het formaat van het diagram, met echte tekst en zonder filters die tekenprogramma's als Inkscape en Illustrator niet ondersteunen.
- **PDF** — bij een los `.mmd`-bestand exporteert de knop het diagram als vector-PDF op het formaat van het diagram. Dit is de route voor MS Word: de PDF bestaat uit vectoren en tekst (geen plaatje) en is in Word in te voegen. Bij een gewoon Markdown-document exporteert dezelfde knop het hele document als A4-PDF.

## Projectstructuur
- `Sources/` — Swift: app, document en WKWebView-brug
- `Web/` — de editor (HTML/JS), zonder externe afhankelijkheden
- `Info.plist` — documenttypes (Markdown en Mermaid)
- `Resources/icon.png` — 1024×1024 icoon; vervang dit voor een eigen icoon

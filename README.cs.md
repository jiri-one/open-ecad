# Open ECAD

[English](README.md) · **Čeština**

Open ECAD je editor s otevřeným zdrojovým kódem pro elektroprojektanty, kteří
kreslí elektrická schémata a navrhují výstavbu rozváděčů podle norem IEC a EN.
Projekt se zaměřuje na evropský trh, nejdřív na Česko, Německo, Polsko,
Slovensko a Rakousko.

Kreslit můžete ručně s knihovnou 372 značek IEC 60617 nebo s pomocí AI.
Asistent připraví návrh změn. Než ho potvrdíte, prohlédnete si náhled přímo
ve výkresu. Celý návrh vrátíte jediným krokem zpět. Asistent zvládne několik
úprav na jedno zadání. Editor tak může zůstat jednoduchý.

Rozhraní i dokumentaci projektu můžete mít česky nebo anglicky. V plánu jsou
další jazyky. Externí asistenti mohou přes Model Context Protocol (MCP) číst
uložené projekty a navrhovat úpravy otevřeného dokumentu v desktopové aplikaci.

**[Stáhnout nejnovější testovací verzi pro Windows x64 (ZIP)](https://github.com/jiri-one/open-ecad/releases/latest/download/open-ecad-windows-x64-portable.zip)**

[Informace o vydání](https://github.com/jiri-one/open-ecad/releases/latest)
· [Kontrolní součet SHA-256](https://github.com/jiri-one/open-ecad/releases/latest/download/open-ecad-windows-x64-portable.zip.sha256)
· [Starší sestavení](https://github.com/jiri-one/open-ecad/releases)

Celý ZIP rozbalte do nové složky a spusťte `open_ecad.exe`. Ke spuštění
nepotřebujete Flutter ani Visual Studio. Volitelný převodník pro import PDF
se instaluje zvlášť.

## Funkce

- Otevřete více projektů a listů v záložkách. Přístroje můžete členit podle
  funkce, umístění a produktu ve tvaru `=funkce+umístění-produkt`.
- Kreslete vícepólová a jednopólová schémata. Knihovna má 14 kategorií značek.
  Najdete v ní například cívky a kontakty relé, snímače, jističe, proudové
  chrániče, motorové spouštěče, transformátory, svorky, vstupy a výstupy PLC
  i elektronické součástky.
- Propojte vývody, přidejte lomové body a pokračujte se sítí na jiném listu.
  Přístroje můžete přesouvat a otáčet i s vodiči. Do schématu můžete dokreslit
  čáry, obdélníky a texty.
- Ve výstavbě rozváděče rozmístěte přístroje ručně na společnou montážní plochu.
  Rozměry a polohy jsou v milimetrech. Stejnou výstavbu můžete zobrazit na více
  listech v různém měřítku.
- Přiřaďte komponentám artikly. Relé může mít na jednom listu cívku, na dalším
  kontakty a ve výstavbě montážní zobrazení. Kusovník ho započítá jen jednou.
- Založte formulář s prázdnou tabulkou nebo přidejte list kusovníku. Materiálový
  přehled, seznam komponent, rozpis sestav i nákupní seznam se při úpravách
  projektu průběžně aktualizují a podle potřeby rozdělí na více stránek.
- Nastavte rámeček a popisové pole pro projekt nebo pro jednotlivé listy.
  Všechny listy nebo vlastní výběr můžete exportovat do PDF i SVG.
- Kliknutím na počty chyb a upozornění ve stavovém řádku otevřete panel závad.
  Závady můžete filtrovat podle závažnosti nebo aktuálního listu. Kliknutím na
  závadu najdete příslušný objekt nebo otevřete jeho editor. Panel označí nové
  závady a spočítá, kolik jich poslední úprava vyřešila. Platí to i pro kroky
  zpět a znovu. Volba **Soubor → Zkontrolovat projekt** spustí kontrolu ihned.
  Ověří strukturu projektu, označení a spoje včetně nepřipojených vývodů.
  Kontrola neposuzuje dimenzování vodičů, jištění ani soulad elektroinstalace
  s normami.

Editor si můžete vyzkoušet přes **Soubor → Otevřít ukázkový projekt**. Na prvním
listu najdete cívku relé, na druhém kontakt a referenční zobrazení cívky.
Na dalších třech listech je výstavba a dva živé přehledy. Některé vývody
jsou záměrně nezapojené a část materiálu neurčená.

[Zásady výstavby rozváděče](docs/cabinet-layout.md) popisují, jak zohlednit
směr přívodů kabelů, ztrátové teplo a potřebné odstupy, jak seskupit svorky
a zkontrolovat počty dílů.

## Jazyk rozhraní a dokumentace

Editor při spuštění použije jazyk systému, pokud ho podporuje. Jinak se spustí
anglicky. Volbu pro všechny projekty uložíte v nabídce **Nastavení programu →
Jazyk a písmo rozhraní…**. Volbou **Jazyk systému** se vrátíte k výchozímu
nastavení. Náhled při tažení i stavová hlášení používají jazyk rozhraní.
Místní asistent přijímá příkazy v obou jazycích a odpovídá v jazyce
rozhraní. Přepnutí jazyka aktualizuje text otevřeného návrhu a popisky
v historii úprav. Zachová připravené příkazy, rozepsané texty, otevřené
karty, nastavení panelů, výběr, přiblížení i posun výkresu.

Nový projekt převezme jazyk rozhraní. Pro změnu v jednom projektu klikněte na
složku vedle jeho názvu a zvolte **Rámečky a údaje projektu… → Jazyk
dokumentace**. Změní se výchozí názvy projektu a listů, položky popisového pole,
křížové odkazy, názvy typů listů, hlavičky výkazů a formát čísel a dat ve
výkresech i v exportech PDF a SVG. Výkazy zapojení a výkazy s vlastní šablonou
používají jazyk dokumentace i v CSV. Ostatní CSV mají přeložené hlavičky, stálé kódy a čísla s desetinnou
tečkou bez oddělovačů tisíců. Změnu můžete
vrátit zpět. Označení přístrojů, čísla listů a ručně zadané názvy a texty
zůstanou beze změny.

Příkazový nástroj se řídí prostředím. Jazyk lze zvolit pomocí `--lang en` nebo
`--lang cs`, například `dart run ecad_core:open_ecad --lang cs validate
example.ecad.json --json`. Kódy a parametry diagnostiky jsou v obou jazycích
stejné.

## Kreslení s asistentem

Stiskněte **Ctrl+L** a popište změnu. Návrh můžete porovnat s původním výkresem.
Potvrďte ho tlačítkem **Použít změny** nebo ho zahoďte tlačítkem **Odložit návrh**.
**Esc** skryje náhled a návrh ponechá k použití. Pokud se projekt mezitím změní,
zadejte požadavek znovu. Editor starý návrh odmítne.

Ruční úpravy i návrhy asistenta používají stejné příkazy. Každý přijatý návrh
tvoří v historii úprav jeden krok. Příkazy Zpět, Znovu a kontrola projektu se
provedou hned.

### Místní příkazy

Výchozí režim **Místní příkazy** rozumí omezené sadě českých a anglických
příkazů. Funguje bez jazykového modelu i bez připojení k síti. Příkazy
zkoušejte jednotlivě.

Ve dvou příkladech zapojení nahraďte `-Q1:2` a `-K1:1` označením přístrojů
a vývodů z aktuálního listu. Ve vestavěné ukázce tyto vývody nejsou. Pro
vložení pojistky použijte existující vodič nebo vývody nejdřív propojte.
Oba vývody musí spojovat jeden vodič s volným přímým úsekem pro pojistku.

```text
Přidej motorový vývod
Vlož svorku
Přidej jistič QF2
Přidej třípólový jistič
Přidej pojistku F3
Propoj -Q1:2 a -K1:1
Vlož pojistku do vodiče mezi -Q1:2 a -K1:1
Vlož přepínací kontakt
Vlož čtyřpólový proudový chránič
Vlož potenciál L1
Duplikuj výběr 3×
Přejmenuj výběr na KM2
Smaž výběr
Zkontroluj projekt
Závady
Spoje -K1:A1
Odkazy
Vrať poslední změnu
```

Čtecí příkazy pracují s otevřeným projektem včetně neuložených změn.
Ve vestavěném příkladu zkuste `Spoje -K1:A1` nebo vyberte značku a příkazem
`Odkazy` vyhledejte další výskyty téhož kusu. Příkaz `Závady` shrne aktuální
problémy. Přehled zobrazí nejvýše šest položek do 4 KiB. Vložením nabídnutého
příkazu pokračujete od první nezobrazené položky ve stejné revizi.

Pro stránku ve formátu JSON zadejte `Čti`, název nástroje
z [oddílu o MCP](#server-mcp-jen-pro-čtení) a případně objekt JSON. Například
`Čti list_findings {"code":"unconnected_port","limit":5}` vypíše nejvýše pět
nezapojených vývodů. Příkaz `Čti` přijímá až 64 KiB a vrací nejvýše 16 KiB.
Pro další stránku předejte `nextOffset` jako `offset` a `revision` jako
`baseRevision`. Pokud funkce ve výpisu `list_functions` obsahuje
`nextTerminalOffset`, dočtěte nejprve její vývody. Ponechte stejný `offset`
a předejte tuto hodnotu jako `terminalOffset`. Při přechodu na další funkci
`terminalOffset` vynechte. Čtení probíhá místně a nevytváří návrh změn.

Chcete-li vyzkoušet úpravu, zjistěte aktuální revizi příkazem `Čti project_info`.
Pro revizi 7 zadejte
`Zkus {"baseRevision":7,"actions":[{"op":"insert_device","kind":"fuse"}]}`.
Příkaz volá `preview_actions` a ve výchozím stavu použije aktivní list
a vybrané přístroje. Přijímá až 64 KiB a vrací nejvýše 16 KiB ve formátu JSON.
Výkres, historie úprav i návrh čekající na schválení zůstanou beze změny.

Příkaz `Vlož` přijímá i klíč značky nebo název z knihovny v obou jazycích,
s diakritikou i bez ní.
Pro přejmenování vyberte právě jeden přístroj. Při propojování návrh ukáže,
které sítě se spojí. Při vkládání přístroje do vodiče asistent vyhledá volný
přímý úsek a přístroj podle něj natočí.

Motorový vývod vede fáze L1, L2 a L3 přes třípólový jistič a stykač k motoru.
Ochranný vývod motoru připojí k PE. Takto vytvořené motorové vývody sdílejí
tyto čtyři sítě v celém projektu.

### Volitelný model AI (experimentální)

Pro volné zadání otevřete v panelu asistenta **Nastavení AI připojení**.
Zadejte adresu služby Ollama a název nainstalovaného modelu. Zapněte volbu
**Používat model Ollama**. Výchozí adresa je `http://localhost:11434`. Model
není součástí aplikace.

Aplikace se ke službě Ollama připojí až při odeslání zadání v tomto režimu.
Odešle zadání, název a ID listu, ID vybraných přístrojů a seznam druhů značek
s názvy z knihovny. Přidá nejvýše 200 zobrazení přístrojů z aktuálního listu
s údaji o komponentách a vývodech. Poznámky komponent vynechá.

[Ollama Chat API](https://docs.ollama.com/api/chat) vrací strukturovanou odpověď
v JSON. Model může navrhnout vložení přístrojů či motorových vývodů a úpravy
vybraných přístrojů. Umí také vyžádat krok zpět, jeho obnovení a kontrolu
projektu. K propojení vývodů a vložení přístroje do vodiče použijte místní
příkazy. Asistent nemá příkazy pro práci se shellem ani se soubory a neumí
navrhnout libovolné zapojení.

Testy HTTP používají simulované odpovědi. Ve webové aplikaci musí připojení
splňovat i pravidla prohlížeče pro přístup z jiného původu a HTTPS. Viz
`OLLAMA_ORIGINS` v [Ollama FAQ](https://docs.ollama.com/faq).

### Návrhy přes MCP v desktopovém editoru

1. Na Linuxu nebo Windows otevřete dokument. V panelu asistenta zvolte
   **Externí asistent přes MCP → Vytvořit párovací kód**. Webový editor
   místní párování nepodporuje.
2. V rozbaleném balíku pro Windows spustíte editor souborem `open_ecad.exe`
   a server stdio příkazem `.\open_ecad_cli.exe mcp`. V klientovi zadejte
   úplnou cestu k `open_ecad_cli.exe` a jako jediný argument `mcp`.
   Při spuštění ze zdrojů v adresáři `packages/ecad_core` jednou spusťte
   `dart pub get` a pro server použijte `dart bin/open_ecad.dart mcp`.
   Pomocí výzvy klienta pro tajné údaje předejte kód serveru v proměnné prostředí
   `OPEN_ECAD_PAIR_CODE`. Kód nepatří do příkazu, uložené konfigurace ani zadání pro model.
3. Načtěte seznam nástrojů nebo zavolejte `editor_status`. V editoru
   zkontrolujte jméno uvedené klientem i PID místního serveru. Do dvou minut
   zvolte **Povolit tohoto klienta**. Klient pak může číst otevřený dokument
   včetně neuložených úprav. Připojte jen klienta, kterému tato data svěříte.
4. Tlačítkem **Prohlédnout návrh MCP** porovnejte výkresy, smazané objekty,
   spoje a závady. **Použít změny** vytvoří jeden krok historie.
   **Zamítnout návrh** ponechá dokument beze změny. Volbou **Odpojit a zrušit
   spárování** přístup ukončíte. Nové spojení vyžaduje nový kód.

Po potvrzení vrátí `editor_status` aktuální `documentId`, `sessionId`, `revision`
a `now` v milisekundách od začátku unixové epochy. Do `propose_actions`
předejte tato ID, jedinečné `requestId`, hodnotu `revision` v `baseRevision`,
hodnotu `now` v `issuedAt`, `sheetId` z `list_sheets`, výslovný výběr
`selectedDeviceIds` (bez výběru `[]`) a pole úprav `actions` podle
`describe_actions`. Stav návrhu zjistíte přes `proposal_status` s ID dokumentu,
relace a požadavku. Stejný stav vrátí i opakování totožného požadavku.
Platnost návrhu vyprší po dvou minutách. Při `editor_busy` vyčkejte, až uživatel
dokončí práci. Při `stale_revision` načtěte aktuální stav a předložte nový
návrh s novým ID.

### Server MCP jen pro čtení

V rozbaleném balíku pro Windows příkaz `.\open_ecad_cli.exe mcp projekt.oecad`
zpřístupní jeden uložený projekt přes stdio. Pro spuštění ze zdrojů jednou
spusťte `dart pub get` v adresáři `packages/ecad_core` a upravte obě absolutní
cesty v této konfiguraci klienta.
Popisy nástrojů i chybová hlášení se řídí jazykem CLI (prostředí nebo
`--lang cs|en`). Názvy nástrojů, schémata parametrů a výsledků i kódy chyb
zůstávají v obou jazycích stejné.

```json
{
  "mcpServers": {
    "open-ecad": {
      "command": "dart",
      "args": ["/src/open-ecad/packages/ecad_core/bin/open_ecad.dart", "mcp", "/projects/panel.oecad"]
    }
  }
}
```

Začněte nástroji `project_info` a `list_sheets`. Nástroj `get_sheet` vrátí
značky a trasy vodičů, `list_ports` vývody a `get_net` členy sítě napříč
listy. Nástroj `validate` poskytuje diagnostiku i u strukturálně chybných
projektů. U strukturálně platného projektu můžete použít i tyto nástroje.

| Otázka | Nástroje a parametry |
|---|---|
| Co vyžaduje pozornost? | V `list_findings` lze kombinovat volitelné filtry `sheetId`, `code` a `severity`. Každá položka obsahuje stabilní klíč `key`, kód, závažnost, zprávu a dostupné údaje o poloze a ID objektů. Při porovnávání klíčů mezi revizemi zachovejte i opakované klíče. |
| Kde se kus používá? | Podle úplného označení `designation` zjistěte v `list_components` jeho `componentId` a předejte ho nástrojům `list_occurrences` a `list_mounting`. Všechny ostatní výskyty včetně konceptů a skrytých cílů najde `list_cross_references` podle `deviceId` značky. |
| Které odkazy jsou na výkresu? | Zavolejte `list_reference_rows` s `deviceId`. Za textovými odkazy následují řádky obrazu kontaktů (`mirror` nebo `cross`). Řádky s cílem obsahují přesné `sheetId`, `deviceId` a text `reference` v jazyce dokumentu. Nepoužité kontakty nemají cíl. |
| Které otvory, kóty a přípojnice jsou na ploše? | Předejte její `layoutId` nástroji `list_drilling`, `list_mounting_dimensions` nebo `list_busbars`. |
| Kolik váží rozváděč a jaké má vnitřní ztráty? | Součty jsou v `cabinetTotals` u `list_mounting_layouts`. Chybějící údaje dohledáte v `list_cabinet_items` se stejným `layoutId`. |
| Kolik místa zbývá na liště? | Z `list_mounting_layouts` získejte `layoutId` a předejte ho nástroji `list_din_rails`. Pro každý řez zjistíte celkovou volnou délku, nejdelší úsek i jeho začátek v mm. Bez `layoutId` dostanete lišty všech ploch. |
| Které části plochy musejí zůstat volné? | Předejte `layoutId` nástroji `list_mounting_zones`. Vrátí souřadnice a rozměry nepřístupných zón v mm. |
| Které funkce nemají žádný výskyt? | Nástroji `list_functions` předejte `componentId` a `represented: false`. Bez filtru uvidíte všechny funkce, ID jejich vývodů a počty zapojovacích a odkazových zobrazení včetně konceptů. |
| Které kontakty jsou propojené? | `list_terminal_bridges` vrátí oba konce každého můstku a `list_connector_pins` odpovídající kontakty konektoru. Pro zapojení na vybrané straně předejte její `terminalId` nástroji `list_physical_connections`. |
| Jak je svorkovnice obsazená? | `list_terminal_strips` vrátí počty těles, osazených rezerv a součet známých šířek. Předejte `stripId` nástroji `list_terminal_levels` pro přehled uzlů, připojovacích míst a konců vodičů na každém patře. |
| Co je připojené k vývodu? | Podle `componentId` vrátí `list_terminals` fyzické vývody a `list_wiring_ports` jejich připojovací body ve výkresu. Hodnotu `netId` zapojeného vývodu předejte nástrojům `list_net_terminals` a `list_net_wires`. Parametr `exceptTerminalId` vynechá výchozí vývod a `terminalId` omezí výpis vodičů na přímo připojené. |
| Odkud pochází potenciál? | U vodiče ve výpisu `list_net_wires` nebo `list_physical_connections` najdete v `potential.source` výchozí značku a v `distance` počet překonaných pólů. Při konfliktu se místo výsledného jména zobrazí druhý zdroj v `conflict`. |
| Kam vede vodič? | Nástroj `list_physical_connections` s parametrem `wireId` vypíše celou trasu na listu po jednotlivých vodičích. Řádky se stejným `firstWireId` patří k sobě. Pořadí udává `stepIndex` od nuly. Při rozvětvení vrátí `list_connection_targets` první vývody a pokračovací značky na obou stranách vybraného vodiče. |
| Odkud pochází vlastnost vedení? | Ve výstupu `get_sheet`, `list_net_wires` a `list_physical_connections` najdete u každého údaje v `propertySources` zdrojový list, vodič a hodnotu. Při nevyřešeném rozporu výpis uvede dva zdroje a výslednou hodnotu vynechá. Nástroj `get_sheet` vrátí i místní nastavení. |
| Jaká čísla dostanou vodiče v této řadě? | `preview_wire_numbering` vrátí jeden řádek na fyzický spoj. Volitelně zadejte `start`, `step`, `prefix`, `digits`, `fixed`, `reserved`, `ranges`, `scope`, `fields` a `separator`. Filtr `sheetId` a stránkování se použijí až po očíslování. |
| Jak přečtu vlastní vlastnost? | Nástroji `list_properties` předejte `componentId`. Pro výskyt přidejte `sheetId` a `deviceId`. Vrátí pouze sdílené definice a u vyplněných hodnot uvede zdroj. |
| Co by změnilo přečíslování? | `preview_device_numbering` vrátí původní a navržená úplná označení bez zápisu. Volitelně zadejte `sheetId`, `componentIds`, `start` a `step`. Volba `convertProfile: true` použije výjimky pro třídy a `aboveMaximum` přepíše volbu číslování z projektu. Kus s hlavním výskytem jen jako odkaz vyberte výslovně podle ID. |
| Jaké značky lze použít? | `list_symbols` zná filtr `usedOnly` a knihovní klíč `key`. Pro společné náhrady zadejte v `list_symbol_replacements` hodnoty `sheetId` a `deviceIds`. Vrácené `kind` použijte v příkazu CLI `replaceSymbols` s poli `sheetId`, `ids` a jedinečnou předponou `wirePrefix` pro nové vodiče. |
| Kam spoj pokračuje? | V `list_continuations` zadejte `linkId` pro celou síť nebo `fromMarkerId` pro protějšky konkrétní značky. |
| Jak najdu samostatně zkopírovaný kontakt? | V odpovědi `list_components` má `auxiliaryOnly: true` a chybí mu `rowKey`, dokud nedostane artikl. |
| Jak najdu kabel a jeho konce? | V `list_components` použijte filtr `cable: true`. Pole `cable.from` a `cable.to` obsahují ID přístroje nebo vnější cíl a případně ID průchodky. Přístroj i průchodku vyhledejte podle jejich `componentId`. |
| Které kusy tvoří řádek kusovníku? | Nástroji `list_components` předejte `rowKey` z `list_bom_items` nebo `articleId` z `list_articles`. |
| Co potřebuji k jednomu kusu artiklu? | Nástroji `list_article_parts` předejte `articleId`. Dostanete povinné příslušenství a díly sestavy včetně vnořených počtů. |
| Kolik dílů vyžaduje celý projekt? | Rozpis sestav vrátí `list_bom_parts`. Množství k nákupu, počet balení a přebytek vrátí `list_bom_items`. Oba dotazy vynechávají ceny. |

Nejprve se vypíšou závady celého projektu, pak závady jednotlivých listů
v pořadí výkresu. V každé skupině rozhoduje kód, ID v klíči a poté aktuální
ID objektů. Když dva vodiče soutěží o jedinou volnou trasu, `list_findings`
ohlásí závadu `no_route` u pozdějšího vodiče v pořadí dokumentu.

`list_cross_references` uvede hlavní výskyt jako první. Další cíle řadí podle
nastavení projektu. Ve výchozím stavu rozhoduje pořadí listů, souřadnice Y,
souřadnice X a ID přístroje. `isPreferred` označuje přednostní výskyt každé
funkce. Viditelné řádky vypíše také příkaz
`dart run ecad_core:open_ecad references projekt.oecad <id-výskytu>`.

`list_ports` a
`get_net` řadí podle úplného označení a poté podle ID připojovacího bodu.
Rohy bez označení jsou na konci. `get_sheet` vypisuje postupně přístroje,
pokračovací značky, rohy a vodiče. Přístroje řadí podle úplného označení
a značky podle popisku, při shodě rozhoduje ID. Rohy a vodiče řadí podle ID.

Neznámé ID vrátí chybu, například `missing_sheet`. Platná ID bez shody vrátí
prázdnou stránku.

Výpisy začínají na `offset` 0 a standardně vracejí 20 položek. Parametr
`limit` přijímá hodnoty 1–50. Stránka může být kratší, aby se položky vešly
do 256 KiB. Opakujte stejný dotaz s hodnotou `nextOffset` v parametru
`offset`, dokud odpověď nepřestane obsahovat `nextOffset`. Volitelný
parametr `baseRevision` chrání před čtením jiné revize.

Schémata akcí asistenta v editoru vypíše `describe_actions`. Pro simulaci
dávky v paměti předejte nástroji `preview_actions` hodnotu `revision`
z `project_info` jako `baseRevision` a pole `actions` s 1–20 akcemi (nejvýše
100 příkazů). Výchozím cílem je první list bez výběru. Jiný list nebo výběr
určíte pomocí `sheetId` a `selectedDeviceIds`.

Při úspěchu je `valid` pravdivé. Hodnota `revision` označuje původní snímek,
`newRevision` výsledek simulace. ID v `createdIds` jsou dočasná. Seznam
`affected` uvádí vytvořené, změněné a smazané objekty. Nové závady
`introduced` a odstraněné závady `resolved` mají stejný formát jako
`list_findings`. Počet přetrvávajících závad udává `persisting`. Při odmítnutí
dostanete `valid: false`, kód `code` (například `stale_revision`) a přeloženou
zprávu `message`. Část `structuredContent` v kódování UTF-8 se musí vejít
do 256 KiB. Celá odpověď JSON-RPC včetně textové kopie má limit 1 MiB.
Při chybě `limit_exceeded` zmenšete dávku nebo výběr.

Samostatná akce `validate` zachová revizi. Snímek nemá historii pro akce
`undo` a `redo`. Umístění vychází z geometrie výkresu. Editor navíc měří text,
takže se umístění může lišit. V tomto režimu server nemůže zapisovat soubory
ani se připojit k editoru. Novější revizi načte po restartu.

Server podporuje [MCP 2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28)
i [inicializaci podle verze 2025-11-25](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle).

## Značky a svorky

V panelu **Značky** vyberte kategorii nebo hledejte podle názvu, funkce či klíče.
Hledání funguje i bez diakritiky. Zkuste `proudovy chranic` nebo `jistic 3P`.
Filtry **1P** až **4P** vybírají podle počtu pólů. Ikona filtru v hledacím poli
zobrazí jen značky použité v projektu a počty jejich výskytů na všech listech.

Vyberte na listu jeden nebo více přístrojů a ve **Vlastnostech** zvolte
**Vyměnit značku…**. Nabídka obsahuje slučitelné značky se stejným počtem
připojovacích bodů. Zkontrolujte přiřazení vývodů ke svorkám. Ve výchozím
stavu se změní jen obrázek. Volba **Změnit i typ funkce na kusu** ukáže
přiřazení napříč listy a zachová ID funkce i svorek. Vodiče a popisky
přejdou na přiřazené vývody. Pokud vývody přestanou
ležet proti sobě, editor uloží původní automatický spoj jako vodič. Výměnu,
která by vytvořila další spoj nebo zablokovala trasu, editor odmítne.
Celou výměnu můžete vrátit jedním krokem zpět.

Značky se přichytávají k mřížce po 10 jednotkách. Při oddálení se část bodů
mřížky skryje. Editor hlídá místo pro značky, čísla vývodů, popisky i vodiče.
Když se prodlouží popis nebo přibude odkaz, popisky se mohou přesunout.
Pokud se při umísťování značky, přesunu nebo vkládání ze schránky zobrazí
**OBSAZENO**, zvolte volné místo.

Při automatickém vkládání hledá asistent volné místo, kde zachová stávající
spoje a nepřipojí nový přístroj k cizímu vývodu. Zadáte-li v akci souřadnice
`x` a `y`, může na nich vzniknout automatický spoj.

U značky **Svorka** zvolte svorkovnici a jeden až čtyři směry vývodů. Nová
svorkovnice vznikne s první vloženou svorkou. Každým dalším kliknutím vložíte
další samostatně číslovanou svorku. Pro přímé napojení na třípólový jistič
použijte rozteč 20 jednotek. Vkládání ukončíte klávesou **Esc**.

Svorky PE, N, rozpojovací, pojistkové a čtyřvodičové použijí vybranou
svorkovnici nebo výchozí svorkovnici v dané struktuře. Samotné zařazení do
svorkovnice svorky elektricky nepropojí. U potenciálů, přerušovacího bodu
a uzemnění vyberte společnou síť nebo založte novou. Tyto značky nepřidávají
položku do kusovníku.

V nabídce **Přístroje → Svorkovnice** můžete měnit pořadí těles, zobrazit
náhled přečíslování, přidat osazené rezervy nebo vložit izolované patro.
Těleso má jeden artikl a jednu montážní šířku. První patro zobrazuje číslo
svorky, vyšší patra mají příponu, například `7@2`. Patro zadávejte zvlášť
od čísla. Pořadí na svorkovnici nemění polohu ve výkresu ani na montážní ploše.

Osazená rezerva patří do kusovníku i bez značky na listu. Volné náhradní
kusy evidujte odděleně. Obsazenost míst se počítá ze zapojovacích značek
na analyzovaných listech. Součet známých šířek vynechává neznámé rozměry
i příslušenství.

V nabídce **Přístroje → Můstky a konektory** spojíte dvě patra různých těles
jedné svorkovnice. Rozpojením můstku rozdělíte řetězec. Volbou vynechání
vnitřního členu výslovně spojíte jeho sousedy. Do kopie se přenesou jen
můstky, u kterých jste vybrali obě patra.

Spárováním vidlice a zásuvky se propojí shodně označené kontakty a uvolní
dřívější protikusy. Kontakty bez protějšku zůstanou rozpojené. Můstky
i spárované kontakty přenášejí potenciál. Vodiče na každé straně si zachovají
vlastní průřez. Zvlášť ověřte kompatibilitu a jmenovité hodnoty dílů, u PE
také ochranné kontakty a pospojení. Příkaz `terminal-strips` vypíše také
můstky a vývody konektorů.

U průchozích svorek s volitelnými směry se označení svorkovnice zobrazí jednou
na začátku souvislé řady, a to i v PDF a SVG. Chcete-li ho skrýt, dvojklikem
otevřete první svorku, zvolte **Skrýt označení svorkovnice** a potvrďte tlačítkem
**Použít vlastnosti**. Nastavení zůstane u dané svorky, i když se první svorkou
stane jiná. Čísla, zapojení a množství v kusovníku se nezmění. Tlačítkem
**Vybrat svorkovnici na listu** vyberete všechny její značky pro společný přesun.

## Vodiče

Klávesou **W** zapněte nástroj **Vodič**. Klikněte na první vývod, případné
lomové body a cílový vývod. Náhled vede až ke kurzoru. **Esc** rozpracovaný
spoj zruší. Hotový vodič včetně všech lomů vrátíte jediným krokem zpět.

V režimu **Výběr** táhněte úsek ručního vodiče kolmo k jeho směru. Oba
vývody zůstanou připojené. Klávesou **Esc** úpravu zrušíte. Kliknutím pravým
tlačítkem na vodič nebo na panelu **Vlastnosti** vyberte **Narovnat vodič**.
Odstraníte tím zbytečné lomy. Zvolená objížďka kolem překážky zůstane.
U automatického spoje před tažením zvolte **Převést na ruční vodič**.

Protilehlé vývody se mohou propojit automaticky, pokud je mezi nimi volná
vodorovná nebo svislá cesta. Ruční vodiče zůstanou připojené i při přesunu
nebo otočení přístroje. Vodiče vycházejí z vývodů směrem ven a lomí se
v pravém úhlu. Trasování počítá s otáčením po 90°.

Pokud je jednoduchá trasa volná, editor ji ponechá. Když ji zablokuje
překážka, hledá obchvat přes zadané lomové body v původním pořadí.
Kontroluje celou trasu včetně obou výjezdů. Vodiče se mohou křížit bez
elektrického spojení.

Při tažení přístroje, pokračovacího odkazu nebo spojovacího rohu uvidíte
náhled změn. Údaje **− Zanikající spoje** a **+ Nové spoje** zahrnují
i automatické spoje. Náhled také upozorní, pokud by roh přerušil vodič.
Hlášení **Neověřená trasa** znamená, že editor potřebuje na kontrolu trasy
víc času. Po puštění kontrolu dokončí a odmítne přesun, který by nechtěně
rozdělil nebo propojil sítě.

Editor hledá v omezeném okolí a po stanoveném počtu kroků hledání ukončí.
Když nenajde trasu pro nový vodič, hlášení ve stavovém řádku začíná větou
„Pro vodič nelze najít volnou trasu.“ Na příkazové řádce se zobrazí kód
`no_route`. Posuňte přístroj nebo upravte lomové body v okolí uvedených
souřadnic. Pokud je na stejném místě několik vývodů, editor vás vyzve
k výběru jiného vývodu. Příkazový nástroj ohlásí `ambiguous_port`.

Editor odmítne úpravu, která by novou trasu zablokovala nebo vynechala
lomový bod. Dříve zablokovaný vodič zůstává připojený. Ve schématu, SVG i PDF
označuje místo problému červený vykřičník. Kliknutím na něj v editoru
vyberete vodič, i když jeho čára není vidět. Pokud kliknutím zasáhnete
i další vykřičník nebo čáru jiného vodiče, editor zobrazí upozornění
a žádný vodič nevybere. Zkuste kliknout na volnou část vykřičníku nebo vodiče.

### Vložení přístroje do vodiče

Přístroj se dvěma protilehlými vývody umístěte tak, aby oba vývody ležely
podél jednoho přímého úseku vodiče. Mezi nimi nesmí být další přípoj.
Když se vodič zvýrazní a objeví se **Klik vloží do vodiče**, kliknutím ho
rozdělíte. Ručnímu vodiči zůstanou lomové body na příslušných stranách.
U automatického spoje vzniknou dva nové automatické spoje. Jeden krok zpět
odstraní přístroj a obnoví původní spoj.

Chcete-li přerušit ruční vodič, vložte jeden spojovací roh nebo ho přetáhněte
samostatně. Střed rohu umístěte přímo na rovný úsek stojícího vodiče.
Při přesunu s dalšími objekty roh vodič nikdy nepřeruší. Pokud místem puštění
vede více vodičů, editor odmítne i přesun skupiny. Po přerušení zůstanou jen
návaznosti ve směrech obou ramen rohu. Změnu polohy rohu i přepojení vrátíte
společně jedním krokem zpět.

### Vlastnosti vedení

Vyberte vodič a v panelu **Vlastnosti** zvolte **Vlastnosti vedení**.
U ručního úseku můžete zadat průřez v mm², kód barvy nebo třídu vodiče.
Kód barvy popisuje izolaci a nemění vzhled výkresu. Automatický spoj před
úpravou převeďte na ruční vodič.

Každý místní údaj má přednost. Vymazáním pole převezmete shodnou hodnotu
z ostatních úseků téhož vodiče. Dialog uvádí zdrojový list a úsek.
Při rozporu ukáže oba zdroje a převzatou hodnotu ponechá prázdnou.
Žádné výchozí hodnoty se nedoplňují automaticky.

Na analyzovaných listech se údaje přenášejí přes ohyby a jednoznačné dvojice
šipek pokračování. U odboček a vývodů přenos končí. Po řezu ručního vodiče
zůstanou místní údaje na zachovaných částech. Po přesunu nebo přepojení
se převzaté hodnoty přepočítají.

### Číslování vodičů

Vyberte vodič a v panelu **Vlastnosti** zvolte **Náhled čísel vodičů**.
Vybraný spoj uvidíte nahoře. Čísla se přidělují podle úplného označení
listu v přirozeném pořadí, pak podle sloupce rámu a polohy. Přesun listu
v seznamu pořadí nezmění. Přes roh číslo pokračuje. Na odbočce nebo
vývodu vodič končí, takže každá strana průchozí svorky dostane vlastní číslo.
Na další list číslo přechází jen u výslovného páru značek, pokud na každé
končí právě jeden vodič. Zamčený list si uchová čísla i prázdná místa.

Nastavte předponu, první číslo, krok a nejmenší počet číslic. Pevná čísla
vyplňte u jednotlivých spojů. Rezervovaná čísla oddělte čárkami. Při
předponě `W`, třech číslicích, začátku 10 a kroku 10 zadejte u pozdějšího
spoje pevné číslo `W010` a rezervujte `W020`. První automatické číslo pak
bude `W030`. Při kontrole shod se nerozlišuje velikost písmen ani úvodní
nuly v číselných částech. Kontrola sjednotí zápis diakritiky a odmítne
neviditelné znaky. Číslo v jedné řadě mohou sdílet pouze vodiče
stejné sítě se shodně zapsaným pevným číslem.

V **Nastavení číselné řady** můžete začínat znovu podle struktury, listu
nebo druhu potenciálu. K čítači lze přidat číslo listu a sloupec rámu,
zvolit oddělovač a rezervovat rozsahy čítače, třeba `1–9, 20–29`.
Formát se sloupcem vyžaduje rámovou adresu.

Volba **Použít čísla** uloží řadu i přiřazení v jednom kroku. Zavřením
bez potvrzení se nic nezmění. Nové vodiče a kopie dostanou volná čísla.
Každé vyjmutí zachová čísla pro jedno vložení ve stejném projektu i po
opětovném otevření souboru. Při více vyjmutích si uchovejte jednotlivé
položky schránky. Lze je vložit v libovolném pořadí. Příkaz **Uvolnit čísla
vyjmutých vodičů** v nastavení ukončí všechny čekající přesuny. Po změně
vývodu či protějšku, nejednoznačném řezu nebo spojení různých pevných
čísel zkontrolujte nabídnuté přiřazení. Při smazání můžete číslo rezervovat.
Pokud ho sdílí více vodičů, rezervace se uplatní po uvolnění posledního.

Číslo posunete přetažením. Pravým tlačítkem obnovíte automatickou polohu.
Na každé části párové trasy lze polohu upravit zvlášť. V nastavení volbou
**Zobrazovat čísla vodičů v projektu** ovládáte výkres i tisk. Ruční poloha
se měří od středu nejdelšího úseku vodiče. Automatické umístění v SVG a PDF
ovlivňují jen tisknutelné vrstvy. Pokud by některý znak překryl kresbu nebo
přesáhl okraj papíru, export celé číslo vynechá. V dialogu exportu otevřete
upozornění s číslem listu, vodičem a důvodem. Výkaz zapojení čísla zachová
a rozliší pevné a přidělené hodnoty.

Ve vestavěném asistentovi použijte pro stejný příklad název nástroje MCP
a jeho parametry. Místo `wire_contact` zadejte ID libovolného úseku spoje
z aktuálního snímku.

```text
Čti preview_wire_numbering {"prefix":"W","digits":3,"start":10,"step":10,"fixed":[{"wireId":"wire_contact","number":"W010"}],"reserved":["W020"]}
```

Dotaz pouze čte. Vynechané volby převezme z projektu. U stejného
`conductorId` porovnejte návrh `number` s uloženým `storedNumber`.

## Šablony výkazů

Ve vlastnostech listu kusovníku vyberte obsah a **Upravit šablonu výkazu**.
V části **Sloupce a záhlaví** zaškrtněte sloupce, šipkami upravte jejich
pořadí a vahami poměr šířek. Prázdné záhlaví převezme přeložený název.
V seznamu přístrojů vede odkaz na výkres jen z buňky přístroje.

V části **Řádky a stránkování** lze filtrovat, řadit a seskupovat i podle
skrytých sloupců. Filtr porovnává celou hodnotu v jazyce dokumentace bez
ohledu na velikost písmen. Vzor `*ventil*` najde i delší popisy. Znak `?`
zastupuje jeden znak. Více vzorů oddělte středníkem. Skupiny mohou začínat
na nové stránce. Součty oddělují jednotky, měny a díly sestav, neurčené
množství zůstává označené.

V **Náhledu změn** zkontrolujte pokračovací stránky s rámem a popisovým
polem. Po použití šablony uložte vlastnosti listu. Šablonu můžete převzít
z jiného výkazu stejného druhu. Volba **Uložit jako šablonu listu…**
uloží i nastavení rámu. Zobrazení cen se v takové šabloně vypne.

CSV obsahuje sloupce a řádky včetně skupin a součtů, záhlaví pouze jednou.
Uložený výkaz lze číst podle ID listu.

```sh
dart run ecad_core:open_ecad report projekt.ecad.json --sheet sheet_components --csv
```

```text
Čti list_report_rows {"sheetId":"sheet_components","limit":20}
```

Pro změnu použijte samostatnou akci `set_report_template` s klíči z
`availableFields`. Prázdný objekt `template` obnoví výchozí nastavení.

## Výkazy zapojení

Ve vlastnostech listu kusovníku zvolte **Zapojení**, **Svorky**,
**Připojovací místa**, **Potenciály**, **Štítky**, **Montážní materiál**,
**Seznam kabelů**, **Plán žil**, **Svazky**, **Větve svazků** nebo
**Příslušenství svazků**.
Výkaz zapojení používá stejné trasy a pořadí jako náhled čísel vodičů.
Výkaz svorek uvádí každé patro v pořadí svorkovnice a za nimi piny konektorů.
Připojovací místa zahrnují i vývody instalovaných přístrojů bez značky a spojují
výskyty téhož kontaktu. Potenciály zahrnují i kontakty propojené můstky a páry
konektorů. Štítky poskytují texty pro tisk. Při objednávání vycházejte ze zadaných
množství. Řádky materiálu a rozpis dílů osazených sestav se mohou překrývat.

Adresu z výkazu **Připojovací místa** lze vyhledat ve výkresu nebo použít
v dotazu `get_net`. U dvojice konektorů má každá strana pinu vlastní adresu.
Pokud blok určuje pouze pin, ve výkresu i ve výkazu se zobrazí neurčená
strana. Štítek konce vodiče zahrnuje i rozsah cíle, například `24 V [A]`.
Adresu můžete vložit přímo z buňky CSV včetně ochranného apostrofu.
K číslu patra přidejte `stripId` svorkovnice, k místnímu označení vývodu
`sheetId` listu. Při nejednoznačné shodě dostanete na výběr odpovídající
připojovací body.

Stejné řádky získáte bez vytvoření listu z příkazové řádky nebo přes
vestavěného asistenta.

```sh
dart run ecad_core:open_ecad report projekt.ecad.json wiring
dart run ecad_core:open_ecad report projekt.ecad.json wiring --csv > zapojeni.csv
```

```text
Čti list_report_rows {"kind":"wiring","limit":20}
```

Obě rozhraní podporují `wiring`, `terminals`, `connectionPoints`, `potentials`,
`labels`, `mountingMaterials`, `cables`, `cableCores`, `harnesses`,
`harnessBranches` a `harnessParts`. Každý řádek obsahuje
klíč zdroje, ID komponent a buňky v pořadí sloupců. Jazyk výkazu určuje
projekt. U dlouhého řádku zachovejte `offset` a předejte `nextPartOffset` jako
`partOffset`. Připojte další ID a spojte text v každém sloupci. Až odpověď
vynechá `nextPartOffset`, pokračujte pomocí `nextOffset`.

## Katalog projektu

Na kartě **Artikly** zadejte slova z názvu, objednacího kódu, výrobce, ID nebo
specifikace. Každé slovo se musí v artiklu najít. Maska jako `XY-?` platí pro
celé pole. Znak `?` zastoupí jeden znak, `*` libovolný počet znaků. Ve filtru
vyberte výrobce, jednotku, chybějící údaje nebo shodné kódy. Na stejný kód
u téhož výrobce editor upozorní jednou. Každému artiklu zůstanou jeho vazby
na komponenty.

V detailu artiklu můžete připojit místní dokumenty a zadat velikost balení
v kusech nebo metrech. Pokud je množství k nákupu známé, katalog zobrazí
počet celých balení. Například pro 13 kusů po šesti potřebujete tři balení.
V kusovníku zůstane 13 kusů. Připojené soubory se ukládají do projektu.

U kusového artiklu otevřete **Funkce a součásti**. Šablona funkce určuje
značku a označení vývodů v pořadí portů. Přidejte povinné příslušenství
nebo díly sestavy a zadejte počet na jeden kus. Cyklické odkazy nelze uložit.

Ve vlastnostech přístroje nebo v nabídce komponenty zvolte **Nahradit artikl**.
Náhled sečte i vnořené díly. Tento rozpis je samostatný. Kusovník a nákup
vycházejí ze zapsaných komponent. Výměna zachová množství, vývody a spoje
všech výskytů a odmítne nevyhovující šablony. Nepoužité šablony můžete
při potvrzení doplnit jako volné funkce. Celou změnu vrátíte jedním krokem.

## Kabely

Na kartě **Přístroje** zvolte **Nový kabel**. Zadejte označení, typ a počet
žil. Vyberte artikl vedený v metrech. Délku můžete nechat prázdnou, dokud ji
nezjistíte. V kusovníku se počítá délka celého kabelu jednou.

Pro každý konec můžete vybrat instalovaný přístroj nebo popsat vnější cíl.
Chcete-li přiřadit průchodku, založte ji jako jeden instalovaný kus materiálu
a vyberte ji u příslušného konce. V kusovníku zůstane tento kus jednou.
Před smazáním přístroje nebo průchodky nejprve zrušte vazbu v kabelu.

Označení musí být jedinečné mezi kabely. Při shodě s přístrojem poznáte
kabel podle slova **Kabel** před označením. Změny označení a artiklu se
týkají vybrané položky. Volba **Nový kabel stejného typu** převezme typ,
počet žil a artikl. Délku a konce vyplníte pro nový kabel zvlášť. Zadání
konců nezmění zapojení vodičů.

U víceotvorové průchodky zadejte v materiálu počet otvorů. U konce kabelu
vyberte volný otvor. Po smazání kabelu se otvor uvolní a průchodka zůstane.

V nabídce kabelu otevřete **Žíly a stínění**. V řádku žíly vyberte vodič
podle vývodů a listu. Přejmenování a změna pořadí zachovají připojení.
Před změnou konců vodiče žílu uvolněte. Stínění můžete nechat nezakončené
nebo zvolit zakončení na začátku, na konci či na obou koncích kabelu.

Pro hromadné přiřazení nakreslete přes vodiče úsečku. Vyberte ji a v nabídce
kabelu zvolte **Přiřadit žíly čarou**. Stejnou volbu nabízí **Nový kabel**.
Volné žíly se obsadí ve směru čáry. Při nedostatku žil se neuloží nic.
Popisky lze přetáhnout. Pravým tlačítkem na čáře je můžete zarovnat nebo
obnovit jejich automatické polohy.

Při kopírování schématu do jiného projektu můžete založit nový kabel nebo
obsadit volné žíly vybraného kabelu. Přenesou se jen celé spoje. Konce
a stínění již existujícího cílového kabelu se zachovají.

**Seznam kabelů** uvádí délku, využití žil, evidenční cíle, průchodky
a stínění. **Plán žil** obsahuje i volné žíly. U obsazených uvádí skutečné
vývody, listy a vlastnosti vodiče. V šabloně plánu žil můžete seskupit
řádky podle kabelu a každý kabel začít na nové stránce.

Asistent může v náhledu přiřadit žíly
pomocí `set_cable_cores` nebo použít úsečku z `get_sheet` pomocí `mark_cable`.
Každý návrh zadejte samostatně.

## Svazky

Vyberte vodiče na schématu a na kartě **Přístroje** zvolte **Nový svazek**.
V seznamu můžete doplnit další spoje i z jiných listů. Každý fyzický spoj
může být v jednom svazku. U vodiče můžete zadat nejmenší potřebnou délku
mezi oběma piny v milimetrech.

Na kartě **Větve a příslušenství** upravte označení a délku od středu
k jednotlivým přístrojům. Vodič prochází dvěma větvemi. Například větve
400 a 250 mm dají vodič délky 650 mm. Výkaz uvádí délky jednotlivých žil
odděleně od délky celého kabelu. Do kusovníku se započítá délka trubky
nebo opletu, počet upevnění a zakončení zvolených pinů.

Je-li pro spoj dostupná trasa rozváděče, její délka se převezme automaticky.
Na jedné ploše se rozdělí napůl, u dveří v pantu. Rezerva a smyčka se
rozdělí rovnoměrně. Společná větev použije nejdelší potřebný úsek.
Po zrušení volby **Použít délku z trasy rozváděče** nebo při ztrátě trasy
se použije uložená ruční délka. Kontrola i při ručním zadání porovná délku
vodiče s dostupnou trasou.

Volba **Přidat list rozvinutí** vytvoří výkres s měřítkem podle velikosti
listu. Po změně zapojení spusťte kontrolu projektu. Ztracený spoj ve svazku
odeberte a vyberte jeho náhradu. Před odstraněním svazku smažte jeho rozvinutí.

Přes MCP získáte přehled pomocí `list_harnesses` a jednotlivé piny, větve
a příslušenství pomocí `list_harness_topology`. Akce `set_harness` nahradí
výběr spojů, `set_harness_branch` upraví větev, `add_nailboard` přidá list
a `delete_harness` odstraní svazek. Zadáním `lengthMm` u větve zapnete ruční
délku, pomocí `useRoute: true` obnovíte převzetí trasy. Každou změnu
předložte samostatně k náhledu.

## Osazení rozváděče

Na montážním listu nastavte rozměry plochy přes **Pohled a měřítko**.
V dialogu **Skříň a DIN lišty** můžete přiřadit skříň a desku z inventáře.
Desku, dveře a bok veďte jako pojmenované plochy. Mohou sdílet stejnou skříň.
Jako desku ani skříň nelze přiřadit kus už osazený na libovolné ploše.
V milimetrech zadejte využitelnou hloubku, volné okraje a nepřístupné zóny.
Do přeškrtnutých obdélníků nesmí zasahovat přístroj ani jeho odstup. Zóna
na liště zkrátí volný úsek.

U každé lišty zadejte typ profilu a začátek osy. Vodorovná lišta vede doprava,
svislá dolů. Délka řezu zahrnuje rezervy na koncích. Přiřaďte řezům instalovanou
metráž. Kontrola odliší shodu, nedostatek, přebytek i neznámou délku. Nákupní
přebytek z balení se počítá zvlášť. Pokud se z téže položky řeže i na jiných
plochách, šablona listu přenese vybrané řezy a ponechá instalovanou délku
prázdnou. Před nákupem doplňte délku pro novou plochu.

Zvolte **Umístit komponentu** nebo u osazeného kusu otevřete **Lišta, vstup
a odstupy**. Zadejte odstupy výrobce před otočením přístroje a případný
požadovaný typ lišty. Pro kontrolu výšky vyplňte výšku dolní hrany plochy
a přípustné meze výšky středu přístroje nad podlahou. U vnějších svorek
vyberte hranu vstupu kabelu. Šipka míří od hrany dovnitř obrysu přístroje,
kosočtverec uvnitř obrysu označuje nepotvrzený směr. Pokud se značka nevejde,
vyhledejte v legendě stejné číslo v kružnici jako v obrysu přístroje.
Kontrola projektu upozorní na přesah přístroje přes okraj papíru, chybějící
značky i údaje, které se nevešly do legendy. Export všech listů pokračuje.
Započtěte jen výkon, který se mění v teplo uvnitř skříně. Neznámé ztráty
nechte prázdné.

**Navrhnout místo na liště** prověří vybranou lištu, u volného umístění
všechny lišty. Na vybrané liště lze kus také přichytit k nejbližšímu volnému
místu podle zadaných souřadnic středu. Polohu zkontrolujte a potvrďte.
Ostatní kusy zůstanou na místě. Při tažení se přístroj pohybuje po ose lišty.
Tažením za volný úsek lišty nebo změnou jejího počátku přesunete celou řadu
v jednom kroku. Kolize nebo nedostatečný odstup přesun zruší. Po potvrzení
smazání osazené lišty zůstanou přístroje na místě bez vazby na lištu. Všechny
pohledy sdílejí stejné polohy.

### Mechanika a bilance

V dialogu **Pohled a měřítko** vyberte přední nebo zadní pohled či vrtací
výkres. Pohled zezadu zrcadlí vybraný výřez. Měřítko a výřez platí jen
pro daný list. Fyzické polohy v milimetrech se změnou pohledu nemění.

V dialogu **Mechanika a bilance** přidejte otvory, obdélníkové výřezy,
přímé přípojnice a kóty. Polohy zadávejte od levého horního rohu zepředu.
Otvor vázaný na střed přístroje nebo na začátek lišty či pásu se pohybuje
a otáčí s dílem. Vrtací souřadnice se uvádějí od levého dolního rohu
zepředu i při pohledu zezadu. Kóta měří dva zadané body plochy. Čísla
otvorů (H), kót (M) a přípojnic (B) najdete v legendě a v dialogu
**Mechanika a bilance**. U hustého vrtacího výkresu vyhledejte čísla
v kružnicích ve zvětšeném detailu a v legendě. Detail je bez měřítka.
K vrtání použijte uvedené souřadnice. Když se celá kóta nebo středový
křížek nevejde do výřezu, přesahuje papír nebo splývá s jinou kresbou,
výstup vynechá celý prvek. Kontrola projektu uvede list, číslo prvku a důvod.

Chcete-li zkopírovat mechanické prvky plochy, zrušte výběr a stiskněte
Ctrl+C. Otevřete list cílové montážní plochy a stiskněte Ctrl+V.
Kopie zachová fyzické souřadnice i vazby na zkopírované díly.
U součástí dodaných se skříní nebo deskou se vazba přenese na skříň
nebo desku v cíli. Platí to i pro konce kabelů. Chybí-li odpovídající díl
nebo je vazba nejednoznačná, vložení se zastaví. Při změně dodávající
sestavy zkontrolujte před vložením její složení a počty volných kusů.

Každý pás i jeho vodič zadejte zvlášť. Rozměry a odstupy určete podle údajů
výrobce. Označení vodiče nevytváří elektrický spoj. U artiklu vyplňte
hmotnost celého kusu nebo jednoho metru. Součet zahrne všechny plochy
stejné skříně, každý kus jednou a skutečné délky řezů. U vnořených sestav
vyplňte na každé úrovni složení i dodávající komponentu. Součet pak použije
hmotnost celé sestavy, i když díl nemá vlastní hmotnost uvedenou. U osazení
a pásů zadejte pouze vnitřní ztráty. Před použitím neúplného součtu zkontrolujte
chybějící údaje v části **Položky bilance**.

## Nákupní seznam

Ve vlastnostech listu kusovníku zvolte **Nákupní seznam**. Výkaz nejprve
sečte množství k nákupu za každý artikl a pak ho zaokrouhlí na celá balení.
Vynechá zásoby a součásti dodané s jinou komponentou. Přebytek z balení
vede odděleně od náhradních kusů. Volba **Díly sestav a příslušenství** ukáže
složení zapsaných artiklů bez dalšího započítání do nákupu.

U artiklu můžete zadat cenu za kus nebo metr a třípísmenný kód měny.
Neznáte-li cenu, nechte obě pole prázdná. Volbou **Zobrazit ceny a součty
podle měn** zahrnete ceny do nákupního listu a jeho exportů. Výkaz počítá
cenu z objednávaného množství pro každou měnu zvlášť. Při neúplném množství
ukáže cenu za pokrytí známé potřeby a označí mezisoučet jako neúplný.
Soubor projektu obsahuje zadané ceny i při vypnutém zobrazení.
Šablony projektů i listů ceny vynechávají a jejich zobrazení vypínají.

## Odkazy u přístrojů

Najetím na přístroj ve schématu nebo výstavbě zobrazíte jeho označení, popis
a dostupné údaje artiklu. Při kreslení a tažení se bublina skryje. Vlastnosti
přístroje otevřete dvojklikem nebo klávesou **F4** po výběru přístroje.

V panelu vlastností zvolte **Nastavit jako hlavní funkci**. Cílem odkazů
se stane konkrétní obrázek. Ostatní zobrazení téže funkce ukážou, kde je
hlavní výskyt. Výchozí volba upřednostní zapojovací zobrazení na vyhodnocovaných
listech, pak rozhodne pořadí funkcí v definici kusu. Každá funkce má přednostní
výskyt, zpočátku první zapojovací podle pořadí listů včetně konceptů. Po vynechání
konceptů vede odkaz na další dostupný výskyt. Uložená volba se zachová. U hlavní
funkce se změnou přednostního výskytu přesune i hlavní cíl. Režim zobrazení ani
počet kusů v kusovníku se nezmění.

Ve vlastnostech otevřete **Křížové odkazy a obraz kontaktů**. Výchozí výpis
obsahuje všechny cíle včetně konceptů. Můžete vynechat koncepty, řadit podle
definice funkcí nebo přirozeného pořadí čísel prvních svorek a zobrazit jen první
výskyt každé funkce pro každý typ listu a režim zobrazení. Cívka uvádí každý
kontakt zvlášť i ve stejné zóně. Kontakt odkazuje na hlavní výskyt a vlastní
další zobrazení. Samostatná kopie má vlastní odkazy.

Ve stejné sekci a struktuře se uvádí místní číslo listu a při odlišném kódu
dokumentu také tento kód. Pokud by zkrácením číslo zmizelo nebo by se dalo
zaměnit s jiným, zůstane celé. Jinde je označení úplné. Adresu doplňuje zóna
výkresu, při vypnutých zónách souřadnice X/Y. **(H)** označuje hlavní výskyt.
Podržením **Ctrl** odkaz podtrhnete. **Ctrl + kliknutí** otevře cílový list,
vycentruje konkrétní zobrazení a vybere ho při zachovaném přiblížení. I po
skrytí textu zůstává ve vlastnostech úplný seznam. Zděděnou viditelnost textu
lze změnit u kusu, funkce i výskytu.

Automatický obraz kontaktů u hlavních cívek a nadproudových relé je ve výchozím
stavu vypnutý. Zapnete ho pro projekt nebo přímo u přístroje, kde lze nastavit
i výjimku. Obraz odkazuje u každé kontaktní funkce na přednostní výskyt. Z textu
zmizí jen tyto cíle. Skrytí textu ponechá obraz viditelný. **Řádky s vývody**
i **Kříž s odkazy** uvádějí na konci nepoužité kontakty v pořadí funkcí bez
odkazů. Obě podoby zachovávají čísla svorek. Automatický obraz můžete přesunout
nebo obnovit jeho výchozí polohu. Viditelnost se dál dědí.

**Ctrl + kliknutí** na umístění v montáži nebo na označení ve výkazu kusů
použije stejný přednostní výskyt i filtr konceptů jako výkres. Když není
výslovně určený hlavní výskyt a zbývá víc zapojovacích funkcí, vyberte
funkci a list. Volba **Ukázat v montáži** ve vlastnostech značky
zvýrazní umístění kusu. Pokud ho ukazuje více pohledů, vyberte jeden z nich.

Smazáním značky zmizí i její vodiče, kus s funkcemi, artiklem a montáží zůstane.
Na kartě **Přístroje** volba **Smazat celý kus** před potvrzením vypíše
dotčené listy, vodiče, montážní umístění, počet funkcí a přiřazený artikl.
Stejné potvrzení vyžaduje i odstranění nepoužitého kusu. Nejdříve vyřešte závislosti.
Jediný krok Zpět vše obnoví. Volba **Přenést celou funkci** přesune na jiný
kus všechny její výskyty. Každou svorku přiřaďte výslovně. Zapojené svorky
nebo nejednoznačné přiřazení přenos zablokují.

V nabídce **Přístroje → Neumístěné funkce** najdete funkce bez obrázku,
jen s odkazem nebo jen v konceptu. Šablony a rezervy lze přidat do seznamu.
Výběr funkce předvolí katalogovou značku. Jiná značka může vyžadovat výslovné
přiřazení vývodů i při shodě počtu. U obecného bloku vyberte část svorek
pro výřez. Každou svorku zapojte na jediném místě. Svorky přidávejte v celém
poli nebo v nové funkci. Kopírováním vznikne nový kus. Pro sdílení původního
kusu vložte další výskyt.

Ve stromu listů nebo kusů otevřete **Přejmenovat větev**. Změna `+A+R1`
platí i pro `+A+R1+S` ve všech funkcích. Označení `+A+R10` zůstane stejné.
Volbou **Přesunout větev** zadejte nového rodiče po úrovních a před uložením
porovnejte stará a nová označení. Existující cílová větev, shoda tištěných
označení nebo změna označení na zamčeném listu zablokují celou operaci.

Ve vlastnostech listu můžete přidat obdélníkovou oblast struktury. Uložení
listu ponechá označení kusů. Volba **Jednorázově převzít navržené cesty…**
použije polohu hlavní zapojovací značky. Pro každý aspekt má přednost ručně
připnutá cesta, potom nejvnitřnější oblast s vyplněnou cestou a nakonec list.
Při překryvu rozdílných cest vyberte zdroj v náhledu. Potvrzením uložíte list
i změny kusů v jednom kroku. Pozdější přesun značky označení nezmění.

Na kartě **Přístroje** zvolte **Přečíslovat přístroje**. Náhled řadí kusy
podle listu, sloupce rámečku a polohy hlavní funkce. První číslo a krok platí
pro každou řadu písmen v každé struktuře zvlášť. Zrušením výběru u přístroje
mu ponecháte jeho označení. Náhled lze omezit na aktuální list. Výchozí volba
doplňuje mezery, můžete také začít nad dosavadním maximem každé řady.
Nabízejí se jen strukturované kódy jako `K7`. Kus s hlavním výskytem pouze
jako odkaz zaškrtněte výslovně. Chráněné kusy a kusy s libovolným zamčeným
výskytem nebo montážním pohledem zůstanou beze změny. Volbu **Použít změny**
vrátíte jediným krokem Zpět. Po úpravě, Zpět či Znovu otevřete náhled znovu.

Tlačítkem nastavení vedle volby **Přečíslovat přístroje** uložíte projektový
profil. Edice normy a číselník tříd jsou návrhy ke schválení. Nové kusy
standardně dostanou písmena z katalogu. Výjimky pro třídy platí pro nová
vložení. Pro převod stávajících označení zapněte příslušnou volbu v náhledu
a změny potvrďte. Třídu a ochranu označení nastavte na kusu. Vedlejší kontakt
třídu nezmění. Ochrana platí pro přečíslování a při kopírování zůstává
jen na původním kusu. V jedné struktuře rezervují `-K1` a `-k001` stejné
číslo. Na výkresu zůstává původní zápis označení.

## Vlastnosti a popisy přístrojů

Na kartě **Přístroje** zvolte **Hledat vlastnosti**. Hledat můžete v jednom
poli nebo napříč vestavěnými vlastnostmi. Hledání ve výchozím stavu ignoruje
velikost písmen a českou diakritiku. Pro přesnou shodu zvolte **Rozlišovat
velikost písmen a diakritiku**. Hledání lze omezit na celá slova. Výsledek
uvádí hodnotu s jednotkou a její zdroj (kus, artikl nebo výskyt). Pokud má
kus značku, kliknutím na výsledek na ni přejdete ve schématu.

Vyberte **Popis** nebo **Umístění** a zapněte **Nahradit text**. Prázdná
náhrada nalezený text smaže. V náhledu odškrtněte kusy, které chcete vynechat.
Při úpravě náhradního textu zůstanou vynechané.
Změna platí pro všechny výskyty kusu. Zamčený list nebo montážní pohled
chrání celý kus. Volbu **Použít změny** vrátíte jediným krokem Zpět.

Při úpravě kusu zvolte u rozměru **Zrušit výjimku**. Rozměr se opět řídí
artiklem. Výjimky u ostatních rozměrů zůstanou zachované. Plátno, SVG a PDF
používají stejné řádky popisu i jejich polohy včetně ručního umístění.

### Vlastní vlastnosti

Otevřete **Přístroje → Vlastní vlastnosti → Definice**. Zvolte třídu
objektu a typ hodnoty. U délky, napětí, proudu a výkonu vyberte jednotku
a nula až tři desetinná místa. Převody musí být přesné. V části **Hodnoty**
vyberte vlastnost a objekt. Vlastnost kusu může převzít hodnotu z artiklu
a povolit výjimku na výskytu. Uložením připnete i hodnotu shodnou s výchozí.
**Zrušit výjimku** obnoví dědění. Prázdný text i nula jsou uložené hodnoty.

**Importovat hodnoty** přijímá pole JSON. Každý řádek má `propertyId` z detailu
definice, `objectId`, `scope` (`component`, `article` nebo `occurrence`) a `value`.
Pro výskyt přidejte `sheetId`. Celá čísla pište bez desetinné části
a exponentu v rozsahu ±9 007 199 254 740 991. Veličinu zadejte jako řetězec,
například `"230 V"`. Hodnota `null` zruší výjimku. Před potvrzením
zkontrolujte náhled.

Při vložení ze schránky nebo ze šablony listu přiřaďte kolidující definici
ke slučitelné vlastnosti nebo ji uložte zvlášť. Nové definice jsou pro MCP
soukromé. Stávající si ponechají přístup nastavený v cílovém projektu.
Samostatná kopie vedlejšího výskytu si uchová artikl jako zdroj hodnot
a podtitulu. V nákupním výkazu tím nepřibude další kus.

V definici můžete povolit čtení přes MCP a u vlastnosti kusu také návrhy změn. Operace `set_property` a `reset_property`
posílejte v samostatném návrhu s `componentId` a `propertyId`. Zápis hodnoty
vyžaduje také `value`. Každý návrh čeká na potvrzení v editoru.

Ve **Schématech popisů** nastavte výchozí popis typu značky včetně
přístrojového pole. Před změnou zkontrolujte seznam dotčených výskytů.
Při vytváření místní výjimky můžete pro první neukotvené pole převzít
dřívější ruční polohu. Souřadnice polí sledují otočení a zrcadlení značky.
Když cílový projekt používá vlastní schéma, běžný popis vložené značky
se zachová jako místní výjimka. Jejím zrušením převezmete cílové schéma.

Pole na netisknutelné vrstvě neovlivní polohu tištěných popisů ani odkazů.
Pokud má cílová vrstva jiné nastavení, vyberte odpovídající vrstvu nebo
založte novou s původním nastavením. Pokud některý řádek přesáhne okraj
papíru, SVG a PDF vynechají celé pole. Upozornění uvede list, výskyt
a číslo pole. Upravte zalomení, měřítko nebo polohu.

## Jednopólová a vícepólová schémata

Na listu **Jednopólové schéma** zastupuje jedna čára více vodičů. Na listu
**Vícepólové schéma** se každý vodič kreslí zvlášť. Třípólový jistič má
v jednočarovém i vícečarovém znázornění stále tři póly.

Otevřete schéma a zvolte **Přístroje → Porovnat schémata**. Seznam páruje
silové funkce podle ID kusu a funkce na listech zahrnutých do elektrické
analýzy. Kliknutím na list přejdete na značku. U rozdílů uvidíte dotčené
fyzické svorky.

Na jednopólovém listu propojte jednou čárou dva sdružené body na blocích.
V sítích a ve výkazu **Zapojení** vznikne pro každý pár pólů jeden vodič
podle pořadí portů v blocích. Při různém počtu pólů se spoj vynechá
a kontrola projektu ohlásí neshodu. Samostatné vývody fungují jako dosud.
U projektu se sdruženými vodiči výkaz uvádí i délku každé trasy na výkrese
v milimetrech. Když trasu nelze ověřit, pole zůstane prázdné. Pro objednání
vodičů použijte skutečné montážní délky.

Pokud stejné skupiny svorek spojuje i vícepólové schéma, vyberte v okně
**Porovnat schémata** přednost zapojení pro projekt. Do té doby se dotčené
vodiče nezapočítají do sítí ani do výkazů. Ostatní spoje i obě kresby
zůstanou beze změny.

V náhledu druhého znázornění upravíte měřítko klávesami **+** a **−**.
Šipkami posunete výřez a klávesou **Home** zobrazíte celý list. Volbou
**Vytvořit list** přidáte chybějící funkce z aktuálního listu v jednom
kroku historie. Nové značky odkazují na stejné kusy, funkce, popisy a svorky.
Spojnice jsou kresbou současného zapojení. Nepřidají vodiče, délky ani kusy
a při změně zapojení zůstanou na místě.

Na vytvořeném přehledu otevřete znovu **Porovnat schémata**. Uvidíte
přidané, odebrané a změněné funkce a spojnice proti zdrojovému listu.
Přes **Náhled obnovy spojnic** zkontrolujte výsledek. **Obnovit spojnice**
upraví pouze odvozenou kresbu v jednom kroku Zpět. Polohy značek, popisky
a ručně kreslené čáry zůstanou zachované. Chybějící značky a neúplná
přiřazení svorek doplňte ručně. Obnova vyžaduje oba listy odemčené.
Přehled bez vazby obnovu nenabídne. Po smazání zdroje uvidíte neplatnou vazbu.

Příkaz `dart run ecad_core:open_ecad single-line projekt.oecad --preview <id-listu>`
přidá k porovnání ve formátu JSON také návrh úpravy. Pro vytvoření listu
předejte objekt `transaction` příkazu `apply`. Místo `--preview` použijte
`--diff <id-přehledu>` pro výpis rozdílů nebo `--refresh <id-přehledu>`
pro návrh obnovy. V MCP slouží ke čtení `list_single_line`, `preview_line_view`
a `list_line_differences`. Poslednímu nástroji předejte `sheetId` přehledu.
Obnovu můžete simulovat přes `preview_actions` se stejným `sheetId`, aktuální
`baseRevision` a jedinou akcí `{"op":"refresh_line_view"}`.
V odpovědi `list_single_line` najdete souběh zapojení v `hasWiringOverlap`
a přednost ve `wiringPriority`. Akcí
`{"op":"set_wiring_priority","priority":"singleLine"}` v náhledu vyberete
jednopólové schéma. Hodnota `multiLine` vybere vícepólové schéma a `unset`
přednost zruší.

## Pokračovací odkazy

Zvolte **Vložit pokračovací odkaz** a klikněte do schématu. Založte pojmenovanou
síť nebo výslovně vyberte existující síť. Pokračovací odkazy téže sítě propojí připojené
vodiče i mezi listy. Samotná shoda textu elektrický spoj nevytvoří.

Zvolte značku **Potenciál** nebo **Ochranné pokračování PE** a připojte
ji k vodiči. Ve **Vlastnostech** vybraného vodiče uvidíte jméno potenciálu,
zdrojovou značku, list a případný rozsah. Samotná šipka, nezapojená značka
ani značka na listu vyřazeném z analýzy jméno nedodá.

Jméno může pokračovat přes póly jističů, pojistek, proudových chráničů,
ochran proti přetížení, motorových ochran a hlavních kontaktů. Přitom
zůstanou sítě oddělené. Přenos se zastaví u pomocného kontaktu a neplatí
pro ochrannou značku ani názvy PE a PEN. Přednost má zdroj v dané síti,
pak nejbližší podle počtu pólů. Při dvou různých stejně blízkých jménech
uvidíte **Konflikt potenciálů** a oba zdroje. Zkontrolujte připojení
a názvy značek. Sporné jméno se dál nepřenáší.

Při výběru sítě, protějšku nebo cílového listu můžete procházet strom struktur
nebo hledat podle názvu, plného označení, struktury či ID. Šipkami vyberete
výsledek, klávesou **Enter** ho potvrdíte a klávesou **Esc** výběr zrušíte.

Vlastnosti pokračovacího odkazu otevřete dvojklikem nebo po výběru klávesou **F4**.
Oba postupy fungují i při skrytém panelu vlastností.
Volba **Přejmenovat společnou síť** změní označení sítě u všech jejích odkazů.
Přepojení na jinou síť se týká jen upravovaného odkazu a připojených vodičů.
Další odkaz vložíte přes **Další pokračovací odkaz této sítě…** v panelu vlastností.
Pak vyberte list a místo vložení.

Nezávislým sítím se stejným označením nastavte různý **Rozsah sítě**.
V části **Směr, poloha a odkazy** vyberte všechny protějšky, hvězdu se středem
v první značce, dvojice v pořadí kresby nebo řetěz podle pořadí listů.
Řetěz přeskakuje listy bez dané sítě. Příchozí značka odkazuje zpět, odchozí
vpřed. Směr lze zvolit nezávisle na šipce. První list vždy odkazuje vpřed
a poslední zpět.

Název a odkazy můžete přetáhnout zvlášť. Volba strany zruší obě ruční polohy.
U svislé značky lze otočit texty podél vodiče. Formát odkazu nastavte pro celý
projekt nebo pro jednotlivou značku. Výchozí `{ref}` zobrazí plné označení listu
a dostupný sloupec rámečku. Pomocí `{address} {ref}` nebo `{device}:{pin} {ref}`
přidáte plnou adresu vývodu. K výskytu přejdete zadáním této adresy nebo
tištěného názvu potenciálu do hledání vlastností.
**Ctrl + kliknutí** na jednotlivý odkaz otevře příslušnou
značku. V PDF na odkaz stačí kliknout.

V režimu **Všechny protějšky** se u jedné značky vypíše nejvýše 12 přímých
odkazů. U větších sítí výkres i PDF propojí sousední značky na listu a značky
se stejným pořadím na předchozím a následujícím listu dané sítě. Odkazy jsou
obousměrné. Tak se dostanete ke každé značce i při různém počtu výskytů na
listech. Klávesa **F** i panel vlastností stále nabídnou všechny protějšky.

Klávesou **F** přejdete z odkazu pod myší nebo z jednoho vybraného odkazu
na protějšek. Pokud jich je víc, vyberte podle plného označení listu, názvu
a souřadnic X/Y ve výkresových jednotkách. Na cíl můžete kliknout i v panelu
vlastností. Chybějící protějšek editor ohlásí. Skok vybere cíl a zachová
přiblížení. Pokud už cíl vidíte, pohled se neposune. Navigace nemění historii
úprav.

Na Linuxu s X11 může editor přesunout na cíl i ukazatel myši, pokud je okno
aktivní a ukazatel je uvnitř. Výsledek přesunu ukáže stavový řádek. Na Waylandu,
na ostatních platformách nebo při neověřeném přesunu zůstane cíl zvýrazněný
a má fokus klávesnice. Další pohyb myši zvýraznění zruší.

Při psaní a kreslení klávesy **F** a **F4** nespustí přechod na protějšek
ani úpravu vlastností. Pokud se během práce v dialogu změní projekt nebo list,
otevřete dialog před uložením či skokem znovu.

## Kopírování a historie úprav

**Ctrl+C** zkopíruje vybrané značky, pokračovací odkazy, grafiku, spojovací
uzly a vodiče mezi vybranými konci. **Ctrl+X** je vyjme po úspěšném zápisu
do schránky. První vložení vyjmutého výběru ve stejném otevřeném projektu
přesune původní objekty. Cívku můžete přesunout a její kontakty zůstanou
u stejného kusu. Další vložení vytvoří samostatné kopie s vlastními odkazy
pokračování. Pro vyjmutí křížení vyberte i objekty na všech čtyřech koncích.

**Ctrl+V** zobrazí náhled výběru u kurzoru. Mimo výkres použije poslední
kliknutí na listu nebo střed pohledu. Kliknutím nebo klávesou **Enter**
výběr vložíte. Je-li místo obsazené, náhled zůstane aktivní. V textových
polích fungují běžné textové zkratky.

Na jiném listu nebo v jiném projektu vloží první **Ctrl+V** výběr na původní
souřadnice, pokud se tam vejde a místo je volné. Jinak můžete náhled posunout.
**Ctrl+Shift+V** vždy použije původní souřadnice a vložení odmítne, pokud
se tam výběr nevejde.

Chcete-li zapojení použít opakovaně, vyberte ho, stiskněte **Ctrl+C**
a v nabídce kreslení nebo v paletě příkazů (**Ctrl+K**) zvolte **Vložit jako
samostatný blok**. Každou kopii i na jiném listu umístíte kliknutím nebo
klávesou **Enter**. Kopie si zachová vnitřní zapojení a dostane vlastní
odkazy pokračování. Pokud by otočení, zrcadlení nebo posun bloku změnily
některý spoj, editor ponechá náhled otevřený pro úpravu polohy či orientace.
Dvojice značek pokračování zůstanou spolu i po otočení nebo zrcadlení.
Vyberete-li jen jednu značku z dvojice, protějšek můžete přidat z vlastností
zkopírované značky. Volné vývody zůstanou otevřené pro ruční připojení.
Vložené objekty můžete upravovat jednotlivě. Změny předlohy se do dříve
vložených kopií nepromítnou.

**Ctrl+D** duplikuje výběr a ponechá obsah schránky. Kdyby se kopie vpravo
napojila na původní přístroj, editor vyzkouší i sousední řádky mřížky.
**Ctrl+Shift+D** vytvoří 1 až 20 kopií s vodorovným a svislým krokem
v jednotkách výkresu. Pokud se některá kopie nevejde nebo by se připojila
k jiné kopii či stávající kresbě, editor odmítne celou dávku. Každá kopie
dostane vlastní odkazy pokračování s číselnou příponou. Všechny kopie vrátíte
jediným krokem zpět.

- Kopie si ponechá volné označení v cílové struktuře. Při shodě editor
  zachová písmena a najde volné číslo.
- Více zobrazení přístroje sdílí jeden nový kus. Samostatně zkopírovaný
  kontakt nepřenese artikl a nezvýší objednávané množství. Pokud se
  s jeho přístrojem dodává jiný kopírovaný kus, kopie zachová celý
  řetězec dodávky.
  Při kopírování součásti dodávané s jiným kusem přes **Ctrl+C** vyberte
  i nadřazený kus. **Ctrl+X** přenese jeho údaje, i když nemá značku.
- Když zkopírujete jen jeden konec vodiče, zůstane v kopii volný. Připojte
  ho nakreslením vodiče. Editor odmítne polohu, která by změnila automatické
  spoje uvnitř výběru nebo ho připojila k okolním vývodům.
- Odkaz zkopírovaný přes **Ctrl+C** si ponechá původní síť, pokud ji nesmažete
  a projekt zůstane otevřený ve stejné relaci. Po smazání sítě, opětovném
  otevření projektu nebo při vložení do jiného projektu vytvoří editor novou
  síť s jedinečným názvem. Každý vložený odkaz má vlastní ID.
- Grafika zůstane grafikou. Schránka kresby nepřenáší montážní zobrazení,
  sestavy kusovníku, cesty k projektům, poznámky ani přílohy artiklů.
- Schránka pojme nejvýše 500 objektů včetně vnitřních vodičů, 2 MiB dat
  a 10 000 segmentů cest. Obrázky mohou mít dohromady až 16 777 216 pixelů.

Na liště nebo v paletě příkazů zvolte **Historie úprav**. Nejbližší krok Zpět
a Znovu je vždy nahoře. Vrátíte nebo obnovíte vybraný krok i všechny kroky
nad ním. Popisky šipek ukazují následující akci. Každý otevřený projekt si
pamatuje až 100 kroků. Nová úprava zruší možnost obnovit vrácené kroky.

## Listy a rámečky

Kliknutím na otevřený list v panelu **Listy** vždy přejdete na jeho záložku.
Ostatní listy otevřete kliknutím v aktuální záložce. Pokud při kliknutí
přidržíte **Ctrl** nebo **Cmd**, otevřete je v nové záložce.
Pravým tlačítkem na listu či záložce nebo přes tři tečky u listu otevřete
nabídku pro otevření, přejmenování a úpravu vlastností. Typ listu vyberete
při jeho vytvoření a změníte v panelu vlastností nebo v nabídce listu.

Názvy listů zůstávají na jednom řádku. Celé označení a název zobrazíte
najetím myší nebo vodorovným posunutím stromu. **PgUp** a **PgDown** procházejí
v pořadí stromu všechny listy aktivního projektu včetně těch, které skryl
filtr. Pokud je cílový list otevřený, přepnou na jeho záložku. Jinak použijí
aktuální záložku. Na obou koncích se zastaví. Při psaní a tažení listy
nepřepínají.

### Pořadí, sekce a pohledy

V nabídce listu přidáte podlist, vytvoříte kopii listu, přesunete ho, zamknete
nebo smažete. Kopie získá nová ID objektů a označení kusů. Při kopírování listu
nebo vložení šablony dostanou značky se společným pokračovacím odkazem nový
společný odkaz. Zkopírovaný obvod zůstane oddělený od původního. Každou úpravu
listu vrátíte jedním krokem. Před změnou kresby, čísla nebo sdíleného montážního
rozložení list odemkněte. Zámek chrání také tištěné položky popisového pole,
odkazy a výkazy.
Pokud změna zasáhne víc zamčených listů, editor je vypíše. Po odemčení zůstane
listu vydané číslo. Podle potřeby listy přečíslujte samostatně. Pokud zamčený
rámeček uvádí celkový počet stran, můžete jiné výkazy upravovat, dokud se tento
počet nezmění. Tištěné pořadí stránky závisí na počtu fyzických stran před listem.

Máte-li otevřené dva projekty, zvolte v nabídce zdrojového listu
**Kopírovat list do projektu…**. Vyberte cílový projekt. Kopie se otevře
za jeho aktivním listem a převezme jeho sekci. Volné číslo listu si ponechá.
Zpět v cílovém projektu vrátí celý přenos. Zdroj zůstane beze změny.
Montážní listy zůstávají v původním projektu.

V nabídce složky projektu zvolte **Pořadí dokumentu**. Listy a sekce můžete
přetahovat. Přetažením na sekci přesunete položku dovnitř, přetažením na
položku stejné úrovně ji zařadíte před ni. V dialogu **Přesunout sekci…** lze
vybrat rodiče i pozici klávesnicí. **Nová sekce…** funguje i uvnitř
sekce. Při odstranění sekce se její obsah přesune do nadřazené sekce.
V nabídce **Číslování listů…** nastavíte oddělovač, počáteční číslo a krok.
Můžete zachovat přípony podlistů, začínat číslování v každé struktuře znovu
a přečíslovat sekce na každé úrovni.

Tlačítka **Předchozí pohled** a **Následující pohled** vedle záložek obnoví
list, přiblížení i střed zobrazení. Každý projekt si pamatuje až 50 pohledů
odděleně od historie úprav.

### Opakované použití výkresů

- V nabídce listu zvolte **Uložit jako šablonu listu…**. V nabídce složky
  projektu pod **Šablony listů…** najdete uložené listy i vestavěné formáty
  papíru. Vložením šablony přidáte list do aktuální sekce a zachováte
  jeho nastavení elektrických kontrol. Z montážní šablony vznikne samostatné
  rozložení s uloženými součástmi a jejich polohami.
- Příkaz **Soubor → Uložit jako šablonu projektu…** uloží celý výkres místně.
  V názvech listů, textech kresby a údajích dokumentu použijte `${PROJECT}` pro
  název nového projektu a třeba `${LINE}` pro hodnotu zadávanou při založení.
  Volbou **Soubor → Nový projekt ze šablony…** založíte samostatný projekt
  s odemčenými listy a novým datem vydání. Šablona rozváděče vypíše zadané
  jmenovité údaje do samostatného formuláře.
- Přes **Vlastní typ listu…** můžete typ pojmenovat a vynechat rozpracované
  listy z elektrických kontrol a sítí. Jejich kresby a kusy v projektu zůstanou.
- **Vložit dokument jako list…** v nabídce složky projektu přiloží soubor PDF,
  TXT, CSV, DOCX, XLSX, ODT nebo ODS do velikosti 16 MiB. Na listu i v exportech
  výkresu uvidíte název souboru. V nabídce listu můžete dokument nahradit nebo
  uložit jeho kopii. Každý snímek ukládá vlastní kopii přílohy. Celý projekt
  včetně šablon listů se musí vejít do 128 MiB.

### Hledání listů

Hledejte podle názvu či typu nebo vedle vyhledávacího pole otevřete **Filtr
listů**. Filtrovat můžete podle názvu, čísla, typu, funkce (`=`), umístění (`+`),
produktu (`-`), kódu dokumentu (`&`), formátu papíru a orientace. Stačí část
textu i bez diakritiky. List musí splnit všechna kritéria a odpovídat alespoň
jednomu z vybraných typů. Zkontrolujte počet nalezených listů. **Použít filtr**
přenese výsledek do stromu, **Zrušit** ponechá předchozí filtr. Křížek zruší
i rychlé hledání.

### Rámečky a popisová pole

Pod ikonou složky u projektu otevřete **Rámečky a údaje projektu…**. Pro jeden
list zvolte **Rámeček a údaje listu…** v jeho nabídce nebo vlastnostech.
List může dědit rámeček projektu, použít jinou šablonu nebo zůstat bez rámečku.
Okraj rámečku, popisové pole a souřadnicové zóny můžete zapínat samostatně.

Na kartě **Šablony** můžete šablony vytvářet, kopírovat a upravovat. Nastavte
okraje a čáry. Položky popisového pole přetáhněte myší nebo zadejte přesné rozměry.
Upravte písmo, text a vazby na údaje projektu či stránky. Změna sdílené šablony
ovlivní všechny listy, které ji používají. Pro jediný list zvolte **Vytvořit
a použít samostatnou kopii**. Mezi projekty přenesete šablonu jako soubor
`.oecadframe`.

Na kartě **Údaje** zadejte autora výkresu, datum vydání a revizi výkresu.
List může dědit hodnotu projektu, přepsat ji nebo potlačit prázdným textem.
V dialogu rámečku projektu nebo listu zvolte **Uložit**. Pokud jste rámeček
otevřeli přes **Vlastnosti listu**, zvolte **Použít v návrhu** a po návratu
do vlastností listu stiskněte **Uložit**. Všechny změny vrátíte jedním krokem
zpět.

Editor upozorní na dlouhý text a obsah mimo pracovní oblast. Změna rámečku
nepřesune existující kresbu. V editoru, PDF i SVG je rozvržení rámečku stejné,
a to i na stránkách přehledů.

## Ukládání a přenos projektů

Po každé úpravě včetně kroků Zpět a Znovu spustí Open ECAD automatické ukládání.
V desktopové aplikaci upravujete otevřený soubor `.oecad` přímo. Open ECAD si
uchovává i místní kopii. Při dalším otevření stejného souboru znovu použije
jeho synchronizovanou kopii. Místní projekty zapisuje atomicky do samostatných
souborů v datovém adresáři aplikace. Nové a importované projekty se nejdřív
ukládají místně. Webová aplikace ukládá změny do úložiště prohlížeče.

Přes **Soubor → Místní projekty…** můžete zavřené projekty znovu otevřít
nebo odstranit. Editor je sám nepromazává. Volba **Vytvořit kopii projektu…**
zapíše samostatný soubor `.oecad` a ponechá cíl automatického ukládání.
Soubor zachycuje aktuální stav projektu. Historie úprav a konverzace s asistentem
zůstanou jen v otevřené relaci.

Když máte v místní kopii vlastní úpravy a zdrojový soubor se mezitím změnil,
editor při obnově zobrazí místní kopii a upozorní vás ve stavovém řádku.
Bez dalších úprav ji můžete zavřít bez zápisu do souboru. Pokud při spuštění
nelze místní kopii načíst, editor ji zachová a zkusí otevřít zdrojový soubor.

Stavový řádek ukazuje průběh ukládání a při chybě umožní zápis zopakovat.
Když zavřete projekt v editoru nebo okno desktopové aplikace, editor počká
na dokončení zápisů. Při chybě můžete pokračovat v úpravách, vytvořit kopii
nebo projekt zavřít se ztrátou neuložených změn. **Před zavřením karty
prohlížeče** počkejte, až stavový řádek potvrdí uložení každého upraveného
projektu. Během zápisu editor požádá prohlížeč o potvrzení zavření karty.
Prohlížeč může tuto výzvu potlačit. Pokud při obnově místní kopie editor
najde záznam o nedokončeném uložení novější revize, upozorní vás ve stavovém
řádku. Před pokračováním zkontrolujte poslední úpravy.

Při běžné chybě zápisu místní kopie se editor přesto pokusí uložit změny do
zdrojového souboru. Pokud místní kopie zůstane neaktuální, upozorní vás.
Jestliže se místní kopie změnila v jiném okně, automatické ukládání se zastaví
ještě před zápisem vašich změn do zdrojového souboru. Při konfliktu nebo
nedostupném zdrojovém souboru zvolte **Soubor → Pokračovat v místním projektu**.
Vaše úpravy se uloží do samostatného místního projektu.

Desktopový editor a příkazová řádka používají při ukládání krátkodobý
zámek vedle projektu, například `~motor.oecad.lock`. Po uložení se smaže.
U dlouhých názvů souborů se do názvu zámku použije otisk celého názvu.
Pokud se ukládání násilně přeruší, další uložení téhož projektu odstraní
opuštěné pracovní soubory starší než hodinu.

Při chybě `file_lock_timeout` vypršel pětisekundový limit. Zkuste uložení
znovu. Pokud zámek nelze získat (`file_lock_unavailable`), původní soubor
zůstane beze změny. Ve stavovém řádku můžete zvolit **Vytvořit kopii projektu…**.
Když se obsah cílového souboru během příkazu `apply` změní, zápis skončí
chybou `file_conflict`. Načtěte projekt znovu a připravte nový návrh.

### PDF, SVG a CSV

V nabídce **Soubor** zvolte **Exportovat PDF…** nebo **Exportovat SVG…**.
U PDF je předvolen celý projekt, u SVG aktuální list. Pro vlastní výběr
zaškrtněte jednotlivé listy nebo celé sekce včetně podsekcí. Můžete také
zadat čísla, rozsahy a části úplného označení, například
`1, 3–6, =F1, +A, &D`. Pokud se číslo opakuje, zadejte úplné označení,
například `=F1+D/3`. Čísla s čárkou nebo středníkem uzavřete do uvozovek.
Například `"A,B"` označuje jeden list a `"A","B"` dva listy. Uvozovku
uvnitř čísla zdvojte. Rozsah zahrne listy mezi oběma krajními čísly v pořadí
projektu. Výkaz se exportuje se všemi stránkami. Záložky PDF zachovají
pořadí projektu a odkazy vedou jen na zahrnuté cíle. SVG řadí stránky
pod sebe v jednom souboru.

Můžete tisknout barevně, v odstínech šedi nebo černobíle. Ponechte původní
tloušťku čar nebo zvolte minimum 0,25, 0,35, 0,50 či 0,70 mm na papíře.
Oba formáty zachovávají rozměry papíru, české texty a měřítko výstavby.
Vynechají skryté vrstvy a vrstvy s vypnutým tiskem.

Po dokončení kontroly lze export potvrdit. Kliknutím na ikonu upozornění
vedle potvrzovacího tlačítka zjistíte, které popisky se mohou překrýt
nebo vynechat. Pokud čára zasahuje do textu v popisovém poli či poznámce,
najdete místo podle čísla listu a identifikátoru položky nebo poznámky.
Zkuste tenčí čáru nebo text posuňte.

Otevřete list výkazu a zvolte **Soubor → Exportovat aktuální výkaz do CSV…**.
Stejnou akci najdete v paletě příkazů. CSV uzavírá každou buňku do uvozovek
a chrání text, který by tabulkový program mohl vyhodnotit jako vzorec.

Pro [import PDF](docs/pdf-import.md) nainstalujte volitelný místní převodník
v Pythonu a v desktopové aplikaci zvolte **Soubor → Importovat PDF jako grafiku…**.
Z každé stránky vznikne list s původními rozměry a editovatelnými vektorovými
cestami, texty a obrázky. Můžete ponechat původní rámeček nebo označit objekty
k odstranění a použít šablonu. Z grafiky se přístroje ani zapojení neobnovují.
Na webu otevřete převedený soubor `.oecad`.

### Balíčky výrobců (.edz)

Volitelný desktopový nástroj `oecad-import` čte místní balíčky `.edz` a vypíše
verzovaný JSON s artikly, obrázky a 2D geometrií maker (včetně `.ema`).
Po instalaci Rustu přes rustup spusťte v kořeni repozitáře tyto příkazy.

```sh
cd native/import
cargo build --locked --release
./target/release/oecad-import edz package.edz
```

Editor lze sestavit i spustit bez Rustu. Import do katalogu artiklů a ovládání
v editoru přijdou později.

## Rozhraní

Levý panel má čtyři záložky **Listy**, **Značky**, **Přístroje** a **Artikly**.
Oba boční panely můžete skrýt. Šířku změníte tažením úchytu nebo ho vyberete
klávesou **Tab** a posunete šipkami. Dvojklik obnoví výchozí šířku.
Aplikace si šířky pamatuje a v malém okně panely dočasně zúží.

V nabídce **Nastavení programu** vyberte kontrastní bílý, kontrastní černý
nebo barevný motiv. Výchozí je bílý. Přes **Kreslicí kurzor…** nastavíte
velikost, tloušťku a barvu křížku.

Na Linuxu rozhraní reaguje na změny písma GTK a systémového zvětšení textu.
Na všech platformách můžete přes **Jazyk a písmo rozhraní…** zvětšit text ze 100 %
až na 200 %. **Uložit** uchová nastavení pro všechny projekty, **Zrušit**
změnu odvolá a **Podle systému** vrátí zvětšení na 100 %. Velikost textu
ve výkresu a exportech se nemění.

### Klávesnice a myš

Zkratky upravíte přes **Nastavení programu → Klávesové zkratky…**. Příkazu
můžete přiřadit více zkratek, všechny odebrat nebo obnovit výchozí nastavení.
Před uložením vyřešte případné kolize. Popisky nástrojů, paleta příkazů
a nápověda ukazují aktuální zkratky. Tabulka uvádí výchozí nastavení.
V klávesových zkratkách můžete místo **Ctrl** použít **Cmd**.

| Zkratka nebo gesto | Akce |
| --- | --- |
| Ctrl+K | Otevřít paletu příkazů |
| Ctrl+L | Psát asistentovi |
| Ctrl+O | Otevřít projekt |
| Ctrl+Shift+S | Vytvořit kopii projektu |
| Ctrl+Z | Vrátit změnu |
| Ctrl+Shift+Z nebo Ctrl+Y | Obnovit změnu |
| Ctrl+C / Ctrl+X / Ctrl+V | Kopírovat / vyjmout / vložit |
| Ctrl+Shift+V / Ctrl+Shift+D | Vložit na původní místo / vícenásobná kopie |
| Ctrl+A / Ctrl+D | Vybrat vše / duplikovat výběr |
| V / W / H | Výběr / vodič / posun plochy |
| L / B / T | Nakreslit čáru / obdélník / text |
| F2 | Zobrazit nebo skrýt klávesový kurzor |
| F6 / Shift+F6 | Zadat souřadnice a přírůstek / vybrat základní bod listu |
| Šipky | Posunout kurzor o jeden krok, při skrytém kurzoru posunout výběr |
| Shift+šipka | Skočit na bod listu, například vývod nebo vrchol |
| Enter na plátně | Potvrdit bod v místě klávesového kurzoru |
| R | Otočit výběr |
| Delete nebo Backspace | Odstranit výběr |
| Dvojklik nebo výběr a F4 | Upravit přístroj, pokračovací odkaz, grafiku nebo spojovací roh |
| F | Přejít na protějšek pokračovacího odkazu |
| Home nebo dvojklik kolečkem | Vycentrovat celý list a přizpůsobit ho oknu |
| PgUp / PgDown | Předchozí / následující list |
| Esc | Zrušit vkládání či propojování nebo skrýt náhled asistenta |
| Kolečko | Přiblížit nebo oddálit kolem ukazatele |
| Ctrl + kliknutí na odkaz u přístroje | Přejít na uvedené zobrazení |
| Tažení prostředním či pravým tlačítkem nebo mezerník + tažení | Posunout schéma |
| Enter / Shift+Enter v asistentovi | Odeslat / vložit nový řádek |

Ve schématu stiskněte **L** a přes **F6** zadejte `12.5,8` jako začátek čáry.
Znovu stiskněte **F6** a zadejte `@20,0`. Čára povede 20 mm doprava. Souřadnice
X a Y oddělte čárkou, desetinná místa tečkou. Bez předpony se vzdálenost měří
od základního bodu listu, s `@` od posledního bodu a s `!` od počátku listu.
Například `@10<90` posune bod o 10 mm nahoru. I když stavový řádek ukazuje
kroky rastru, zadávejte vzdálenosti v mm.

Každý vrchol potvrďte **Enterem**. Lomenou čáru, mnohoúhelník nebo křivku
ukončíte dalším **Enterem** na posledním vrcholu nebo potvrzením prázdného pole
souřadnic. Pohyb myši vrátí ovládání ukazateli.

Dvojklik kolečkem přizpůsobí list oknu i při kliknutí mimo papír. Funguje
ve schématech, výstavbě i přehledech a zachová výběr.

## Sestavení a spuštění ze zdrojů

Projekt používá Flutter 3.50.3 s Dartem 3.14.3. Spouštěcí skripty hledají
Flutter v `PATH` a v obvyklých umístěních SDK. Vlastní cestu ke spustitelnému
souboru zadejte v proměnné `ECAD_FLUTTER_BIN`.

Na Linuxu nebo macOS spusťte z kořene repozitáře následující skript. Sestavení
pro macOS se v CI neověřuje.

```bash
./scripts/run.sh
```

Na Windows nainstalujte Visual Studio se sadou **Desktop development with C++**
a spusťte skript v PowerShellu.

```powershell
.\scripts\run.ps1
```

Viz [sestavení přenosné verze pro Windows](docs/windows-native-build.md)
a [postup ručního ověření](docs/testing.md). Po pushi do `main` provedou
[GitHub Actions](https://github.com/jiri-one/open-ecad/actions) kontroly
zdrojů, sestaví ZIP a spustí rozbalenou aplikaci na Windows. Po úspěšném běhu
vznikne očíslované testovací vydání. Odkazy ke stažení v úvodu vedou na
nejnovější vydání. Průběžné balíčky uchovávají Actions sedm dní.

### Spouštěč pro Linux

Nainstalujte Python 3.10 nebo novější, Git, Flutter, Clang, CMake, Ninja,
pkg-config a vývojové balíčky GTK 3 a libstdc++. Pro zapojení do desktopového
prostředí nainstalujte `desktop-file-utils`, `shared-mime-info` a `libnotify`.

```bash
./scripts/linux_desktop.py --install
```

Instalátor sestaví aplikaci a přidá aktuálnímu uživateli položku do nabídky
aplikací, ikonu a podporu souborů `.oecad`. Pro spouštění z terminálu přidejte
`~/.local/bin` do `PATH`.

```bash
open-ecad
open-ecad project.oecad
open-ecad --status
open-ecad --build-only
```

Bez zadaného souboru se aplikace pokusí obnovit poslední aktivní projekt.
Spouštěč při každém spuštění kontroluje místní zdroje včetně necommitnutých
změn a Flutter SDK. Aplikaci sestaví jen v případě potřeby. Z Gitu nic nestahuje
a historii nemění. Otevřená okna zůstanou na své verzi. Volba `--status` ověří
aktuálnost sestavení a `--build-only` sestaví aplikaci bez otevření okna.

Spouštěč vyžaduje verze závislostí z `pubspec.lock`. Po změně závislostí spusťte
`flutter pub get`. Při chybě sestavení se spouštění zastaví a zobrazí cestu
k protokolu. Po zavření všech oken můžete sestavení a protokoly v `.ai/desktop/`
smazat. Další spuštění je obnoví.

### Web

Sestavte aplikaci s místními webovými prostředky a v prohlížeči na počítači
otevřete [localhost:4173](http://localhost:4173).

```bash
flutter pub get
flutter build web --release --no-web-resources-cdn
python3 -m http.server 4173 --bind 127.0.0.1 --directory build/web
```

## Architektura a testy

Editor a nástroje příkazové řádky sdílejí jádro v čistém Dartu v balíčku
`packages/ecad_core`. Viz [architektura](docs/architecture.md) a
[příklady úprav projektů z příkazové řádky](packages/ecad_core/README.md).

```bash
./scripts/verify.sh
python3 -I scripts/check_publication.py
```

Ověřovací skript spouští statickou analýzu a testy aplikace, jádra a linuxového
spouštěče. Pro testy převodníku PDF nainstalujte prostředí Pythonu do
`.venv-pdf` nebo v `ECAD_PDF_PYTHON` nastavte cestu k jeho Pythonu.
Pro kontrolu vykreslených popisků SVG a PDF nastavte `ECAD_PDF_PYTHON`
a nainstalujte `rsvg-convert` a písmo Noto Sans (balíčky `librsvg2-bin`
a `fonts-noto-core` v Debianu a Ubuntu).
Výkon kreslení na Linuxu změříte zvlášť příkazem `./scripts/run_canvas_benchmark.sh`.
Používá Xvfb a softwarové vykreslování.

Pro otestování zavření okna v Linuxu nastavte `ECAD_LINUX_BINARY` na cestu
k sestavenému programu `open_ecad` a spusťte `python3 -I scripts/test_linux_desktop.py`.
Test používá samostatný displej Xvfb a dočasný domovský adresář.
Vyžaduje `dbus-run-session`, Xlib a libXtst.

Kontrola před zveřejněním ověřuje cesty v indexu Gitu. Zkontrolujte i obsah
změn. Kontrolu historie před každým pushem zapnete příkazem
`git config core.hooksPath .githooks`.

### Přidání jazyka

Zkopírujte tři anglické soubory ARB do `lib/l10n/app_xx.arb`,
`packages/ecad_core/lib/src/l10n/core_xx.arb` a
`packages/ecad_core/lib/src/l10n/symbols_xx.arb`. Místo `xx` a do `@@locale`
uveďte dvoupísmenný kód jazyka. Přeložte hodnoty včetně názvu jazyka v jeho
vlastní podobě. Zachovejte klíče, názvy a typy parametrů. Pro texty rozhraní,
jejichž tvar závisí na počtu, použijte množné tvary ICU.

Spusťte `python3 -I scripts/generate_messages.py`, `flutter gen-l10n` a
`scripts/verify.sh`. Do Gitu přidejte tři soubory a nově vygenerovaný
`messages.g.dart`. Aplikace i příkazový nástroj převezmou seznam jazyků
z katalogů automaticky.

## Omezení

Open ECAD je raný prototyp. Rozhraní se testuje v oknech o velikosti
1024 × 768 a větších. Mobilní rozhraní zatím chybí.

Vlastní přístroje můžete zobrazit blokem s upravitelnými vývody. Chybí editor
knihovny vlastních značek, rozsáhlý katalog výrobců,
podpora DXF a sémantický import z jiných aplikací ECAD.

Otevřený formát `.oecad` používá verzovaný JSON. Editor zapisuje verzi 6
a čte verze 4, 5 a 6. Formát se může měnit bez zachování zpětné kompatibility.
Limit velikosti souboru je 128 MiB. Editor drží projekt v paměti a kontroluje
ho jako celek, takže rozsáhlé importy mohou dočasně zablokovat rozhraní.

## Licence

Vlastní kód Open ECAD má licenci [GPL-3.0-or-later](LICENSE).
Další licence a údaje o autorech najdete v [přehledu licencí](THIRD_PARTY_NOTICES.md).

# Architektura prototypu

## Jedno jádro pro uživatele i asistenta

```mermaid
flowchart LR
  UI[Flutter: knihovna, plátno, vlastnosti] --> C[EditorController]
  P[Místní parser / Ollama] --> A[Návrh příkazů s baseRevision]
  A --> V[Náhled v odděleném ProjectEngine]
  V -->|Použít změny| C
  CLI[Samostatné CLI] --> E
  C --> E[ecad_core: atomické příkazy]
  E --> M[Neměnný model dokumentu]
  E --> H[Undo / redo]
  E --> K[Validace]
  M --> R[CustomPainter + prostorový index]
  M --> F[JSON / PDF / SVG]
```

Doména je v `packages/ecad_core`; Flutter používá stejný model a příkazy jako CLI.
Formát v6 odděluje artikl (`Article`), fyzickou komponentu nebo materiál
(`Component`) a schématické zobrazení funkce (`Device`). Jeden kus může mít více
funkcí a výskytů; kusovník se počítá z komponent, nikoli ze značek. Materiál může
mít kusové množství, přesnou metráž nebo neurčené množství. JSON ukládá desetinné
množství jako řetězec s tečkou; české formuláře a množstevní buňky reportů používají
čárku. CSV výkazů zapojení a výkazů s vlastní šablonou přebírá lokalizované
buňky. Ostatní CSV mají
přeložené hlavičky a čísla se zapisují s desetinnou
tečkou bez oddělovačů tisíců. Jednotky, použití a zdroj používají identifikátory
z JSON. Neurčené množství má prázdnou buňku, částečný součet příponu ` + ?`. Text začínající znakem vzorce nebo tabulátorem či koncem řádku dostane
v CSV úvodní apostrof, aby jej tabulkový program nevyhodnotil jako vzorec.
Uložené údaje ani ostatní exporty se tím nemění.

Volitelné `Component.cable` vymezuje kabel mezi instalovaným materiálem
v metrech. Identitu určuje `Component.id` a délku `Component.quantity`.
`CableSpec` ukládá typ, počet žil a dva konce. `CableEnd.componentId`
odkazuje na instalovaný přístroj, `externalTarget` označuje vnější cíl.
Na témže konci se vzájemně vylučují. `glandComponentId` odkazuje na jeden
instalovaný kus materiálu. Průchodka má vlastní záznam v kusovníku.
Počet otvorů určuje `Component.glandHoles`. Dvojice ID průchodky a čísla
otvoru `glandHole` smí být obsazena jediným koncem. Zrušení odkazu nebo
smazání kabelu uvolní otvor.
Počet žil se nepoužívá k násobení množství. Údaje kabelu vstupují do
porovnání obsahu přes `Component.toJson()`.

`CableAssignments` pracuje nad fyzickými spoji `WireNumbering`. Každá žíla
má v uložené tabulce vlastní ID, označení a případně vazbu na úsek vodiče
a oba fyzické konce. Díky tomu nelze omylem přidělit dva úseky téhož
spoje dvěma žilám. Bez tabulky jsou všechny žíly volné a číslované od 1.
`CableShield` nese ID a volbu zakončení. Při kopii schématu se přenesou
jen úplné spoje. Použití existujícího cíle vyžaduje výslovný výběr.

Úsečka s `DrawingElement.cableId` určuje směr výběru vodičů. Pořadí
průsečíků vychází z kreslených tras včetně lomů. Přiřazení se uloží
spolu se značkou po kontrole celé dávky. Ruční polohy popisků se ukládají
v souřadnicích úsečky podle ID kabelu nebo žíly. Tisk, plátno i zámek
listu používají stejné popisky z `PrintedAnnotations`.

Kabel zahrnutý do kopie přes vztah dodávky přenáší použité koncové
přístroje, průchodky a jejich artikly. Kopie přiřadí položkám nová ID
a podle stejné mapy přepíše odkazy obou konců. Přiřazení konců nevytváří
síť ani nevybírá konkrétní fyzické spoje. Pro `list_components` platí
volitelný filtr `cable` před stránkováním. U kabelu dotaz vrátí jeho
`componentId`, množství, artikl a vnořené `cable` ve tvaru uloženém v projektu.

`foldForSearch` sjednocuje hledání v katalogu, značkách, pokračováních,
paletě příkazů a navigaci listů. Ignoruje velikost písmen a diakritiku
češtiny, slovenštiny, polštiny i němčiny včetně rakouských názvů.
Znak `ß` odpovídá `ss`, znak `ł` odpovídá `l`. Uložený text se nemění.

`ArticleCatalog` vyhledává v neměnném seznamu artiklů projektu. Masky `*`
a `?` se porovnávají s celým polem. Přesná shoda výrobce a objednacího kódu
ignoruje pouze velikost písmen a krajní mezery. Prázdný kód se do kontroly
shod nezapočítá. Upozornění odkazuje na nejmenší ID ve skupině, filtr
nabídne všechny její členy.
Změna kódu zachová ID a všechna přiřazení.

Volitelná velikost balení `packSize` používá jednotku artiklu a vyžaduje
kladné množství. `BomArticleRow.packsToPurchase` zaokrouhlí až celkový
známý nákup nahoru. Na součty v kusovníku to nemá vliv. Artiklu patří až
16 dokumentů s různými názvy bez ohledu na velikost písmen. Platí omezení
`SheetDocument` na 16 MiB na soubor, společný limit obrázků a dokumentů
v projektu a limit 128 MiB na celý soubor projektu.

Volitelné `Article.composition` kusového artiklu obsahuje nejvýše 64 šablon
funkcí s 256 různými vývody a až 256 přímých odkazů na jiné kusové artikly.
`ArticleFit` porovnává seznamy označení v pořadí vývodů, druh funkce, pokud
je známý, a vazby portů katalogových značek. Každá funkce spotřebuje jednu
šablonu bez ohledu na počet výskytů. Bez šablon se kontroluje jen běžná
kompatibilita komponenty. Při výslovném doplnění volných funkcí se stejná
označení sdílejí. `ArticleAssignment` připraví jediný `UpdateComponent`
a odmítne zastaralý náhled.

`ArticleRelations` ověřuje platnost odkazů, nepřítomnost cyklů
a rozsah celých počtů. Rozpis sčítá nároky podle cílového ID a úlohy
v bezprostřední sestavě. Násobí je množstvím komponenty. Neznámé množství
zůstává neznámé. Samostatné komponenty a jejich způsob nákupu se nemění.
Schránka a šablony listů přenášejí i nepřímo použité artikly. Kopie mezi
projekty nejprve přiřadí ID dílům, potom sestavám.

`BomProjection.breakdown` sčítá nároky všech komponent v pořadí od sestav
k dílům. Sdílená podsestava předá součet všem svým dílům jednou. Počty za
celý projekt používají `BigInt` a samostatný příznak neznámé části.

`BomProjection.purchase` vychází jen ze zdroje `purchase`. Počet balení,
množství k objednání a přebytek zůstanou při neúplné potřebě neurčené.
Pro mezisoučet se použije množství k pokrytí známé části v celých baleních.
`Article.unitPrice` obsahuje desetinný řetězec `amount` za kus nebo metr
(nejvýše 12 číslic před tečkou a 6 za ní) a `currency` ze tří velkých
písmen A–Z. Výpočet násobí celé miliontiny ceny počtem kusů nebo milimetrů
a sčítá miliardtiny po měnách bez zaokrouhlení. Řádky bez ceny počítá zvlášť.
Zobrazení cen vyžaduje `showPrices` na výkazu `purchase`. V CSV označují
souhrnné řádky hodnoty `subtotal`, `total` a `unpriced`. Samotný otazník
označuje cenu nebo počet dílů bez známé části. Schránka a šablony listů
i projektů ceny artiklů vynechávají. Projektová šablona při vytvoření
i při použití vypne také zobrazení cen včetně vložených šablon listů.

Výkazy jednoho neměnného projektu sdílejí výpočet kusovníku. Stejný druh
výkazu se stejnou viditelností cen sdílí také řádky, zvlášť pro zobrazení
a pro CSV. Nadpis a poznámka zůstávají u konkrétního listu. Před uložením
vlastností listu se ověří rozvržení v navrženém rámu.

`StructureContext` ukládá explicitní cesty funkčního (`=`), místního (`+`)
a nadřazeného produktového (`-`) aspektu. Místní označení komponenty je zvlášť
v `ComponentReference`; číslo listu a volitelný kód dokumentu jsou také samostatné.
Lomítka a tečky uvnitř úrovně se neštěpí. Identitu určují ID, unikátnost označení
celá struktura a místní název. Nový kus jednou převezme kontext listu; další
výskyt ani pozdější změna struktury listu jeho označení nemění. Resolver poskytuje
plná a relativní označení pro stromy, popisky, mezilistové odkazy, hover a reporty.

`RenameStructureBranch` porovnává celé úrovně v jednom aspektu napříč
projektem. Před potvrzením dialog spočítá i neumístěné kusy a svorky podle
ID svorkovnice. Zápis vyžaduje stejnou revizi. Příkaz odmítne přesun pod
sebe i sloučení s jinou větví, kterou používá třeba jen jeden potomek.
Jádro ověřuje jedinečnost tištěných tvarů po celé dávce. Kontroluje zvlášť
listy, samostatně kabely a společně ostatní kusy, svorky i svorkovnice. Při kolizi zůstane
zachovaný původní projekt i obě části historie.

`SymbolCatalog` poskytuje pro každý `DeviceKind` lokalizovaný název, kategorii,
písmeno pro číslování, rozměry, připojovací body a kresbu IEC 60617.
`iec_builder.dart` převádí zdrojový rastr 4 mm na 10 jednotek schématu.
Posun počátku zaokrouhluje na celý krok rastru, takže i nesymetrické značky
zachovají polohu vývodů na mřížce po otočení o násobky 90°. Plátno a náhledy
čtou stejné lomené čáry, kružnice a texty jako export SVG. PDF používá stejné
vektory z SVG. `BuiltinSymbolSpec` ukládá druh značky a vazby místních ID
portů na skutečné vývody komponenty. Popisy vývodů lze měnit bez změny ID.
Potenciály, přerušovací body a uzemnění používají `ContinuationMarker`.

Obyčejná průchozí svorka má jednu fyzickou komponentu, jeden vodivý uzel a vlastní
číslo v logické `TerminalStrip`. Skupina nepřidává další kus do BOM.
`TerminalSymbolSpec` zobrazuje malý kruh s jedním až čtyřmi směry; jednotlivé
připojovací body mají vlastní označení a stabilní místní klíče při otočení.
Konektivita vzniká společným uzlem uvnitř konkrétní svorky, ne shodou svorkovnice.
Geometrie kruhu a ramen je společná pro canvas a export. Připojený směr nelze
odstranit bez odpojení. Pevné varianty svorek sdílejí jeden uzel a používají
kresbu z katalogu. Stejný uzel mají obě strany spojeného kolíku a dutinky.

Vodič odkazuje na výskyt a stabilní ID jeho portu, na pokračovací značku
nebo na rameno rohu. Přejmenování vývodu ani posun značky spoj neodpojí.
Pokračovací značky spojuje explicitní vazba. Shodný text sám o sobě
elektrické spojení nevytváří.

`SheetRouting` nejprve rezervuje přímé automatické spoje. Ruční vodiče
zpracuje v pořadí na listu. U každého ověří průběh z `WireRouter`,
případně vyhledá obchvat a opraví překrytí vlastní stopy. Další vodič
přijde na řadu až po rezervaci předchozího. Pozdější přímá trasa tak
nemůže obsadit kotvu dřívějšího obchvatu. A* na rastru 10 vyhledává
cestu po úsecích mezi zadanými body. Stav tvoří
poloha a směr příjezdu. Při stejné ceně za délku, ohyby a křížení má
přednost příjezd ke kotvě bez otočky proti směru dalšího úseku. Mezi
kotvami na jedné vodorovné nebo svislé ose pak rozhoduje kratší část
trasy mimo jejich přímou spojnici. Mimo takové úseky má ohyb v místě,
kde by měl končit krátký výjezd jiného vývodu, přirážku ve výši tří ohybů. Zůstane
tak víc místa pro další vodiče například mezi dvěma řadami svorek.

Překrývající se tělesa mohou prostor uzavřít. Pro jeden snímek listu
se volné intervaly na svislých hranách a v pásech mezi nimi propojí do
souvislých oblastí. Společný obrys může tvořit úzký průchod. Pokud na něm
závisí propojení oblastí, ověří se jeho průchodnost vůči vývodům, ramenům
a dosud rezervovaným vodičům. Je-li v toleranci obrysu další možná cesta,
průchod se předem neuzavře. Různé oblasti prokazují neprůchodnost,
uvnitř stejné oblasti musí cestu dál ověřit vyhledávání.

Při rozšíření okolí úseku A* naváže na dosažené okraje a zachová ceny
dosavadních cest. Nové souřadnice obrysů těles a konců úseku mohou
zpřístupnit další odbočení i uvnitř prohledané části. Kotva na cizím ohybu
nebo na křížení dvou obsazených os se odmítne ještě před prvním krokem A*.
Má-li úsek mezi body rastru jednoznačný nejlevnější ohyb, stačí ověřit
obě přímé části a započítat jim odpovídající kroky na rastru.
Výjezd mimo rastr míří po ose vývodu k nejbližší čáře rastru. Při kolizi
se zkusí opačná strana a postupně i vzdálenější čáry na obou koncích.
Neověřená ani kolizní trasa neblokuje ostatní vodiče. Výpočet postupuje
v pořadí rezervací jen po požadovaný vodič.

Po zjednodušení trasy se znovu ověří oba výjezdy, pořadí bodů a každý
úsek vůči tělesům, vývodům, ramenům rohů a ostatním vodičům. Úseky téhož
vodiče se smějí v bodě dotknout nebo překřížit. Při otočce nebo překrytí
vlastní trasy lze až třikrát v rámci téhož rozpočtu přepočítat dotčený
úsek s ostatními úseky jako pevnými překážkami. Přetrvávající překrytí
ohlásí `wire_self_overlap`. Oprava průchodné trasy proběhne před rezervací
dalšího vodiče. Při neúspěchu zůstane původní trasa vykreslená a zapojená.
Odbočky ze stejného vývodu mohou sdílet jeho krátký výjezd. Cizí vodič lze
pouze kolmo překřížit uvnitř přímého úseku. Křížení sítě nespojí.
Editor, diagnostika a export sdílejí výslednou geometrii i souřadnice
kolize. Neprůchodný nový spoj jádro odmítne s kódem `no_route`. Při
nejednoznačném vývodu vrací kontrola trasy `ambiguous_port`. Souřadnice
`x` a `y` zůstávají v parametrech JSON čísly. Desetinný oddělovač se mění
až při překladu zprávy. U stávajícího vodiče uvádí varování `no_route` také
`wireId`. Změna jazyka ani posun překážky nemění identitu závady.
Konečný výpočet má na vodič čtyři kroky na bod rastru listu, nejvýše
4 800 kroků. Po 2 048 krocích na jediném úseku pokračuje A* po vybraných
souřadnicích konců, obrysů a čar rastru u překážek. V tomto zúženém hledání
má odhad zbývající ceny dvojnásobnou váhu, aby i na hustém listu dostaly
přednost cesty blízko cíle. Každá hrana se dál ověřuje v celé délce.
Pokud zúžené hledání nenajde cestu nebo dojde
rozpočet bez důkazu neprůchodnosti, jádro vrátí prázdnou trasu s příznakem
`unverified`. Potvrzení i diagnostika uvedou kód `route_unverified`.
Původní elektrický spoj zůstane zachovaný.
Jen náhled může ukázat provizorní průběh.

Listy mají typ schématu, montáže, formuláře nebo živého reportu. Montážní plocha
ukládá skutečné mm, další listy ji mohou zobrazit v jiném měřítku a výřezu. Společné
rozvržení montážních označení drží text uvnitř tělesa, pokud se vejde, případně
jej otočí nebo umístí ven s odkazovou čarou. Fyzické rozměry se kvůli textu nemění.
Canvas, PDF a SVG používají totožné pozice popisků. Živý report má také jediné
rozvržení pro obrazovku i export; stránkování nemění uložené listy ani množství.
Grafické objekty z PDF nemají automaticky elektrický význam.

`MountingLayout` váže desku, skříň a řezy DIN lišt na ID v inventáři.
`MountingPlacement` sdílí mezi pohledy polohu, otočení a požadavky na
osazení. Vazba na lištu míří na konkrétní řez. `CabinetAnalysis` odečítá
od profilu sjednocení obsazených úseků a koncové rezervy. Při návrhu
hledá přípustné polohy středu podle rozměrů a otočení kusu, zadaného typu
lišty, nepřístupných zón a výškových mezí. Výška nad podlahou se počítá od
dolní hrany plochy. Zakázaný úsek pro dvojici otvorů vzniká průnikem
osy posunu s obrysem rozšířeným o druhý tvar a předepsaný odstup.
Výslednou polohu ověří stejná kontrola jako ruční přesun. Návrh nemění projekt.

`UpdateMountingLayout.resolve` posune původní osazení o změnu počátku lišty.
Smazání obsazené lišty vyžaduje `detachRemovedRails` a zachová souřadnice
přístrojů z posledního náhledu. Dialog odvozuje pevné polohy otvorů
i odpojených přístrojů ze stejné upravené lišty. Potvrzení nahradí plochu
jedním příkazem a ověří zámky všech jejích pohledů. Kontrola překryvu lišt
udržuje při průchodu podél osy X aktivní intervaly v ose Y. Pro výpočet
volné délky se obrysy a zóny řadí podle osy kolmé k liště.

`CabinetGuides` sdílí výřez, měřítko i rozvržení popisků mezi editorem,
kontrolou projektu, SVG a PDF. Rezerva pro nejširší nabízený tah zachová
stejné popisky při změně tiskových voleb. Tisknutelná část přístroje
leží uvnitř obrysu, výřezu a papíru. Nezahrnuje překrývající se přístroje,
jejich obrysové tahy ani mezeru mezi tahy. Podle ní se umístí a oříznou
značky vstupu, vnitřní označení a čísla v kružnici. Stejná kružnice s číslem
označuje odpovídající řádek legendy. Na chybějící značky, texty a přesah
přes okraj papíru upozorní kontrola projektu pro každý výřez zvlášť.
Při tažení se přepočítají popisky přesouvaných lišt a lišt, do kterých
zasahovaly nebo nově zasahují přístroje s odstupy.

Pohled `MountingView` nese měřítko, výřez, směr a viditelnost kót.
`MountingTransform` zrcadlí souřadnice ve výřezu při kresbě i při převodu
polohy ukazatele zpět do mm. `MountingGeometry` převádí místní polohy otvorů
a natáčí jejich rozměry podle vlastníka. Vrtací pohled sdílí otvory s čelním
pohledem. Skryté přístroje nelze vybrat a v kusovníku na ně z vrtacího
pohledu nevedou odkazy. Rozvržení zohledňuje otvory a tahy kót před
volbou místa pro popisky. Při tažení zachová index nepohyblivých překážek
a kresbu vzdálených textů. Nové polohy počítá pro otvory přesunutých
vlastníků a dotčené popisky. Po potvrzení si list může ponechat pevné
tahy a možné polohy popisků. Rozvržení znovu ověří jejich obsazení
ve stejném pořadí jako při první kresbě. Změna geometrie, pohledu, písma,
jazyka nebo šířky tahu vynutí nový výpočet.

Souběžné kótovací čáry se rozdělují podle směru a vzdálenosti od počátku.
Hodnota musí být nejblíže vlastní čáře. Obrysy a křížky otvorů jsou pevnou
geometrií. Popisky a kóty jim uvolní místo. Překrytí otvorů a jejich odstupy
ověřuje jádro v mm. Tato konstrukční chyba nebrání tisku obou otvorů.
Zvětšený detail bez měřítka zachovává vzájemné polohy čísel otvorů.

`CabinetTotals` seskupuje plochy podle ID skříně. Započítává zadanou
hmotnost celých kusů a řezů a vnitřní ztráty osazení a pásů. Při chybějících
údajích vrátí známou část a konkrétní položky k doplnění. Kusovník i bilance
používají `ArticleRelations.includedPieces`. Počty zahrnutých kusů omezuje
složení artiklu dodávající komponenty. Průchod k nadřazené sestavě se známou
hmotností pokračuje i přes členy bez vlastní hmotnosti. Kóty a mechanické
vazby otvorů se přenášejí v příkazu plochy. Šablona a schránka používají
stejné přemapování ID vlastníků, osazení, řezů a otvorů. Schránka přidává
zkopírované prvky na cílovou plochu se zachováním jejího ID a pohledů.
Vazbu na dodávající skříň nebo desku převede na existující komponentu cíle.
Nedoloženou změnu dodávající sestavy odmítne kódem `mounting_supply_conflict`.
Schránka nese i roli skříně nebo desky u konců kabelů z jiných ploch.
Před kopírováním se ověří jednoznačné přiřazení k existujícím dílům.
Při chybě `mounting_cable_conflict` zpráva určí kabel a dotčený konec.

Rámečky mají společný model v jádru. Projekt ukládá definice šablon, výchozí
volbu a údaje pro popisové pole. List dědí nastavení, vybírá vlastní šablonu
nebo rámeček výslovně vypíná. Obvod, popisové pole a souřadnicové zóny lze
přepínat samostatně. Poloha čar a položek popisového pole je v milimetrech
papíru. Text položek se doplňuje z povolených vazeb na projekt, list
a fyzickou stránku. Revize výkresu je editovatelný údaj nezávislý na revizi
transakcí.

Rozvržení nejprve vyhradí pracovní oblast a rozstránkuje reporty, potom doplní
čísla a celkový počet fyzických stránek. Jádro pro zóny, výkazy a popisové pole
vypočítá polohy glyfů a meze jejich obrysů podle metrik přibalených písem.
Při zalomení, zmenšení a zkrácení textu počítá i s přesahem obrysu přes
okraj znaku. Plátno, SVG a PDF přebírají hotové řádky včetně poloh shluků
a velikosti písma zaokrouhlené dolů na 1/64 jednotky. Pokud se popisek zóny
nevejde ani při nejmenším písmu, uložený list lze otevřít s náhradním rámem
a diagnostikou. Před vydáním a exportem se rám musí opravit.

Změna šablony nepřesouvá existující objekty ani nemění montážní měřítko.
Upozornění označí obsah mimo pracovní oblast a příliš dlouhý text. Neplatné
stránkování zabrání exportu neúplného dokumentu. Úpravy šablon a údajů
procházejí stejnými atomickými příkazy a historií jako ostatní změny projektu.

Před zápisem porovná `ProjectEngine` pro každý dotčený zamčený list
`PrintedDocument.sheet` nad původním a budoucím snímkem. Kontroluje kresbu,
`bindFrame` včetně přepsaných položek, popisky, symboly, obrazy kontaktů,
pokračování, texty a cíle odkazů, montáž a řádky výkazů. Historie porovná
každou dvojici sousedních snímků, mezi nimiž zůstal list zamčený. Odemčení
a nové zamčení tak mohou oddělovat různá vydání. Při zamykání se ověří položky
po dosazení údajů na všech fyzických stranách. Samostatné odemčení zachová
číslo listu i při změně oddělovače sekcí.

Plátno, SVG a PDF přebírají z `PrintedSheet` vybrané popisky, skupiny svorek,
cíle odkazů, viditelnost v montážním výřezu, svázané rámy a fyzické strany
výkazů. Zámek chrání kresbu při stejném výběru stran a volbách exportu.
Název a popis projektu v obálce SVG se mohou změnit, pokud nejsou v kresbě.
Označení osazeného přístroje určuje `SchematicPrint.mounting` pro každý list
a umístění zvlášť. Stejnou hodnotu používají kresba, zámek a kontrola změn
textu propojeného bloku. Přístroj mimo výřez do porovnání popisků nevstupuje.
U montážního výřezu se porovnávají i obrysy odstupů, značky přívodů odvozené
z kabelů a poloha názvu na volném úseku lišty. Úprava údaje o využitelné hloubce
sama o sobě kresbu nemění. Ve vrtacím pohledu se posuzuje výsledná poloha
otvoru včetně posunu nebo otočení jeho nositele. Skryté přístroje, přípojnice
a vypnuté kóty samy změně nebrání.

Změna odstupu kresby může ovlivnit umístění textu, obrazu kontaktů nebo
celého výkazu. Rám se porovnává podle tahů, loga a vysázených řádků.
Při změně pracovní oblasti se porovnají také výsledné polohy popisků a obrazů
na schématu. `PrintedAnnotations` je počítá v jádru se stejnými překážkami,
jaké používá editor při výběru kresby. Plátno a export převezmou hotové polohy.
Prázdný vydaný formulář tím nebrání změně odstupu.

`SchematicIndex` čte zdroje přímo z tiskových objektů, včetně odkazových
výskytů, montáží a výsledných položek popisového pole po místním přepsání.
`SchematicDelta.affectedLockedSheets` při místní úpravě vybírá závislé listy.
Při změně společných údajů se použijí původní kresby a stránkování. Listy se stejnou
geometrií rámečku a měřítkem sdílejí i dosazený text a sazbu položek bez místního
přepsání a bez vazeb na konkrétní list nebo stranu. Při přidání prázdného
listu na konec se zachovají začátky předchozích listů a aktualizuje se celkový
počet stran. Znovu se svážou položky s počtem listů, počtem stran a odkazem na
následující list. O zámku rozhodují výsledné řádky, takže změna mezer uvnitř
zalomené položky může projít. U neznámé závislosti se porovnají všechny
zamčené listy.

`ReportPrint` zalamuje text i dělí řádky v jádru. `page.count` vychází
z počtu fyzických stran a `page.index` ze součtu délek předchozích výkazů
a ostatních listů. Úprava popisu nebo poznámky jednoho kusu zachová součty
a zalomení nezměněných buněk. Výkaz se znovu stránkuje od změněného řádku.
Při shodné hranici strany a stejných zbývajících řádcích se převezme zbytek
výkazu. Zámek porovnává texty, rámečky a cíle odkazů na fyzických stránkách.
Po změně přibalených písem obnovte tabulku šířek znaků příkazem
`python3 -I scripts/generate_report_metrics.py` s nainstalovaným `fontTools`.
Pro chybějící znaky se počítá šířka jednoho čtverčíku.

Validace a data reportů se uchovávají pro neměnný snímek projektu. Stránkování
sestav má omezenou mezipaměť podle skutečného obsahu tabulky, papíru, pracovní
oblasti a fontů. Posun značky ani položky popisového pole stránkování nezmění.
Rámečky a kontroly přesahů se připravují až pro zobrazenou stránku.
Náhled úprav rámečku používá data sestav z původního snímku a znovu počítá
jejich stránkování při změně pracovní oblasti.

Dialog exportu po krocích ověří projekt, připraví rozvržení a zkontroluje
čitelnost vybraných stránek. Změna voleb přeruší předchozí výpočet. Potvrdit
lze až hotový náhled. PDF i SVG přehrají jeho tiskové příkazy, pokud se
nezměnil snímek projektu ani načtená písma.

Prostorový index vybere okolí každého řádku. V průniku s otočenými mezemi
znaku se po 0,02 mm na papíře skládají viditelné tahy, výplně, texty a pixely
obrázků včetně průhlednosti. Čára uvnitř písmene O může změnit jeho význam
i bez dotyku s obrysem. Zakrytí pozdější světlou výplní proto kontrola naopak
ověřuje přímo na obrysu písma. Řádky jednoho prvku se posuzují společně.
Po vynechání prvku s vlastní kresbou se kontrola opakuje nad zbytkem stránky.

Panel závad po potvrzení změny počká 120 ms a ověří, že neprobíhá gesto.
Kontrola ve Flutteru postupně prochází stejné kroky jako synchronní
`validateProject` a `ProjectFindings.changesSince`. Mezi úseky předává řízení
zpět aplikaci a zahodí rozpracovaný výpočet zastaralé revize. Tím se na webu
uvolní čas pro vstup a na desktopu odpadne kopírování vektorových cest.
Pro stejný objekt listu a stejné kusy se znovu použijí údaje o vývodech
a spojích. Pořadí výskytů a protějšky odkazů se ověřují napříč projektem.
Ruční kontrola přeskočí odklad.

Panel projektu nabízí listy, knihovnu značek, komponenty a artikly. Formuláře
upravují společný zdroj údajů pro všechna zobrazení. Nové elektrické zobrazení
existujícího kusu a vytvoření dalšího kusu jsou samostatné operace. Smazání
výskytu zachová komponentu. Montáž podporuje tažení, otočení, měřítko a sdílené
pohledy; reporty zpřístupňují všechny odvozené stránky.

Dvojklik na schématický symbol nebo F4 otevře vlastnosti i při skrytém pravém
panelu. Tlačítko „Zobrazit vlastnosti“ panel opět otevře. Editory komponenty,
artiklu, funkce a vývodů zachovávají vazby přes ID. Dvojklik na montážní zobrazení
upravuje stejný fyzický kus. Stromy listů a přístrojů umožňují hledat plná i místní
označení a přepínat první aspekt seskupení; pohled nemění exportní pořadí listů.

`WorkspaceController` spravuje více dokumentových relací. Tab a životnost plátna
jsou určené dvojicí relace/list; rozpracovaná gesta nepřecházejí mezi dokumenty.
Asynchronní formulář upravuje původního vlastníka i při dokončení otevření jiného
projektu. Souběžná obnova stejné pracovní kopie ponechá jedinou relaci.

Trvalé úpravy procházejí přes `ProjectEngine.execute`. Jádro provede dávku na
pracovní kopii a po kontrole zveřejní změny jako jednu novou revizi. Pokud se
výsledný obsah nezměnil, zůstane revize i historie stejná. Přepnutí automatického
názvu na ruční se počítá jako změna i při shodě textu. Chyba odmítne celou
dávku. Undo i redo zvětšují revizi, aby návrh asistenta nemohl omylem platit po
návratu ke zdánlivě stejným datům. Historie je paměťová a neukládá se do souboru.

## Listy a šablony

`SheetOrganizer` sestaví z pořadí, vnořených sekcí a pravidel číslování
jeden příkaz `ArrangeSheets`. Číslo v `Sheet.number` už obsahuje předponu
sekce. Struktura přístrojů a kód dokumentu zůstávají samostatné. Při zamčení
listu jádro odmítne i úpravu jeho montážního rozložení přes jiný list. Odemknutí je
samostatný krok. Historie pohledů zůstává u každého otevřeného dokumentu
a nemění revizi.

`SheetProfile` určuje název a účast na elektrických kontrolách.
`ConnectivityIndex.build` vynechává rozpracované listy. Kontroly změn
zapojení a jejich náhledy používají `ConnectivityIndex.forEditing`, aby
vyřazení z analýzy neobešlo pravidla pro úpravy vodičů.

`SheetTemplate` obsahuje snímek jediného listu s jeho závislostmi.
Vnořené šablony odmítne už dekodér. Při vložení se přidělí nová ID kresby
a kusů včetně nadřazených položek dodávky. `SchematicSelection.prepareCopy`
přidělí každému pokračovacímu odkazu při kopii celého listu právě jedno nové
ID. Původní síť tak zůstane oddělená. Při kolizi definic typu listu vznikne
samostatná definice se stejnou účastí v analýze jako ve snímku. Vložení
montážní šablony vytvoří nové rozložení se součástmi ze snímku. Duplikace
pohledu v projektu zachová odkaz na společnou montáž.

Šablony celých projektů ukládá
`ProjectPersistence` odděleně od
obnovitelných dokumentů pod předponou `template_`. Při založení vznikne
nové ID projektu i relace. Zástupné výrazy se vyhodnotí jednou a do šablon
listů uvnitř projektu se nedosazují. Přiložený dokument se ukládá jako data
v listu formuláře. Export vykreslí pouze jméno souboru. Před přijetím úpravy
i při pohybu historií jádro hlídá limit výsledného JSON v UTF-8 včetně snímků
a příloh. U neměnných částí sdílí mezi revizemi horní odhad velikosti. Přesný
počet bajtů počítá až při možném překročení limitu a také jej sdílí.

## Jazyky rozhraní a dokumentace

V nabídce **Nastavení programu → Jazyk a písmo rozhraní…** ukládá
`InterfacePreferences` volbu do `open_ecad.language`. Bez volby použije při
startu podporovaný jazyk systému, jinak angličtinu. Flutter generuje
`AppLocalizations` z `lib/l10n/app_*.arb` pomocí `gen_l10n`. Šablonou je
`app_en.arb`. Výpočty v samostatných izolátech dostanou jazyk volajícího
přes `computeLocalized`.

Přepnutí jazyka zachová instanci pracovního prostoru, takže panely nepřijdou
o rozepsané vstupy a plátno si ponechá přiblížení a posun. Pro hlášení,
náhledy a popisky historie uchovává editor funkce `LocalizedText`, které
vytvoří text při zobrazení. `ProjectEngine.execute` přijímá pro generované
popisky funkci `renderLabel`. Vlastní text předaný v `label` se nepřekládá.
Upozornění na rozvržení se přeloží bez nového výpočtu geometrie výkresu.

Nový projekt převezme aktuální jazyk. **Rámečky a údaje projektu… → Jazyk
dokumentace** mění uložené pole `documentLanguage` příkazem
`SetDocumentLanguage`. Změna patří do historie. Rámečky používají vazby
`{{caption.project}}`, `{{caption.sheet}}` a `{{sheet.type}}`. Datum vydání
`{{document.issueDate}}` ve tvaru `YYYY-MM-DD` se formátuje až při zobrazení.
Popisky křížových odkazů, záhlaví výkazů i formáty čísel se řídí projektem
při měření, vykreslení a exportu. Ruční texty, čísla listů a označení
přístrojů se nepřekládají. Výchozí název funkce ukládá `ComponentFunction`
jako `symbolName` s klíčem značky nebo hodnotou `portBlock`. Ručně zadaný
`name` zůstane stejný i při shodě s názvem značky. Převodník PDF předává
v `generatedPageNames` čísla stránek bez názvu, aby aplikace mohla přeložit
pouze vygenerované názvy a zachovat text záložek. Pole `nameSource` na listu
a `automaticName` v projektu odlišují návrhy názvů od ručně zadaných textů.
Potvrzení upraveného názvu vypne překlad i při shodě s návrhem.

Jádro používá soubory `core_*.arb` a `symbols_*.arb` v
`packages/ecad_core/lib/src/l10n/`. Generátor vytváří čistý Dart bez Flutteru.
`Msg` vytváří `CoreText` s typovanými parametry. `EcadException` a
`Diagnostic` odkládají překlad na okamžik zobrazení. V JSON jsou `code`,
`messageKey`, `parameters` i lokalizovaná `message`. CLI vybírá jazyk podle
`--lang cs|en`, jinak podle první neprázdné hodnoty z `LC_ALL`,
`LC_MESSAGES`, `LANG` a systémového nastavení. Klíčem značky je
`DeviceKind.name`, klíčem kategorie `category_` s názvem hodnoty výčtu.
Místní asistent rozpozná příkazy a názvy značek v obou jazycích.

Pro další jazyk zkopírujte anglické soubory `app_en.arb`, `core_en.arb` a
`symbols_en.arb` s novým dvoupísmenným kódem v názvu a v `@@locale`.
Přeložte hodnoty, zachovejte klíče i typy a názvy parametrů. Spusťte
`python3 -I scripts/generate_messages.py`, `flutter gen-l10n` a
`scripts/verify.sh`. Ověření kontroluje shodu katalogů včetně typů, aktuálnost
vygenerovaného `messages.g.dart`, pokrytí všech značek a výskyt textů mimo
katalogy. Seznam jazyků vzniká přímo z překladů.

## Asistent

`AssistantProposal` nese strukturované příkazy, vysvětlení, zdroj a výchozí revizi.
Náhled používá oddělený engine a plátno se při něm nedá upravovat. Dokument se
změní až po použití návrhu. Esc náhled zavře, návrh zahodí jen jeho odložení.
Ruční editace nad původním dokumentem zneplatní starý návrh. Změna listu nebo
projektu zneplatní rozpracovaný požadavek; opožděná síťová odpověď se nesmí
promítnout do nového kontextu. Po změně listu zůstane v konverzaci krátká zpráva
o zrušení požadavku.

Místní parser vyřizuje čtení před překladem akcí. Příkaz `Čti` nebo
`Read` přijme název nástroje a volitelný objekt JSON. Používá stejné
`ProjectReadTools` jako server MCP nad aktuálním stavem editoru. Příkaz má
limit 64 KiB. Stránka JSON má nejvýše 16 KiB včetně metadat a `nextOffset`
ukazuje na první nevrácenou položku. Zkratky `Závady`, `Spoje -K1:A1`
a `Odkazy` vrátí nejvýše šest položek do 4 KiB včetně příkazu pro pokračování
s výchozí revizí. `Spoje` v něm určí síť pomocí ID připojovacího bodu.
Příkaz `Zkus` nebo `Try` přijme objekt JSON pro `preview_actions` se stejnými
limity 64 KiB na vstupu a 16 KiB na výstupu. Doplní aktivní list a jeho výběr,
pokud je zadání neurčuje. Při volbě jiného listu se výběr nepřenese.
Simulace zachová i rozpracovaný návrh a jeho zobrazení. V editoru běží
na desktopu v samostatném izolátu a na webu předává řízení mezi akcemi
i jednotlivými fázemi kontroly. Do izolátu se nepřenáší ověřená grafika listů,
protože žádná povolená akce ji nečte ani neupravuje. Při změně revize během
výpočtu asistent vrátí `stale_revision`. Chyby včetně neplatného JSON a příliš
dlouhého příkazu mají stejnou strukturu jako odmítnutí nástrojem.
Čtení vrací jen text, nevytváří návrh ke schválení a nevstupuje do historie.

Parser funguje bez internetu. Ollama adaptér žádá omezené JSON operace; nevyhodnocuje
modelový text jako kód. Oba poskytovatelé převádějí záměr na stejné doménové příkazy.
Skutečně obecné AI kreslení vyžaduje další operace, kontext spojů a vyhodnocování
kvality návrhů. Současný adaptér prokazuje cestu od zadání k vratné úpravě dokumentu.

Výchozí označení generuje společný alokátor v rámci struktury nového kusu.
Jednoduché staré `X1` a `-X1` rezervují pro automatické číslování v prázdné
struktuře totéž číslo. Staré neprůhledné označení se při otevření neparsuje ani
nepřepisuje. Převod do struktury vyžaduje výslovnou editaci.

`DesignationProfile` ukládá verzi, návrh edice, výjimky pro třídy a volbu
číslování nad maximem. Třída a ochrana patří kusu. Změna profilu, hlavního
obrázku nebo jeho polohy nepřepisuje označení. Převod písmen vyžaduje samostatný
náhled. Třídy vycházejí z druhů funkcí katalogu a čekají na schválení.

Náhled `DeviceNumbering` řadí kusy podle listu a sloupce hlavního výskytu,
dále podle Y, X a ID kusu. Hlavní odkaz se započítá jen při výslovném výběru
kusu. Bez adres v rámečku se sloupec vynechá.
`LocalDesignationSequence` přiřazuje čísla v každé struktuře podle písmen.
Před výpočtem uvolní jen označení vybraných kusů, aby šlo dvě jména vyměnit.
Při číslování nad maximem zahrne do výchozího maxima i uvolněná označení.
Samostatný příkaz `RenumberDevices` nese ID projektu, revizi a pro každý
vybraný kus původní úplný název a výsledný místní kód. Při načtení příkazu
jádro zopakuje výpočet a odmítne rozdílný výsledek i u kopií téže revize.
Editor připravuje náhled, validaci i kontrolu velikosti po částech. Ověřený
výsledek smí použít jen stejný příkaz nad totožným snímkem. Všechny změny
se zapíšou v jediné transakci. Čítače se neukládají.
Nástroj MCP `preview_device_numbering` stránkuje změny téhož výpočtu.

`RemoveWholeComponent` a `TransferFunction` platí jednotlivě pro konkrétní
revizi projektu. Jádro je rozloží na úpravy modelu a listů před kontrolou
celé transakce. Přenos zachová ID funkce a výskytů a vyžaduje úplné přiřazení
na volné svorky jiného kusu. Zdrojové svorky mohou dál patřit jiným funkcím.
Výřez je `PortBlockSpec` s podmnožinou svorek funkce. Při místní úpravě
se kontroluje i zapojení na ostatních listech s výskyty dotčených kusů.

`ProjectResolver.properties` čte vestavěné vlastnosti z kusu, přiřazeného
artiklu a jednotlivých výskytů. Hodnota nese typ, jednotku a zdroj. U rozměrů
se zdroj určuje pro každou osu zvlášť. I výjimka shodná s rozměrem artiklu
zůstává hodnotou kusu až do odstranění. `PropertySearch.previewSteps` umožňuje
editoru přerušit hledání při změně dotazu. Výchozí hledání sdílí s katalogem
`foldForSearch`. Náhrada převádí hranice shod zpět na celé grafémy původního
textu, takže ostatní znaky zůstanou beze změny. Náhled vydá příkazy
`UpdateComponent` pouze pro popis nebo umístění v téže verzi projektu.
Sdílený kus se mění jednou a chrání ho zámek kteréhokoli výskytu či montáže.

Plátno, SVG a PDF používají společné rozložení `SchematicLayout`. Rezervuje
tělesa značek, ramena rohů a jednotlivé úseky ručních i automatických vodičů.
Kolem nich umístí čísla vývodů, popisky a odkazy. Před umístěním textových
odkazů a obrazů kontaktů započítá také viditelné tahy volné kresby. Kotva
automatického obrazu `automaticImageAnchor` zachovává dědění viditelnosti.
Výslovně zapnutý obraz má vlastní nastavení `contactImage`. Obě hodnoty se
vzájemně vylučují. Při kolizi zkusí rozvržení volnou stranu nebo nejbližší
volnou výšku. Každý řádek popisu přístroje má společný text v jazyce
dokumentu, velikost písma, účaří a změřené hranice. Zalomení
počítá celé grafémy a zachovává původní zápis. Ruční
kotva posouvá celý blok podle jeho středu. Kontrola čitelnosti pracuje
se stejnými řádky. Rozložení se ukládá pro danou verzi celého
projektu, protože i změna komponenty nebo výskytu na jiném listu mění texty.

Sazba rozlišuje pevné konce řádků LF, CR, CRLF, U+2028 a U+2029.
Víceřádkový grafický popisek má jediné rozvržení a měřítko pro celé
textové pole. Při kreslení se nepoužívá párové vyrovnání, automatické
ligatury ani kontextové náhrady. Pokud písmo obsahuje glyf pro celý grafém
v NFC, použije se tento glyf. U ostatních složených znaků se znaménka
umístí podle kotev písma nebo obrysů glyfů. Osamocené znaménko se vykreslí
jako náhradní znak a kontrola označí příslušný objekt.

PDF v `ActualText` a jediná hledatelná vrstva SVG uchovávají původní
platný text včetně tabulátorů a řídicích znaků formátování. Tam, kde by
interpret změnil sazbu nebo po částech přečetl jiný text, se kreslí obrysy
a výběr textu zajišťuje průhledný originál.

Náhled schránky přidá posunuté objekty a jejich závislosti do pracovní
kopie cílového projektu. Odkazy, obrazy kontaktů i rozměry textů proto
vycházejí z polohy kurzoru, rámu a členění cílového listu. Plátno vykreslí
jen vkládané objekty. Kontrola místa používá stejné rozložení a příkazy
vložení stejný posun.

Editor i asistent používají `SchematicOccupancy`. Automatické vložení vyzkouší
polohu kurzoru a pak body mřížky po řádcích uvnitř pracovní části listu.
Započítá i objekty a spoje z předchozích kroků návrhu. Pro každou volnou
polohu spočítá `AutoConnect.wires` na dotčeném listu. Výsledek musí přesně
odpovídat původním spojům a vnitřním spojům vkládané skupiny včetně ID
a obou konců každého vodiče. Návrh i výslednou transakci ověří jádro
nad celým projektem. Když místo nelze najít, projekt zůstane beze změny.

Duplikace používá stejný výběr a přidělení nových ID jako kopírování a vložení.
Společně posune i grafiku, spojovací rohy a lomové body vnitřních vodičů.
Konce vodičů vedoucích mimo výběr se v kopii připojují jen ručně.
U přístrojů a uzlů se uloží seznam `manualPorts`, u značek `manualOnly`.
Systémovou schránku nečte ani nemění. Pro ruční duplikaci platí limit jádra
1000 příkazů na transakci, pro návrh asistenta 100 příkazů.

Při vyjmutí smí editor smazat výběr až po potvrzení zápisu do schránky.
Před smazáním znovu ověří dokument, revizi, list a výběr. Původní ID
může znovu použít stejná instance dokumentu s nezměněným obsahem schránky.
Při každém vyjmutí celých očíslovaných tras se do `wireNumbers.pendingMoves`
uloží přesun s ID projektu a otiskem fragmentu včetně jeho jednorázového ID.
Vložení spotřebuje jen odpovídající přesun i po opětovném otevření souboru.
Při kopii bez
hlavního výskytu označuje `auxiliaryOnly` pomocný výskyt bez nákupního
požadavku. Přiřazením artiklu příznak zanikne.
`DesignationAllocator` rezervuje volná označení celé dávky před přečíslováním
kolizí. Všechny kroky vícenásobné kopie projdou jako jedna transakce.

Při zachycení výběru ukládá schránka do `pairs` jen dvojice značek
pokračování, které mají oba členy ve výběru. Samostatný blok dostane nový
`linkId` pro celou síť. V režimu dvojic navíc dostane každá dvojice i každá
osamocená značka vlastní `pairGroup`. Tím zůstává párování při otočení
nezávislé na poloze. Značky bez této hodnoty se dál párují podle polohy.
Při změně odkazu se značka z původní dvojice uvolní. Protějšek přidaný
z vlastností osamocené značky převezme její skupinu. V jedné síti smí mít
skupina nejvýše dva členy napříč všemi listy.

`BlockWiring` uchová konce vnitřních spojů před prvním otočením či posunem
náhledu. Při zrcadlení přemapuje ramena uzlů. Náhled i příprava příkazů
porovnají skutečné zapojení s původním bez ohledu na pořadí konců odvozeného
vodiče. Tím se zachytí i změny na hranici geometrické tolerance. Zapojení
v cílovém listu ověří ještě `SchematicConnections.validateCopies`.

CLI umí tentýž příkazový protokol bez GUI. Příklad obálky:

```json
{
  "expectedRevision": 0,
  "label": "Přejmenování projektu",
  "commands": [{"type": "renameProject", "name": "Rozváděč dílny"}]
}
```

Příkaz `connect` uloží jeden vodič. Pole `via` lze vynechat.

```json
{
  "type": "connect", "sheetId": "s", "wireId": "w",
  "from": {"kind": "symbol", "deviceId": "q", "portId": "out"},
  "to": {"kind": "symbol", "deviceId": "k", "portId": "in"},
  "via": [{"x": 300, "y": 300}, {"x": 500, "y": 300}]
}
```

Koncový bod může mít také tvar `{"kind":"continuation","markerId":"m"}`
nebo `{"kind":"corner","cornerId":"c","portId":"a"}`. Příkaz `insertIntoWire`
vybírá jediný spoj pomocí `sheetId`, `from` a `to`. Nese nový výskyt
`device` a rezervovaná ID `firstWireId` a `secondWireId`. Případnou novou
komponentu přidejte ve stejné dávce před vložením. U odvozeného spoje se
ověří vznik obou náhradních automatických spojů bez zápisu ručních vodičů.

Nová ID patří do příkazu už při sestavení. Při přidání či změně rohu nese
`splitWireId` ID druhé části případného řezu. Příkaz `updateSheet` používá
mapu `splitWireIds` s položkou pro každé ID rohu na výsledném listu.
Náhled i opakované provedení stejné dávky tak vytvoří stejné objekty.

V příkazech `addDevice`, `addContinuationMarker` a `addConnectionCorner`
určuje kopii výhradně nepovinný řetězec `copyGroup`. Všichni členové jedné
kopie mají stejnou hodnotu, každá další kopie v dávce má vlastní. Bez tohoto
pole jde o běžné umístění s automatickým připojením. Kopii celého listu
označuje `copied: true` v příkazu `addSheet`. Výslovný vodič lze přidat
příkazem `connect` ve stejné dávce. Tyto příznaky se do projektu neukládají.

Asistent na aktivním listu rozliší konce podle označení a vývodu.
Akce `{"op":"connect","from":"-Q1:2","to":"-K1:1"}` přijímá stejné
volitelné pole `via`. Akce
`{"op":"insert_into_wire","kind":"fuse","from":"-Q1:2","to":"-K1:1"}`
vyhledá místo automaticky. Dvojice `x` a `y` určí přesnou polohu.

## Relace MCP s otevřeným dokumentem

Samostatné CLI s argumentem `mcp` bez cesty zprostředkuje stdio jedinému
dokumentu. V balíku pro Windows ho spustíte příkazem `.\open_ecad_cli.exe mcp`.
Editor na vyžádání vytvoří unixový socket s právy 0600 v adresáři s právy 0700, na Windows
místní pojmenovanou rouru s oprávněním pro SID daného uživatele. Obě strany
ověří uživatele protistrany. Adresu určí otisk jednorázového kódu. Proces
dostane kód v proměnné prostředí `OPEN_ECAD_PAIR_CODE`. Po prvním spojení
editor zavře přístup dalším klientům. Oprávnění vzniká potvrzením v editoru.
Odpojení ukončí relaci i případný návrh. Přechod ke čtení souboru vyžaduje
samostatné spuštění s cestou.

`McpSession` zpřístupňuje dotazy `ProjectReadTools` nad aktuálním stavem.
Pro `propose_actions` kontroluje dokument, relaci, stáří, revizi, výběr a ID.
Za minutu povolí 120 požadavků, v relaci nejvýše 256 návrhů. Návrh má limit
64 KiB, 20 akcí a 100 příkazů. Aktivní gesto nebo otevřený návrh vrátí
`editor_busy`. `ActionPlan` vytvoří příkazy jednou s rozmístěním editoru.
Editor předá snímek po částech do izolátu, kde se příkazy zkušebně provedou
a `ActionPreview` porovná objekty a závady před úpravou a po ní. Před zobrazením
editor znovu ověří relaci, revizi, stav ruční práce i umístění značek.
Schválení v editoru znovu ověří platnost a předá stejné příkazy s očekávanou revizí
do `EditorController.executeEdit`. Klient může pouze číst výsledek přes
`proposal_status`. Podrobný postup je v [návodu](../README.cs.md#návrhy-přes-mcp-v-desktopovém-editoru).

## Server MCP jen pro čtení

Po `dart pub get` v `packages/ecad_core` spusťte v témže adresáři
`dart bin/open_ecad.dart mcp /cesta/projekt.oecad`. Server
načte soubor jednou. Klient nemůže zadat jinou cestu, měnit projekt ani se
připojit k editoru. Nový proces načte aktuální soubor a dostane nové
`sessionId`. Texty z výkresu jsou data.

Přes stdio prochází jedna zpráva JSON-RPC 2.0 v UTF-8 na řádek.
[MCP 2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28/basic/versioning)
používá `server/discover` a metadata v každém požadavku. Klienti podle
[verze 2025-11-25](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle)
začínají `initialize` a `notifications/initialized`. Schémata poskytuje
`tools/list`. Výsledek `tools/call` je v `structuredContent` i v textu jako JSON.

Každý nástroj vrací `documentId`, `sessionId` a `revision`. Parametr
`baseRevision` se kontroluje stejně jako v `ProjectEngine`. Nesoulad vrátí
`stale_revision`. Chyba nástroje má `isError: true`, `code` a `message`.
`project_info` shrne uložené objekty. Stránkované nástroje vracejí `items`
od `offset` (výchozí 0), nejvýše `limit` položek (výchozí 20, maximum 50).
Pokud odpověď obsahuje `nextOffset`, použijte ho jako další `offset`.
`ProjectReadTools` vrátí pro neznámé ID chybu podle typu objektu, například
`missing_sheet` nebo `missing_device`. Kombinace platných ID bez shody vrátí
prázdnou stránku. Samotné `ProjectQueries` připouštějí i zaniklá ID výběru.

- `list_sheets` vrátí pořadí a rozměry listů. `get_sheet` pro `sheetId`
  vypíše přístroje, pokračovací značky, rohy a vodiče včetně automatických.
  `waypoints` jsou uložené body, `route` je trasa z `SheetRouting` v jednotkách listu.
- `list_ports` lze omezit na `sheetId`. Do `get_net` předejte `endpoint`
  z připojitelného vývodu, `wireNumber` nebo `designation`, například `-Q1:2`.
  Číslo vodiče lze omezit na list nebo řadu `series` (ID projektu, ID listu,
  předpona struktury nebo druh potenciálu). Výsledek `wireMatch` obsahuje
  ID úseku s popiskem a `wireIds` všech místních úseků. Při shodě obecného
  označení s číslem i adresou vrací `ambiguous_port` s kandidáty obou druhů
  (`wireCandidates` a `candidates`). Volitelný
  `sheetId` určuje list, ze kterého čtete odkaz. Přednost má místní vývod,
  včetně jeho ID. Pokud na tomto listu není, lze dohledat tištěný odkaz na
  protějším listu pokračování. Zkratka se tiskne jen při jednoznačném
  dohledání cíle. Bez listu se posuzují výskyty ze všech listů.
  Příkazy upravující zapojení hledají výhradně na upravovaném listu.
  Číslo patra lze vyhledat
  společně s `stripId` svorkovnice. Registr rozlišuje i tvary s ochranným
  apostrofem z CSV. Při více možnostech vrací `ambiguous_port` a seznam
  připojovacích bodů `candidates`. Členy sítě určuje `ConnectivityIndex`
  přes celý projekt.
  Výsledek se řadí podle úplného označení a ID bodu, rohy bez označení jsou poslední.
- `validate` vrací diagnostiku jádra včetně kódů i u strukturálně chybného
  dokumentu. Kontrola sazby pro tisk zůstává v editoru.
- `list_findings` stránkuje `ProjectFindings.items` po filtrování podle
  `sheetId`, `code` a `severity`. Objekt `key` zachovává pole `FindingKey`
  včetně uspořádaných konců vodiče a jejich elektrických uzlů. Chybějící
  hodnoty se vynechávají. Aktuální poloha a ID zobrazení jsou vedle klíče.
  Nejdřív se zobrazí závady projektu a potom listy v pořadí výkresu. V každé
  skupině rozhoduje kód, ID v klíči a nakonec aktuální ID. U duplicit zůstane
  nejmenší ID a každé další má vlastní položku se stejným klíčem.
  Překročení limitu dvojic překrývajících se komponent vrací `limit_exceeded`.
- `ProjectQueries` nad strukturálně platným projektem poskytuje vazby
  kusovníku (`list_articles`, `list_bom_items`, `list_components`), funkce
  a výskyty kusu (`list_functions`, `list_occurrences`, `list_cross_references`,
  `list_reference_rows`, `list_mounting` včetně označení, rozměrů před
  otočením a vstupu kabelu), plochy, nepřístupné zóny a lišty
  (`list_mounting_layouts`, `list_mounting_zones`, `list_din_rails`), otvory,
  přípojnice, kóty a bilanci (`list_drilling`, `list_busbars`,
  `list_mounting_dimensions`, `list_cabinet_items`)
  a zapojení (`list_terminals`,
  `list_wiring_ports`, `list_net_terminals`, `list_net_wires`, `list_continuations`).
  Hodnota `netId` platí pro daný stav projektu. Nezapojený fyzický vývod ji nemá.
  `ProjectResolver` vybírá hlavní výskyt podle výslovné volby, zapojovacího
  režimu na vyhodnocovaných listech a pořadí funkcí v definici. Výslovná hlavní
  role se uchová i u skrytého konceptu. `preferredOccurrence` pro odkaz
  vybírá z právě zahrnutých výskytů téže funkce. `otherOccurrences` zachovává celý
  seznam včetně konceptů. Přednostní výskyt, filtr prvních zobrazení a navigace
  používají stejné pořadí přípustných cílů. Druh kontaktu určuje fyzická funkce,
  u netypované funkce rozhoduje použitá značka. Fyzické pořadí svorek určuje
  `terminalIds` funkce i při změně pořadí nebo vynechání vývodů na značce.
  `referenceDisplay` rozděluje
  cíle mezi text a obraz podle ID výskytu. Omezení zpětných odkazů u kontaktu
  platí jen pro text. Obě podoby obrazu zahrnují i nepoužité kontakty bez cíle.
  Výsledek společně používají editor, PDF, SVG, příkaz `references` a dotaz
  `list_reference_rows`. Skrytý odkaz nevytváří plochu popisku ani aktivní
  oblast. Zámek chrání i odkazy, jejichž cíl se změnil na jiném listu.
  `list_functions` zachovává pořadí funkcí v definici a zvlášť počítá zapojovací
  a odkazová zobrazení na všech listech včetně konceptů. Filtr `represented: false`
  vybere funkce s oběma počty nulovými ještě před stránkováním.
- `ConnectivityIndex.netId` vrací nejnižší ID zapojeného vývodu, rohu
  nebo skupiny v síti bez závislosti na pořadí vodičů. `PotentialIndex`
  používá stejnou identitu sítě jako dotazy na vývody a vodiče.
  Zdrojem je pouze připojená značka potenciálu nebo země na analyzovaném
  listu. Šipku lze použít k pokračování téže sítě přes ID skupiny.
  Shoda názvu nebo rozsahu spojení nevytváří.
- `SymbolDefinition.potentialPairs` omezuje přenos jména na dvojice pólů
  určené katalogem pro ochrany a hlavní kontakty. Výpočet postupuje
  z přímých zdrojů po vrstvách. Zem, PE a PEN dál neposílá. Při odlišných
  jménech ve stejné nejmenší vzdálenosti uvede dva zdroje
  a hlásí `potential_conflict` u místní značky nebo u vodiče mezi póly.
  V diagnostice i `list_findings` má každý z obou zdrojů vlastní
  `markerId`, `sheetId`, `linkId`, `netId`, jméno a rozsah v polích
  `potential.source` a `potential.conflict`. Výpočet nemění vodivost,
  průřezy ani soubor projektu.
- Dotaz na potenciál projde jen sítě dosažitelné po vodičích, společných
  vývodech, vazbách pokračování a výslovných průchodech. Před opětovným
  použitím výsledku ověří účast všech výskytů a názvy a rozsahy zdrojů.
  Změna průřezu při stejných koncích zachová celý výpočet. Průběžná
  kontrola může předat řízení po každém listu a každé skupině sítí.
- `list_continuations` uvádí u každé zdrojové značky `source`.
  `get_sheet`, `list_net_wires` a `list_physical_connections` u vodičů
  a `list_ports` a `get_net` u portů vracejí volitelný objekt `potential`.
  Obsahuje `source` včetně původního `netId`, počet průchodů `distance`
  a buď jméno `name`, nebo druhý zdroj `conflict`.
- `PhysicalConnections` sleduje na jednom listu skutečné vodiče přes
  dvě různá obsazená ramena téhož rohu. Na vývodu, pokračovací značce
  nebo při větvení trasa končí. Průchozí svorka může mít oba vývody
  v téže síti a přitom na každém z nich končí jiný vodič.
  `list_physical_connections` vrací jednu položku na vodič, ve směru
  podle ID konců. Při souběžných cestách je rozlišuje `firstWireId`.
  U uzavřeného okruhu je prvním vodičem ten s nejnižším ID.
  `list_connection_targets` sleduje odbočky na každé straně vybraného
  vodiče až k prvním vývodům a značkám. Strany `from` a `to` odpovídají
  zápisu vybraného vodiče. Oba dotazy zahrnují jen analyzované listy.
- `Wire` ukládá jen místní `crossSectionMm2`, `colorCode` a `wireClass`.
  `WirePropertyIndex` vyhodnocuje každé pole zvlášť nad snímkem projektu.
  Na analyzovaných listech spojuje trasy z `PhysicalConnections`, když na
  pokračování končí právě dva úseky na různých šipkách. V režimu `pairs`
  to posuzuje pro každou dvojici z `ContinuationIndex.forAnalysis` zvlášť.
  Přesun značky může dvojice změnit. Místní údaj má přednost. Při shodě
  zdrojů zastupuje hodnotu úsek s nejnižším ID. Při rozporu bez místní
  hodnoty zůstane výsledek neurčený. `propertySources` v dotazech uvádí
  původ každého pole (`local`, `connected`, `conflict`), ID listu, ID úseku,
  hodnotu a případný druhý zdroj s rozdílnou hodnotou.
- `WireNumbering` a `WiringReports.connections` používají společné pořadí.
  Trasy z `PhysicalConnections` spojí přes listy, pokud v režimu `pairs`
  mají právě dvě značky společné `linkId` a vyplněné `pairGroup`, leží na
  různých analyzovaných listech a na každé z nich končí právě jeden vodič.
  U řetězu zůstává pozice prvního místního úseku v pořadí číslování.
  Pořadí určuje úplné označení listu v přirozeném pořadí, při shodě ID listu,
  pak sloupec rámu (pokud existuje), Y, X a `firstWireId`.
  Bere se dřívější z obou konců, u okruhu ze všech ramen. Před prvním
  automatickým číslem se rezervují všechna pevná čísla i čísla do zásoby.
  Změna projektu zneplatní celý náhled, protože po řezu může ID úseku
  zůstat u jiných konců. Příkaz `RenumberWires` použije ověřený výsledek
  pouze pro stejný příkaz a snímek. Po deserializaci návrh znovu spočítá.
  V `wireNumbers` ukládá společnou řadu, rezervace,
  viditelnost a vazby vodičů se stálým číselným ID. Každá vazba rozlišuje
  pevné číslo od přiděleného a zná oba konce, úsek kotvy a místní posuny
  popisků. Automatické spoje se nadále odvozují z polohy vývodů.
  Pro řadu podle druhu potenciálu se vyhodnocují i fyzické trasy na
  listech vyřazených z analýzy. Nová čísla se na nich nevydávají.
- Při úpravě projektu `followWireNumbers` sleduje úseky a elektrické konce.
  Při řezu rozhoduje poloha kotvy na původní trase. Nejasný řez, změnu
  vývodu, sloučení vazeb a zánik čísla potvrzuje uživatel nad návrhem
  `WireNumberReview`. U všech původních čísel vidí cílové trasy a proveditelné
  volby. Nezvolená čísla se rezervují, pokud je výslovně neuvolní.
  Nové vodiče dostávají volná čísla. Shoda obou konců nestačí k převzetí
  čísla jiné souběžné trasy.
  Vazby vyřazené z analýzy zůstávají v knize do další změny samotné trasy.
  Při úpravě vlastností bez změny geometrie zůstává stejná kniha i index
  popisků. Geometrie se načte z aktuálního listu.
- Rezervace sdíleného čísla v `pendingReservations` přejde mezi trvalé
  rezervace po uvolnění poslední vazby. Vyjmutí ukládá vazby v `pendingMove`
  do dokončení přesunu nebo uvolnění příkazem `EndWireMove`. Schránka
  nese pouze příznak číslované předlohy a vlastní kresbu bez čísel.
- Automatická poloha čísla se hledá v ploše výkresu mimo popisové pole i překážky.
  Ruční posun se měří od středu nejdelšího úseku místní trasy. Hodnota
  `null` v příkazu `moveWireNumber` obnoví automatické umístění.
  Kontrola čitelnosti i export vynechávají netisknutelnou grafiku.
  Číslo mimo výkres nebo v kolizi se v tisku vynechá celé. Upozornění
  uvádí list, ID vodiče, číslo a důvod.
- Čtecí dotazy na úseky a náhled uvádějí u číslovaného vodiče `conductorId`,
  `storedNumber` a `storedFixed`. Položky `fields` skládají číslo z čítače
  a volitelně listu, skupiny a sloupce. Řada po listech vyžaduje `sheet`.
  Řada podle struktury nebo druhu potenciálu vyžaduje `group`. Skupinu
  tvoří předpona struktury (`S0` pro prázdnou) nebo druh potenciálu
  (`P` napájení, `PE` ochranný, `U` neurčený, `X` rozpor).
  `ranges` rezervuje uzavřené intervaly čítače. Tištěný tvar obsadí číslo
  v celém projektu. Jen na stejné síti lze výslovně sdílet shodné pevné číslo.
  `preview_wire_numbering` filtruje podle kteréhokoli listu z `sheetIds`
  a stránkuje až hotovou řadu. Poloha, rámová adresa a `firstWireId` se
  vztahují k témuž listu `sheetId`. Konce mají vlastní `fromSheetId` a `toSheetId`.
  Začátek i krok jsou v rozmezí 1 až 1 000 000, minimální počet číslic 1 až 12.
  Předpona má nejvýše 32 znaků, pevné a rezervované hodnoty 1 až 64 znaků
  z latinky, číslic 0–9, mezer a oddělovačů `. + - _ / = : ( ) [ ] # @ %`.
  Uložení sjednotí text na NFC, ořízne okraje a sloučí mezery. Při porovnání
  se ignoruje velikost písmen i úvodní nuly v každé skupině číslic. Písmena
  se shodným obrysem v tiskovém písmu sdílejí klíč s registrem adres.
  Lze zadat nejvýše 1 000 pevných čísel a 1 000 rezervací včetně rozsahů.
- `buildWiringTable` vytváří řádky pro osm druhů výkazů. Stejné řádky
  používá `buildReport` u listu, příkaz `report` a stránkovaný dotaz
  `list_report_rows`. Obě čtecí rozhraní fungují i bez listu. Ukládá se
  jen nastavení výkazu. Řádek nese klíč zdroje, ID komponent a buňky
  podle pořadí sloupců. Klíč vodiče vychází z nejmenšího ID jeho úseků,
  u štítku se připojí ID skutečného konce. Přesun listu do jiného oddílu
  může změnit pořadí řádků a začátek číslování, klíče zůstanou stejné.
  Volba `--csv` v CLI zachovává jazyk dokumentace.
  Nadlimitní řádek MCP pokračuje se stejným `offset` a hodnotou
  `nextPartOffset` předanou jako `partOffset`. ID se připojí za sebe,
  každá buňka se složí ze svých textových částí.
- `BomTableSpec.template` určuje pořadí a úpravu sloupců podle `ReportField`.
  `prepareReport` nejprve získá společné řádky výkazu pro daný snímek,
  filtruje je a seřadí podle skupiny a vybraného pole. Ze zdrojových
  množství a částek vypočítá součty pro viditelné sloupce. Jeden
  `ReportData` sdílí plátno, tisk, CSV a čtení přes `sheetId`.
  `ReportPrint` rozděluje řádky do pracovního prostoru rámu a opakuje
  záhlaví. Fyzické stránky a řádky se neukládají. Akce
  `set_report_template` připraví jediný příkaz `UpdateSheet`.
- `ProjectResolver.addresses` sdílí mezi kresbou, hledáním a výkazy
  jeden registr pro snímek projektu. Připojovací místo má ID vývodu a strany.
  Katalog a značky určují strany před přiřazením výskytů a vodičů. Blok
  může určit pouze pin konektoru nebo patro svorky. Takové připojení má
  v adrese „strana neurčena“ a patří k celému vývodu. Každá jeho strana
  bez přímého zapojení má stav „Neurčeno“.
  U dvojice konektorů doplňuje adresu strany její pořadí v katalogu.
  Před přidělením adres i zpětným hledáním převede `printedText` text
  do NFC, nahradí řady mezer jednou mezerou a vynechá neviditelné znaky.
  Při porovnání `printedTextKey` nerozlišuje velikost písmen. Stejnou
  adresu zdroje tisknou Potenciály i odkazy a vracejí ji dotazy na síť.
  Plátno připraví registr a rozložení značek po dávkách. Rozpracovaný
  registr sdílejí čtenáři téhož snímku.
  Přístroje, svorkovnice, materiál, potenciály a připojovací body sdílejí
  registr včetně tvarů pro CSV. Nejprve přidělí jména přístrojů a pásů,
  od nich odvodí označení pater a nakonec přidělí adresy a jména potenciálů.
  V každé skupině nejdřív obsadí přirozené tvary. Shody rozhodne podle
  druhu a stálého ID, doplní volnou příponu a ohlásí upozornění.
  Má-li kabel stejné označení jako přístroj, příponu dostane kabel.
  V projektu zůstávají obě původní označení.
  Vyhledání upřednostní přesnou adresu i u neumístěného kusu. Úvodní nuly
  lze vynechat v čísle přístroje nebo svorkovnice. U čísla svorky, pinu
  a názvu pokračování jsou významné. Pokud adresa nemá vlastníka, dotaz
  na síť zkusí i relativní označení a ID portu na analyzovaných listech.
  Jednostranný pin sdílí adresu svého kontaktu. Text protějšího konce
  zahrnuje rozsah pokračování. Seznam listů řadí úplné označení listu a ID,
  cíle se řadí podle pořadí vodičů a ID konce.
  Můstky a protikusy propojují potenciály, přímá zapojení zůstávají
  u příslušných kontaktů. Klíč
  potenciálu vychází z nejmenšího ID propojených sítí.
  Průřez, barva a třída se přebírají jen mezi úseky téhož vodiče.
  U každé vlastnosti se zvlášť eviduje shoda, úplnost a zdroje rozporu.
  Známá místní hodnota má přednost. Odlišný údaj odjinud se vypíše
  za ní, rozporné úseky jednoho vodiče mají stav „Rozpor“.
- U velkých projektů vykreslí `EditorDocument` rám ihned. Pořadí a počet
  fyzických stran se doplní až po stránkování. Na desktopu počítá řádky
  pracovní izolát. Na webu probíhá kontrola projektu i sestavení řádků
  po dávkách i uvnitř jedné rozsáhlé sítě a při řazení kontaktů.
  Montážní materiál vychází přímo z řádků materiálu, konců kabelů a rozpadu
  osazených dílů. Při změně snímku se výpočet
  bez dalších odběratelů zruší. Nový výkaz může začít hned.
  Při přepnutí pohledu nebo exportu CSV se rozpracovaná tabulka pro
  stejný snímek a list dopočítá pouze jednou. Kódování CSV běží na
  desktopu v izolátu a na webu po dávkách.
- `list_articles` aplikuje filtry `query`, `manufacturer`, `partNumber`, `unit`,
  `incomplete`, `duplicate` a `assigned` před stránkováním. Výstup obsahuje
  počet příloh bez názvů a obsahu, případnou velikost balení v kusech nebo mm
  (`packBaseUnits`) a odhad počtu balení k nákupu (`packsToPurchase`).
- `list_article_parts` přijímá `articleId` a vrací stránkovaný rozpis pro jeden
  kus. Každá položka má ID dílu, počet a úlohu `requiredAccessory` nebo
  `assemblyMember`. Zahrnuje i díly vnořených sestav.
- `list_bom_parts` vrací počty dílů za projekt v desetinném řetězci
  `knownPieces`. Příznak `incomplete` označuje další neurčené množství.
  `list_bom_items` rozlišuje celkovou potřebu a nákup
  (`purchaseKnownBaseUnits`, `purchaseUnknownQuantities`). Při známém nákupu
  vrací `orderBaseUnits` a `surplusBaseUnits` v kusech nebo milimetrech
  a případně `packsToPurchase`. Čtecí nástroje nevracejí ceny ani měny.
- `describe_actions` popisuje akce asistenta včetně `connect` a
  `insert_into_wire`.
- `preview_actions` vyžaduje `baseRevision` a `actions`. Volitelné `sheetId`
  a `selectedDeviceIds` určují list a výběr. Výchozí je první list bez výběru.
  `AssistantActions.decodeBatch` a `ActionPlan` sdílejí s editorem kontrolu
  1–20 akcí a převod na nejvýše 100 příkazů. `ActionPlacement` používá těla
  značek, trasy a automatické spoje. Při přípravě návrhu ke schválení používá
  editor vlastní umístění se sazbou textů ve Flutteru.

`ActionPreview` spustí jednu transakci v oddělené instanci `ProjectEngine`.
Samostatné `validate` revizi nemění. `undo` a `redo` vrátí `history_unavailable`.
Při odmítnutí má výsledek `valid: false`. Při úspěchu nese `valid: true`,
původní `revision`, výslednou `newRevision`, dočasná `createdIds` a rozdíl
objektů `affected` včetně změn vodičů. Pokud změna žádá potvrzení čísel,
`requiresConfirmation` má hodnotu `true` a `wireNumberReview` uvádí původní
vazby, cíle a volby. Rozhodnutí přijímá editor proti původnímu snímku.
`ProjectFindings.changesSince` dodá
`introduced`, `resolved` a počet `persisting`. Opakování může vytvořit jiná ID,
proto se výsledek nestránkuje. Limit 256 KiB se počítá pro `structuredContent`
v UTF-8. Celá odpověď JSON-RPC zahrnuje i kopii v `content[0].text` a má limit
1 MiB. Překročení limitu vrátí chybu `limit_exceeded`. Snímek serveru se nemění
a MCP nemůže návrh schválit.

Projekt smí mít 128 MiB, požadavek 64 KiB a odpověď 1 MiB. U nástroje
`preview_device_numbering` se do limitu požadavku nezapočítávají položky
`componentIds`. Celá zpráva včetně výběru smí mít nejvýše 3 MiB. Pro každou
stránku použijte stejný výběr, protože vynechané kusy rezervují svá čísla.
Stránka se může zkrátit po 256 KiB položek. Fronta pojme osm požadavků včetně zpracovávaného.
Nástroje běží postupně, nejvýše 100 volání za sekundu. Načtení projektu a
zpracování každého požadavku mají samostatný limit 10 sekund. Po překročení
limitu server ukončí pracovní izolát i spojení.

## Vykreslování a e-ink

Plátno používá vektorový `CustomPainter`. Prostorový index vybírá viditelné
přístroje a vodiče. Výběr pracuje v souřadnicích dokumentu. Při tažení
`MovePreview` porovnává konce ručních i automatických spojů na dotčeném
listu. Při sestavení plátna se do prostorového indexu uloží prohledané
oblasti ručních tras a osy možných automatických spojů. Náhled vybírá
vodiče podle původních i nových poloh objektů a návazných změn tras.
Zahrne i spoj dvou stojících vývodů, který může přesun překážky odkrýt.
Před hledáním obchvatu rozšíří výběr na celé možné okolí hledání.
Hotové obchvaty se při rozšíření použijí znovu. Mimo vybranou oblast
zůstávají v platnosti původní trasy a obsazení vývodů.

Při tažení se posun i počet čtvrtotáček počítají z původního listu.
Přístroje, značky a uzly se otáčejí kolem svých počátků, grafika kolem
středu svého obrysu stejně jako při úpravě úchytem. Náhled přepočte
směry vývodů, osy přichycení a ramena uzlů. Do kontroly řezu vodiče
vstupuje i natočení přístroje. Přesun a otočení se uloží jedním krokem
při puštění, u řezu až po potvrzení. Zarovnání a rovnoměrné rozmístění
počátků využívá tutéž úpravu tras a kontrolu výsledné dávky.

Při otočení na místě zůstávají ruční body ve svých souřadnicích. Otočení
ani posun kotev nesmí zablokovat dosud průchozí trasu. Pokud se vývod
odvrátí od automatického ramene T, spoj se stejnými konci dostane vlastní
trasu. Při pohybu pokračovací značky náhled znovu určí cíle dotčených
odkazů podle nového pořadí a směru značek. Vodorovná značka uchová úhly
svislých popisů v polích `verticalNameAngle` a `verticalReferenceAngle`.

Ruční úprava vychází z úseku vykreslené trasy. Kolineární kotvy na stejné
přímce mohou ohraničovat kratší úsek. `WireSegmentDrag` odvodí z původního
listu a kolmého posunu dvojici bodů, zachová výjezdy i vzdálené lomy.
Při složení odskoku zruší překryv ramen. `WireEdit.straighten` odstraňuje
body na přímce a zkracuje volné úseky při zachování zvolené objížďky.
Obě úpravy se uloží přes `UpdateWire` po kontrole celé trasy.
`Connect.fromAutomatic` odvodí ID z automatického spoje a při kolizi
připojí pořadové číslo. `Connect` převádějící stejnou dvojici bez mezibodů
rezervuje původní přímku před dříve uloženými vodiči.

Počty zanikajících a nových spojů, upozornění na neověřenou trasu i chybu
přesunu zobrazuje plátno v jazyce rozhraní. Vykřičník je součástí výběru
vodiče i při prázdné trase. Nejednoznačný zásah ponechá vodiče bez výběru.

Ramena spojovacího rohu, odbočky T a vodivého křížení mají stálá jména
i po otočení. Tvoří jeden uzel sítě. Při vkládání odbočky na průběžný
vodič se orientace řídí jeho osou a protilehlým volným vývodem.
Na křížení si uživatel vybere, který vodič rozdělit. Vodivé křížení
vyžaduje jediný příkaz `InsertJunction` se dvěma ověřenými kolmými trasami.
Náhled předem určí ID uzlu i rozdělených vodičů. Kontrola celé dávky znovu
porovná polohu, ramena i připojené trasy a ověří sousední sítě.
Pokud by volné rameno odbočky dosáhlo do jiné zapojené sítě, editor zkusí
opačnou orientaci. Řez přes ruční kotvu a připojení cizí sítě odmítne
s kódem `invalid_junction`.

Při přesunu konce přímé přípojky sleduje T průběžný vodič až k první
kotvě, ohybu nebo konci. Při překročení této meze zůstane uzel na místě
a přípojka dostane ohyb. Automatický spoj se přitom uloží jako ruční.

Prosté křížení ponechá obě sítě oddělené. List může určit, který vodič
dostane mezeru, oblouček nebo hranatý přeskok. Výchozí zobrazení zachová
obě čáry celé. Plátno, SVG i PDF používají stejné úseky a sloučí blízké
mezery. Styl tečky T nemění průběh ramen. Vodivé křížení má tečku vždy.
Při tahu se křížení nezměněných tras převezmou z indexu listu. Překreslí
se i přeskoky, které nově odhalil nebo zakryl konec třetí trasy či uzel.

Běžný roh může při vložení nebo přesunu přerušit ruční vodič jen samostatně.
Při společném přesunu s jiným objektem včetně grafiky se vodiče neřežou.
Náhled i konečný přesun posuzují každý cíl zvlášť. Na původním místě
zůstává při kontrole jen zkoumaný roh, aby sám neodklonil vodiče od cíle.
Ostatní objekty včetně rohů s připojenými vodiči už mají cílové polohy.
Puštění na křížení se odmítne i při přesunu skupiny.

Kontrola křížení a kreslení sdílejí rozpočet 1 200 kroků A* na snímek.
Čerpají ho jen vodiče dotčené přesunem, novým spojením nebo návaznou
změnou trasy.
Vzdálený nedotčený vodič z něj nikdy nečerpá. Nový ruční spoj se ověřuje
přímo proti rezervovaným úsekům. Pokud nahrazuje automatický spoj, jeho
uvolněná stopa může změnit i dřívější obchvat. V takovém případě se použije
stejný index závislostí jako při přesunu. Výchozí trasy se proto
připraví jednou mimo rozpočet náhledu i při volání jádra bez plátna.
Náhled dává přednost cílům mezi konci více vodičů. Při shodě rozhodne ID
rohu. Mezi dvěma kontrolami se mění jen poloha předchozího a právě
zkoumaného rohu. Trasy mimo dosah těchto změn lze převzít. Při méně
než dvou cizích vodičích se kontrola přeskočí.
Po vyčerpání rozpočtu náhled označí neověřenou trasu. Z jejího průběhu
nelze odvodit řez ani křížení.

Puštění provede jedinou transakci s kontrolou sítí v celém projektu.
U dávky příkazů se křížení vyhodnotí až po poslední změně. Jádro odmítne
kombinaci řezu a přesunu dalšího rohu. Před povolením rozdělení sítě
znovu prověří obě polohy vývodů a nerozříznutý vodič mezi překážkami
v konečném stavu transakce.

Omezena je velikost cache rozvržených textů.
Při velmi malém zoomu se vypustí nečitelné popisky a drobné tečky, geometrie
přístrojů a vodičů zůstává. Syntetický benchmark zahrnuje i tento režim.
Přerušovaná čára grafiky se rozloží na čárky jednou a s omezeným počtem kroků.
Vzor s periodou pod jeden pixel obrazovky, nebo příliš dlouhý pro tento limit,
se kreslí plnou čarou s průhledností podle podílu čárek. Uložený vzor i exporty
zůstávají přesné.

Barvy jsou centralizované v `EcadColors` a `CanvasPalette`. Dva kontrastní motivy
mají čisté černé/bílé plochy i ikony; výběr je čitelný obrysem a inverzí. E-ink
nemá zvláštní renderer. Vypnuté jsou animace změny motivu, splash efekty a plynulá
animace textového kurzoru. Standardní dialogy a některé Material ovládací prvky
si zachovávají krátké přechody; režim nebyl fyzicky měřen na e-ink panelu.

## Soubory a platformy

`ProjectPersistence` odděluje JSON dokument od platformních dialogů a prohlížečového
stahování. `.oecad` a `.ecad.json` jsou dvě přípony stejného formátu. Vstup se
kontroluje při dekódování i podle integrity grafu. GUI i CLI omezují soubor na
128 MiB. Každá potvrzená změna okamžitě požádá o uložení, včetně undo/redo.
Řadič projektu řadí zápisy; změny vzniklé během ukládání následně dopíše.
Nejprve vzniká místní checkpoint, u projektu se souborem následuje atomický zápis
téhož snímku přes stávající verzovaný handle a checkpoint nového tokenu. Konflikt
s cizí změnou se nepřepisuje. Uživatel může zápis zopakovat nebo pokračovat místně;
odpojení souboru nastane až po úspěšném zápisu nové místní kopie. Při chybě místní
zálohy se dostupný zdrojový soubor dále ukládá a rozhraní zobrazí upozornění.
`FileProjectStorage` ukládá jednotlivé projekty přes dočasný soubor a rename
v datovém adresáři aplikace. Porovnání obsahového tokenu a zápis chrání zámek
mezi procesy. Web používá úložiště prohlížeče s Web Locks a při čtení znovu
načítá skutečné klíče záznamů. Zastaralý index nezakryje projekty z jiné karty.
Místní projekty se automaticky nepromazávají, ani při zavření; zavřené projekty
lze odstranit v jejich seznamu. Synchronizovaný soubor používá stejnou místní
kopii při opakovaném otevření. Web znovu používá import se stejným názvem a obsahem.
Nedotčená prázdná pracovní plocha žádný záznam nevytváří.
Zavření projektu i okna čeká na dokončení zápisů bez přepisování čistých kopií.
Pouze při chybě nabídne vytvoření kopie nebo výslovné zavření bez dalšího ukládání;
úspěšně uložené místní kopie zachová i v tomto případě.
Poslední aktivní projekt se pamatuje zvlášť od pořadí uložených kopií.
Obnova synchronizovaného projektu načte aktuální soubor. Nedopsané místní změny
zachová a ověří původní token; shoda celého obsahu zachytí i pád mezi zápisem
souboru a jeho checkpointem. Dočasní kandidáti začínají ukládat až po přijetí
do pracovního prostoru. Export kopie nemění cíl projektu a odmítá cesty
souborů jiných otevřených projektů i vlastního zdroje, ověřené znovu těsně před
zápisem. Pokud je zdroj obnovovaného projektu již otevřený, místní čekající změny
zůstanou zachované a rozhraní vysvětlí, proč je nelze právě obnovit.
Seznam místních projektů čte jen malé hlavičky. Velké dokumenty se kódují,
kontrolují a obnovují na desktopu přes `compute`; připravený JSON, bajty a hash
se během jednoho ukládání používají opakovaně. Limit 128 MiB platí pro samotný
projekt bez obálky místní kopie. Při úvodním načítání se zobrazí stav otevření.
Na desktopu probíhá převod PDF v odděleném procesu a JSON kódování/dekódování přes
`compute`. Převodník se hledá ve složce `scripts` vedle aplikace, při vývojovém
spuštění také přímo v pracovní složce, nikdy v jejích nadřazených složkách.
Proměnné `ECAD_PDF_IMPORTER` a `ECAD_PDF_PYTHON` mají přednost. Python běží
v režimu UTF-8, aby chybová zpráva převodníku zůstala čitelná. Ve webovém
sestavení `compute` zůstává na hlavním vlákně. Po otevření projektu web
v době nečinnosti připraví JSON jednotlivých záznamů pro první uložení.
Kódování vrací řízení i uvnitř seznamů bodů, vnořených polí a dlouhých
řetězců. Mezipaměť uchovává záznamy po částech, aby se v jednom kroku
nemusel spojit celý list. Při změně snímku nebo zavření dokumentu web
rozpracovanou přípravu zahodí.
Aplikace i převodník zapisují v6,
čtečka přijímá v4, v5 a v6. Chybějící struktura je prázdná a původní označení zůstává neprůhledným
textem. Starší formáty se odmítají bez automatické migrace.
Přímé spuštění binárky s `--project /cesta/projekt.oecad` má přednost před obnovou.
Otevření stejné kanonické cesty aktivuje existující dokument a zachová jeho změny.


Explicitní uložení pracuje se snímkem a identitou otevřeného dokumentu. Pozdní
dokončení ukládání nesmí označit mezitím otevřený projekt za uložený. Web vrací
soubor ke stažení; desktop používá nativní souborový dialog. PDF/SVG exportují
výkres podle téhož katalogu vývodů, ale vlastní kreslicí backend je zatím nutné
udržovat v souladu s plátnem. Čára nulové tloušťky je v PDF nejtenčí zobrazitelná
čára a PDF export ji tak zachová. Samostatné SVG ji zapisuje jako jednopixelovou
čáru s `vector-effect="non-scaling-stroke"`; čárky takové přerušované čáry pak
odpovídají pixelům zobrazení a s výkresem souhlasí v měřítku 1 : 1.

Flutter hostitelé jsou připravené pro Linux, Windows, macOS a web. Pluginy řeší
dialogy a preference. Mobilní hostitelé ani ovládání pro telefon zatím nejsou
součástí projektu. macOS má oprávnění pro uživatelem vybrané soubory a odchozí síť.

## Balíčky artiklů a maker

Desktopová služba `EdzImporter` v samostatné knihovně
`package:ecad_core/edz_import.dart` spouští `oecad-import edz <soubor>` bez
shellu. Binárku hledá vedle aplikace a při vývoji také v `native/import/target`
podle umístění balíčku jádra. Chybějící převodník vrátí kód `unavailable`.
Pád i překročení času zůstanou omezené na jeden import. Převodník má 30 sekund,
služba jej po 35 sekundách ukončí. Archiv zpracovává v paměti, zakazuje DTD
a omezuje vstup na 64 MiB, rozbalená data na 128 MiB a výstup na 32 MiB.

Standardní výstup obsahuje jediný objekt JSON s `version: 1`. Při chybě má
pole `code` a proces skončí s nenulovým kódem. Úspěšný výsledek má pole
`parts`, `pictures`, `macros` a `missingAssets`. Odkazy v artiklech jsou klíče
uvnitř archivu. Každý obrázek se přenese jednou v Base64. Před vykreslením
bude nutné ověřit jeho formát a rozměry. Souřadnice jsou v mm, osa y směřuje
dolů. U artiklu je počátek vlevo nahoře v čelním pohledu, u makra v referenčním
bodě varianty. Eliptický oblouk vyjadřuje `center + axisX·cos(t) + axisY·sin(t)`
od `start` po `start + sweep` v radiánech. Vývod `connection` může mít pole
`labelSide` se stranou popisku po transformaci (`left`, `right`, `above` nebo
`below`). Počet nerozpoznaných prvků udává `unresolved`. Služba dekóduje
odpověď do typovaných objektů v jiném izolátu.

Po dokončení modelu přístrojů a artiklů vytvoří samostatný adaptér z těchto
objektů návrh změn katalogu. Podle výrobce, čísla artiklu a varianty vyhledá
kolize, zachová jazykové verze popisů a přiřadí vývody podle označení.
Chybějící souřadnice, neúplná makra a chybějící přílohy označí v náhledu.
Po kontrole se výběr zapíše jednou vratnou změnou. Samotné čtení balíčku
projekt ani katalog nemění.

Pozdější import projektů `.epj` dostane vlastní příkaz převodníku a schéma
pro listy, umístění přístrojů a spoje. Použije stejnou procesní izolaci
a převod artiklů. Ještě před vytvořením projektu bude nutné ověřit odkazy
mezi listy, identitu přístrojů a integritu zapojení.

## Proč zatím Dart

Oddělené čisté jádro dovoluje měření a testování bez Flutteru. Zjištěná úzká místa
byla především v opakovaném rozvržení textů a hustém překreslování. Přepis datového
jádra do Go by tato místa sám neřešil. Nejprve dává smysl přesun náročných importů
nebo analýz mimo UI isolate a optimalizace konkrétních algoritmů.

Samostatný převodník umožňuje využít existující čtečky v Rustu. Formát příkazů
a projektových dokumentů zůstává nezávislý na implementaci převodníku.

## Další ověření

Platformní souborové dialogy a přenosné sestavení je potřeba ověřovat na každé
cílové platformě. Import QET a pokročilé konstrukční kontroly nejsou součástí
současného modelu.

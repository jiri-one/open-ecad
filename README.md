# Open ECAD · prototyp 0.1

Otevřený editor elektrotechnických schémat ve Flutteru. Ruční kreslení i asistent
používají stejné datové jádro a vratné příkazy. Projekt je připravený pro Windows,
Linux, macOS a web; první lokální ověření proběhlo na Linuxu a ve webovém náhledu.

**[Stáhnout nejnovější testovací verzi pro Windows (ZIP)](https://github.com/jiri-one/open-ecad/releases/latest/download/open-ecad-windows-x64-portable.zip)**

[Informace o nejnovější verzi](https://github.com/jiri-one/open-ecad/releases/latest)
· [Kontrolní součet SHA-256](https://github.com/jiri-one/open-ecad/releases/latest/download/open-ecad-windows-x64-portable.zip.sha256)

Tyto adresy se nemění a vždy vedou na poslední úspěšně otestované sestavení.
ZIP rozbalte celý do nové složky a spusťte `open_ecad.exe`.

## Spuštění

Aktuální sestavení používá **Flutter 3.50.3 / Dart 3.14.3**. Stejnou verzi Flutteru
používá CI. Skripty upřednostňují již nainstalované SDK z `PATH`.

```bash
./scripts/run.sh
```

Skript najde Flutter v `PATH` nebo obvyklém umístění SDK. Vlastní cestu lze zadat
proměnnou `ECAD_FLUTTER_BIN`. Na Windows v PowerShellu:

```powershell
.\scripts\run.ps1
```

Pro sestavení Windows verze je potřeba Flutter SDK a Visual Studio s workloadem
**Desktop development with C++**. Hotový portable ZIP z GitHub Actions se jen
rozbalí a spustí přes `open_ecad.exe`; Flutter ani Visual Studio příjemce
nepotřebuje. Postup sestavení a obsah balíčku popisuje
[Windows portable build](docs/windows-native-build.md).

Testovací vydání vzniká automaticky po každém úspěšně ověřeném pushi do `main`;
každé má vlastní číslo sestavení. Stálé odkazy v úvodu vedou na nejnovější
vydání; [historie sestavení](https://github.com/jiri-one/open-ecad/releases)
uchovává i starší balíčky. Průběžné balíčky v Actions jsou dostupné jen sedm dní.

### Linux: instalace do nabídky aplikací

Pro místní vývojovou verzi na Arch Linuxu / Manjaru, včetně Niri:

```bash
./scripts/linux_desktop.py --install
```

Instalátor sestaví release a přidá **Open ECAD** do nabídky aplikací aktuálního
uživatele. Nainstaluje příkaz `~/.local/bin/open-ecad`, ikonu a podporu souborů
`.oecad`. Nepotřebuje root. `~/.local/bin` musí být v `PATH` pro spuštění příkazem;
položka v nabídce používá absolutní cestu.

Při každém spuštění se kontroluje obsah místních zdrojů, včetně necommitnutých
změn, a verze Flutter SDK. Změněná aplikace se automaticky sestaví a otevře;
nezměněná spustí hotový release. Git se automaticky nestahuje ani nepřepisuje.
Běžící okno zůstává na své verzi; novou verzi získá další spuštění. Při chybě
sestavení se zobrazí oznámení s cestou k logu a spuštění skončí.

Je potřeba Python 3.10+, Git, Flutter SDK a běžné závislosti pro Flutter Linux:
Clang, CMake, Ninja, pkg-config, GTK 3 a libstdc++. Integrace nabídky používá
`desktop-file-utils`, `shared-mime-info` a oznámení `notify-send` z `libnotify`.
Závislosti Dart se instalují podle `pubspec.lock`; po změně `pubspec.yaml`
aktualizujte lockfile pomocí `flutter pub get`.

```bash
open-ecad                         # otevře aplikaci s obvyklou obnovou projektů
open-ecad cesta/projekt.oecad      # otevře konkrétní soubor
open-ecad --status                # ověří aktuálnost sestavení
open-ecad --build-only            # připraví novou verzi bez otevření okna
```

Sestavení, log a neměnné release balíčky jsou v `.ai/desktop/`. Během sestavení
se kopírují jen povolené zdrojové soubory a aplikační prostředky; soukromé
projekty se do aplikace nezabalují. Starší release zůstávají pro již běžící
okna. Po zavření všech oken lze `.ai/desktop/` smazat; příští spuštění ho obnoví.

### Webový náhled

Bez externího CDN:

```bash
flutter --no-version-check --suppress-analytics pub get
flutter --no-version-check --suppress-analytics build web --release --no-web-resources-cdn --pwa-strategy=none
python3 -m http.server 4173 --bind 127.0.0.1 --directory build/web
```

Potom otevřít [localhost:4173](http://localhost:4173). Mobilní rozhraní není součástí
tohoto prototypu; pracovní plocha se ověřuje od šířky 1024 px.

## Co funguje

- Více současně otevřených projektů a listů v tabech, struktura označení
  `=funkce+umístění-produkt`, mřížka, výběr, hromadné přesouvání,
  otáčení, duplikace a editace vlastností.
- Knihovna 372 značek IEC 60617 ve 14 kategoriích.
  Obsahuje například cívky relé, spínací, rozpínací a přepínací kontakty,
  snímače, jističe, proudové chrániče, motorové spouštěče, transformátory,
  svorky, vstupy a výstupy PLC i elektronické součástky.
- Spoje mezi skutečnými vývody sledují přístroj při přesunu i otočení.
  V režimu **Propojit** klikněte na první vývod, případné lomové body
  a cílový vývod. Náhled vede až ke kurzoru. **Esc** rozpracovaný spoj
  zruší. Hotový vodič včetně všech lomů vrátíte jediným krokem zpět.
- Undo/redo, pojmenování listů a projektu, kontrola struktury a nepřipojených bodů.
- Typy listů **vícepólové schéma**, **jednopólové schéma (1P)**, **výstavba
  rozvaděče**, **formulář** a **kusovník**. Typ se volí při vytvoření listu, mění se ve
  vlastnostech listu nebo v nabídce seznamu listů a ukládá se do souboru.
  Seznam listů typ zobrazuje i vyhledává.
  Formulář může začít prázdnou tabulkou k ručnímu vyplnění. List kusovníku
  zobrazuje živý stránkovaný materiálový přehled nebo seznam komponent.
- Výchozí rámeček všech typů listů včetně stránek reportů, s nastavením projektu
  a výjimkami pro jednotlivé listy. Obvod, razítko a souřadnice lze samostatně
  vypnout. Vlastní šablony určují okraje, čáry, rozmístění a obsah polí razítka
  a lze je přenášet mezi projekty. Zobrazení i PDF/SVG používají stejné rozvržení.
- Artikly a fyzické komponenty se sdílenými elektrickými a montážními zobrazeními.
  Kusovník počítá fyzický kus jednou. Výstavba používá rozměry a polohy v mm;
  přístroje se umísťují ručně do společného montážního prostoru.
- Otevřený verzovaný JSON formát `.oecad` a automatické ukládání každé změny,
  včetně kroků Zpět a Znovu. Otevřený soubor se průběžně aktualizuje; nové
  a importované projekty se ukládají místně bez výběru souboru. Při zavření
  aplikace nebo projektu se dokončí probíhající zápisy bez dotazu na uložení.
  **Místní projekty…** umožňuje znovu otevřít nebo odstranit zavřený projekt;
  projekty se automaticky nepromazávají. Opětovné otevření stejného souboru
  používá jeho dosavadní synchronizovanou místní kopii. Desktop ukládá projekty atomicky do
  samostatných souborů v datovém adresáři aplikace, web do úložiště prohlížeče.
  Stav zápisu je ve spodní liště. Při chybě lze zápis zopakovat; při zavírání
  aplikace nabídne vytvoření kopie nebo zavření bez dalšího ukládání.
  Při nedostupném souboru lze **Pokračovat v místním projektu**.
  Pokud selže pouze místní záloha, změny se přesto uloží do dostupného zdrojového
  souboru a lišta zobrazí upozornění.
  Pro přenos slouží **Vytvořit kopii projektu…**.
  Kopie `.oecad` zachycuje aktuální stav a nemění soubor právě upravovaného projektu.
- Vektorový PDF export všech listů, SVG export aktuálního listu a CSV kusovníku,
  s českými texty a zachovaným měřítkem.
- [Místní import PDF](docs/pdf-import.md) jako editovatelné vektory, texty a obrázky
  se skutečnými rozměry listů. Kreslení čar, obdélníků a textů, úpravy vlastností,
  hledání listů. Elektrické vazby ze zdrojového PDF se zatím neobnovují.
- Asistent s náhledem změn ve výkresu, potvrzením nebo odložením a jediným krokem
  undo pro celou dávku. Návrh nad starší revizí se nedá omylem aplikovat.
- **Kontrastní bílý**, **kontrastní černý** a **barevný** motiv. Výchozí je bílý;
  oba kontrastní motivy používají černou a bílou, bez barevného kódování významu.
- Paleta příkazů a klávesové zkratky; levý a pravý panel lze skrýt.
  V levém panelu se přepíná mezi záložkami **Listy**, **Značky**, **Přístroje** a **Artikly**;
  každá využívá celou dostupnou výšku.

Ukázkový projekt **Ukázka · jeden kus, více zobrazení** má pět listů:
cívku, kontakt s opakovaným pohledem, výstavbu a dva živé přehledy. Ukazuje,
že několik zobrazení jednoho přístroje tvoří jediný fyzický kus v kusovníku.
Obsahuje záměrně otevřené připojovací body a neurčený materiál.
Je sestavený přímo z kódu aplikace; uživatelské projektové soubory se nezveřejňují.

[Zásady rozmístění v rozvaděči](docs/cabinet-layout.md) popisují, jak zohlednit
směr přívodů kabelů, ztrátové teplo a potřebné odstupy. Najdete v nich také
postup pro seskupení svorek a kontrolu rozměrů a počtu dílů v kusovníku.

## Rámečky a razítko

V nabídce projektu pod ikonou složky otevřete **Rámečky a údaje projektu…**.
Jednotlivý list upravíte přes **Rámeček a údaje listu…** v jeho kontextové
nabídce nebo vlastnostech. List může dědit projekt, použít jinou šablonu nebo
zůstat bez rámečku. Obvod, razítko a souřadnicové zóny se nastavují samostatně.

Karta **Šablony** umožňuje vytvoření, kopírování a úpravu rozvržení. Pole razítka
lze v náhledu přesouvat myší a přesně zadat jejich rozměry, písmo, text i vazby
na údaje projektu či stránky. Změna sdílené šablony ovlivní všechny její listy;
pro odlišný list použijte **Vytvořit a použít samostatnou kopii**. Definici lze
exportovat jako `.oecadframe` a importovat do jiného projektu.

Karta **Údaje** obsahuje například autora, datum a revizi výkresu. Údaj listu
může dědit hodnotu projektu, přepsat ji nebo potlačit prázdným textem. Úpravy
se uloží až potvrzením vnějšího dialogu a lze je vrátit jedním krokem Zpět.
Příliš dlouhý text a obsah zasahující mimo pracovní oblast jsou označené
upozorněním; změna rámečku existující kresbu sama nepřesouvá.

## Asistent: místní příkazy a model

Bez nastavování fungují **místní příkazy**. Je to omezený parser češtiny a
angličtiny, nikoli jazykový model. Vyzkoušet lze například:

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
Vrať poslední změnu
```

Příkaz `Vlož` přijímá český název z knihovny i bez diakritiky.
Při propojování zadejte označení přístroje a vývodu na aktuálním listu.
Náhled ukáže, které sítě se spojí. Pro vložení do vodiče zadejte jeho
dva konce. Asistent vyhledá volný přímý úsek a přístroj podle něj natočí.
Motorový vývod vede fáze L1, L2 a L3 přes třípólový jistič a stykač
k motoru. Ochranný vývod motoru připojí k PE. Všechny motorové vývody
v projektu sdílejí tyto čtyři sítě.

Pro volné zadání je implementovaný adaptér **Ollama**. V nastavení asistenta se
zadá adresa serveru, jméno již nainstalovaného modelu a zapne používání modelu.
Výchozí adresa je `http://localhost:11434`; předvyplněné `qwen2.5:7b` je pouze
příklad jména, model není součástí aplikace. Síťový požadavek vzniká až odesláním
zadání. Odesílá se zadání, výběr, seznam druhů značek s českými názvy
a nejvýše 200 zobrazení z aktuálního listu
s údaji jejich komponent a vývodů. Poznámky komponent se neposílají.

Adaptér používá [Ollama Chat API](https://docs.ollama.com/api/chat) se strukturovanou
JSON odpovědí. Podporuje vložení přístroje či motorového vývodu, práci s výběrem,
undo/redo a kontrolu. Nemá přístup k shellu ani souborovým operacím. Spoje vývodu
sestaví doménové příkazy; obecné plánování libovolného zapojení zatím chybí.

HTTP integrace má automatické testy s řízenými odpověďmi; kvalita skutečného modelu
nebyla v této první verzi ověřena proti běžícímu Ollama serveru. Webové připojení
navíc podléhá pravidlům pro CORS a HTTP/HTTPS; povolení konkrétního původu řeší
`OLLAMA_ORIGINS` podle [Ollama FAQ](https://docs.ollama.com/faq).

## Písmo rozhraní

Na Linuxu aplikace přebírá rodinu a velikost písma z nastavení prostředí GTK
a reaguje na jejich změny za běhu. Respektuje také systémové zvětšení textu.
Na všech platformách lze písmo dále zvětšit přes **Nastavení programu →
Písmo rozhraní…** v rozsahu 100–200 %. Změna se ihned zobrazí v celém rozhraní;
**Uložit** ji uchová pro všechny projekty i po restartu, **Zrušit** obnoví
původní velikost. **Podle systému** vrátí zvětšení na 100 %.

Ikony a mezery zůstávají kompaktní. Výška textových řádků se přizpůsobuje písmu
a záložky bočního panelu lze při nedostatku místa vodorovně posouvat.
Velikosti textů ve výkresu a exportech se tím nemění.

Šířku obou bočních panelů změníte tažením úchytu mezi panelem a výkresem.
Šířky se uchovávají po restartu; zmenšení okna je dočasně omezí tak, aby zůstal
prostor pro výkres. Dvojklik na úchyt obnoví výchozí šířku daného panelu.
Úchyt lze také vybrat klávesou Tab a posouvat šipkami vlevo a vpravo.

Názvy listů zůstávají na jednom řádku. Po najetí myší se zobrazí celé označení
a název; společný vodorovný posuvník umožňuje posouvat celý strom listů.

Ikona filtru vedle vyhledávání otevře **Filtr listů**: název, číslo, více typů,
označení funkce (=), umístění (+), produktu (-), kód dokumentu (&), formát papíru
a orientaci. Vyplněná kritéria se kombinují; mezi vybranými typy stačí jedna shoda.
Text lze hledat částečně a bez diakritiky. Dialog ukazuje počet odpovídajících listů;
**Použít filtr** přenese výsledek do stromu, **Zrušit** ponechá původní filtr.
Křížek vedle aktivní ikony filtru zruší všechna kritéria včetně rychlého hledání.

## Klávesnice

Zkratky se mění přes **Nastavení programu → Klávesové zkratky…**. Příkaz
může mít více zkratek nebo žádnou; kolize je nutné vyřešit před uložením.
Nastavení platí pro všechny projekty, uchovává se po restartu a lze obnovit
výchozí hodnoty. Popisky nástrojů, paleta příkazů a nápověda ukazují aktuální
zkratky. Následující tabulka uvádí výchozí nastavení.

| Zkratka | Akce |
| --- | --- |
| Ctrl/Cmd + K | Paleta příkazů |
| Ctrl/Cmd + L | Zadání asistentovi |
| Ctrl/Cmd + O | Otevřít projekt |
| Ctrl/Cmd + Shift + S | Vytvořit kopii projektu |
| Ctrl/Cmd + Z / Shift + Z; Ctrl + Y | Undo / redo |
| Ctrl/Cmd + C / V | Kopírovat výběr / vložit náhled kliknutím; Esc zruší |
| Ctrl/Cmd + A / D | Vybrat vše / duplikovat výběr |
| V / W / H | Výběr / propojení / posun plochy |
| L / B / T | Kreslit čáru / obdélník / text |
| R / Delete | Otočit / odstranit výběr |
| Dvojklik / F4 | Vlastnosti přístroje, odkazu, grafiky nebo spojovacího rohu |
| F | Přejít na protějšek vybraného odkazu nebo odkazu pod myší |
| Home | Přizpůsobit celý list oknu |
| PgUp / PgDown | Předchozí / následující list aktivního projektu v pořadí stromu |
| Esc | Ukončit vkládání, spojování nebo náhled; návrh asistenta zůstane k použití |
| Kolečko | Zoom kolem ukazatele |
| Dvojklik kolečka | Vycentrovat celý aktuální list a přizpůsobit ho oknu |
| Ctrl + kliknutí na odkaz u přístroje | Přejít na uvedené zobrazení přístroje |
| Prostřední/pravé tlačítko, případně mezerník + tažení | Posun plochy |
| Enter / Shift + Enter v asistentovi | Odeslat / nový řádek |

Dvojklik kolečkem funguje i mimo papír v ploše výkresu, ve schématu,
montážním pohledu a reportu. Vrátí zobrazení celého aktuálního listu po zoomu
i posunu; tažení kolečkem zůstává samostatným gestem a výběr se zachová.

Pravý klik na list ve stromu nebo na horní tab otevře nabídku pro otevření,
otevření v novém tabu, přejmenování a vlastnosti listu. Stejná nabídka je
dostupná přes tři tečky u každého listu. Běžný klik používá aktuální tab;
**Ctrl/Cmd + kliknutí** otevře další tab. Přecházení po listech nevytváří nové
taby a na prvním nebo posledním listu se zastaví. Při psaní do pole nebo
rozpracovaném tažení se listy klávesnicí nepřepínají.

Najetí na přístroj ve schématu nebo výstavbě zobrazí informační bublinu
s označením, popisem a dostupnými údaji artiklu. Při kreslení a tažení se
bublina skryje. Editor hlídá místo pro značky, čísla vývodů, popisky i vodiče.
Když se prodlouží popis nebo přibude odkaz na jiný list, popisky se přemístí
tak, aby nezakrývaly sousední značky. Při automatickém vkládání bere asistent
kurzor jako doporučení. Hledá volné místo, kde zachová stávající spoje
a nepřipojí nový přístroj k cizímu vývodu. Zadáte-li v akci souřadnice
`x` a `y`, může na nich vzniknout automatický spoj.

**Ctrl/Cmd + D** duplikuje výběr včetně spojovacích rohů a vnitřních spojů.
Pokud by se kopie vpravo napojila na původní přístroj, editor vyzkouší
i sousední řádky mřížky. Obsah systémové schránky zůstane zachovaný.
Celou kopii vrátíte jediným krokem zpět.

Přístroj se dvěma protilehlými vývody můžete vložit do přímého úseku
vodiče. Oba vývody musí ležet podél úseku a mezi nimi nesmí být další
přípoj. Když se vodič zvýrazní a objeví se **Klik vloží do vodiče**,
kliknutím jej rozdělíte. Ručnímu vodiči zůstanou lomové body na příslušných
stranách. U automatického spoje vzniknou dva nové automatické spoje.
Jeden krok zpět odstraní přístroj a obnoví původní spoj.

Vložení spojovacího rohu do existujícího ručního vodiče
přeruší původní průchozí spoj a zachová pouze návaznosti ve směrech ramen
rohu. Vložení i přepojení se vrací společně jedním krokem undo.

Zobrazení stejné komponenty mají jednu **hlavní funkci** a ostatní jsou
**vedlejší funkce**. Ve vlastnostech zobrazení lze zvolit **Nastavit jako hlavní
funkci**; změna se ukládá a podporuje undo/redo. Bez výslovné volby je hlavní
první zapojovací zobrazení v pořadí listů, případně první referenční. Stejné
pravidlo určí hlavní funkci po odstranění jejího zobrazení. Rozlišení hlavní a
vedlejší funkce nemění zapojovací/referenční režim ani počet kusů v kusovníku.

U značky jsou odkazy na všechna ostatní elektrická zobrazení téhož fyzického
kusu. Každý uvádí plné označení listu a polohu X/Y; **(H)** označuje hlavní
funkci. Podržením **Ctrl** nad odkazem se zobrazí kurzor ruky a podtržení.
**Ctrl + kliknutí** otevře cílový list, vycentruje konkrétní zobrazení a vybere
ho při zachovaném zoomu. Totéž lze provést seznamem zobrazení ve vlastnostech.
Navigace nemění dokument ani historii úprav. Odkazy vycházejí z identity
komponenty; stejný text označení na samostatných kusech ani grafický import
PDF je automaticky nepropojí.

## Vkládání značek a svorek

V panelu **Značky** vyberte kategorii nebo hledejte podle názvu či klíče.
Hledání funguje i bez diakritiky, například `proudovy chranic` nebo `jistic 3f`.
Filtry **1f** a **3f** omezí nabídku na jednopólové a třípólové varianty.
Náhled i připojovací body leží na rastru po 10 jednotkách.
Při oddálení se část bodů mřížky skryje. Když se zobrazí
**OBSAZENO**, posuňte kurzor na volné místo. Upozornění platí také při
přesunu a vkládání ze schránky. Po kliknutí na obsazené místo zůstane
náhled ze schránky aktivní, takže nemusíte znovu stisknout Ctrl+V.

U značky **Svorka** zvolte svorkovnici a směry vývodů. Nová svorkovnice
vznikne s první vloženou svorkou. Každým dalším kliknutím vložíte další
samostatně číslovanou svorku. Pro přímé napojení na třípólovou značku
použijte rozteč 20 jednotek. Vkládání ukončíte klávesou **Esc**.

Pevné varianty svorek PE, N, rozpojovací, pojistkové a čtyřvodičové
použijí vybranou svorkovnici nebo výchozí svorkovnici v dané struktuře.
U potenciálů, přerušovacího bodu a uzemnění vyberte společnou síť nebo
založte novou. Tyto značky nepřidávají položku do kusovníku.

U průchozích svorek s volitelnými směry se označení svorkovnice vykreslí jednou na začátku souvislé řady, a to
i v PDF a SVG. Dvojklikem na první svorku otevřete vlastnosti. Volbu
**Skrýt označení svorkovnice** potvrďte tlačítkem **Použít vlastnosti**.
Nastavení patří konkrétní svorce. Pokud před ni vložíte další svorku,
začátek řady se změní. Čísla svorek, zapojení a kusovník zůstanou zachované. Tlačítkem
**Vybrat svorkovnici na listu** vyberete všechny její značky pro společný přesun.

## Kopírování a historie úprav

Schránka kresby kopíruje vybrané značky, přístroje, grafiku, spojovací rohy a
vodiče mezi vybranými konci. Ctrl+V zobrazí náhled přichycený ke kurzoru;
pokud kurzor není v kresbě, začne náhled uprostřed pohledu. Kliknutí vloží
celý výběr jako jediný krok undo. Nové objekty zůstanou vybrané a jednotlivý
objekt lze hned upravit dvojklikem nebo F4 (grafika otevře panel vlastností,
spojovací roh nabídne změnu orientace). Ctrl+V lze opakovat.

Pokračovací markery ve stejné otevřené relaci dokumentu zachovají síť, ale mají
nová ID výskytů. V jiném dokumentu nebo po nahrazení dokumentu se sítě importují
s novými ID a nekolidujícími názvy. Přístroje vytvoří nové fyzické kusy; více
vybraných zobrazení stejného kusu zůstane jedním novým kusem v kusovníku.
Čistá grafika zůstává grafikou. Montážní zobrazení a kusovník nejsou pro tuto
schránku podporovány. Zahrnutou komponentu je nutné vybrat i s nadřazeným kusem.
Schránka přenáší nejvýše 500 objektů (včetně vnitřních vodičů) a 2 MiB dat,
bez projektových cest a poznámek. Grafika má limit 10 000 segmentů a obrázky
celkem 16 megapixelů. Při psaní textu fungují běžné textové zkratky.

Tlačítko **Historie úprav** na liště a v paletě zobrazí dostupné kroky undo a
redo, vždy nejbližší krok nahoře. Volba „Vrátit tyto 3 kroky“ zahrne i vybraný
krok; obdobně lze obnovit více kroků. Tooltipy šipek ukazují následující akci.
Historie patří otevřené relaci dokumentu, má omezenou kapacitu a neukládá se do
souboru. Nová úprava zahodí větev redo. Procházení listů není součástí historie.

## Pokračovací odkazy

Tlačítkem **Vložit pokračovací odkaz** zapněte vkládání a klikněte na požadované
místo ve schématu. V dialogu založte pojmenovanou síť nebo výslovně vyberte
existující síť. Výběr sítě, protějšku i cílového listu nabízí hledání podle
názvu, plného označení, struktury nebo ID. Bez dotazu lze procházet strom
struktur; s dotazem se zobrazí přímo výsledky. Šipky mění výběr, Enter jej
potvrdí a Esc dialog zruší. Markery jedné sítě propojují její připojené vodiče; samotný text
ani grafika importovaná z PDF elektrickou vazbu nevytváří.

Dvojklik nebo **F4** otevře vlastnosti vybraného markeru i bez pravého panelu.
Volba **Přejmenovat společnou síť** mění označení všech jejích markerů.
Přepojení na jinou síť mění vazbu pouze upravovaného markeru a jeho vodičů;
dialog tento dopad vysvětluje. **Další marker této sítě…** v panelu vlastností
nabídne list a následně místo pro vložení protějšku. Úpravy lze vrátit přes Undo.

**F** přejde z odkazu pod myší, případně z jednoho vybraného odkazu, na
protějšek v témže projektu. Při více protějšcích vyberte podle plného označení
listu, jeho názvu a souřadnic X/Y (v jednotkách výkresu). Totéž lze provést
kliknutím na cíl v panelu vlastností. Chybějící protějšek zobrazí zprávu.
Skok zachová zoom, zpřístupní cíl a vybere marker, bez změny projektu či Undo.
Viditelný cíl na stejném listu neposouvá pohled. Na Linuxu s X11 se po skoku
přesune také systémový ukazatel myši na cíl, pokud je okno aktivní a ukazatel
uvnitř výkresové aplikace. Úspěch se ověřuje skutečnou polohou ukazatele.
Na Waylandu, ostatních platformách nebo při neověřeném přesunu zůstává
výběr markeru, klávesový fokus a zvýrazněný kreslicí cíl; stavový řádek tyto
výsledky rozlišuje. Přesun se neprovádí během gesta, psaní, dialogu ani při
ztrátě fokusu. Další pohyb myši cílové zvýraznění uvolní.
**Home** přizpůsobí celý list oknu.

F/F4 při psaní textu a během rozpracovaného kreslení nepřepínají scénu.
Dialog otevřený před změnou projektu či listu odmítne zastaralé uložení nebo
skok; otevřete jej znovu z aktuálního výkresu.

## Architektura, kontroly a výkon

Jádro `packages/ecad_core` je čistý Dart bez závislosti na Flutteru. Je použitelné
z GUI, testů i samostatného CLI; [architektura](docs/architecture.md) popisuje
hranice a příkazový protokol. [Dokumentace jádra](packages/ecad_core/README.md)
obsahuje příklady úprav projektu bez grafického rozhraní.

```bash
./scripts/verify.sh
./scripts/run_canvas_benchmark.sh
```

Benchmarky vytvářejí syntetické scény z kódu. Naměřené výstupy zůstávají místní;
nejsou součástí zdrojového repozitáře. Výsledky se posuzují podle prostředí,
nikoli jako záruka výkonu na jiném zařízení.

Repozitář obsahuje zdroje, prostředky aplikace a obecnou dokumentaci. Vstupní
PDF, uživatelské projekty, data pro analýzu nebo trénování ani poznámky k nim
se nezveřejňují. `python3 scripts/check_publication.py` kontroluje sledované
cesty; místní ochranu před pushnutím lze zapnout příkazem
`git config core.hooksPath .githooks`. Obsah změn je stále nutné zkontrolovat.

CI v [GitHub Actions](https://github.com/jiri-one/open-ecad/actions) provádí
statickou analýzu, testy aplikace, jádra a PDF převodníku a sestavuje portable
Windows ZIP. Archiv obsahuje runtime knihovny a data aplikace. Workflow také
ověřuje spuštění rozbaleného programu na Windows runneru; ruční test na cílovém
počítači doplňuje [scénář pro kolegu](docs/testing.md). Linux a web byly ověřeny
místně, macOS zatím nemá potvrzené sestavení.

## Rozsah první verze

Chybí například editor knihovny vlastních značek, rozsáhlý katalog výrobců,
číslování vodičů, kabelové přehledy, DXF a sémantický import QElectroTech/EPLAN.
Vlastní přístroje lze zobrazit blokem s editovatelnými porty. Grafický import
z PDF je popsaný výše. Vodiče mají ortogonální trasu a vycházejí z vývodů
směrem ven. Editor kontroluje celou trasu včetně výjezdů. Obchvat kolem
dalších přístrojů automaticky nehledá. Když nový spoj odmítne s kódem
`no_route`, posuňte přístroj nebo veďte vodič přes jiné lomové body.
Zablokovaný ruční vodič zůstane po přesunu připojený. Ve schématu, SVG i PDF
ho poznáte podle červené čáry a vykřičníku v místě problému.
Trasování počítá s otáčením po 90°.
Schéma používá výkresové jednotky; fyzické rozměry a montážní polohy jsou v mm
a montážní pohled i export respektují nastavené měřítko.

Kontrola ověřuje konzistenci dat a konektivitu, neposuzuje dimenzování, jištění ani
soulad elektroinstalace s normami. Automatické ukládání uchovává pracovní stav
každého projektu; historie undo ani chat se neukládají. Limit uloženého projektu
je 128 MiB. Používá se paměťový dokument a celoprojektová validace;
rozsáhlé importy mohou blokovat UI.
Formát se v této rané fázi může měnit bez zachování zpětné kompatibility.

## Licence

Původní kód Open ECAD má licenci **GPL-3.0-or-later**, viz [LICENSE](LICENSE).
QElectroTech slouží jako funkční reference; tato verze nepřebírá jeho kód ani
knihovnu symbolů. Knihovna značek, použité knihovny a fonty zachovávají vlastní
licence, viz [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

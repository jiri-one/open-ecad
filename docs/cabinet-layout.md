# Zásady výstavby rozváděče

Montážní dispozice vychází ze směru přívodů kabelů a ze ztrátového tepla
přístrojů. Samotné vměstnání obrysů na DIN lišty nestačí.

## Papír a rámeček

Nový montážní list dědí rámeček projektu. Open ECAD pro něj nejdřív zkusí
A4 na šířku. Pokud se rámeček nevejde, zkusí A3 na šířku a pak rozměry
existujících listů. Velikost výkresu při této volbě neposuzuje.

Pro montážní výkres použijte obdélníkový rámeček s popisovým polem. Když se
výstavba v potřebném měřítku nevejde, zvolte větší normalizovaný formát nebo
rozdělte pohled do více listů. Obrys montážní desky kreslete uvnitř rámečku.

## Svorkovnice u vstupů kabelů

Před rozmístěním přístrojů určete, kudy do skříně vstupují jednotlivé kabely.
Svorkovnice pro vnější připojení patří k příslušnému hornímu nebo dolnímu
okraji: pro kabely zdola dolů, pro kabely shora nahoru. Při přívodech z obou
stran rozdělte svorkovnice podle skutečných kabelových tras.

Mezi vstupem a svorkami nechte prostor pro odlehčení tahu, rozdělení žil,
koncovky, poloměry ohybu a přístup nástroje. Kabely nemají zbytečně procházet
přes přístroje. Vnitřní rozbočovací svorky lze umístit u zařízení, které
propojují; od svorek vnějších kabelů je ve výkresu rozlište. Zachovejte potřebné
oddělení obvodů a tras. Neznámý směr vstupu označte jako předpoklad k potvrzení.

## Sestavení svorkovnice

Nejdřív seskupte svorky podle obvodu, napětí a funkce připojení. Pojistkové
držáky stejného napájení patří zpravidla k sobě. Společné označení svorkovnice
samo o sobě svorky elektricky nepropojí.

### Dorazy, přepážky a štítky

- **Koncový doraz** mechanicky zajišťuje sestavu na DIN liště. Může nést
  štítek následující svorkovnice. Na společné hranici počítejte doraz jednou.
- **Koncová přepážka** zakrývá otevřený bok svorky tam, kde to vyžaduje výrobce.
  Zkontrolujte profil sousedního dílu včetně krajních PE svorek. Doraz smí
  přepážku nahradit jen při výrobcem potvrzené kompatibilitě a úplném zakrytí.
- **Sousední svorky** mohou dosedat přímo na sebe i při různých potenciálech,
  pokud to pro dané napětí a kombinaci dílů dovoluje výrobce. Změna artiklu
  nebo potenciálu sama o sobě neurčuje polohu dorazu ani přepážky.

V této sestavě mají dvě svorkovnice společný prostřední doraz.
Štítky se čtou zleva doprava.

```text
doraz [-XA] | svorkovnice -XA | doraz [-XB] | svorkovnice -XB | doraz [konec]
```

Počet `n + 1` platí pro `n` sousedních svorkovnic s dorazem na každé hranici
a na obou koncích sestavy. Při mezeře, vloženém přístroji nebo přechodu na
další lištu spočítejte dorazy podle skutečného uspořádání každé části.

### Napájení, ochranný vodič a rezervy

U senzorových a vícepatrových svorek určete napájecí pozice a propojujte
pouze patra se společným potenciálem. Pro konkrétní svorky ověřte rozteč,
počet pólů, proudovou zatížitelnost a kompatibilitu hřebenů. Signály čidel
a samostatně spínané výstupy ponechte oddělené.

PE svorky seskupte na průběžné pospojené liště, pokud to dovolují kabelové
trasy. Počítejte potřebné kontakty pro ochranné vodiče a výslovně uveďte
rezervu. U každé lišty ověřte její pospojení i to, zda zvolená svorka
zajišťuje výrobcem deklarovaný ochranný kontakt s lištou. Mechanický doraz
ochranný kontakt nenahrazuje.

## Kontrola rozměrů a kusovníku

1. Sepište skutečné pořadí dílů na každé liště. Sečtěte katalogové šířky
   svorek a dorazů, tloušťky přepážek a mezery. Ověřte prostor pro hřebeny,
   montáž a ohyb vodičů. Chybějící rozměry označte k ověření.
2. Každé fyzické tělo započítejte jednou, i když má několik pater nebo se
   objevuje ve více pohledech. Rozvinutý přehled více lišt zachovává skutečné
   montážní hranice. Zkontrolujte dorazy, přepážky, štítky, napájecí pozice,
   hřebeny a samostatné pojistkové vložky.
3. Oddělte osazené rezervní svorky, volné náhradní kusy a přebytek z balení.
   Osazená rezerva sama nepřidává vstup ani výstup řídicího systému.

Příslušenství a izolovaná patra kontrolujte podle dokumentace výrobce.
Asistent umí vložit průchozí svorku s jedním vodivým uzlem. Dorazy, přepážky
ani hřebeny nezastupujte elektrickými značkami svorek.

## Přístroje podle ztrátového tepla

Přístroje s největším ztrátovým teplem umísťujte co nejvýše, při zachování
montážní polohy a odstupů výrobce. Ohřátý vzduch stoupá a ovlivňuje přístroje
nad zdrojem tepla. Citlivou elektroniku proto neumisťujte nad výrazně topící
přístroj do jeho proudu teplého vzduchu. Při více zdrojích tepla posuzujte
jejich vzájemnou polohu i cestu vzduchu k horní části skříně.

Vycházejte ze ztrát uvnitř skříně. Výkon dodávaný z rozváděče vnějším
spotřebičům není celý jeho tepelnou ztrátou. U elektroniky zohledněte vlastní
odběr, u měničů ztráty při předpokládaném zatížení a u spínacích přístrojů
například ztráty cívek a kontaktů. Neznámé ztráty označte a ověřte měřením.

Nad zdrojem tepla musí zůstat volný prostor podle výrobce také tehdy, když
leží na nejvyšší liště. Kabelový kanál, svazek nebo sousední přístroj nesmí
zabrat chladicí odstupy. Vyšší poloha nenahrazuje kontrolu teplot, odlehčení
výkonu ani větrání celé skříně; horní část může mít vyšší místní teplotu.

## Kontrola dispozice

Ve výkresu vyznačte vstupy kabelů, svorkovnice, potřebné chladicí prostory
a předpoklady o trasách. Ověřte skutečné rozměry včetně příslušenství,
hloubku, přístup ke svorkám a konektorům a dostatečné návrhové délky vodičů.
Po přesunu přístrojů aktualizujte všechny pohledy a navazující podklady.

V dialogu **Skříň a DIN lišty** se u každého profilu zobrazuje součet volných
délek a nejdelší souvislý úsek. Rozkliknutím lišty získáte začátky a konce
úseků měřené od počátku její osy. Zkřížené čáry na koncích lišty označují
rezervy, přerušované obrysy vyznačují volné okraje a odstupy. Obdélníky
s přerušovanými úhlopříčkami označují nepřístupné zóny.

Šipka míří od hrany vstupu kabelů dovnitř obrysu přístroje.
Kosočtverec uvnitř obrysu označuje nepotvrzený směr. Objeví se i u svorky s evidovaným
kabelem k vnějšímu cíli, pokud směr chybí. Směr platí pro celé osazení,
takže více kabelů na stejné svorce má společnou značku.

Uvnitř obrysu se tisknou jen celé popisky a značky, které se vejdou
do viditelné části přístroje s odstupem od tahů obrysu i sousedů.
Víceřádkové označení zachovává řádky také v SVG a PDF.
Vnější popisek zůstává celý čitelný, nepřekrývá kresbu jiných přístrojů
a k vlastnímu obrysu ho přiřazuje nepřerušená odkazová čára.
Pokud na ni není místo, hledejte označení v legendě podle číselného klíče.
Když se značka vstupu nevejde, vyhledejte v legendě stejné číslo
v kružnici jako v obrysu přístroje. Číslice bez kružnice patří k označení
přístroje. Podle označení tam najdete také rozměry, které
se nevešly do výřezu. Pokud chybí místo i pro číslo nebo legendu,
export pokračuje. Na chybějící údaje i značky upozorní kontrola
projektu. Uvede číslo listu, výřez, označení přístroje a druh údaje.
Upozorní také na část přístroje přesahující okraj papíru. Hodnotu
najdete ve vlastnostech osazení a ve výpisu `list_mounting`. Místo pro
popisek můžete uvolnit zvětšením výřezu nebo změnou měřítka.

Úsek lišty v nepřístupné zóně zůstává volný i při zásahu do samotného
okraje profilu. Platí to pro návrh i ruční osazení. Vybraná instalovaná metráž se
porovnává se součtem řezů na všech plochách. Kontrola hlásí kratší i delší
zadanou metráž. Volné náhradní kusy a přebytek z balení se do ní
nepočítají. Prořez a rozdělení řezů mezi jednotlivé tyče ověřte zvlášť.
U metráže sdílené s další plochou zůstane délka v šabloně listu neznámá.
Po vložení šablony doplňte v inventáři délku pro zkopírované řezy.

Pro kontrolu montážní výšky zadejte výšku dolní hrany plochy nad podlahou.
Přípustné výšky přístroje se měří od podlahy ke středu přístroje. Návrh
vyžadující konkrétní typ lišty nebo výšku potřebuje vyplněné údaje. Ruční
osazení při chybějících údajích provází upozornění.

Tažením za volnou část lišty nebo úpravou počátku osy posunete i její osazení.
Přesun celé řady se kontroluje a vrací společně. Při odebrání osazené lišty
potvrďte odpojení přístrojů a uložte úpravy plochy. Jestliže jste v témže
dialogu nejdřív posunuli lištu, přístroje i ponechané otvory zůstanou
v posunuté poloze. Jedním krokem Zpět vrátíte i posun.
Pokud přístroj vyžaduje určitý profil, kontrola po odpojení upozorní na
neověřenou kompatibilitu.

Při návrhu místa se kontroluje obrys přístroje včetně odstupů, rezervované
konce lišty a známá hloubka sestavy. Odstupy se otáčejí s přístrojem. Mezera
mezi sousedy musí vyhovět oběma požadavkům. Do hloubky se započítává výška
profilu nad deskou, hloubka přístroje a volné místo před ním. U otvorů
rozhoduje vzdálenost mezi skutečnými kruhovými a obdélníkovými obrysy.
Návrh i ruční přesun používají shodnou kontrolu odstupů.

Návrh upřednostní hranu podle vstupu kabelu a u zdrojů tepla vyšší polohu.
Přímý svislý průmět nad známým zdrojem tepla vynechá pro citlivé přístroje.
Při ručním osazení upozorní na citlivý přístroj nad zdrojem, vzdálenější
hranu nebo nepotvrzený směr vstupu. Polohy měňte vždy podle skutečných
podmínek ve skříni. Kompatibilitu příslušenství, proudění vzduchu a tepelnou
bilanci musí autor ověřit při návrhu a přejímce.

## Kanály a délky vedení

U artiklu kanálu zvolte metry a zadejte šířku, hloubku a užitný průřez
podle výrobce. V inventáři vytvořte instalovanou metráž. Na montážním
listu otevřete **Mechanika a bilance → Kabelový kanál**, vyberte metráž,
zadejte název, počátek osy od levého horního rohu plochy, směr a délku
řezu. Kolmé kanály přiložte hranami k sobě. Pro každý řez lze změnit
limit zaplnění, který je zpočátku 50 %.

Osazené přístroje se propojí podle zapojení na vícepólovém schématu.
Mezi vstupy do propojených kanálů vede pravoúhlá trasa po jejich osách,
i když by přímá cesta byla kratší. Přívody ke kanálům vedou volným prostorem
kolem přístrojů, otvorů, přípojnic a nepřístupných zón. Totéž platí tam,
kde kanály chybějí nebo na sebe nenavazují. Propojka dvou bodů jednoho
přístroje zůstává u něj. Zvolený horní nebo dolní vstup se vztahuje
k obrysu po otočení přístroje. Polohy vývodů jsou odvozené z pořadí
připojovacích bodů a směru vstupu. Ověřte je podle výrobku.
Pokud trasa nevznikne, kontrola označí příslušný připojovací bod ve schématu.
Zapojení zůstane zachované.

Ve **Skříň a DIN lišty → Vedení v rozváděči** nastavte rezervu v mm
na celé propojení. Pro dveře použijte samostatnou plochu téže skříně,
zvolte levý nebo pravý pant a zadejte délku smyčky. Oba úseky končí
v polovině zvolené hrany. K jejich součtu se přičte vyšší z obou rezerv
a jedna smyčka. Výchozí rezerva je 0 mm a smyčka 200 mm. Před řezáním
ověřte délku ve skutečné skříni včetně pohybu dveří a hloubky osazení.

Výkaz vodičů uvádí délku montážní trasy včetně přídavků. Chybí-li trasa,
zobrazí ověřenou délku kresby s označením „odhad“. Pokud nelze ověřit ani
kresbu, zůstane údaj prázdný. Samostatný sloupec délky na výkrese
u sdružených vedení se měří vždy na schématu.

Zaplnění vychází ze jmenovitých průřezů vodičů a žil. U kabelu se zadaným
vnějším průměrem se místo jednotlivých žil započte celý plášť. V každém
kanálu se daný vodič nebo plášť počítá jen jednou. Započítá se i příčný
průchod vnitřkem kanálu. Pouhý dotyk hrany se nepočítá. Značka ≥ upozorňuje
na chybějící údaje. Překročení limitu označí vykřičník, přerušované
úhlopříčky a upozornění **Kanál je plný** s označením listu a kanálu.
Zkontrolujte skutečné rozměry izolovaných vodičů a požadavky výrobce.
Přehled tras, délek a upozornění najdete v dialogu **Mechanika a bilance**.
Na vrtacím výkresu se trasy ani kanály nezobrazují.

## Vrtací výkres, pohled zezadu a kóty

Pro stejnou desku zvolte na dalších listech tutéž plochu. Pohled zezadu
zrcadlí výřez vodorovně. Středy se ukládají ve fyzických milimetrech
od levého horního rohu přední strany. Na vrtacím výkresu a ve výpisu
otvorů se Y měří zdola. Otvor na desce vysoké 240 mm se středem 85 mm
odshora má proto v obou vrtacích pohledech Y 155 mm.

U kruhového otvoru zadejte průměr, u obdélníkového výřezu oba rozměry.
U pevného otvoru se souřadnice vztahují k ploše. U otvoru s vazbou na
přístroj se měří od jeho středu, u lišty nebo přípojnice od počátku osy.
Místní osa X směřuje před otočením doprava a Y dolů. Při posunu nebo
otočení dílu se s ním změní poloha i orientace otvoru. Potřebné odstupy
od okraje a ostatních otvorů zadejte podle údajů výrobce. Otvor včetně
odstupu musí zůstat v použitelné části plochy. Při odebrání lišty nebo
přípojnice můžete otvory ponechat v poslední poloze, odebrat je s dílem
nebo se vrátit do úprav.

Vrtací výkres uvádí referenční roh přední strany. Obrys a středový křížek
každého otvoru zůstanou v kresbě i při překrytí. Hranice výřezu a papíru
je oříznou ve skutečné poloze. Překrytí otvorů nebo nedodržení zadaného
odstupu hlásí kontrola projektu jako konstrukční chybu. Při kontrole
vychází ze skutečných rozměrů a poloh otvorů. U husté skupiny otvorů
může být vedle výřezu zvětšený detail s čísly v kružnicích. Zachovává
vzájemnou polohu a zrcadlení otvorů. Detail je bez měřítka. Ke každému
číslu najdete rozměry a souřadnice v řádku H v legendě nebo v dialogu
**Mechanika a bilance**. Zde najdete také kóty (M) a přípojnice (B).

Když se do výkresu nevejde popisek nebo úplná kóta, upozornění
uvede dotčený prvek a důvod vynechání.

Pro přenos celé mechanické kresby zrušte výběr a stiskněte Ctrl+C.
Užší výběr osazení se přenese s příslušnými lištami a otvory. Na listu
cílové plochy vložte kopii pomocí Ctrl+V. Ověřte polohu v milimetrech
od počátku cílové plochy. Rozměry plochy, skříň a pohled zůstanou původní.
U kopie dílu dodaného se skříní nebo deskou se použije odpovídající
komponenta cílové plochy. Pro jinou sestavu musí její složení zahrnovat
dostatečný počet volných kusů příslušného artiklu. Chybí-li tato vazba,
vložení se zastaví před první změnou projektu. Při přenosu mezi projekty
se konec kabelu na skříni nebo desce přiřadí odpovídajícímu dílu cílové
plochy, i když původně vedl na jinou plochu. V rámci projektu zůstane
konec na jiné ploše připojený k původnímu dílu. Pokud díl chybí nebo vazba
není jednoznačná, vložení se zastaví a zpráva uvede kabel i dotčený konec.
Vložení má stejný limit 500 prvků jako schránka pro schéma. Vrátíte ho
jedním krokem Zpět.

Kóta měří vodorovnou nebo svislou vzdálenost, případně délku spojnice
dvou bodů. Při přesunu přístroje zůstávají body kóty na zadaném místě.
Při souběhu se kótovací čáry odsadí. Jestliže by se hodnota dala přiřadit
více čarám, vyhledejte číslo kóty v legendě s oběma měřenými body.
Když se nevejde celá čára včetně pomocných tahů, obou koncových
značek a hodnoty či odkazu, výkres kótu vynechá. Upozornění uvádí
číslo kóty M a důvod. Zkontrolujte výřez, měřítko a polohu ostatních prvků.
Při malém výřezu nebo hustém osazení ověřte rozměry v dialogu
**Mechanika a bilance** a pro tisk zvolte dostatečně velké měřítko.

## Přípojnice, hmotnost a vnitřní ztráty

Zadejte počátek osy každého přímého pásu, jeho směr, délku, šířku, známou
tloušťku a předepsaný odstup. Materiál přiřaďte odděleně od lišt a kabelů.
Označení vodiče slouží k rozlišení pásů. Elektrické propojení musí být
uvedeno v zapojení. Kontrola polohy neověřuje proudovou zatížitelnost,
uchycení ani izolační vzdálenosti pro konkrétní provozní podmínky.

Hmotnost artiklu uveďte za celý kus včetně jeho součástí, u metráže za
jeden metr. Do bilance vstupují přiřazená skříň a desky, osazené kusy
a délky řezů lišt, kanálů a přípojnic. Plochy propojené stejnou skříní sdílejí
bilanci. Samostatná plocha má vlastní součet. Volné zásoby, zbytky balení
a další pohledy na stejnou plochu jej nezvětšují.

Pokud zadaná hmotnost sestavy zahrnuje například montážní desku, uveďte
desku ve složení artiklu jako člen sestavy. V inventáři ji současně označte
jako součást dodávky konkrétní skříně. Rozpis pak ukáže, která sestava
zahrnuje hmotnost dílu. Zahrnuje-li deska další díly, zadejte i jejich
vazby. Hmotnost celé skříně pak pokrývá také tyto díly, i když samostatnou
hmotnost desky neznáte. Kusovník zohlední počet kusů uvedený ve složení.
Příslušenství se počítá samostatně. Známou nulovou hmotnost zadejte
jako 0 kg, neznámou ponechte prázdnou.

U přístrojů a přípojnic patří do ztrát pouze teplo uvolněné uvnitř skříně.
Pro pás se zadává ztráta celého řezu ve wattech. Nulu uvádějte jen při
známé nulové ztrátě. Chybějící údaje zůstanou v rozpisu označené a v součtu
se zobrazí jen známá část. Kontrola citlivých přístrojů zahrnuje i prostor
přímo nad pásem se zadanou kladnou ztrátou.

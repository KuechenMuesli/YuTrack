# YuTrack

Persönliche iOS-App (SwiftUI + SwiftData) mit drei Bereichen: **Einkaufsliste**, **Finanzen** und **Kalorien/Makros**.
Single-User, deutsche UI, kein Backend – alle Daten liegen lokal in SwiftData.

## Oberste Priorität: UX und Bediengeschwindigkeit

Jede Änderung wird zuerst daran gemessen, wie schnell und reibungslos die eigentliche Aktion geht
(Artikel auf die Liste, Buchung erfassen, Essen tracken). Funktionsumfang ist zweitrangig.

Konkret bedeutet das in diesem Projekt:

- **Kein Blockieren des Eingabeflusses.** Eingabefeld wird sofort geleert, der Eintrag wird optimistisch
  angelegt, teure Arbeit (Kategorie-Klassifikation, Netzwerk, Live Activity) läuft danach asynchron weiter.
  Siehe `addItem()` in [ShoppingListView.swift](YuTrack/Views/ShoppingListView.swift:326).
- **Fokus bleibt, wo weitergearbeitet wird.** Nach dem Hinzufügen springt der Fokus zurück ins Namensfeld,
  Betragsfelder fokussieren beim Erscheinen automatisch (`CentAmountInput`, `SelectAll*Field`).
- **Kein Sheet, wenn eine Inline-Leiste reicht.** Der Standardweg ist die Bottom-Bar
  (`ShoppingBottomBar`), nicht ein modaler Dialog.
- **Ein Tap statt Auswahl.** Häufig genutzte Optionen werden vorsortiert bzw. vorbelegt
  (Finanzkategorien sind nach Nutzungshäufigkeit sortiert, siehe `sortedCategories` in
  [AddTransactionView.swift](YuTrack/Views/AddTransactionView.swift:51); die zuletzt benutzte
  Einkaufsliste wird beim Start direkt geöffnet).
- **Die Kategorie einer Buchung waehlt man in `CategoryChipPicker`** -- eine Reihe von Chips
  zum Wischen, die haeufigsten vorn, davor eine Lupe zu allen mit Suche, dahinter das Plus.
  Das Kachelraster davor nahm bei zwei Dutzend Kategorien den ganzen Bildschirm ein, ein
  Aufklappmenue war ausdruecklich nicht gewollt. Eigene Finanzen und Gruppen benutzen dieselbe
  Komponente; das Blatt zum Anlegen und Bearbeiten baut der Aufrufer (`editor`), weil die
  Modelle verschieden sind, und der Waehler zeigt es selbst -- auch ueber dem Suchblatt. Wer
  Kategorien an einer weiteren Stelle zur Wahl stellt, nimmt sie. (Der Filter der Finanzen mit
  seinen drei Zustaenden je Kategorie bleibt beim Raster.)
- **Jede Tastatur geht mit einem Wisch nach unten zu.** `scrollDismissesKeyboard(.interactively)`
  steht einmal an der Wurzel (`YuTrackApp`) und wandert als Umgebung in jede Liste, jedes
  Formular und jedes Blatt; die Stellen, die es zusaetzlich setzen, schaden nicht. Ein Bildschirm
  mit Eingabefeld braucht deshalb irgendwo eine scrollende Flaeche, an der sich wischen laesst.
- **Zeilen ohne Hintergrund stehen in einem eigenen `Section`.** Ein Segment-Picker oder eine
  Chip-Reihe mit `listRowBackground(Color.clear)` als erste Zeile eines Abschnitts schneidet ihm
  die runden Ecken ab und sieht aus wie ein Teil der Liste. Abstand dazwischen regelt
  `listSectionSpacing`, nicht ein Zusammenlegen der Abschnitte.
- **Die App lernt.** Manuelle Korrekturen werden als Regel gespeichert und beim nächsten Mal angewandt
  (`ShoppingCategoryRule`, `FoodIconRule`, `FoodServingRule`). Ein Fehler soll höchstens einmal passieren.
- **Zerstörende Knöpfe in einer Zeile sind `DestructiveRowButton`.** `role: .destructive` färbt
  hier nichts rot: `ContentView` legt den Theme-Akzent über die ganze Oberfläche, und ein `Button`
  färbt sein Label damit **selbst** ein. Was von außen darüberliegt – `tint`, `foregroundStyle`,
  ein eigener `ButtonStyle` – kommt dagegen nicht an, denn die innere Farbe gewinnt. Es hilft nur
  `.buttonStyle(.plain)` **und** die Farbe **im** Label; darum ein eigener View und kein Modifier.
  In **Wisch-Aktionen** ist es umgekehrt: dort greift `.tint(theme.destructiveColor)` -- und sie
  ist dort **Pflicht**, denn ohne sie schlaegt der Akzent bis in die Wischgeste durch und faerbt
  auch eine destruktive Aktion orange.
  Das Minus am Ende einer bearbeitbaren Zeile (Erinnerungen, Zeiträume, Wortfilter) ist
  `RemoveRowButton`; hartes `.red` gibt es nicht, die Farbe heißt `AppTheme.standard.destructiveColor`.
- **Knöpfe heißen überall gleich.** Rechts oben in einem Blatt steht **Hinzufügen**, wenn etwas
  Neues entsteht, und **Speichern**, wenn etwas Bestehendes bearbeitet wird; links steht
  **Abbrechen**, sobald es rechts etwas zu bestätigen gibt, und **Fertig**, wenn das Blatt nur
  zeigt. "Sichern", "Anlegen", "Erstellen", "Schließen" sind abgeschafft. Ein Blatt zum Anlegen
  heißt "Neue …" / "Neues …" ("Neue Liste", "Neue Gruppe", "Neues Budget", "Neues Layout"), keine
  `alert`s mit Textfeld.
- **Etwas Neues entsteht an einer von zwei Stellen.** Auf einem Bildschirm mit Eingabeleiste
  unten ist es das Plus in der Leiste (Einkauf, Kalorien, Finanzen, Gruppen). In einer Übersicht
  (Listen, Gruppen, Budgets, Kategorien) ist es die **letzte Zeile** der Liste mit `plus.circle`
  ("Liste anlegen oder beitreten", "Budget hinzufügen") -- kein Plus in der Toolbar. Nur wenn es
  bloß einen Namen braucht und man mehrere hintereinander anlegt (Kategorien und Layouts in
  "Layouts verwalten"), bleibt die Inline-Zeile mit Textfeld.
- **Listen und Gruppen sind Zwillinge und sehen so aus.** Beitreten läuft in beiden Blättern
  über `InviteCodeJoinSection` (Code oder Link, Einfügen-Knopf, Versuch bei der sechsten Ziffer);
  das Verwalten-Blatt trägt in beiden Emoji und Name mittig als Kopf und meldet Fehler als
  Hinweis ("Das hat nicht geklappt"), nicht als rote Zeile; der Filter-Knopf der Finanzen ist
  `FinanceFilterToolbarButton`. Wer eine Seite ändert, ändert die andere mit. **Bewusst
  verschieden** bleibt der Einstieg ins Verwalten: die Liste hat es im ⋯-Menü (ihre Leiste hält
  absichtlich nur ein Element, siehe Kommentar in `ShoppingListView`), die Gruppe als
  `person.2`-Symbol neben dem Filter -- beide nutzen dasselbe Symbol.
- **Fehlermeldungen des Servers stehen in richtigem Deutsch**, mit Umlauten und ß. Die
  ASCII-Schreibweise der Migrationen gilt für Kommentare, nicht für Text, den jemand liest –
  einen technischen Grund gibt es nicht.
- **Haptik auf Primäraktionen.** `UIImpactFeedbackGenerator` – `.soft`/`.light` für laufende Eingaben,
  `.medium` für Umsortieren, `.heavy` für abgeschlossene Aktionen (Buchung gespeichert, Essen getrackt,
  Barcode erkannt). Neue Primäraktionen sollen diesem Muster folgen.
- **Rückmeldung statt Stille, aber ohne Dialog.** Automatische Entscheidungen werden über einen kurzen,
  antippbaren Toast kommuniziert (`ShoppingCategoryToast`, ~1,8 s, führt zum betroffenen Eintrag).
- **Schnellwege aus dem System.** App Intents / Siri und Live Activity sind gleichwertige Eingabepfade,
  nicht Beiwerk – neue Kernaktionen dort mitdenken.
- **iPhone und iPad sind beide vollwertig.** iPhone-Portrait ist der häufigste Fall, aber Layouts müssen
  auf iPad in allen Orientierungen sinnvoll aussehen: adaptive Grids statt fixer Spaltenzahlen, Breiten
  begrenzen statt Inhalte über die volle iPad-Breite zu ziehen, `NavigationSplitView`-Verhalten mitdenken.
  Neue Screens gegen Regular- *und* Compact-Size-Class denken.

Wenn eine Änderung einen Flow länger macht (zusätzlicher Tap, zusätzlicher Screen, spürbare Wartezeit),
das explizit ansprechen, bevor es umgesetzt wird.

## Build & Ausführen

```bash
xcodebuild -project YuTrack.xcodeproj -scheme YuTrack -destination 'generic/platform=iOS Simulator' build
```

- Schemes: `YuTrack`, `YuTrackWidgetsExtension`
- Targets: `YuTrack`, `YuTrackWidgetsExtension`, `YuTrackTests`, `YuTrackUITests`
- Deployment Target: **iOS 26.5**, Swift-Language-Mode 5, Device Family iPhone + iPad
- Orientierung: iPhone **nur Portrait**, iPad alle Orientierungen.

**Verifikation: immer bauen, bevor eine Änderung als fertig gemeldet wird.**

```bash
xcodebuild -project YuTrack.xcodeproj -scheme YuTrack -destination 'generic/platform=iOS Simulator' -configuration Debug build
```

`swiftc -parse` reicht **nicht** – es prüft nur Syntax und findet weder fehlende Imports noch
Typfehler. Wenn der Build fehlschlägt: reparieren und erneut bauen, nicht mit „müsste kompilieren"
abliefern.

**Den Simulator nicht starten und nicht fernsteuern** – auch nicht zum Verifizieren. Paul prüft das
Verhalten selbst. Was sich nur zur Laufzeit zeigt (Tastatur, Animationen, Layout), wird als Annahme
benannt, statt es durchzuspielen. Reine Logik lässt sich stattdessen isoliert per `swift <datei>.swift`
gegen echte Eingaben laufen – das ist der bevorzugte Weg für Parser, Formatierung und Berechnungen.

## Architektur

### SwiftData

- Ein einziger Container: `YuTrackModelContainer.shared` in [YuTrackApp.swift](YuTrack/YuTrackApp.swift).
  **Jedes neue `@Model` muss dort ins `Schema` eingetragen werden**, sonst crasht die App beim Start.
- **CloudKit ist aus, ueberall** (seit 13.09.2026). Der letzte Speicher daran -- `default.store`
  mit `UserSettings` und `ReceiptMerchantRule` -- liess sich mit dem Schema der geteilten Finanzen
  nicht mehr migrieren (`UNIQUE constraint failed: ANSCKRECORDMETADATA`), und die App kam gar
  nicht mehr hoch; seine Spiegelung hielt ausserdem beim Start sekundenlang den Hauptthread. Die
  Einstellungen liegen jetzt in `settings.store` (`cloudKitDatabase: .none`), herueberkopiert von
  `SettingsStoreMigration` -- **per SQLite**, nicht per Core Data, denn genau das Oeffnen des alten
  Speichers ist es, was nicht mehr geht. Die alte Datei bleibt liegen und wird nie mehr geoeffnet;
  wer einen weiteren Umzug aus ihr braucht, liest sie mit `SQLiteReader`.
  Die alten CloudKit-Regeln bleiben als Konvention bestehen, weil der Code darauf gebaut ist:
  jede Property entweder **optional** oder mit **Default-Wert**, **keine** `@Attribute(.unique)`,
  to-many-`@Relationship` optional.
  Damit die Aufrufstellen davon nichts merken, liegt die Beziehung als `…Value: [X]?` und daneben
  steht eine berechnete `[X]`-Sicht (`categories`, `rules`, `lists`, `items`, `attachments`) –
  dasselbe Muster wie `appearanceValue` in `UserSettings`. Neue to-many-Beziehungen genauso anlegen.
  **`cloudKitDatabase: .none` muss im Rückfall ausdrücklich stehen**: ohne Angabe nimmt SwiftData
  `.automatic` und schaltet CloudKit ein, sobald die iCloud-Berechtigung vorhanden ist – der
  Rückfall wäre dann keiner.
  **Eindeutigkeit erzwingt der Code**, weil `.unique` fehlen muss, nach dem Muster von
  `DailyCalorieTargetLog.upsert`. Sync kann Duplikate erzeugen, sobald ein zweites Gerät
  dazukommt – die Aufräumschritte sind deshalb idempotent und dürfen nicht in einen einmaligen
  Zweig wandern. `ShoppingDataMigrations.removeDuplicateSingletons` deckt `UserSettings` ab;
  `deduplicateShoppingListsAndItems` und `deduplicateCategories` laufen bei jedem Start **und**
  bei jedem Wechsel in den Vordergrund (`ContentView`), weil der Abgleich auch bei laufender App
  Doppel nachliefert.
  **Das Kriterium hängt am Typ**: Listen und Artikel werden nach `id` verglichen – zwei Artikel
  gleichen Namens sind ein normaler Einkaufszettel („2x Brot"). Kategorien dagegen nach dem
  **Namen** (`TransactionCategory` global, `ShoppingCategory` je Layout): ein neues Gerät findet
  beim ersten Blick in die Finanzen noch keine Kategorien, seedet die Standardliste und bekommt
  kurz darauf dieselben Namen aus iCloud – mit anderen UUIDs. Nach `id` verglichen ist keines
  dieser Paare ein Duplikat, und genau deshalb blieben sie stehen.
  **Welche Kopie überlebt, muss auf jedem Gerät dieselbe sein.** `indicesToRemove` sortiert
  deshalb nach Rang *und* danach nach `id` – ohne diesen zweiten Schlüssel behält Gerät A die eine
  und Gerät B die andere Kopie, und nach dem nächsten Abgleich sind beide weg. Die Funktion ist
  bewusst rein und ohne SwiftData, damit sich genau das isoliert prüfen lässt.
  **Ein Schemawechsel migriert jede Datei des Containers**, auch die, deren Modelle sich nicht
  geaendert haben -- die Speicherdatei traegt den Hash des ganzen Modells. Deshalb traf der
  Zusatz der Gruppenmodelle den Einstellungs-Speicher, obwohl dort nichts dazukam.
- **Eindeutigkeit ohne `.unique`** erzwingt der Code, nicht das Schema – Vorlage ist
  `DailyCalorieTargetLog.upsert(calories:for:in:)`: per `FetchDescriptor` suchen, den ältesten Treffer
  behalten, alle weiteren löschen, sonst neu einfügen. Wer solche Datensätze anschließend in ein
  `Dictionary` legt, nimmt `uniquingKeysWith:` – **nie** `uniqueKeysWithValues:`, das crasht bei
  Duplikaten.
- Views greifen über `@Query` zu und filtern in berechneten Properties (`items`, `categories`, …).
  Für frisch eingefügte Objekte reicht `@Query` nicht – dort explizit `context.fetch(...)`
  (siehe Kommentar in `ShoppingLayoutRefiler`).
- Migrationssicherheit: neue Properties mit Default-Wert oder optional anlegen.
- **Wert-Migrationen** (nicht Schema, sondern falsch geschriebene Altdaten) laufen über
  [ShoppingDataMigrations.swift](YuTrack/ShoppingDataMigrations.swift), aufgerufen in `YuTrackApp.init()`
  vor dem ersten Screen. Neuer Schritt = Funktion schreiben, `installedVersion < n`-Zweig ergänzen,
  `currentVersion` hochzählen. Schritte müssen idempotent sein.

### Geteilte Einkaufslisten

Laeuft ueber das Konto und Supabase, siehe [Abgleich der Einkaufslisten mit dem
Server](#abgleich-der-einkaufslisten-mit-dem-server). Freigegeben wird ueber einen Einladungslink
im Titelmenue der Liste ("Freigabe verwalten"); dort stehen auch die Mitglieder samt Rolle.

**Alles zu einer Liste steht in `ShoppingListManagementView`** ("Liste verwalten"): Emoji und Name
oben, darunter das Layout (beides nur fuer Eigentuemer und Admins), die eigene Finanzkategorie
(die haengt am Geraet und reist nicht mit), die Einladungen als **Unterseite** -- sie werden selten
gebraucht, wer dabei ist viel oefter -- die Mitglieder, und ganz unten der Weg hinaus.

**Beigetreten wird beim Anlegen einer Liste**, nicht ueber einen eigenen Bildschirm: der Weg
hinein ist derselbe Wunsch wie "neue Liste", und ein zweiter Knopf in der Uebersicht haette den
haeufigen Fall um einen Tap verlaengert. Ob dort ein Code oder ein Link landet, ist egal --
beides geht durch `InviteCode.extract` (rein und per `swift` pruefbar). Danach fuehrt der Weg
direkt in die beigetretene Liste: `join` gibt ihre Kennung zurueck, und weil sie erst nach dem
Abgleich im Speicher steht, merkt sich die Uebersicht sie so lange (`pendingSelectionID`) --
`@Query` liefert sie nicht im selben Moment nach.

**Die frühere Freigabe ueber CloudKit ist entfernt.** Sie lief auf rohem `CKShare` in einem
eigenen iCloud-Container, weil SwiftData kein CloudKit-Sharing kann. Mit dem Umzug des Einkaufs
auf den Server hatte sie keinen Zweck mehr: `ShoppingShare*.swift`, der `YuTrackSceneDelegate`,
`CKSharingSupported` und der zweite iCloud-Container sind weg. **Die Freigabe-Felder am
`ShoppingList`-Modell stehen noch** (`shareZoneName`, `sharePermissionRaw`, …) -- sie zu entfernen
waere eine Schema-Aenderung an einem Speicher, der gerade erst umgezogen ist. Sie werden nicht
mehr gelesen und beim Start geleert (`clearStaleShareState`). Ob eine Liste geteilt ist, sagt
seitdem `ShoppingMemberDirectory`, nicht das Modell.

### Einstellungen

`UserSettings` ist ein Singleton (`id == "singleton"`). Zugriff über `SettingsProvider` (Root) oder ein
lokales `@Query` mit demselben Prädikat. `AppTheme` liefert alle Akzentfarben
(`primaryAccent`, `proteinColor`, `incomeColor`, …) – **Farben immer über das Theme beziehen**, nie
hart `.orange`/`.green` schreiben.

**Einheiten** (`MeasurementSystem`, metrisch/imperial) sind eine reine **Anzeigeschicht**. Gespeichert
bleibt, was erfasst wurde: Körpergewicht in kg, Körpergröße in cm, ein Einkaufs-Item in der Einheit,
die gesagt oder gewählt wurde. Umgerechnet wird erst beim Anzeigen und Eingeben – über
`BodyMeasurement` (Gewicht, Größe) bzw. `ShoppingUnit.converted` (Einkaufsmengen). Damit braucht der
Wechsel keine Migration und verliert keine Genauigkeit.

Views beziehen das System über `@Environment(\.measurementSystem)`; gesetzt wird es einmal in
`ContentView` aus `UserSettings`. Code ohne View (Live Activity, Parser) nimmt
`MeasurementSystem.current` aus den `UserDefaults`, die `ContentView` mitschreibt. **Neue Anzeigen von
Gewicht, Größe oder Einkaufsmengen gehen durch diese Schicht** – kein neues `%.1f kg` im View-Code.

Bewusst **nicht** umgerechnet werden **Nährwerte**: Protein/Fett/Kohlenhydrate, Portionsgrößen und
`gramEquivalent` bleiben in Gramm. Die Nährwertdaten (OpenFoodFacts, Rezepte) rechnen pro 100 g, und
Nährwertangaben sind auch im imperialen Raum in Gramm ausgezeichnet.

### Mitteilungen

Alles an einer Stelle: Einstellungen -> Mitteilungen (`NotificationSettingsView`). Drei Arten --
neue Artikel in einer geteilten Liste, die taegliche Buchungserinnerung, und die Erinnerungen an
wiederkehrende Buchungen.

- **Uhrzeiten stehen als Minuten seit Mitternacht** in `UserSettings`. Ein `Date` traegt ein
  Datum mit, das niemand meint, und waere am naechsten Tag wieder falsch.
- **Der Abzug liegt in den `UserDefaults`** (`NotificationPreferences.current`), geschrieben von
  `ContentView` -- dasselbe Muster wie `MeasurementSystem.current`. Ohne ihn kaeme Code ohne View
  (Abgleich, Erinnerungsplanung) gar nicht an die Einstellung heran.
- **Geplante Termine stehen im System, nicht in der App.** Eine geaenderte Uhrzeit erreicht sie
  nur, wenn sie neu geplant werden -- deshalb laeuft `NotificationScheduler.refresh` beim Start
  **und** nach jeder Aenderung. Angestossen wird es ueber `scheduleRefresh` mit kurzer Ruhe: der
  Zeitwaehler meldet jede Minute, an der man vorbeidreht, und jede davon plante sonst alles neu.
- **Wiederkehrende Buchungen haengen an einer Uhrzeit** (Standard 09:00), nicht mehr an
  Mitternacht: eine Buchung ist auf den Tag datiert, und `startOfDay` stellte die Erinnerung zu,
  bevor sie jemand lesen konnte. Der eingestellte Vorlauf zaehlt von dieser Uhrzeit rueckwaerts.
- **Die taegliche Buchungserinnerung ist genau *ein* wiederholender Termin** (Standard 20:00),
  nicht einer je Tag: iOS stellt nur 64 offene Mitteilungen je App zu, und die wiederkehrenden
  Buchungen belegen davon schon bis zu zwoelf je Vorlage.
- **Gefragt wird nur, wo der Nutzer gerade selbst ueber Mitteilungen entscheidet**: auf diesem
  Bildschirm und beim Anlegen einer Erinnerung (`NotificationAuthorization.request`). Start und
  Abgleich planen still (`isAuthorized`) -- eine Systemabfrage, die aus einem Hintergrundvorgang
  aufspringt, kommt aus dem Nichts.

**Neue Artikel schickt der Server, nicht die App** ([supabase/functions/shopping-push](supabase/functions/shopping-push)).
Der Weg ist bewusst der andere als bei allem sonst hier: Trigger auf `shopping_items` ->
`shopping_push_queue` -> `pg_cron` alle 30 Sekunden -> Edge Function -> APNs.

- **Lokal zuzustellen ging nicht.** Der Abgleich laeuft nur, solange die App vorn ist -- ein
  Geraet mit dunklem Bildschirm erfaehrt nie, dass es etwas zu melden gaebe. Genau dann ist eine
  Mitteilung aber ueberhaupt etwas wert. Es gibt deshalb **keinen** lokalen Weg mehr daneben:
  zwei Wege, die dieselbe Sache melden, sind zwei Mitteilungen.
- **Die Ruhezeit steckt in der Funktion, nicht im Takt**: eine Liste wird erst genommen, wenn ihr
  **juengster** Artikel 60 Sekunden alt ist. Ein Zeitgeber je Liste, den jeder weitere Artikel
  nach hinten schiebt -- nicht einer je Artikel. Der Takt ist mit 30 Sekunden kuerzer als die
  Ruhezeit, sonst kaeme die Mitteilung bis zu einer Minute zu spaet.
- **Vermerkt wird immer, auch wenn der Versand scheitert.** Sonst liefe ein dauerhaft kaputtes
  Geraetetoken alle 30 Sekunden erneut durch und schickte allen anderen dieselbe Mitteilung noch
  einmal. Die Liste selbst bleibt ohnehin die vollstaendige Wahrheit.
- **Und vermerkt wird ueber die Kennungen der Zeilen, nicht ueber "alles bis zum juengsten
  Zeitpunkt".** `created_at` hat in Postgres Mikrosekunden, `Date.parse` schneidet auf
  Millisekunden ab -- der so gebildete Grenzwert liegt **vor** der juengsten Zeile, und genau die
  blieb offen: sie ging bei jedem Takt erneut hinaus und stand im naechsten Stapel noch einmal
  mit drin ("Brot, Kuchen, Gurken und weitere", obwohl Brot laengst gemeldet war). Die Kennungen
  gehen in Haeppchen von 100 hinaus, sonst wird die URL zu lang. Was dabei nicht vermerkt werden
  konnte, steht als Zahl in der Antwort -- eine offene Zeile meldet sich sonst nur beim Nutzer
  und nirgends im Log.
- **Der Trigger haengt am `insert`**, nicht am `update`: ein Upsert, der eine vorhandene Zeile
  trifft, ist ein Update -- sonst meldete jedes Abhaken den Artikel noch einmal.
- **Eigene Artikel meldet niemand zurueck**, dieselbe Regel wie bei den ungelesenen Artikeln --
  hier je Empfaenger ausgewertet: wer zu zweit gleichzeitig schreibt, hoert nur vom anderen.
  `batch.ts` und `text.ts` sind rein und ohne Netz, `node` fuehrt sie direkt aus.
- **Der Satz entsteht auf dem Server**, samt seinen beiden Sprachen -- die App ist in diesem
  Moment zu und kann nichts uebersetzen. Deshalb liegt das Sprachpaar in `text.ts`; es muss zum
  String-Katalog passen, ist aber nicht dasselbe. Mehr als drei Artikel werden nicht aufgezaehlt
  ("Brot, Äpfel, Eier und weitere").
- **Der Schalter je Liste steht an `shopping_list_members`**, nicht am Geraet: der Server
  entscheidet, an wen er schickt, und ein Geraet, das erst beim Empfangen schweigt, ist zu spaet.
  Geschrieben wird er ueber `set_shopping_list_notifications` und nicht ueber eine Richtlinie --
  an dieser Tabelle darf sonst nur ein Admin schreiben, und ein zweiter Schreibweg fuer die eigene
  Zeile waere zugleich ein Weg, sich selbst eine andere Rolle zu geben. Der **globale** Schalter
  haengt dagegen am Geraetetoken: welche Mitteilungen hier ankommen, entscheidet man auf diesem
  Geraet.
- **Ein Geraetetoken gilt nur in einer Umgebung**: aus Xcode die Sandbox, aus TestFlight und App
  Store die Produktion. Am falschen Host antwortet APNs mit `BadDeviceToken` und sonst nichts.
  Die App liest die Umgebung aus dem eingebetteten Provisioning-Profil -- dieselbe Quelle wie
  `SiriEntitlement`.
- **Das Provider-Token liegt in der Datenbank** (`apns_provider_token`). Apple weist ein zu
  haeufig erneuertes mit `TooManyProviderTokenUpdates` ab; die Funktion laeuft in kurzlebigen
  Isolaten, ein Zwischenspeicher im Prozess erzeugte bei jedem kalten Start ein neues. Erzeugt
  wird es ausserdem erst, wenn wirklich etwas zu senden ist.
- **Das Token wird beim Abmelden entfernt** (`forget_push_token`, **vor** dem Beenden der
  Sitzung): danach gibt es keins mehr, mit dem sich die Zeile noch loeschen liesse -- und der
  Vorige bekaeme weiter Mitteilungen auf ein Geraet, das ihm nicht mehr gehoert. Registriert wird
  ueber `register_push_token`, weil dasselbe Token das Konto wechseln kann und die alte Zeile dann
  noch dem vorigen gehoert.
- **Ohne `UNUserNotificationCenterDelegate` zeigt iOS eine Mitteilung nicht an, solange die App
  vorn ist.** `YuTrackNotificationPresenter` gibt sie frei; still bleibt sie nur fuer die Liste,
  auf die man gerade schaut. Getippt fuehrt sie ueber denselben Deep Link wie die Widgets in die
  Liste -- die beiden Schluessel dafuer stehen in `NotificationPayload` **und** in den Nutzdaten
  der Edge Function; wer einen umbenennt, muss ihn dort mit umbenennen.
- **Der Ausweis des Taktes ist ein eigenes Geheimnis**, nicht der Projektschluessel: was den
  Aufruf der Funktion erlaubt und was die Datenbank oeffnet, sind zwei verschiedene Dinge -- so
  geht ein Wechsel des Schluessel-Schemas den Takt nichts an. Er steht im Vault
  (`push_cron_secret`) und nicht in der Migration, denn die liegt im Repo, und daneben als Secret
  der Funktion; beide muessen denselben Wert tragen.
- **Die Funktion nimmt einen selbst gesetzten Schluessel** (`YUTRACK_SUPABASE_SECRET_KEY`) und
  nicht das eingespritzte `SUPABASE_SERVICE_ROLE_KEY`. Das Projekt benutzt die neuen Schluessel
  (`sb_publishable_…` in der App, `sb_secret_…` hier); unter dem alten Namen hinterlegt die
  Plattform den abgeloesten Legacy-Schluessel -- vorhanden, solange er nicht abgeschaltet ist, und
  danach still wertlos. Ein Secret-Name, der mit `SUPABASE_` beginnt, laesst sich ohnehin nicht
  setzen.

### Apple Health

Zwei Richtungen, zwei Zustaendige: `HealthProfileService` **liest** (Gewicht, Groesse, Alter,
Geschlecht), `HealthExportService` **schreibt** (Kalorien, Protein, Fett, Kohlenhydrate je
`FoodLog`, dazu jedes selbst erfasste Gewicht). Das Schreiben ist ausdrueckliche Wahl des Nutzers
(`UserSettings.healthExportEnabled`, Einstellungen -> Health App) und braucht neben der
HealthKit-Berechtigung `NSHealthUpdateUsageDescription` in den **Build-Settings** -- nicht von Hand
in `InfoPlist.xcstrings`, sonst fehlt der Text im Bundle.

- **Gewicht mit `source == "Health"` geht nie zurueck.** Es kam von dort; zurueckgeschrieben
  entstuenden fremde Messungen als eigene Datensaetze.
- **Gewicht mit `source == "Health"` geht auch nie auf den Server.** HealthKit-Daten gehoeren
  nicht auf fremde Server (App-Review 5.1.3), und jedes Geraet liest sie ohnehin selbst aus
  Health. `NutritionSyncEngine.syncableWeightLogs` nimmt sie aus dem Abgleich; frueher
  hochgeladene bekommen so den Grabstein, empfangene werden nicht angelegt.
- **Was geschrieben wird, entscheidet ein Fingerabdruck** (`HealthExportPlanner`, rein und per
  `swift` pruefbar), gespeichert als `healthSyncFingerprint` am jeweiligen Log. Ohne ihn muesste
  jeder Abgleich den ganzen Bestand neu schreiben, und ein geaenderter Eintrag bliebe in Health der
  alte. Die erlaubten Datenarten stecken mit im Fingerabdruck: erlaubt der Nutzer spaeter
  zusaetzlich Protein, laufen die Eintraege dadurch noch einmal durch den Export.
- **Ein leeres Leseergebnis heisst "unbekannt", nicht "nichts vorhanden".** HealthKit beantwortet
  eine verweigerte Leseerlaubnis mit einer leeren Antwort statt mit einem Fehler; wer daraus
  "alles weg" ableitet, loescht den Health-Bestand der App. `presentInHealth == nil` schaltet
  deshalb das Loeschen ab und laesst nur das Schreiben laufen.
- **Ersetzt statt verdoppelt** wird ueber `HKMetadataKeySyncIdentifier` (die Log-UUID plus Art) und
  `HKMetadataKeySyncVersion`; beide muessen zusammen gesetzt sein, sonst lehnt HealthKit den Save ab.
- Der volle Abgleich inklusive Loeschen laeuft beim **Start** (`verifyingHealthContents: true`), weil
  er den eigenen Health-Bestand einmal ganz liest. Beim Wechsel nach vorn und in den Hintergrund
  laeuft nur das Schreiben.

### Breite Schirme (iPad)

Zwei Bereiche teilen sich auf dem iPad im Querformat in zwei Spalten, statt untereinander zu
liegen: **Finanzen** (Uebersicht links, Buchungen rechts) und **Kalorien** (Auswertungen links,
Ernaehrungsprotokoll rechts). Beide benutzen dieselbe Mechanik und dieselbe Schwelle.

- **Die Entscheidung haengt an der gemessenen Breite, nicht allein an der Size Class**
  (`horizontalSizeClass == .regular && availableWidth >= 820`, gemessen ueber `onGeometryChange`).
  Ein schmales Splitview ist ebenfalls `.regular` und haette dort zwei Spalten von je 200 Punkten
  bekommen.
- **Was schmal hinter einem Tipp liegt, ist breit einfach da.** In den Kalorien heisst das: die
  Zeile "Ernaehrungsprotokoll" erscheint **nur** im schmalen Layout -- eine Zeile, die auf etwas
  Sichtbares zeigt, ist ein Weg ins Nichts. `MealJournalView` bekommt dafuer `isEmbedded` und
  laesst dann seinen eigenen Navigationstitel weg, sonst ueberschriebe er den der Ansicht darum
  herum.
- **Die Suchleiste zum Hinzufuegen gibt es genau einmal.** Sie haengt an `isJournalActive`, das
  ein `onAppear` des Protokolls setzt -- im breiten Layout kommt `!isWideLayout` ausdruecklich
  dazu, sonst stuenden beide Leisten fuer einen Moment nebeneinander, bis das `onAppear` gelaufen
  ist.
- Die Bausteine liegen als einzelne Properties vor (`content`, `overviewSections`, `journal`) --
  in einem Body verschachtelt steigt der Typechecker aus, siehe die Notiz dazu weiter unten.

### Fluessigkeit

Die App ruckelte beim Scrollen und beim Wechseln der Bereiche. Drei Ursachen, alle vom selben
Muster: Arbeit, die an der Anzeige haengt statt an einer Aenderung.

- **Teure Auswertungen gehoeren nicht in eine berechnete Property.** Swift merkt sich nichts: jede
  Referenz rechnet neu, und ein Body nennt so etwas leicht ein Dutzend Mal.
  `NutritionTargetsFingerprint.make` laeuft ueber **jeden** Gewichts- und Mahlzeiteneintrag -- bei
  ein paar tausend Gewichten war das ein Vielfaches der noetigen Arbeit, und zwar je Bild. Gehalten
  wird das Ergebnis jetzt in `@State` und nur bei echter Aenderung neu gerechnet (`.task(id:)` mit
  einem Zaehler aus `ModelContext.didSave` plus dem Tageswechsel) -- dasselbe Muster wie
  `FinanceAggregateStore`. Wer eine weitere solche Auswertung baut, baut sie so.
- **Nur speichern, wenn es etwas zu speichern gibt** (`guard modelContext.hasChanges` in allen drei
  `persist`). An `ModelContext.didSave` haengt viel: die Finanz-Aggregate rechnen neu, saemtliche
  `@Query` werden entwertet, und `pushLocalChanges` bildet Fingerabdruecke ueber den **gesamten**
  oertlichen Bestand. Der Takt laeuft alle acht Sekunden und hat meistens nichts anzuwenden --
  bedingungslos gespeichert kostete das genau diese Arbeit im Leerlauf.
- **Der Upload wird zusammengefasst**, nicht je Speicherung ausgefuehrt (350 ms Ruhe in
  `ContentView`). Beim Tippen in der Einkaufsliste speichert die App mehrmals je Sekunde, und jeder
  dieser Durchgaenge lief einzeln ueber den ganzen Bestand. Die Ruhe ist kuerzer als das Auge und
  laenger als die Autosave; "sofort hinaus" bleibt damit erhalten.
- **Ein Rueckfallwert darf nie festgeschrieben werden.** `saveTodayCalorieTargetSnapshot` haengt an
  `onAppear` und lief damit, **bevor** die Auswertung gerechnet hatte -- es haette die 2000 kcal des
  Rueckfalls in die abgeglichene Historie geschrieben. Wer eine Auswertung von "sofort gerechnet"
  auf "gehalten" umstellt, muss jede Stelle pruefen, die ihr Ergebnis **schreibt**.
- **Der Takt arbeitet nur, wenn sich etwas bewegt hat** (`SyncPassMarks`). Vorher ging jeder
  Takt -- alle acht Sekunden -- ueber den gesamten oertlichen Bestand jeder Art: holen,
  Fingerabdruecke bilden, planen. Bei knapp dreitausend Gewichten waren das 100 bis 200 ms auf
  dem Hauptthread, sichtbar als Ruckler auch in den Einstellungen. Jetzt vergleicht jede Art
  zwei Dinge: eine Signatur der Serverzeilen (Kennung, `updated_at`, `deleted_at`, unabhaengig
  von der Reihenfolge) und die Generation der oertlichen Speicherungen dieser Art. Sind beide
  wie beim letzten abgeschlossenen Durchgang, faellt der Durchgang aus. **Ein Durchgang mit
  Fehler zaehlt nicht als abgeschlossen** (`failureCount`), sonst wuerde ein gescheitertes
  Hochladen erst beim naechsten Anlass wiederholt. `pushLocalChanges` prueft dasselbe je Art --
  ein Tastendruck in der Einkaufsliste bildet keine Fingerabdruecke mehr ueber Buchungen.
- **Was sich hier geaendert hat, sagt `LocalChangeLog`.** `ModelContext.didSave` traegt in
  `userInfo` die Schluessel `inserted`, `updated`, `deleted` mit je `[PersistentIdentifier]` --
  gepruefte Tatsache auf diesem SDK, nicht die `rawValue`s von `NotificationKey`; und ein
  `save()` ohne Aenderungen meldet gar nichts. `ModelSaveChanges` liest das, und eine Meldung
  ohne lesbare Kennungen gilt als "alles geaendert" -- die sichere Richtung. Die Ansichten
  fragen dieselbe Stelle: `FinanceView` zaehlt nur Speicherungen der Finanzmodelle,
  `CalorieView` und die Ernaehrungsseite der Einstellungen nur die der Kalorien samt Profil.
  Wer eine weitere Auswertung an `didSave` haengt, filtert so.
- **Inhaltsabdruecke von Dateien werden gehalten** (`BlobDigestCache`, je `persistentModelID`).
  Belege und Artikelbilder wurden bei jedem Takt vom Datentraeger gelesen und gehasht -- ein
  paar Dutzend Megabyte alle acht Sekunden fuer nichts. Ungueltig wird ein Eintrag nur, wenn
  genau dieser Datensatz gespeichert wurde; die Datei selbst wird erst gelesen, wenn sie
  hinausgeht.
- **Hex ohne `String(format:)`** (`ShoppingSyncFingerprint.hex`). Der Formatierer kostete je
  Abdruck das Dreissigfache des Hashens -- 130 ms je Durchgang ueber viertausend Datensaetze,
  4 ms ohne ihn. Die Zeichen sind dieselben, der geeinigte Stand bleibt gueltig.
- **Vor dem Holen fragt eine Sonde** (`RemoteReplica`): nur Kennung und Zeitstempel der Zeilen
  ab dem juengsten bekannten Stand (`gte`, nicht `gt` -- der Server rechnet in Mikrosekunden,
  die App liest Millisekunden). Kommt dieselbe Handvoll zurueck, gelten die gehaltenen Zeilen
  weiter, und die Tabelle wird nicht noch einmal geholt und zerlegt. Finanzen und Kalorien
  gehen so; der Einkauf holt weiter ganz, er ist klein und haengt an Listen und Mitgliedern.
- **Profilbilder der anderen kommen nur, wenn sich ihr Profil bewegt hat.** Der Pfad bleibt bei
  einem neuen Bild derselbe, also entscheidet `profiles.updated_at` -- dafuer gibt es jetzt den
  Trigger `profiles_touch`. Vorher lud jeder Takt jedes fremde Bild aufs Neue.
- **Das Verzeichnis schreibt nur, was sich geaendert hat** (`ShoppingMemberDirectory.update`).
  Es wird alle acht Sekunden neu gefuellt, und jede Zuweisung an eine beobachtete Property
  laesst alle Zeilen mit Avataren neu zeichnen -- auch mit denselben Leuten und Bildern. Der
  Avatar haelt sein `UIImage` in `@State`: eines aus den Bytes im Body ist bei jedem Zeichnen ein
  neues und wird jedes Mal neu dekodiert.
- **Was laenger als ein Bild dauert, steht im Log** (`MainThreadCost.measure`): die oertlichen
  Teile des Abgleichs melden sich ab 16 ms mit `[YuTrack] Abgleich … ms auf dem Hauptthread`.
  Ein Ruckler ist sonst nur zu sehen und nirgends zu lesen.

### Feature-Landkarte

| Bereich | Einstieg | Kernlogik |
|---|---|---|
| Einkauf | `ShoppingListsHomeView` → `ShoppingListView` | `ShoppingCategoryResolver`, `ShoppingLayoutRefiler`, `ShoppingItemParser` |
| Geteilte Listen | `ShoppingShareView` | `ShoppingShareSyncService`, `ShoppingShareCoordinator`, `ShoppingShareRecords` |
| Community Layouts | `ShoppingLayoutsView` → `CommunityLayoutsView` | `CommunityLayoutService`, `SupabaseCommunityLayoutService` |
| Finanzen | `FinanceView` → `AddTransactionView` | `RecurringTransactionService`, `FinanceImportService` |
| Finanzen teilen | `FinanceGroupsView` → `FinanceGroupDetailView` | `FinanceGroupLedger`, `FinanceGroupSyncEngine`, `FinanceGroupMirror` |
| Kalorien | `CalorieView` → `MealJournalView` → `FoodMacroDetailView` | `FoodProductLookup`, `NutritionTargets`, `NutritionImportService` |
| Einstellungen | `SettingsView` | Import, Kategorien, wiederkehrende Buchungen, Design |
| Sperre Finanzen | `FinanceLockGate` | `FinanceLockController`, `FinanceLockMethod` |
| Bezahlte Funktionen | `ProGate` → `ProPaywallView` | `EntitlementController`, `ProStore`, `PaidFeature`, `is_pro_user`, `supabase/functions/app-store` |
| Mitteilungen | `SettingsView` → `NotificationSettingsView` | `NotificationPreferences`, `NotificationScheduler`, `PushRegistration`, `supabase/functions/shopping-push` |
| System-Integration | `AddShoppingListItemIntent.swift`, `FinanceShortcutIntents.swift`, `ShoppingLiveActivity*.swift`, `YuTrackWidgets/` | `WalletTransactionImport` (Wallet-Automation) |
| Homescreen-Widgets | `YuTrackWidgets/CalorieWidget.swift`, `ShoppingWidget.swift` | `WidgetSnapshot.swift` (je Target einmal) |

Datenmodell-Besonderheiten Einkauf: `ShoppingLayout` (Ladenlayout) → `ShoppingCategory` + `ShoppingCategoryRule`;
`ShoppingList` referenziert ein Layout. Ein `ShoppingListItem` speichert `categoryName` als **String**, der
nur innerhalb seines Layouts gültig ist – beim Layout-Wechsel muss `ShoppingLayoutRefiler` laufen.

### Ungelesene Artikel (Einkauf)

In der Listenuebersicht traegt eine Liste eine Zahl, wenn seit dem letzten Hinschauen jemand
**anderes** offene Artikel hinzugefuegt hat (`ShoppingUnread`, rein und per `swift` pruefbar).

- **Der Stand gehoert zum Geraet, nicht zu den Daten** (`ShoppingUnreadStore` in den
  `UserDefaults`). Gelesen hat man auf diesem Bildschirm, nicht das Konto -- ueber den Server
  gespiegelt haette ein zweites Geraet als gelesen gegolten, wo niemand hingeschaut hat.
- **Eigene Artikel zaehlen nie**, abgehakte auch nicht: man weiss, was man selbst aufgeschrieben
  hat, und wer etwas abhakt, hat es gesehen. Ohne bekannte eigene Kennung wird gar nicht gezaehlt,
  sonst gaelten die eigenen Artikel als fremd, solange der erste Abgleich laeuft.
- **Eine nie geoeffnete Liste ist nicht voller Ungelesenem, sondern neu**: `seedIfNeeded` setzt
  beim ersten Kontakt den Stand auf jetzt. Ohne das truege nach dem ersten Start jede Liste eine
  Zahl.
- Gesehen wird beim Oeffnen **und** nach dem Abgleich in der offenen Liste -- was er gerade
  hereingeholt hat, hat man beim Hinschauen ebenfalls gesehen.
- **Steht etwas Neues an, sagt die Uebersicht wer und wie viel** ("Paul hat 3 Artikel
  hinzugefuegt") statt Layout und Freigabe -- die sagen in diesem Moment nichts, wonach jemand
  gefragt haette. Zusammengesetzt wird der Satz in `ShoppingUnreadSummary` und nicht in der View:
  dort gehen Einzahl und Mehrzahl auseinander, und das laesst sich so isoliert pruefen. Die
  haeufigste Person steht vorn, bei Gleichstand alphabetisch -- sonst haengt die Zeile an der
  Reihenfolge im Speicher und sieht bei jedem Hinschauen anders aus.
- **"Geteilt mit N Personen" zaehlt die anderen, nicht alle** (`otherParticipantCount`): zu
  zweit ist eine Liste mit **einer** Person geteilt. Man selbst zaehlt nicht zu denen, mit denen
  man teilt.
- **In der offenen Liste stehen genau diese Artikel leicht eingefaerbt.** Gefaerbt wird gegen den
  Stand, mit dem der Bildschirm **geoeffnet** wurde (`unreadSince`), nicht gegen den laufenden --
  der wird beim Hinschauen sofort fortgeschrieben, und die Faerbung waere im selben Moment wieder
  weg. Beim naechsten Hinschauen ist sie es dann auch.
  **Zahl und Faerbung fragen dieselbe Regel** (`ShoppingUnread.isUnread`): zwei Regeln, die
  auseinanderlaufen koennen, waeren eine Zahl fuer Artikel, die nirgends hervorstechen.
  Die Faerbung ist schwaecher als die fuer waehrend des Einkaufs nachgetragene Artikel und traegt
  keinen Balken -- das bleibt das dringendere Signal.

### Punkte an den Reitern und Zahlen an den Gruppen

Dieselbe Frage wie bei den Listen, fuer die Gruppenbuchungen: was hat jemand anderes angelegt,
seit ich zuletzt in der Gruppe war? `FinanceGroupUnreadStore` haelt den Stand je Gruppe in den
`UserDefaults` (Geraet, nicht Konto -- dieselbe Begruendung wie bei `ShoppingUnreadStore`), die
Regel ist **dieselbe** (`ShoppingUnread.isUnread` ueber `FinanceGroupUnread`): eigene Buchungen
zaehlen nie, und eine nie geoeffnete Gruppe ist neu, nicht voller Ungelesenem (`seedIfNeeded`).

- **Die Zahl steht an der Zeile "Gruppen" in der Finanzuebersicht, je Gruppe in der
  Gruppenuebersicht und an den angepinnten Zeilen** (`UnreadCountBadge`, dieselbe Kapsel wie an
  den Listen). In der Gruppe sind die neuen Buchungen leicht eingefaerbt -- gegen den Stand
  beim **Oeffnen** (`unreadSince`), wie in der Liste; Zahl und Faerbung fragen dieselbe Regel.
- **Der Punkt am Reiter** (Einkauf, Finanzen) kommt aus `UnreadIndicators`: einmal gerechnet
  und gehalten, neu nur, wenn ein Abgleich etwas **angewendet** hat (`modelContext.hasChanges`
  vor dem Speichern in beiden Motoren) oder jemand etwas gesehen hat (Uebersicht, Gruppe). Ein
  Punkt, keine Zahl -- die Zahl steht drinnen. `Tab.badge(Text(""))` laesst das System den
  kleinen Kreis zeichnen; `nil` nimmt ihn weg. **Die Farbe setzt `TabBadgeAppearance`**
  (`ContentView`): SwiftUI hat dafuer keinen Modifier, und Systemrot passte nicht zum Akzent. Der
  Erscheinungs-Proxy allein reichte nicht -- er gilt nur fuer Leisten, die danach entstehen --,
  deshalb bekommen die Leisten in den offenen Fenstern die Farbe direkt, und zwar bei jedem
  Themenwechsel **und** immer, wenn ein Punkt erscheint (`TabBadgeTint`). Die vorhandene
  Erscheinung wird dabei kopiert und ergaenzt, nicht ersetzt: eine frische stellte das Aussehen
  der Leiste mit um.
- **In der Gruppenuebersicht ersetzt die Kapsel den Kassenstand**, sie steht nicht daneben --
  beides in einer Zeile war zu viel, und die Kasse steht in der Gruppe selbst. **Offene
  Buchungen tragen den Akzent, nicht die Ausgabenfarbe**: Rot las sich als Fehler.

### Neue Artikel im laufenden Einkauf

Traegt jemand anderes waehrend eines laufenden Einkaufs etwas nach, steht die Zeile farbig
hinterlegt und mit einem Balken am linken Rand.

- **Der Einkauf merkt sich, wann er begonnen hat** (`ShoppingSessionStore.startedAt`). Ohne diesen
  Zeitpunkt liesse sich ein Nachtrag nicht von den uebrigen Artikeln unterscheiden.
- **`createdAt` kommt beim Empfangen vom Server**, nicht von der Ankunft hier -- sonst gaelte beim
  ersten Empfangen einer Liste jeder Artikel als eben erst hinzugefuegt.
- **Eigene Artikel bleiben ungefaerbt**, abgehakte auch: man weiss, was man selbst aufgeschrieben
  hat, und wer abhakt, hat gesehen. Dieselbe Regel wie bei den ungelesenen Artikeln.
- **Und dieselbe beim Profilbild am Zeilenende**: es steht nur an fremden Artikeln. Der Avatar
  sagt "das war jemand anderes" -- an einer Reihe eigener Zeilen sagte er nichts und nahm Platz.
  **In der Detailansicht steht der Urheber trotzdem**, auch wenn man es selbst war ("Du"): die
  Zeile soll ruhig bleiben, das Detail vollstaendig sein. Abschaltbar ist die Anzeige in der
  Zeile ueber Einstellungen -> Einkauf.

### Vorgeschlagene Artikel (Einkauf)

Bei **leerem** Eingabefeld stehen in der Vorschlagsleiste über der Tastatur die Artikel vorn, die
nach der Kaufhistorie gerade wieder fällig sind – dahinter wie bisher die häufigsten. Sobald etwas
im Feld steht, zählt nur noch die Übereinstimmung mit der Eingabe.

- **Die Historie ist ein eigener Datensatz je Hinzufügen** (`ShoppingPurchaseEvent` in
  [ShoppingPurchaseHistory.swift](YuTrack/ShoppingPurchaseHistory.swift)) – SwiftData führt keine
  Tombstones, und `finishShoppingMode` löscht die abgehakten Artikel, es gäbe sonst nichts mehr,
  woraus sich ein Rhythmus ablesen ließe. Geschrieben wird sie an **jedem lokalen** Weg, der einen
  Artikel anlegt (`addSingleItem`, `AddShoppingListItemIntent`, `ShoppingSiriTaskWriter`,
  „Auf die Einkaufsliste" im Kalorienteil) – wer einen weiteren baut, ruft
  `ShoppingPurchaseHistory.record(name:listID:in:)` mit auf. **Nicht** aus `ShoppingShareSync`
  heraus: ein Gerät, das eine geteilte Liste zum ersten Mal empfängt, würde sonst die ganze Liste
  als „heute gekauft" verbuchen.
- **Ereignisse gehören zu einer Liste** (`listID`) und werden nur dort ausgewertet – der Rhythmus
  des Wocheneinkaufs sagt nichts über die Baumarktliste. Beim Löschen einer Liste räumt
  `deleteEvents(forListID:in:)` auf; der Datensatz hängt bewusst an keiner Beziehung, damit er
  CloudKit nicht in die Quere kommt.
- **Die Bewertung ist reine Logik** (`ShoppingDueSuggestionRanker` in
  [ShoppingDueSuggestions.swift](YuTrack/ShoppingDueSuggestions.swift)) und lässt sich isoliert per
  `swift` gegen Beispiele laufen: Median der Abstände als Rhythmus, logistische Kurve um diesen
  Abstand als Fälligkeit, dazu Abschläge für wenige Belege und unregelmäßige Abstände. Zwei Teile
  sind kein Beiwerk: Käufe innerhalb eines halben Tages zählen als **ein** Einkauf (sonst stünde
  eine Null in den Abständen), und was länger als das Dreifache seines Rhythmus aussteht, klingt ab
  (sonst stünden aufgegebene Gewohnheiten für immer ganz vorn, weil sie am überfälligsten sind).
- **Berechnet wird nur bei leerem Feld.** Die Aufrufstelle in `bottomBar` reicht sonst eine leere
  Liste durch – `ShoppingListView.body` läuft bei jedem Tastendruck, die Auswertung der Historie
  soll das nicht mitmachen.

`ShoppingDefaultsResolver` ist die einzige Quelle für „welche Liste" – für App-Start, Live Activity und
Siri gleichermaßen. Kaskade: explizit übergebene ID (`resolveList(withID:in:)`) → zuletzt benutzte Liste
(`lastUsedListID`, geteilter `UserDefaults`-Key mit dem `@AppStorage` in `ShoppingListsHomeView`) →
älteste Liste → neu angelegte Standard-Liste. Neue Einstiegspunkte müssen ihn benutzen, statt selbst
eine Liste zu suchen.

### Homescreen-Widgets

Die Widgets lesen **nicht** aus SwiftData. Der Store liegt unter
`URL.applicationSupportDirectory` im App-Container und ist fuer die Extension nicht erreichbar; ihn in
den App-Group-Container zu verschieben waere eine Datenmigration und ist bewusst nicht passiert.

Stattdessen schreibt die App einen kleinen JSON-Schnappschuss (`YuTrackWidgetSnapshot`) in die
geteilten `UserDefaults` der App-Group `group.Paul-Simon.YuTrack` und ruft
`WidgetCenter.shared.reloadAllTimelines()`. **Beide Targets brauchen die App-Group-Berechtigung** –
`YuTrack.entitlements` und `YuTrackWidgetsExtension.entitlements`.

`YuTrackWidgetSnapshot` steht wie `ShoppingLiveActivityAttributes` **zweimal im Repo**, einmal je
Target ([YuTrack/WidgetSnapshot.swift](YuTrack/WidgetSnapshot.swift),
[YuTrackWidgets/WidgetSnapshot.swift](YuTrackWidgets/WidgetSnapshot.swift)). Beide Deklarationen
muessen feldgleich bleiben; neue Felder deshalb **optional**, sonst zerbricht das Decodieren, solange
Widget und App verschieden alt sind.

Geschrieben wird der Schnappschuss an genau den Stellen, an denen sich Daten ohne offene Oberflaeche
aendern koennen: beim Start und beim Wechsel in den Hintergrund (`ContentView`), aus
`AddShoppingListItemIntent` (Siri) und aus `CompleteShoppingLiveActivityItemIntent` (Sperrbildschirm).
Wer einen weiteren Weg baut, der Essen oder Einkaufsartikel ohne Vordergrund aendert, ruft
`YuTrackWidgetSnapshotWriter.refresh(in:)` mit auf – sonst zeigt das Widget alte Zahlen.

Welche Liste das Einkaufs-Widget zeigt, ist **konfigurierbar** (langer Druck -> Widget bearbeiten):
ohne Auswahl die zuletzt benutzte, sonst eine feste. Der Schnappschuss traegt dafuer `shoppingLists`
mit allen Listen; die Auswahl laeuft ueber `ShoppingWidgetConfigurationIntent` und einen
`EntityQuery`, der **ebenfalls nur den Schnappschuss liest** – die Extension kommt an keine Listen,
solange die App nicht einmal lief. `shopping` bleibt daneben die zuletzt benutzte Liste und ist der
Rueckfall, wenn `shoppingLists` fehlt oder die konfigurierte Liste geloescht wurde.

**„Zuletzt benutzte“ muss eine eigene Auswahlzeile sein.** Ein optionaler `AppEntity`-Parameter
bietet in der Widget-Konfiguration *keine* Leerzeile an – iOS hakt einfach den ersten Eintrag ab.
Deshalb steht `ShoppingWidgetListOption.lastUsed` mit fester Null-UUID als erster Eintrag in
`suggestedEntities()` und wird in `listID` wieder zu `nil` uebersetzt.

**Das Finanz-Widget zeigt nichts, wenn die Finanzen gesperrt sind.** Steht
`UserSettings.financeRequiresBiometrics` auf an, traegt der Schnappschuss `finance.isLocked` und
**keine Zahl** -- weder Saldo noch Budgets. Der Schnappschuss liegt im geteilten Container, den die
Extension jederzeit lesen kann; ein Saldo darin haette die Face-ID-Sperre ausgehebelt, bevor
ueberhaupt ein Widget ihn zeichnet. Das Widget sagt dann "Finanzen gesperrt" und fuehrt in die App.
Ist die Sperre aus, sind die Betraege trotzdem `privacySensitive()`, damit der Sperrbildschirm sie
verdeckt.

Konfigurierbar ist, **was** es zeigt (`FinanceWidgetConfigurationIntent`): der Saldo des laufenden
Monats oder eines der Budgets -- der Saldo als erste Zeile mit fester Null-UUID, aus demselben
Grund wie `ShoppingWidgetListOption.lastUsed`. Die Budgets rechnen mit **ihrem** eingestellten
Zeitraum (`FinanceBudget.activePeriod`), damit das Widget dieselbe Zahl nennt wie der Bildschirm,
auf den es fuehrt. Die Zeitachse endet am Monatswechsel, sonst stuende dort der Saldo des
vergangenen Monats.

Die Quick Actions im Widget sind **Deep Links, keine Intents**: `yutrack://shopping/add` und
`yutrack://shopping/start`, jeweils optional mit `?list=<uuid>`. Geparst wird das in
`ShoppingQuickAction(url:)`; `ContentView` reicht die Aktion an `ShoppingListsHomeView` (navigiert zur
Liste) und `ShoppingListView` (fuehrt sie aus) weiter. **Eine Aktion wird nur von der Liste
ausgefuehrt, deren ID passt** – sonst greift sie die falsche Liste ab, bevor die Navigation steht.

Beide Widgets bedienen zusaetzlich die **Accessory-Familien** (Sperrbildschirm): circular,
rectangular und inline. Dort faerbt das System vibrant ein – die Darstellung darf sich nicht auf
Farbe verlassen, der Theme-Akzent traegt dort nichts.

Neben der Liste ist eine **Aktion** konfigurierbar (`ShoppingWidgetAction`). Sie greift dort, wo nur
*ein* Knopf Platz hat: `systemSmall` und `accessoryRectangular`. In `systemMedium`/`systemLarge`
stehen ohnehin beide Knoepfe, dort bleibt die Einstellung wirkungslos. Die Regel steht an einer
Stelle – `ShoppingWidgetTapTarget` – und gilt fuer Symbol **und** Tap-Ziel gemeinsam: wo der Knopf
sichtbar ist, fuehrt auch der Tap daneben die Aktion aus, sonst oeffnet er nur die Liste. Das haelt
Anzeige und Verhalten zusammen.

**`Button(intent:)` funktioniert im Accessory-Widget nicht.** Ein Knopf mit `OpenURLIntent` wurde auf
dem Sperrbildschirm gezeichnet, reagierte aber auf kein Tippen – `Link` ist dort ohnehin nicht
erlaubt. Auf dem Sperrbildschirm gibt es genau **ein** Tap-Ziel, und das ist `widgetURL`. Deshalb
steht dort nur noch ein Symbol, das die Aktion ankuendigt, keine Knopf-Optik, die etwas verspricht,
was sie nicht halten kann. Fuer echte Knoepfe ausserhalb der App sind die `ControlWidget`s zustaendig.

Die **Quick Actions ausserhalb der App** (Kontrollzentrum, Sperrbildschirm-Tasten, Action-Button)
sind `ControlWidget`s in [YuTrackWidgetsControl.swift](YuTrackWidgets/YuTrackWidgetsControl.swift):
Artikel hinzufuegen, Einkauf starten, Buchung erfassen. Sie fuehren **nichts selbst aus**, sondern
oeffnen per `OpenURLIntent` denselben Deep Link wie die Widget-Knoepfe – die Extension kaeme sonst
weder an den Store noch an die Finanzsperre.

**Jeder neue Weg zu Buchungen bleibt gesperrt, bis die Finanzen offen sind.** `yutrack://finance/add`
setzt nur ein Flag; durchgereicht wird es ueber `gatedAddTransaction(for:)` in `ContentView`, genau
wie `gatedIncomingReceipt`. Ohne das steht die Buchungsmaske ueber dem Sperrbildschirm.

Der Kalorienteil traegt seinen Stichtag (`calories.day`) mit. Die Timeline endet auf dem naechsten
Tageswechsel, und das Widget zeigt nach Mitternacht 0 kcal statt der Zahlen von gestern, bis die App
neu schreibt. Ohne gespeicherten Schnappschuss (frische Installation) zeigen die Widgets einen
Hinweis, **keine** Beispieldaten – `.placeholder` gehoert nur in `placeholder(in:)` und in Previews.

### Siri / App Intents

- Phrasen in `AppShortcutsProvider` **müssen** `\(.applicationName)` enthalten, und pro `AppShortcut`
  lässt sich **genau ein** Parameter als Phrasen-Slot einsetzen. Dieser Parameter braucht eine
  aufzählbare Optionsmenge (`AppShortcutOptionsCollection` über einen `DynamicOptionsProvider`).
  **Freitext kann kein Phrasen-Slot sein** – ein Artikelname wird immer per Rückfrage diktiert.
- Im iOS-26.5-SDK gibt es **keine** Assistant-Schema-Domain für Listen/Erinnerungen. Was Apples
  Erinnerungen-App an freier Spracherkennung kann, ist für uns nicht erreichbar.
- Der Listen-Slot hängt an `ShoppingListEntity` / `ShoppingListEntityQuery`
  ([AddShoppingListItemIntent.swift](AddShoppingListItemIntent.swift)). Wer Listen anlegt, umbenennt
  oder löscht, muss `refreshSiriListVocabulary()` aufrufen – sonst kennt Siri die Änderung erst nach
  dem nächsten App-Start.
- Intent-Parameter, nach denen Siri **nicht** fragen soll, müssen `Optional` sein oder einen `default`
  haben. Ein nicht-optionaler Parameter ohne Default erzeugt bei jedem Aufruf eine Rückfrage.
- **Der diktierte Artikelname läuft durch dieselbe Kette wie das Diktat in der App** –
  `ShoppingKnownItemBuilder` → `ShoppingUtteranceInterpreter.interpret` → ein `ShoppingListItem` je
  Ergebnis. „Kaffee, Marmelade und Gurke“ sind damit drei Artikel und nicht einer, und
  „zwei Kilo Hackfleisch“ trägt Menge und Einheit mit. Nicht wieder auf `itemName` als Namen
  zurückbauen.
  Der Mengen-Parameter des Intents greift nur, wenn genau **ein** Artikel entstand und dabei keine
  Menge gesagt wurde – sonst wäre unklar, auf welchen Artikel er sich bezieht.
- **App-Intent-Phrasen ohne `\(.applicationName)` gibt es nicht**, und der Artikelname bleibt dort
  Sache der Rückfrage – Freitext ist kein Phrasen-Slot. **Für den Satz ohne App-Namen ist deshalb
  nicht der App Intent zuständig, sondern SiriKit**: die Domäne „Listen & Notizen“ liefert
  `INAddTasksIntent` mit fertig getrennten Titeln, ohne Rückfrage und ohne App-Namen
  ([ShoppingSiriTasks.swift](YuTrack/ShoppingSiriTasks.swift)). Beide Wege existieren nebeneinander
  und schreiben über dieselbe Kette – nicht einen durch den anderen ersetzen.
  **Die Siri-Capability setzt eine bezahlte Mitgliedschaft voraus.** Ein kostenloses Team bekommt
  kein Profil damit („Personal development teams … do not support the Siri capability“) – dann
  laesst sich die App gar nicht mehr aufs Geraet ziehen. Faellt die Mitgliedschaft weg, muss
  `com.apple.developer.siri` wieder aus
  [YuTrack.entitlements](YuTrack/YuTrack.entitlements) heraus; der Code bleibt dabei liegen und tut
  nichts, weil iOS ohne Berechtigung keinen `INAddTasksIntent` weiterleitet.

  **Ohne `com.apple.developer.siri` wirft schon `INPreferences` zur Laufzeit** – und zwar als
  ObjC-Exception, die aus Swift nicht zu fangen ist: die App **stürzt ab**, der Build merkt nichts.
  Die Berechtigung steht in [YuTrack.entitlements](YuTrack/YuTrack.entitlements), reicht dort aber
  nicht: sie muss auch im Provisioning-Profil stehen, sonst ist sie zur Laufzeit nicht wirksam.
  Deshalb fragt `SiriEntitlement.isActive` vorher das eingebettete Profil und gibt `INPreferences`
  und `INVocabulary` nur dann frei. **Diese Absicherung nicht entfernen** – ein veraltetes Profil ist
  ein normaler Zustand und darf die App nicht beenden. (`SecTask` wäre der direkte Weg, ist auf iOS
  aber nicht öffentlich.)
  Der Hinweistext gehört wie die anderen als `INFOPLIST_KEY_NSSiriUsageDescription` in die
  Build-Settings, **nicht** von Hand in `InfoPlist.xcstrings`: dort landet er sonst als „stale“ und
  fehlt im gebauten Bundle.
  Vier Dinge hängen daran und dürfen nicht wegfallen: die Berechtigung, `INIntentsSupported` in der `Info.plist`
  (sonst bekommt die App den Intent nie), `application(_:handlerFor:)` im `YuTrackAppDelegate`
  (in-App-Handling ab iOS 14, eine eigene Intents-Extension braucht es dafür **nicht**), und
  `NSSiriUsageDescription`. Die Listennamen gehen als `INVocabulary` raus, sonst trifft
  „auf die Wocheneinkauf-Liste“ die falsche Liste. Die Phrasen liegen als `stringSet` unter **einem**
  Schlüssel in [AppShortcuts.xcstrings](YuTrack/AppShortcuts.xcstrings); wer eine Phrase im Code
  ergänzt, muss sie dort in **beiden** Sprachen an derselben Position nachtragen.
  **Im Siri-Pfad läuft bewusst kein On-Device-Modell** – weder `ShoppingUtteranceInterpreter` zum
  Zerlegen noch `ShoppingCategoryResolver.resolve` zum Einordnen. Siri startet die App im
  Hintergrund und gibt der Antwort nur wenige Sekunden; ein Modellaufruf je Artikel reißt das
  Budget, und Siri meldet dann bloß „Irgendwas funktioniert nicht" – ohne jeden Hinweis auf die
  Ursache. Stattdessen `ShoppingItemParser.parseList` und `resolveSynchronously`; mehrere Artikel
  trennt Siri ohnehin schon selbst in einzelne Titel.
  **Die Antwort braucht `modifiedTaskList`, nicht nur `addedTasks`.** Fehlt die Liste, verwirft Siri
  die Antwort und meldet „hat nicht funktioniert“ – obwohl der Handler die Artikel längst angelegt
  hat und sie in der App stehen. Aus dieser Liste baut Siri die Bestätigung. `INTask` und
  `INTaskList` bekommen dabei echte `createdDateComponents`; mit `nil` ist die Antwort unvollständig.

### Konten (Finanzen) -- nicht gebaut

Mehrere Konten (Giro, Karte, Bargeld) waren am 16.09.2026 fertig umgesetzt und wurden auf Pauls
Wunsch vor dem Merge wieder verworfen. Was dabei entschieden war, falls es wiederkommt:
`Transaction.accountID == nil` heisst Standardkonto (keine Migration der Buchungen), der
Kontofilter laeuft als Nachfilter neben dem Praedikat (Typechecker-Grenze), `accountID` gehoert
in den Fingerabdruck **beider** Abgleichseiten, und Umbuchungen brauchen ein `transferID`-Paar,
das die Aggregate ausnehmen -- ohne das verfaelschen sie Kategorien und Ausgabensummen.

### Zahlungen aus Wallet (Finanzen)

Der einzige Weg, der in Deutschland Buchungen **ohne die App** erzeugt: die Kurzbefehle-Automation
"Transaktion" (iOS 17+) feuert bei jeder Apple-Pay-Zahlung am Terminal und ruft
`AddWalletTransactionIntent` mit Haendler, Betrag (als **Text**), Karte und Zeitpunkt. FinanceKit
gibt es nur in den USA/UK, PSD2-Zugriff braucht eine Lizenz oder einen Aggregator, PayPal hat
keine API fuer Privatkonten -- Stand der Recherche vom 15.09.2026, siehe Chat/Backlog.

- **Der Intent verlangt keine Kategorie.** Sie kommt in dieser Reihenfolge: gelernte
  Haendlerregel (`ReceiptMerchantRule`, dieselbe wie beim Bon-Scan, Schluessel ueber
  `ReceiptParser.merchantKey`); die juengste Buchung desselben Haendlers (ganzer Name, dann
  erstes Wort ab vier Zeichen); dann `WalletMerchantClassifier` in zwei Stufen -- das
  On-Device-Modell mit sechs Sekunden Frist, sonst Wortvektoren zwischen Haendlername und
  Kategorienamen (`WalletCategoryRanker`, beste **vorhandene** Kategorie). **"Sonstiges" nur,
  wenn es keine andere Kategorie gibt**: eine Vermutung kostet denselben Tipp im
  "Zu prüfen"-Abschnitt wie der Rueckfall, eine richtige spart ihn (Pauls Vorgabe).
  **Kein eingebautes Haendlerwissen** (keine Liste von Ketten oder Wortteilen) -- Paul hat das
  ausdruecklich abgelehnt; was die App ueber Haendler weiss, lernt sie vom Nutzer. Alles Reine
  steht in [WalletTransactionImport.swift](YuTrack/WalletTransactionImport.swift) und laeuft
  per `swift`.
- **Der Betrag ist Text** ("12,34 €", "€12.34", "1.234,56 €"): `WalletAmountParser` nimmt die
  letzte von Punkt/Komma als Dezimaltrenner, wenn danach hoechstens zwei Ziffern stehen. Ein
  negativer Betrag ist eine Erstattung und wird zur Einnahme.
- **`Transaction.needsReview`** stellt die Buchung **angepinnt ueber die Liste** -- dasselbe
  Bild wie "Offen" in der Gruppe: Abschnitt "Zu prüfen" mit Zahl, Akzent als Grund und Balken am
  Rand, darunter die Kapsel "Zu prüfen: <Kategorie> – so übernehmen", die mit einem Tipp
  bestaetigt (`reviewSection`, `FinanceTransactionRow.onConfirmReview`). In der normalen Liste
  taucht sie bis dahin nicht auf. Das Feld ist **bewusst nur lokal** -- der Fingerabdruck des
  Abgleichs kennt es nicht, und wer es dort aufnimmt, muss beide Seiten anfassen. Speichern im
  Editor hebt es ebenfalls auf und lehrt zugleich die Haendlerregel (`remember(merchant:)`).
- **Jede Wallet-Buchung traegt das Schlagwort "Wallet"** (`WalletTransactionTag`) und die Karte
  als zweites -- filter- und budgetierbar, und es reist mit dem Abgleich.
- **Doppelfeuern** der Automation faengt `isDuplicate` ab: gleicher Haendler, gleicher Betrag,
  binnen zwei Minuten.
- Die Anleitung steht unter Einstellungen -> Finanzen -> "Zahlungen aus Wallet"
  (`WalletAutomationSettingsView`); anlegen kann die App die Automation nicht.

### Prognose (Finanzen)

Die Saldo-Prognose ([FinanceForecast.swift](YuTrack/FinanceForecast.swift), rein und per `swift`
pruefbar) zerlegt die Zukunft in drei Teile, weil sie verschieden sicher sind: **feste Termine**
aus den Vorlagen, **Regelmaessiges ohne Vorlage** (erkannt wie in `FinanceRecurrenceDetector`,
Betrag und Abstand aus dem **Median** statt dem Mittel), und den Rest. Nur der Rest ist zufaellig,
und nur er erzeugt die Spanne.

- **Gebootstrappt statt normalverteilt.** Taegliche Salden sind stark schief -- viele Nullen,
  wenige grosse Ausgaben --, eine Normalverteilung passt darauf besonders auf kurzen Horizonten
  schlecht. Gezogen wird in **Bloecken von sieben Tagen**, damit der Wochenrhythmus erhalten
  bleibt.
- **Tage ohne Buchung zaehlen mit.** Ohne die Nullen waere der Mittelwert der eines Einkaufstages
  und nicht der eines Tages, und die Kurve liefe um ein Vielfaches zu steil. Das ist der Fehler,
  der bei so einer Rechnung als Erstes passiert.
- **Was fest oder regelmaessig ist, faellt aus dem Zufallsteil heraus** -- sonst zaehlt die Miete
  zweimal.
- **Der Zufall ist gesaet** (`SeededGenerator`): dieselbe Historie ergibt dieselbe Prognose. Eine
  Kurve, die bei jedem Hinschauen anders aussieht, ist keine Aussage, sondern ein Flackern.
- **Unter vier Wochen Verlauf wird nichts gezeigt.** Eine Prognose aus drei Tagen ist geraten, und
  das war ausdruecklich nicht die Aufgabe.
- **Der Startwert ist der ganze Bestand, nicht der gefilterte Zeitraum**: prognostiziert wird der
  Kontostand, und der kennt keinen Filter.
- **Gerechnet wird nur, wenn das Diagramm sichtbar ist** (`FinanceForecastStore`, `.task(id:)` mit
  dem gewaehlten Horizont) -- 800 Pfade ueber bis zu 365 Tage gehoeren nicht in eine berechnete
  Property, die bei jedem Neuzeichnen laeuft.

### Swift Charts

- **Den Datensatz eines Charts nie synchron aus seinem eigenen Auswahl-Callback ändern.**
  `chartAngleSelection` meldet die Auswahl, während die Geste noch läuft; wird in diesem Moment die
  Datenquelle oder die Domain von `chartForegroundStyleScale` ausgetauscht, stürzt Charts intern ab
  (Stacktrace ohne Swift-Meldung, nur ein Frame in einer Systembibliothek). Muster: Auswahl **zuerst**
  auf `nil` setzen, die Zustandsänderung dann in `Task { @MainActor in … }` auf den nächsten Turn
  legen.
- **Diagramme in scrollenden Listen nehmen keine Wischgeste an sich** (`ChartScrubRecognizer`).
  Die eingebaute Auswahlgeste (`chartXSelection`, frueher `chartAngleSelection`) fing jede
  Beruehrung ab -- wer nach unten zu den Buchungen wollte, musste ums Diagramm herumgreifen.
  Jetzt gilt ueberall dasselbe: ein **Tipp** waehlt, **Halten** waehlt sofort unter dem Finger
  (mittlere Haptik) und wandert dann mit -- mit einem leichten Tick bei jedem Wechsel des
  Elements unter dem Finger (`scrubKey`: Sektor, Tag, Balken, Abschnitt) --, Ziehen allein
  scrollt. Das gilt fuer **alle** Diagramme: Kuchen, Trend und Monate der Finanzen, die drei
  der Kalorien und die Budget-Historie (dort scrollt ein waagerechter Wisch weiter das Diagramm).
  **Bewusst UIKit-Erkenner, keine SwiftUI-Gesten.** Der erste Versuch mit
  `LongPressGesture.sequenced(before: DragGesture)` scrollte weiterhin nicht: SwiftUI haelt die
  Beruehrung fest, bevor irgendetwas erkannt ist, und die Liste darunter bekam sie nie. Ein
  `UILongPressGestureRecognizer` auf einer durchsichtigen Ansicht laesst den Wisch der Liste
  durch, solange er nicht eingerastet ist, und sperrt ihn erst danach -- das ist das Zusammenspiel,
  das UIKit fuer Scrollansichten definiert. Fuer Charts liegt er per `chartOverlay` ueber dem
  Diagramm und rechnet die Beruehrung in die x-Koordinate der **Zeichenflaeche** um
  (`plotFrame`); `chartXSelection` bleibt daneben stehen, weil `proxy.selectXValue` dort
  hineinschreibt. In den Finanzen ist das `nil` nach Tipp oder Loslassen fuer
  `chartSelectionBinding` das Ende der Geste; in den Kalorien hebt ein zweiter Tipp auf denselben
  Punkt die Auswahl auf.
- **Der Kuchen der Finanzen ist kein Chart mehr** (`FinanceDonutGeometry`, rein und per `swift`
  pruefbar). Charts brauchte fuer sieben Sektoren bei **jedem** Erscheinen des Tabs rund eine
  halbe Sekunde auf dem Hauptthread -- die Kopfzeile der `List` wird beim Wiederkommen neu
  gebaut, und Charts merkt sich nichts. Der Ring sind Polygonzuege aus `FinanceDonutSector`;
  die Auswahl geht wie vorher nach dem Winkel unter dem Finger (Tipp schaltet um, Wischen
  wandert mit). Die Ecken sind wie bei `SectorMark.cornerRadius` gerundet -- wer das Aussehen
  anfasst, prueft die Geometrie gegen ihre Tests, nicht im Simulator.
- **Die Farben der Finanzkategorien sind eine feste, entworfene Palette**
  ([FinanceCategoryColors.swift](YuTrack/FinanceCategoryColors.swift)) -- keine gerechnete. Aus dem
  Farbkreis erzeugt ergaben sich zwoelf Einzelfarben statt einer Palette: mal blass, weil ein
  Farbton bei der vorgegebenen Helligkeit kaum Buntheit traegt, mal grell, weil er viel traegt.
  **Die Familie kommt aus dem App-Icon**: dessen vier Farben liegen alle im selben Band (Buntheit
  0.15-0.20), und ihre Helligkeit folgt dem Farbton -- warm und gelbgruen heller, blau und violett
  dunkler. Daran haelt sich die Palette.
  **Hell und dunkel benutzen dieselbe Palette.** Zwei Faessungen waeren zwei Paletten, und die
  Farbe einer Kategorie soll nicht daran haengen, wie das Geraet eingestellt ist. Das Band ist
  deshalb so gewaehlt, dass jede Farbe auf beiden Gruenden besteht (>= 2.4 Kontrast gegen Weiss,
  >= 4.1 gegen Schwarz). Ein frueherer Versuch, den Dunkelmodus ueber eine hoehere Helligkeit zu
  bedienen, ging genau schief: das schiebt einen Farbton vom Scheitel des Farbraums weg, und dort
  wird er blass.
  **Nach zwoelf Kategorien beginnt die Palette von vorn** -- eine dreizehnte Farbe, die noch
  dazupasst, gibt dieses Band nicht her.
  Die Farbtoene sind **optimiert, nicht geraten**: gesucht wurde bei festgehaltenem Band die
  Verteilung mit dem groessten Mindestabstand (0.087 im OKLab). Die Palette laesst sich isoliert
  per `swift` gegen ihre eigenen Zusagen pruefen -- Unterscheidbarkeit, Braunanteil, Breite des
  Bandes, Kontrast auf beiden Gruenden.
  **Zwoelf Farben, aber beliebig viele Kategorien** -- bei drei Dutzend teilen sich mehrere
  dieselbe. Hinnehmbar ist das nur, solange sie nicht **gleichzeitig** im selben Ring stehen, und
  genau das passierte: welche Kategorien gerade Ausgaben tragen, ist Zufall, und dann stand Pink
  dreimal da, waehrend fuenf Farben gar nicht vorkamen. Die feste Farbe einer Kategorie ist
  deshalb nur ihr **Wunsch**; kollidieren zwei sichtbare, weicht die zweite auf die naechste freie
  aus (`colorsByCategory`).
  Aufgeloest wird **alphabetisch und nicht nach Betrag**: sonst tauschten zwei Kategorien ihre
  Farbe, sobald ein Zeitraumwechsel ihre Reihenfolge dreht -- der Grund, aus dem die Zuordnung
  ueberhaupt an der Kategorie haengt und nicht an der Position im Datensatz.
  **`FinanceCategoryPalette` bleibt der Generator fuer die Avatare** und hat mit den
  Kategoriefarben nichts mehr zu tun.
- **Eine Kachel traegt die Kategoriefarbe zweimal**: als vollen Punkt und als vollen Rahmen. Die
  **Flaeche** muss blass bleiben, damit Betrag und Prozent darauf lesbar sind -- und genau dadurch
  liess sie sich nicht mehr dem Ringsegment zuordnen. Zwei Auftraege, zwei Elemente; wer die
  Flaeche kraeftiger macht, verliert den Text.
- Die Domain einer `chartForegroundStyleScale` muss **eindeutig** sein. Werte, die aus
  benutzereditierbaren Feldern zusammengesetzt sind, taugen dafür nicht; nimm die ID.

### Kategorisierung (Einkauf)

Kaskade in `ShoppingCategoryResolver.resolve`:
1. gelernte Regel (`ShoppingCategoryRule`) → gewinnt immer
2. On-Device-LLM über `FoundationModels` (`SystemLanguageModel.default`, deutsche Instruktionen)
3. `NLEmbedding`-Ähnlichkeit mit Schwellenwerten (`resolveSynchronously`)
4. Fallback-Kategorie „Sonstiges“

Beide Modell-Pfade sind optional verfügbar – Code muss ohne sie funktionieren (`#if canImport(FoundationModels)`,
`guard model.isAvailable`).

**Stufe 3 hat zwei Ausbaustufen.** `NLEmbedding.sentenceEmbedding` gibt es nicht auf jedem
Gerät und nicht in jeder Sprache; fehlt es, nimmt `ShoppingCategoryEmbedding.best()`
Wortvektoren (`wordEmbedding`) und vergleicht Wort gegen Wort, weil die nur einzelne Wörter
kennen. Die Schwellen unterscheiden sich dabei bewusst (`requiredDistance(hasLearnedEvidence:)`) –
Wortvektoren liegen enger beieinander, mit den Satz-Schwellen käme nie etwas durch. Ohne diese
Stufe fiel auf Geräten ohne Apple Intelligence **jeder** Artikel sofort auf „Sonstiges“.

**Eine einmal getroffene Zuordnung gehoert zum Layout und bleibt dort.** Wechselt eine Liste ihr
Layout, ordnet `ShoppingLayoutRefiler` neu ein -- aber nur, was dieses Layout noch nicht kennt.
Drei Dinge halten das zusammen:

- **Gemerkt wird jede Einordnung, nicht nur eine sichere.** Frueher hing das an
  `resolution.shouldRemember`; kam die Antwort aus der Aehnlichkeitssuche oder war sie unsicher,
  blieb nichts stehen -- und der naechste Wechsel ordnete alles wieder neu ein, womoeglich anders
  als beim letzten Mal. Ausgenommen bleibt allein der Rueckfall („Sonstiges"): festgeschrieben
  verhinderte er jede spaetere bessere Zuordnung. Eine Zuordnung **von Hand** geht nicht durch
  diese Pruefung, die zaehlt immer.
- **Gemerkt wird per Upsert, nie per Einfuegen** (`ShoppingCategoryRuleStore.remember`). Zwei
  Regeln fuer dasselbe Layout und denselben Artikel widersprechen sich, und beim Nachschlagen
  gewann die zufaellig neuere -- ein von Hand einsortierter Artikel lag nach einem Wechsel hin und
  zurueck ploetzlich woanders. Gesucht wird dabei ueber einen frischen `fetch` und **nicht** ueber
  ein `@Query`: eine eben eingefuegte Regel steht dort noch nicht, und genau dann entstuende das
  Doppel. `ShoppingDataMigrations.deduplicateCategoryRules` raeumt weg, was so schon entstanden
  ist -- bei jedem Start, nicht in einem einmaligen Zweig.
- **Nachgeschlagen wird an einer Stelle** (`ShoppingLayoutMemory`, rein und per `swift` pruefbar):
  die zuletzt geschriebene Regel gewinnt, und nur eine, deren Kategorie es im Layout noch gibt --
  eine geloeschte oder umbenannte waere ein Name, unter dem nichts erscheint. Refiler, `ShoppingItemMover`
  und die Eingabe in der Liste gehen alle durch sie.

`ShoppingCategoryDiagnostics` meldet einmal je Programmlauf, welche Stufe überhaupt zur
Verfügung steht (`[YuTrack] Kategorie: …`), samt Grund aus `SystemLanguageModel.availability`.
Das ist der einzige Weg, „die Heuristik greift nicht“ von „das Gerät kann sie nicht“ zu
unterscheiden.

### Lokalisierung

Quellsprache ist **Deutsch** (`developmentRegion = de`), Zielsprache Englisch. Übersetzt wird über
String Catalogs, der deutsche Text ist gleichzeitig der Key:

| Datei | Inhalt |
|---|---|
| `YuTrack/Localizable.xcstrings` | alle UI-Strings der App |
| `YuTrack/InfoPlist.xcstrings` | Kamera-, Mikrofon-, Health-, Spracherkennungs-Hinweise |
| `YuTrack/AppShortcuts.xcstrings` | Siri-Phrasen aus `AppShortcutsProvider` |
| `YuTrackWidgets/Localizable.xcstrings` | Widget und Live Activity |

**Neue Strings brauchen keinen Handgriff, solange sie an einer Stelle stehen, die Xcode extrahiert** –
also `Text`, `Label`, `Button`, `.navigationTitle`, `LocalizedStringResource`, `IntentDialog`. Xcode
trägt sie beim Bauen selbst in den Katalog ein; dort fehlt dann nur noch die englische Spalte.

Extrahiert wird **nicht**, was als `String` durchgereicht wird. Diese Fälle brauchen `String(localized:)`:

- `errorDescription` und andere `String`-Rückgaben (`title`, `displayName`, `subtitle`)
- Werte, die in `@State`-Variablen für Alerts oder Toasts landen
- `String(format:)` – dann den Formatstring wrappen: `String(format: String(localized: "%.1f g übrig"), v)`
- Ternäre, bei denen ein Zweig eine Variable ist: `Text(a.isEmpty ? String(localized: "…") : a)`
- **UIKit-Beschriftungen** in den `UIViewRepresentable`s: `label.text`, `UIBarButtonItem(title:)`

**Ein Argument namens `title:` sagt nichts darüber, ob übersetzt wird** – entscheidend ist der Typ der
Property, die es entgegennimmt. `ChartTitle(title:)` nimmt `LocalizedStringResource` und extrahiert;
`FinanceMetric(title:)` nahm `String` und tat es nicht – die Chips „Einnahmen/Ausgaben/Saldo" blieben
deshalb deutsch. Beim Suchen nach vergessenen Strings also nicht dem Parameternamen trauen, sondern
der Deklaration folgen.

Eigene Views nehmen für Beschriftungen `LocalizedStringResource` statt `String` (`placeholder`,
`title`, `emptyMessage`) – dann extrahiert Xcode am Aufrufer. Vorbilder: `SelectAllShoppingTextField`,
`ChartTitle`, `ProductSearchResultsPanel`.

`rawValue` eines persistierten Enums ist **kein** Anzeigetext. Wer ein `case foo = "Täglich"` im UI
zeigt, ergänzt ein `displayName` mit `String(localized:)` und lässt den rawValue in Ruhe – sonst
verschiebt sich beim Übersetzen die gespeicherte Kennung (`AppTheme`, `TransactionType`,
`ReceiptSourceOption`).

Domains von `chartForegroundStyleScale` müssen mit den `.value(…)`-Labels identisch bleiben. Deshalb
kommen übersetzte Serien-Namen aus **einer** Konstante (`FinanceSeriesLabel`, `WeightSeriesLabel`),
nie aus zwei Literalen. Das *erste* Argument von `.value(…)` ist dagegen ein `LocalizedStringKey` und
wird von selbst extrahiert.

**Anzeigeformate folgen dem Gerät – oder der Einstellung.** Kein `Locale(identifier: "de_DE")` mehr
verstreut in Datumsausgaben; stattdessen laeuft **jede angezeigte Datums- und Uhrzeitausgabe** durch
`DateDisplay.styled(_:format:)` ([DateDisplayFormat.swift](YuTrack/DateDisplayFormat.swift)).
Standard ist „Gerät“, wahlweise laesst sich in den Einstellungen ein festes Format waehlen – dieselbe
Mechanik wie bei den Einheiten. Views nehmen das Format ueber
`@Environment(\.dateDisplayFormat)` entgegen und reichen es weiter; Code ohne View (Aggregate,
Benachrichtigungen) nimmt den Default `.current` aus den `UserDefaults`.

**Nie `Text(datum, format:)` oder `AxisValueLabel(format:)` benutzen.** SwiftUI loest einen
`FormatStyle` in der **Locale der Umgebung** auf und wirft die im Style gesetzte Locale weg – die
Einstellung blieb damit wirkungslos, waehrend `.formatted(...)`-Stellen daneben korrekt umschalteten.
Datum und Uhrzeit werden deshalb **immer vorher zu einem String formatiert**
(`Text(datum.formatted(DateDisplay.styled(...)))`), Achsenbeschriftungen ueber
`AxisValueLabel { Text(...) }` mit `value.as(Date.self)`.

**Datei- und Austauschformate bleiben davon unberuehrt**: CSV-Export (`de_DE`) und Importer
(`en_US_POSIX`) haben ihre eigenen `DateFormatter` und duerfen nie an dieser Einstellung haengen –
sonst liest die App ihre eigenen Dateien nicht mehr. `en_US_POSIX` bleibt für Parsing und
Dateiformate richtig.

**Die Spracheingabe hängt an einem Sprachpaket**, nicht an verstreuten Konstanten.
[ShoppingVoiceLanguage.swift](YuTrack/ShoppingVoiceLanguage.swift) bündelt alles Sprachabhängige:
Erkennungs-Locale, Zahlwörter, Bruch- und Artikelwörter, Füllwörter, Trenner, Multiplikator- und
Bindewörter, Einheiten-Varianten und die Instruktionen fürs Modell. Ausgewählt wird über
`ShoppingVoiceLanguage.current` (aus `Locale.current`, Rückfall Deutsch); `ShoppingItemParser`,
`ShoppingUtteranceInterpreter`, `ShoppingUnit` und `ShoppingVoiceRecognizer` nehmen die Sprache als
Parameter mit genau diesem Default entgegen.

**Eine weitere Sprache ist eine weitere Konstante** plus ein Eintrag in `supported` – kein Eingriff in
Parser, Interpreter oder Erkennung. Zwei Regeln dabei:

- Die `unitVariants` münden immer in die **kanonischen deutschen** Einheiten (`"can"` → `"Dose"`).
  Einheiten werden gespeichert und wieder geparst; nur die Erkennung ist mehrsprachig, die Datenschicht
  bleibt es nicht.
- Die **Anzeige** der Einheiten läuft über `unitNames` (kanonisch → Singular/Plural) und
  `ShoppingUnit.displayName(_:quantity:)` bzw. `quantityLabel(quantity:unit:)`. Nur wer dort einen
  Eintrag hat, wird übersetzt – frei diktierte Einheiten („Sixpack") bleiben unverändert stehen.
  Anzeigenamen dürfen **nie** zurückgeschrieben werden: Pickerzeilen zeigen `displayName`, taggen aber
  den kanonischen Wert. Jeder Anzeigename – Singular **und** Plural – muss zugleich eine erkannte
  Variante sein (`canonicalByVariant` bzw. `unitVariants`), sonst überlebt der geteilte Listentext
  keinen Import mehr. Genauso müssen die englischen Namen untereinander eindeutig bleiben, sonst
  landet „bag" mal auf `Tüte` und mal auf `Beutel`.
- Änderungen am Parser gegen **beide** Sprachen prüfen. Der Parser liegt bewusst in einer eigenen
  Datei, damit `swift` ihn isoliert gegen Beispielsätze laufen lassen kann.

Nicht erfasst: die `@Guide`-Beschreibung in `SegmentedShoppingList` ist ein Attributwert und deshalb
weiterhin fest deutsch.

**Deutsch bleibt bewusst hart verdrahtet**, wo es Daten und nicht Oberfläche ist – eine Übersetzung
würde dort etwas kaputt machen:

- Kanonische Einheiten (`ShoppingUnit.canonicalByVariant`, `FoodServingOption.title`,
  `servingDescription`) – sie werden gespeichert und wieder geparst; übersetzt wird nur die Anzeige
  über `ShoppingVoiceLanguage.unitNames`
- Seed-Daten (`ShoppingCategoryDefaults.names`, „Meine Liste") – sie werden zu Nutzerdaten
- CSV-Export (Spaltenköpfe, `dd.MM.yyyy`) – Gegenstück zum Importer, muss stabil bleiben

Ebenfalls offen: `ParameterPresentation`-`Summary` in `AddShoppingListItemIntent` wird von der
String-Extraktion nicht erfasst.

### Anmeldung und Konto

Erster Schritt zu einem echten Konto: die App kann sich mit Apple anmelden, **die Daten liegen
aber weiterhin lokal und in der privaten iCloud-Datenbank**. Der Login ist damit heute Identitaet
und noch kein Datenzugang -- ein Konto mit Server steht aus (siehe unten).

- **Namen und Mail gibt Apple nur beim allerersten Mal heraus.** Wer sie dort nicht wegschreibt,
  bekommt sie nie wieder, auch nicht bei erneuter Anmeldung mit derselben Apple-ID.
  `AppleAccountName.merged` behaelt deshalb den gemerkten Stand, wenn eine spaetere Anmeldung ohne
  Angaben zurueckkommt -- ohne das loeschte der zweite Login den Namen des ersten.
- **Das Konto liegt im Schluesselbund, nicht in SwiftData.** Ueber CloudKit gespiegelt haette es
  auf einem zweiten Geraet eine Anmeldung vorgetaeuscht, die dort nie stattgefunden hat.
  Nebenwirkung des Schluesselbunds: er ueberlebt das Loeschen der App -- genau deshalb ist er hier
  richtig, denn Apple liefert den Namen nach einer Neuinstallation nicht noch einmal.
- **`com.apple.developer.applesignin` braucht wie Siri das Provisioning-Profil.** Steht die
  Berechtigung nur in der Entitlements-Datei, laesst sich die App nicht mehr aufs Geraet ziehen.
  `AppleSignInEntitlement.isActive` prueft das eingebettete Profil und blendet Anmeldeschirm und
  Knopf aus, wenn sie fehlt -- die App bleibt dann benutzbar, statt einen Knopf anzubieten, der
  nie funktioniert.
- **Der Anmeldeschirm ist ueberspringbar, solange die Daten lokal liegen** (`Später anmelden`,
  gemerkt in `@AppStorage`). Ein Pflicht-Login vor lokalen Daten sperrt den Nutzer im Fehlerfall
  aus seinen eigenen Buchungen aus, ohne irgendetwas zu schuetzen. Sobald die Daten wirklich am
  Konto haengen, wird daraus eine Schranke.
- **Eine zurueckgezogene Anmeldung meldet Apple nicht von sich aus**: `refreshCredentialState()`
  fragt beim Start und bei jeder Rueckkehr in den Vordergrund nach und meldet ab, wenn die
  Apple-ID die Freigabe entzogen hat.
- **Es gibt keine Benutzernamen.** Ein eindeutiger Name zwingt zu Verfuegbarkeitspruefungen,
  Namensvorschlaegen und einem Suchweg -- gebraucht wurde er nur zum Einladen, und das laeuft
  ueber einen Link genauso. Was bleibt, ist der **Anzeigename**: er darf doppelt vorkommen, echt
  oder ausgedacht sein.
- **Wer eingeladen wird, kommt ohne Anmeldung hinein** -- ueber ein **anonymes Konto**, nicht
  ueber einen Gast-Modus ohne Konto. Der Unterschied ist der ganze Punkt: `auth.uid()` ist
  vorhanden, und damit funktionieren Richtlinien, Einladungen, `created_by` und die Avatare
  unveraendert weiter. Ein Modus ohne Konto haette an jeder dieser Stellen einen Sonderfall
  gebraucht. Der Weg steht auf dem Anmeldeschirm unter der Anmeldung ("Mit Einladungscode
  beitreten") und fragt Code **und** Namen auf einem Blatt -- eine Adresse, aus der sich ein Name
  ableiten liesse, gibt es hier nicht, und "Gast" an jeder Zeile sagt niemandem, wer etwas
  aufgeschrieben hat.
  **Erst die Sitzung, dann der Code**: `accept_shopping_invite` braucht ein `auth.uid()`.
  Scheitert der Code, wird die eben entstandene Sitzung wieder beendet -- sonst bliebe ein leeres
  Gastkonto zurueck, das in keiner Liste steht.
  **Aus dem Gastkonto wird ein echtes, ohne umzuziehen**: `PUT /user` mit Adresse und Passwort
  setzt beides an **dieselbe** Zeile in `auth.users`, die Nutzerkennung bleibt. Deshalb behalten
  Mitgliedschaften, angelegte Artikel und das Profilbild ihren Besitzer -- und deshalb laeuft der
  Weg ausdruecklich **nicht** ueber `adopt`, das den lokalen Bestand leert, weil es einen
  Kontowechsel annimmt. Ein neues Konto anzulegen und die Daten umzuhaengen waere die Alternative
  gewesen und haette jede Mitgliedschaft, jeden `created_by` und jeden Storage-Pfad mitziehen
  muessen.
  **`enable_anonymous_sign_ins` muss im `config.toml` auf `true` stehen** und gehoert damit in die
  Reihe der Werte, die ein `config push` nicht auf die Voreinstellung zurueckstellen darf. Steht
  es auf `false`, beantwortet GoTrue `/signup` ohne Adresse mit einer 422.
  **Der Kontowechsel wird beim Beitritt sofort vollzogen**, nicht erst im ersten Abgleich:
  `AccountScope.adopt` steht sonst in `ShoppingSyncEngine` und leert den Bestand des Vorbesitzers
  irgendwann danach. Dieser Weg endet aber **in der Liste**, und dort wird als Erstes getippt --
  das Leeren nahm die gerade erfassten Artikel mit, sie verschwanden wortlos und kamen nie auf dem
  Server an. Wer einen weiteren Weg baut, der unmittelbar in eine Liste fuehrt, muss den Bestand
  ebenso vorher raeumen.
  **Noch offen**: das Gastkonto laesst sich nur mit E-Mail und Passwort sichern, nicht mit Apple.
  Dafuer muesste eine Identitaet an das bestehende Konto gehaengt werden (`/user/identities`),
  nicht eine neue Anmeldung durchgefuehrt -- sonst entstuende ein zweites Konto und der Gast
  verlaere seine Listen.
- **Ohne Anmeldung ist die App zu.** Der Anmeldeschirm liegt ueber allem und laesst sich nicht
  ueberspringen -- sobald Daten am Konto haengen, waere ein "Spaeter" die Tuer, hinter der man die
  Daten eines fremden Kontos vor sich haette. Ausgenommen bleibt der Fall, dass
  `com.apple.developer.applesignin` im Provisioning-Profil fehlt: dann gaebe es keinen Weg hinein,
  und die App waere unbenutzbar.
- **Der Weg zum Konto sind drei Schritte** (`SignUpForm`, rein und per `swift` pruefbar):
  Adresse, dann Passwort samt Wiederholung, dann auf einem **eigenen** Bildschirm der Name. Die
  Wiederholung erscheint erst, wenn das Passwort lang genug ist -- wer registriert, beantwortet
  immer genau eine Frage statt ein Formular auszufuellen.
  **Gewarnt wird erst bei echter Abweichung**, nicht solange die Wiederholung nur noch nicht
  fertig ist: waehrend des richtigen Tippens ist sie immer ein Anfang des Passworts, und eine
  Warnung bei jedem Zeichen ist ein Vorwurf statt einer Hilfe.
  **Ein Balken oben zeigt, wie weit es noch ist** -- vier Marken (Passwort, Wiederholung, Name,
  fertig), und er beginnt nicht bei null: die Adresse liegt schon dahinter. Er haengt ueber dem
  Inhalt (`safeAreaInset`) und nicht darin, sonst waere er mit offener Tastatur weggescrollt --
  und gerade dann will man wissen, wie viel noch kommt.
  **Verlangt der Server eine Bestaetigung, steht dort nur die Nachricht** -- kein Passwortfeld:
  auf diesem Schirm ist nichts mehr einzugeben. `signUp` gibt dafuer zurueck, wie es ausgegangen
  ist, statt nur eine Meldung zu setzen.
- **Bestaetigt werden muss die Adresse nicht** (`enable_confirmations = false`). Supabase kennt
  kein "schicken, aber nicht verlangen": damit geht gar keine Bestaetigungsmail raus und
  `/signup` liefert sofort eine Sitzung. Die App kann beides -- `SignUpOutcome` unterscheidet
  `signedIn` und `confirmationRequired` --, das Umlegen des Flags reicht also.
- **Gefragt wird nach dem Namen nur beim Registrieren mit E-Mail.** Nach einer Anmeldung mit Apple
  ausdruecklich nicht -- Apple sieht einen solchen Zwischenschritt als ueberfluessig an, und Apps
  sind daran schon gescheitert. Dort kommt der Name aus der Anmeldung selbst (`fullName`, nur beim
  allerersten Mal, deshalb sofort in den Schluesselbund). Aendern laesst er sich danach in den
  Einstellungen. Wer sich schon einmal angemeldet hatte, bekommt von Apple **nie wieder** einen
  Namen -- dort greift `DisplayNameSuggestion.fromEmail` als Rueckfall, besser ein abgeleiteter
  Name als "Nicht gesetzt". Der Name liegt im Profil auf dem Server und wird beim Start geladen;
  ohne dieses Laden stuende nach jedem Neustart wieder "Nicht gesetzt" da.
- **Die Mails haben eigene Vorlagen** (`supabase/templates/`, eingetragen in `config.toml`).
  Zwei Stueck: Registrieren mit E-Mail (`confirmation`) und Passwort zuruecksetzen (`recovery`).
  **Die erste liegt derzeit brach**: `enable_confirmations` steht auf `false`, damit vor der
  ersten Nutzung nichts zu bestaetigen ist. Sie bleibt trotzdem liegen -- es ist ein Flag, und
  ohne Vorlage kaeme im Ernstfall wieder die Standardmail. Fuer Einladungen, Magic Link und Adresswechsel gibt es
  keine -- die Wege kommen hier nicht vor, und eine Vorlage fuer etwas Ungenutztes veraltet still.
  **Der Aufbau steht in beiden Dateien doppelt**: E-Mail-Clients kennen kein Include, und ein
  Baukasten waere ein Werkzeug fuer zwei Dateien. Wer den Aufbau aendert, aendert beide.
  Gebaut ist es nach den Regeln, die in Mail-Clients gelten und sonst nirgends: Layout ueber
  Tabellen, Styles **inline** (ein `<style>`-Block wird vielfach entfernt), keine externen Bilder,
  und die Adresse steht zusaetzlich als Text da -- wo der Knopf herausgefiltert wird, bleibt sie
  der einzige Weg hinein.
  **Das Logo liegt in einem oeffentlichen Eimer** (`branding`, angelegt in der Migration) und
  nicht als `data:`-Bild in der Mail: Gmail und Outlook entfernen eingebettete Bilder, dort stuende
  dann ein kaputtes Bild statt eines Logos. Der Eimer enthaelt genau das Logo -- nichts, was zu
  einem Konto gehoert, gehoert dort hinein. Wird das Bild geblockt, traegt das `alt` den Namen.
  **Die Datei muss einmal von Hand hochgeladen werden** (`supabase/templates/assets/logo.png`);
  eine Migration kann keine Datei in Storage legen.
  **Wirksam werden sie nicht von selbst**: `config.toml` gilt fuer `supabase start`. Beim
  gehosteten Projekt muessen sie ueber `supabase config push` oder von Hand im Dashboard
  (Authentication -> Emails) hinterlegt werden.
- **`supabase config push` schickt den ganzen `[auth]`-Block, nicht nur das Geaenderte.** Was in
  `config.toml` auf der CLI-Voreinstellung steht, wird im Projekt damit auf die Voreinstellung
  **zurueckgesetzt**. Genau das ist einmal passiert: `site_url` sprang auf `localhost:3000`
  zurueck und `enable_confirmations` auf `false` -- danach wurde ein neuer Nutzer sofort
  angemeldet und es ging gar keine Mail mehr raus. Die drei Werte, die nicht der Voreinstellung
  entsprechen duerfen, sind deshalb im `config.toml` ausdruecklich gesetzt und kommentiert:
  `site_url`, `additional_redirect_urls` und `enable_confirmations`. **Wer hier etwas
  "aufraeumt", bricht die Anmeldung** -- und zwar erst beim naechsten `config push`, nicht beim
  Bauen.
- **Eine bereits angewendete Migration nachtraeglich zu aendern wirkt nie.** `supabase db push`
  geht nach der **Version**, nicht nach dem Inhalt, und ueberspringt jede Datei, die in
  `supabase_migrations.schema_migrations` schon steht -- `migration list` meldet sie danach als
  angewendet, obwohl der nachgetragene Teil nie lief. Genau so fehlte `finance_budgets.tag_filters`
  monatelang, waehrend `transactions.tags` aus derselben Datei da war. Was danebengeht, faellt
  nicht beim Bauen auf: in der App scheitert dann das **Dekodieren** der Antwort, `fetched` bricht
  still ab, und der Abgleich einer ganzen Datensatzart steht -- in beide Richtungen. Ein Nachtrag
  gehoert deshalb immer in eine **neue** Migration. Und die Fehlermeldung muss das Feld nennen:
  `localizedDescription` eines `DecodingError` sagt nur "Die Daten konnten nicht gelesen werden,
  da sie fehlen", deshalb `SupabaseTransport.reason(for:)`.
- **Der Bestaetigungslink aus der Mail fuehrt zurueck in die App** (`yutrack://auth-callback`,
  eingetragen als Site URL und zusaetzlich bei jedem Versand als `redirect_to` mitgegeben).
  Supabases Voreinstellung ist `localhost:3000` und damit fuer eine App nutzlos. Die fertige
  Sitzung steckt **im Fragment** hinter dem `#` -- das schickt ein Browser nie an einen Server,
  die Token bleiben auf dem Geraet. `AuthCallback.parse` liest sie; die Nutzerkennung steht nur im
  Token selbst und wird dort **gelesen, nicht geprueft** -- pruefen tut sie der Server bei jedem
  Zugriff, hier waere es Theater ohne Schluessel.
- **Eingeladen wird per Link oder Code** (`yutrack://invite?code=…`, sieben Tage gueltig,
  mehrfach einloesbar). `accept_shopping_invite` laeuft als `security definer`, weil der
  Eingeladene auf die Liste in diesem Moment noch kein Recht hat -- eine gewoehnliche Einfuegung
  schluege an der Richtlinie fehl.
- **Der Code ist sechsstellig und besteht nur aus Ziffern.** Er wird vorgelesen und abgetippt;
  ein Buchstabenalphabet muesste ohnehin die Verwechsler aussparen. Eine Million Moeglichkeiten
  sind fuer sich genommen **zu wenig** -- durchprobiert sind sie in Minuten. Drei Dinge zusammen
  machen sie tragfaehig: sieben Tage Gueltigkeit, das Zurueckziehen, und eine Bremse gegen Raten
  (`shopping_invite_attempts`, zehn Fehlversuche je Konto in 15 Minuten). **Wer die Bremse
  ausbaut, muss den Code verlaengern.**
- **Derselbe Code wird nur einmal von selbst probiert** (`autoAttemptedCode`): sobald die sechste
  Ziffer steht, laeuft der Beitritt los, und jeder Fehlversuch zaehlt gegen die Bremse. Er bleibt
  dabei stumm -- wer gerade tippt, hat sich vielleicht nur vertippt, und ein Fehler mitten in der
  Eingabe waere im Weg. Nur der ausdrueckliche Druck auf den Knopf meldet, was schiefging.
- **Ein ungueltiger Code liefert `null` statt einer Ausnahme.** Eine Ausnahme macht die ganze
  Transaktion rueckgaengig -- samt dem gerade gezaehlten Fehlversuch. Die Bremse haette dann nie
  gebremst. Nur der Fall, der selbst nichts schreibt (zu viele Versuche), darf abbrechen.
- **Der Code entsteht im Server, nicht im Geraet.** Bei sechs Ziffern ist ein Zusammenstoss
  moeglich, und nur der Server sieht, welche gerade vergeben sind; abgelaufene und
  zurueckgezogene Codes werden dabei wieder frei.
- **Je Liste gilt hoechstens ein Code.** Ein neuer zieht den alten zurueck -- sonst haette der
  Eigentuemer eine Sammlung von Links, von denen er keinen mehr zuordnen kann. Die Rolle am Code
  laesst sich nachtraeglich aendern; sie gilt fuer **kuenftige** Beitritte. Wer schon dabei ist,
  behaelt seine Rolle: die steht in der Mitgliederliste, nicht am Code.
- **Eine geteilte Liste wird immer verlassen, nie geloescht** -- auch vom Eigentuemer. Geloescht
  wird sie erst, wenn der Letzte gegangen ist; alles andere hiesse, dass einer den anderen ihre
  Liste unter den Fuessen wegzieht. Geht der Eigentuemer, uebernimmt ein Admin, sonst irgendwer.
  Das regelt `leave_shopping_list` auf dem Server -- **nicht** ein Loeschen der eigenen
  Mitgliedszeile: seit den Admin-Rollen darf nur ein Admin an `shopping_list_members` schreiben,
  ein Bearbeiter kaeme also nicht einmal an die eigene Zeile. Die Richtlinie filtert das **still**
  weg: die Anfrage kommt als Erfolg zurueck und hat nichts getan.
- **Eine fremde Liste wird verlassen, nicht geloescht** (`ShoppingListRemoval`). Beides sah
  vorher gleich aus, und das Ergebnis war fatal: der Abgleich trug einen Grabstein ein, und die
  Liste war fuer **alle** weg -- auch fuer den Eigentuemer. Zwei Seiten sichern das:
  `guard_shopping_list_deletion` weist auf dem Server jedes `deleted_at` ab, das nicht vom
  Eigentuemer kommt (die Richtlinie allein kann das nicht -- sie kennt keine Spalten, und ein
  Bearbeiter muss Name und Kategorien aendern duerfen), und die App versucht es gar nicht erst.
  **Die Reihenfolge beim Verlassen ist die Sache**: erst die Mitgliedschaft auf dem Server, dann
  der zuletzt geeinigte Stand (`forgetSyncState`), dann der lokale Bestand. Umgekehrt speichert
  das Loeschen, `didSave` stoesst das Hochladen an, und der Planer sieht "hier weg, dort
  bekannt" -- genau der Grabstein, der vermieden werden soll. Verlassen darf auch die letzte
  Liste sein, sonst sitzt man in der Liste eines anderen fest.
- **Vier Rollen, nicht drei**: Eigentuemer, **Admin**, Bearbeiter, Leser. Ein Admin darf alles
  ausser der Liste ihren Eigentuemer nehmen -- einladen, Mitglieder verwalten, Name, Symbol und
  Layout aendern; Loeschen und Uebergeben bleiben beim Eigentuemer. Die Rangfolge steht an einer
  Stelle (`is_list_member`), und eine unbekannte Rolle faellt nach unten durch, nie nach oben:
  eine aeltere App-Fassung liest `admin` als `viewer` und gibt damit zu wenig Rechte statt zu
  viel.
  **Zwei Sperren haengen daran** (`guard_shopping_member_roles`): die Rolle `owner` laesst sich
  ueberhaupt nur ueber die Uebergabe vergeben, und an der Zeile des Eigentuemers aendert nur er
  selbst etwas -- sonst setzt sich ein Admin selbst zum Eigentuemer oder entzieht ihm die Liste.
- **Eigentum wechselt als eine Funktion** (`transfer_shopping_list_ownership`): die Spalte
  `owner_id` an der Liste und die Rollen der beiden Beteiligten muessen zusammen umspringen,
  sonst hat die Liste zwischendrin zwei Eigentuemer oder keinen.
  **Die Reihenfolge darin ist der ganze Trick**, weil zwei Sperren gegenlaeufig sind:
  `protect_list_owner` verbietet, der Zeile des Eigentuemers (also dem, der in `owner_id` steht)
  eine andere Rolle zu geben; `guard_shopping_member_roles` verbietet, "owner" zu vergeben, wenn
  man nicht selbst Eigentuemer ist. Richtig ist deshalb: **erst `owner_id`**, dann die Zeile des
  Neuen auf "owner", **zuletzt** die eigene auf "admin". Dass die beiden letzten Schritte
  trotzdem durchkommen, liegt daran, dass `is_list_owner` auch die Mitgliedszeile prueft -- der
  Aufrufer gilt bis zum letzten Schritt noch als Eigentuemer. Wer die Reihenfolge umstellt,
  bricht eine der beiden Sperren; die andere Richtung meldet
  "Der Eigentümer behält seine Rolle".
- **Kein Leserecht auf fremde Profile**: sichtbar sind das eigene und die Profile von Leuten, mit
  denen man eine Liste teilt.
- **Die lokalen Speicher gehoeren zum Konto, nicht zum Geraet.** Meldet sich jemand anderes an,
  leert `AccountScope.adopt` alles, was abgeglichen wird -- Listen, Artikel, Layouts, gelernte
  Regeln, Buchungen, Kategorien, Budgets, Belege -- dazu Name, Bild und Farbe. Ohne diesen Schritt
  sieht der naechste Angemeldete die Daten des vorigen: das Abmelden raeumt nur die Sitzung weg,
  nicht den Speicher. Die Mail stimmte dabei (sie kommt aus der Sitzung), Name und Daten nicht.
  **Beim allerersten Mal wird nichts geleert** -- da gibt es keinen Vorgaenger, und die
  vorhandenen Daten sind die eigenen, gerade erst umgezogen. Einstellungen wie Theme, Einheiten
  und Datumsformat bleiben ebenfalls stehen: sie gehoeren zum Geraet.
  Fremde Zeilen lassen sich weder hochladen -- der Server erlaubt kein Aendern fremder Zeilen und
  meldet `new row violates row-level security policy` -- noch raeumen sie sich von selbst weg.
- **Der vierte Tab heisst "Einstellungen"**, und alles zur Person steht dahinter an genau einer
  Stelle: `ProfileAccountView` ("Profil & Account", oberste Zeile, mit Bild, Name und Mail als
  Vorschau). Aufgebaut wie ein Kontoblatt -- grosses Bild, darunter die Angaben, darunter die
  Wege hinaus (Passwort, Abmelden, Loeschen).
- **Es gibt genau einen Namen**, und er steht in `UserSettings.shareDisplayName`. Das Profilblatt
  ist die einzige Stelle, an der er gepflegt wird; was Apple bei der Anmeldung liefert und was im
  Server-Profil steht, sind nur seine ersten Werte. Geaendert laeuft er von dort in das Profil auf
  dem Server, und auf einem neuen Geraet von dort zurueck.
- **Das Profilbild liegt in einem eigenen Eimer** (`profile-photos`, Pfad `<user_id>/avatar.jpg`):
  es gehoert zur Person, nicht zu einer Liste -- wer eine Liste verlaesst, soll sein Gesicht nicht
  dort zuruecklassen. Sichtbar ist es fuer Leute, mit denen man eine Liste teilt
  (`shares_list_with`). Die Bilder der anderen liegen nur im Verzeichnis, nicht im eigenen
  Speicher: sie sind Anzeige, kein Bestand.
- **Das ungeschnittene Bild bleibt auf dem Geraet** (`shareAvatarSourcePhotoData`, nie auf dem
  Server). Nur damit laesst sich der Ausschnitt spaeter noch einmal verschieben -- aus dem
  fertigen Quadrat kaeme man nie wieder heraus, nur enger hinein. Getippt auf das Bild oeffnet
  deshalb das Ausrichten, nicht der Bildwaehler.
- **Die Mail kommt vom Server, nicht aus dem Schluesselbund** (`AccountService.currentUser`).
  Bei einer Anmeldung mit Apple ist es die Weiterleitungsadresse, und welche das ist, weiss nur
  er. Dieselbe Antwort sagt ueber `providers`, ob das Konto ueberhaupt ein Passwort hat -- ein
  Apple-Konto bekommt den Weg dorthin gar nicht erst angeboten.
- **Das Passwort aendert man nur nach einer Bestaetigung per Mail.** Der Weg ist bewusst der
  lange: Mail anfordern -> Link oeffnen -> die App fragt nach dem neuen Passwort
  (`requiresNewPassword`, das Blatt haengt an `ContentView`, weil der Link die App in jedem
  Bereich oeffnen kann). Wer an einem offenen Geraet sitzt, soll das Passwort nicht im
  Vorbeigehen austauschen koennen.
- **Beim Loeschen des Kontos schweigen die Sperren** (`is_deleting_account`). `delete from
  auth.users` kaskadiert in `shopping_list_members`, und dort verbietet `protect_list_owner`, den
  Eigentuemer aus seiner Liste zu nehmen -- beim Loeschen des Kontos ist das aber die Absicht, die
  Liste geht ohnehin mit. Daran scheiterte das Loeschen vollstaendig. Die Kennzeichnung setzt
  `set_config(..., true)`: sie gilt nur bis zum Ende der Transaktion und kann nicht in eine andere
  Sitzung durchschlagen.
- **Ein Konto laesst sich in der App loeschen** (`delete_own_account()`, `security definer`):
  `auth.uid()` verschwindet aus `auth.users`, alles andere haengt per `on delete cascade` daran.
  **Die Dateien in Storage raeumt die App weg, nicht die Datenbank** (`AccountFileCleanup`):
  Storage laesst kein `delete` auf `storage.objects` mehr zu und verweist auf die API
  ("Direct deletion from storage tables is not allowed"). Geloescht wird deshalb **vor** dem
  Konto -- danach gaebe es kein Token mehr, mit dem sich die API noch aufrufen liesse -- und
  einzeln: eine Datei, die nicht weggeht, haelt das Loeschen nicht auf. Ein Konto, das wegen
  eines liegengebliebenen Bildes bestehen bleibt, waere das schlechtere Ergebnis.
  Gesammelt wird aus dem lokalen Bestand; der Pfad des Profilbildes ergibt sich aus der
  Nutzerkennung wie beim Hochladen. Lokal raeumt `AccountScope.clearAfterAccountDeletion` hinterher.
- Der Name fuellt `UserSettings.shareDisplayName`, **wenn dort noch nichts steht** -- das ist die
  einzige Quelle, aus der die App den eigenen Apple-ID-Namen ueberhaupt erfaehrt (CloudKit gibt
  ihn nie heraus). Ein selbst eingetragener Name bleibt unangetastet.

### Bezahlte Funktionen (im Aufbau)

Bezahlt ist alles **ausser der Einkaufsliste und den Finanzgruppen, zu denen man eingeladen
wird**. Wer nicht zahlt, kann weder eine eigene Liste noch eine eigene Gruppe anlegen, aber in
beiden ganz normal mitmachen -- abhaken, hinzufuegen, buchen, Anteile eintragen.

**Plaetze**: je Mitglied mit Pro koennen **drei Personen ohne Pro** in einer Liste oder Gruppe
sein (`free_seats_per_pro_member`, `shopping_list_seats`, `finance_group_seats`). Ein Pro-Mitglied
traegt drei, zwei tragen sechs; wer selbst Pro hat, belegt keinen Platz und kommt immer hinein.
Die Regel ist an zwei Stellen durchgesetzt und an dreien sichtbar -- sie soll nie still greifen:
- **Am Eingang** weisen `accept_shopping_invite` und `accept_finance_group_invite` einen Beitritt
  ohne Pro auf einen belegten Platz mit Meldung ab (`P0006`). Wer schon drin ist, kommt immer
  durch -- ein zweiter Klick auf denselben Link darf nicht an der Regel scheitern.
- **Im Betrieb** sind **alle** ohne Pro schreibgeschuetzt, sobald mehr von ihnen drin sind als
  Plaetze (`is_list_writable`, `is_group_writable` in den Schreib-Richtlinien -- nicht in den
  Lese-Richtlinien, der Zettel bleibt sichtbar). Das passiert nur noch, wenn ein Abo auslaeuft
  oder Mitglieder ueber eine verknuepfte Liste hereinkommen. Nicht nur "die letzten": wer zu
  viel ist, liesse sich nicht fair bestimmen. Wer Pro hat, schreibt weiter.
- **Sichtbar** in der Mitgliederliste ("3 von 3 Plaetzen belegt", rot bei zu vielen), unter dem
  Einladungscode ("Noch 2 Plaetze …" / "der Code funktioniert gerade nur fuer Personen mit
  Pro") und als "Nur lesen"-Banner mit Grund in der Liste und der Gruppe. Die Zahlen kommen aus
  `own_seats()` -- **nur Zahlen**, wer davon Pro hat, geht die anderen nichts an -- und landen
  ueber `SeatStatusRefresher` in beiden Verzeichnissen. Beide Motoren stossen ihn an, er
  antwortet aber nur alle paar Sekunden; die Texte baut `SeatStatusSummary`. Gezeigt wird das
  alles nur, solange erzwungen wird (`isEnforced`).
- **Die Regel loest die am Eigentuemer ab**: eine Liste haengt nicht mehr am Abo dessen, der sie
  angelegt hat, sondern an den Pro-Mitgliedern darin. `owner_is_pro` steht noch auf dem Server,
  die App liest es nicht mehr.
- **Ohne Pro zeigt der Finanz-Tab die Gruppen** (`FinanceTab` -> `FinanceGroupsView(showsProHint:)`),
  darueber eine Zeile zu den eigenen Finanzen mit dem Kaufblatt dahinter. Das Blatt "Gruppe"
  schrumpft dort auf den Beitritt zusammen, wie bei den Listen. Die Finanzsperre (Face ID) gilt
  auch dort.

- **Erzwungen wird noch nichts.** `app_settings.paid_features_enforced` steht auf `false`, und
  solange das so ist, gibt `is_pro_user` fuer jeden `true` zurueck -- auf dem Server **und** in
  der App. Die Schranken stehen trotzdem schon im Code: sie nachtraeglich in jede Ansicht
  einzufaedeln waere die teurere Reihenfolge. Umgelegt wird an **einer** Zeile, nicht an zwoelf.
- **Im Zweifel offen.** `EntitlementController` startet als berechtigt, und ein misslungener Ruf
  zum Server aendert daran nichts. Eine Schranke, die aus einem Netzfehler entsteht, nimmt dem
  Nutzer seine eigenen Daten weg -- und zwar genau dann, wenn er ohnehin schon ein Problem hat.
- **Der Stand des Abos steht in `subscriptions`, nicht an `profiles`.** Profile sind fuer alle
  sichtbar, mit denen man eine Liste teilt; was jemand bezahlt, geht die anderen nichts an.
  **Kein Schreibrecht fuer Nutzer**, auch nicht auf die eigene Zeile: ein Abo, das der Client
  setzen kann, ist keins. Geschrieben wird es allein von der Edge Function `app-store` ueber
  `apply_app_store_subscription` (Secret-Key), siehe unten.
- **Gefragt wird einmal** (`own_entitlement`): ob erzwungen wird und ob dieser Nutzer berechtigt
  ist, kommen zusammen zurueck. Zwei Abfragen waeren zwei Staende, die kurz auseinanderlaufen --
  und man saehe fuer einen Moment eine Schranke, die es nicht gibt.
- **Die Pro-Schranke liegt aussen, die Finanzsperre innen** (`FinanceTab`). Andersherum fragt
  Face ID, bevor ueberhaupt feststeht, dass der Bereich zu sehen ist.
- **`ProGate` baut den Inhalt nicht dahinter auf**, anders als `FinanceLockGate`. Dort geht es um
  Sekunden zwischen Sperre und Freigabe, hier um einen Zustand, der sich im Betrieb praktisch nie
  aendert -- einen ganzen Bereich samt Abfragen fuer jemanden zu bauen, der ihn nicht zu sehen
  bekommt, waere Arbeit fuer nichts.
- **Das Blatt "Neue Liste" bleibt fuer alle erreichbar** und schrumpft fuer nicht zahlende Nutzer
  auf den Beitritts-Teil zusammen. Es ist zugleich der einzige Weg in eine fremde Liste
  ("Beigetreten wird beim Anlegen einer Liste") -- es zu sperren hiesse, den kostenlosen Teil mit
  zu sperren.
- **Der Server prueft beim Beitreten und beim Schreiben, nie beim Lesen.** Eine Pruefung an
  den Lese-Richtlinien traefe mitten im Einkauf zu, wenn ein Abo an der Kasse auslaeuft.
  **Der Ausweg bleibt offen**: `transfer_shopping_list_ownership`, `leave_shopping_list` und die
  Gegenstuecke der Gruppen laufen als `security definer` und damit an den Richtlinien vorbei --
  niemand sitzt in einer Liste fest, die er nicht mehr aendern darf. Wer diese Funktionen auf
  gewoehnliche Richtlinien umbaut, schliesst die Tuer zu. Angezeigt wird der Schreibschutz ueber
  denselben `isReadOnlyShare`-Weg wie die Leser-Rolle -- eine zweite Sperre daneben waere eine
  zweite Regel, die auseinanderlaufen kann.
- **Gekauft wird mit StoreKit 2, geprueft wird auf dem Server** (`ProStore`,
  [supabase/functions/app-store](supabase/functions/app-store)). Die Produkte heissen wie in
  `ProProduct` (`yutrack.pro.monthly` / `.yearly`) und muessen in App Store Connect
  genau so angelegt sein. Das Kaufblatt kauft ueber die SwiftUI-Aktion `purchase` (sie kennt die
  Szene fuer Apples Bestaetigung); `ProStore` haengt davor die Nutzerkennung als
  `appAccountToken` an und reicht danach den signierten Kauf (`jwsRepresentation`) bei
  `/app-store/transactions` ein. **`finish()` erst nach der Antwort des Servers**: ein Kauf, den
  der Server nie gesehen hat, bleibt offen und kommt beim naechsten Start ueber
  `Transaction.unfinished` wieder -- sonst waere ein bezahlter Kauf bei einem Netzfehler weg.
  Verlaengerungen, Ablauf, Kulanz und Rueckerstattungen kommen ueber die App Store Server
  Notifications (V2) an dieselbe Funktion. Der Server prueft jeden JWS gegen Apples
  Wurzelzertifikat (Kette, Gueltigkeit zum Signaturzeitpunkt, Apples OIDs, Signatur) und leitet
  den Stand aus den **Zeitpunkten** im Kauf ab, nicht aus dem Typ der Nachricht. Eine aeltere
  Nachricht ueberschreibt keinen neueren Stand (`signed_at`); ein Kauf gehoert zu genau einem
  Konto (die Zeile eines anderen Kontos mit derselben Kaufkennung wird entfernt). Eine
  StoreKit-Konfigurationsdatei in Xcode geht **nicht** durch -- Xcode signiert nicht mit Apples
  Zertifikat --, ausprobiert wird mit einem Sandbox-Tester; Sandbox-Kaeufe schalten Pro frei
  und stehen mit `environment = 'Sandbox'` in `subscriptions`.
- **`set_own_subscription` ist weg.** Es war der Platzhalter, solange es nichts zu kaufen gab;
  ein Abo, das der Client setzen kann, ist keins. Die Zeile "Nur in der Entwicklung" in den
  Einstellungen zeigt nur noch, was der Server sagt.
- **Die Wege ausserhalb der Oberflaeche haben ihre eigene Schranke.** `ProGate` steht nur dort, wo
  eine View steht; Widgets und App Intents laufen daran vorbei. Sie lesen deshalb
  `ProEntitlement.current` aus den `UserDefaults` -- derselbe Abzug wie `MeasurementSystem.current`
  und `NotificationPreferences.current`, geschrieben vom `EntitlementController` bei jeder Antwort
  des Servers. **Kein Ruf zum Server je Intent**: Siri startet die App im Hintergrund und gibt der
  Antwort nur Sekunden, dieselbe Ueberlegung wie beim On-Device-Modell im Siri-Pfad.
- **Der Widget-Schnappschuss traegt `requiresPro` und dann *keine Zahlen*.** Nicht erst das Widget
  entscheidet: die Datei liegt im geteilten Container, den die Extension jederzeit lesen kann --
  ein Saldo darin waere schon vor dem ersten gezeichneten Widget heraus. Dieselbe Ueberlegung wie
  bei `finance.isLocked`, und das Feld steht wie jedes neue **optional in beiden**
  `WidgetSnapshot.swift`. Geschrieben wird der Schnappschuss zusaetzlich bei jeder Aenderung des
  Berechtigungsstands (`onChange` in `ContentView`) -- beim Start entsteht er, **bevor** die
  Antwort des Servers da ist, und zeigte sonst bis zum naechsten Anlass die alten Zahlen.
- **Der Einkauf bleibt im Schnappschuss vollstaendig** -- er ist der kostenlose Teil. Die Live
  Activity ebenso: ihr `ContentState` traegt Artikel, Zahlen zum Einkauf und das Theme, nichts
  aus Kalorien oder Finanzen. Sie braucht deshalb keine Schranke; das ist geprueft und kein
  Versehen.
- **Eine eigene Liste ist der bezahlte Teil des Einkaufs, mitmachen in einer fremden der
  kostenlose.** Ohne Berechtigung bleibt eine eigene Liste deshalb lesbar, aber unveraenderlich
  (`ShoppingMemberDirectory.isLockedByOwnPlan`) -- dieselbe Antwort wie beim Server, der ihr
  Anlegen ohnehin abweist. Das trifft vor allem die Liste, die `ShoppingDefaultsResolver` beim
  Anlegen eines Kontos von selbst erzeugt: **ohne bekannten Eigentuemer gilt eine Liste als
  eigene**, denn genau das ist eine, die noch nie abgeglichen wurde. **Sobald der Server Plaetze
  fuer die Liste nennt, gilt allein seine Regel** -- eine eigene Liste mit einem Pro-Mitglied
  darin ist fuer den Eigentuemer ohne Pro ein normaler Platz. Angezeigt wird es ueber
  denselben `isReadOnlyShare`-Weg wie die Leser-Rolle und die Plaetze -- drei Gruende, **eine**
  Regel; drei Sperren nebeneinander waeren drei, die auseinanderlaufen koennen.
- **Was noch fehlt, bevor `paid_features_enforced` auf `true` darf**: die Produkte in App
  Store Connect (Kennungen wie in `ProProduct`), die Notification-Adresse dort, `supabase db
  push` und `supabase functions deploy app-store` (siehe die README der Funktion), ein Link zur
  Datenschutzerklaerung im Kaufblatt (Apple verlangt ihn neben den Nutzungsbedingungen; die
  Homepage dafuer gibt es noch nicht), und die Teilnahme **ohne Anmeldung** -- die steht so in
  der Aufgabe und widerspricht heute noch dem Anmeldeschirm, der ueber allem liegt.

### Konto und Server (im Aufbau)

Ziel ist ein echtes Konto: angemeldet wird mit Apple, die Daten sollen kuenftig am Konto haengen
statt allein in der privaten iCloud-Datenbank. **Fertig ist bisher die Anmeldung und die
Schnittstelle dorthin, nicht der Abgleich** -- Einkauf, Finanzen und Kalorien laufen unveraendert
ueber SwiftData und CloudKit.

- **Die App spricht nie mit Supabase, sondern mit Protokollen** (`AccountService`,
  `ShoppingSyncService` in [Backend/BackendServices.swift](YuTrack/Backend/BackendServices.swift)).
  Der Dienst dahinter steht in genau einem Ordner (`Backend/Supabase`). Ein Wechsel tauscht die
  Umsetzung, nicht die Aufrufstellen. Auch die Spaltennamen bleiben dort: die App kennt nur
  `RemoteShoppingList` und Konsorten, die Umsetzung auf `owner_id` und `category_names` steht in
  `SupabaseRows.swift`.
- **Der Projektschluessel steht nur im `apikey`-Header.** In `Authorization` gehoert
  ausschliesslich das Zugriffstoken des angemeldeten Nutzers: die neuen Schluessel
  (`sb_publishable_…`) sind keine JWTs mehr, und PostgREST weist sie dort als ungueltig ab. Der
  alte `anon key` funktionierte in beiden Headern -- daher stammt die Verwechslung.
- **Ohne hinterlegten Dienst laeuft alles wie bisher.** `SupabaseConfiguration.plist` ist leer
  ausgeliefert; `BackendEnvironment` setzt dann die `Unconfigured`-Fassungen ein, und jeder Aufruf
  meldet `notConfigured` statt still nichts zu tun -- ein stiller Rueckfall sieht wie ein
  gelungener Abgleich aus.
- **Kein Fremdpaket.** Von Supabase braucht die App zwei Wege -- Anmeldung (GoTrue) und Tabellen
  (PostgREST) --, beides gewoehnliches REST ueber `URLSession`. Kommt Realtime oder Storage dazu,
  ist `SupabaseTransport` die Stelle, die durch das offizielle Paket ersetzt wird.
- **Die Zeilen kodieren ihre leeren Felder von Hand als `null`.** Swift laesst `nil`-Optionale
  beim Kodieren weg, und ein Upsert aendert keine Spalte, die er nicht bekommt -- ein einmal
  gesetzter Wert liesse sich damit nie wieder leeren. Genau daran scheiterte das Entfernen eines
  Artikelbildes: der Pfad blieb stehen, und die anderen Geraete zeigten es weiter. `updated_at`
  fehlt in diesen Kodierungen dagegen absichtlich.
- **`updated_at` setzt der Server, nicht das Geraet** (Trigger in der Migration, und die App
  schickt die Spalte gar nicht erst mit). Eine falsch gestellte Geraeteuhr wuerde sonst entweder
  jede fremde Aenderung ueberschreiben oder nie wieder abgeholt werden.
- **Geloescht wird mit `deleted_at`, nicht mit `DELETE`.** Ohne Grabstein erfaehrt ein Geraet nie,
  dass ein Artikel weg ist -- es kennt ihn noch und legt ihn beim naechsten Senden wieder an.
  Dasselbe Problem, das `ShoppingShareRecords.plan` auf der CloudKit-Seite loest.
- **Die Nonce ist Pflicht.** Apple legt im Identitaets-Token nur ihren Hash ab; der Server
  vergleicht ihn mit dem Rohwert, den die App mitschickt. Ohne das liesse sich ein anderswo
  abgefangenes Token einreichen. Vor jedem Versuch eine neue -- eine wiederverwendete macht genau
  die Zuordnung wertlos, fuer die es sie gibt.
- **Die Berechtigungen stehen in der Datenbank, nicht in der App** (Row Level Security in
  [supabase/migrations](supabase/migrations)). `is_list_member` ist `security definer`, weil eine
  Richtlinie, die selbst wieder eine Tabelle mit Richtlinie abfragt, sonst in eine Rekursion
  laeuft. Eine unbekannte Rolle faellt beim Lesen auf `viewer` zurueck, nie auf Schreibrecht.
- **Der Eigentuemer zaehlt ueberall als Mitglied**, und zwar in `is_list_member` selbst. Die
  Listen-Richtlinien fragten "owner_id oder Mitglied", die Artikel-Richtlinien nur die
  Mitgliedschaft -- fehlte dem Eigentuemer die Mitgliedszeile, durfte er seine Liste anlegen,
  ihre Artikel aber weder lesen noch schreiben. Von aussen sah das aus, als kaeme ausgerechnet
  beim Eigentuemer nichts an. Die Mitgliedszeile bleibt trotzdem noetig: aus ihr liest die App,
  wer zu einer Liste gehoert.

Lokal: `supabase start` im Repo-Wurzelverzeichnis (braucht Docker), dann Adresse und `anon key`
aus der Ausgabe in `YuTrack/Backend/Supabase/SupabaseConfiguration.plist` eintragen.

### Abgleich der Einkaufslisten mit dem Server

**Lokal bleibt die Quelle fuer die Oberflaeche.** Geschrieben wird weiterhin sofort in SwiftData,
der Abgleich laeuft danach -- alles andere waere gegen die oberste Priorität dieser App. Der
Abgleich laeuft beim Start und beim Wechsel in den Vordergrund; ohne hinterlegten Dienst oder ohne
Anmeldung tut er nichts.

- **Verglichen werden Fingerabdruecke, nicht Zeitstempel** (`ShoppingSyncPlanner`, rein und per
  `swift` pruefbar). Drei Staende stehen sich gegenueber: hier, dort, und der zuletzt geeinigte.
  Ohne den mittleren liesse sich "hier neu" nicht von "dort geloescht" unterscheiden -- SwiftData
  fuehrt keine Grabsteine, ein verschwundener Eintrag sieht sonst aus wie einer, den es nie gab.
- **Bei beidseitiger Aenderung gewinnt der Server.** Nicht weil das klueger waere, sondern weil es
  die einzige Regel ist, die auf allen Geraeten gleich ausfaellt; jede Regel ueber Geraete-
  Zeitstempel haengt an deren Uhren. Dieselbe Entscheidung wie im CloudKit-Abgleich.
- **"Zuletzt gelöscht" ist fuer den Abgleich weg.** Ein Artikel mit `deletedAt` steht nicht im
  lokalen Bestand des Planers; er bekommt deshalb den Grabstein auf dem Server, und ein
  Zurueckholen (`deletedAt = nil`) hebt ihn beim naechsten Senden wieder auf -- der Planer sieht
  "hier da, dort Grabstein, nicht bekannt" und laedt hoch. Umgekehrt landet ein Grabstein vom
  Server lokal **nicht** als Loeschung, sondern in "Zuletzt gelöscht" (`plan.deleteLocally`),
  und ein wieder auftauchender Artikel setzt `deletedAt` zurueck (`plan.apply`). Keiner der
  beiden Wege darf `modelContext.delete` rufen -- endgueltig loescht nur der Nutzer oder die
  30-Tage-Frist.
- **Ein hier geloeschter Eintrag wird dort zum Grabstein** (`deleted_at`), nicht zur entfernten
  Zeile. Sonst erfaehrt ein zweites Geraet nie davon und legt ihn beim naechsten Senden wieder an.
- **Die Sperre gegen zwei gleichzeitige Abgleiche wird `vor` dem ersten `await` gesetzt.**
  Zwischen `guard !isRunning` und `isRunning = true` lag ein `await sessions.currentUserID()`, und
  in dieser Luecke kam ein zweiter Aufrufer durch dieselbe Sperre. Beim Start gibt es genau zwei
  -- `ContentView.task` und der Wechsel nach `.active` --, beide lasen denselben lokalen Bestand,
  bevor einer von beiden etwas eingefuegt hatte, und legten fuer jeden empfangenen Datensatz ein
  eigenes Objekt an. So entstanden nach jedem Start kurz doppelte Artikel, obwohl der Server jeden
  nur einmal fuehrt. `@MainActor` schuetzt davor **nicht**: es macht die Abschnitte zwischen den
  `await`s atomar, nicht den ganzen Aufruf. Die Regel gilt fuer alle drei Abgleiche und fuer beide
  Wege (`syncIfPossible`, `pushLocalChanges`).
- **Speichern im Abgleich wird nicht verschluckt** (`persist`). Schlaegt es fehl, bleiben die
  gerade angelegten Artikel als unbestaetigte Einfuegungen liegen -- der naechste Durchgang findet
  sie nicht und legt sie ein zweites Mal an. Genau so entstehen Doppel, die ein Neustart wieder
  wegnimmt, ohne dass je etwas im Log stand. Mit `try?` sieht das aus wie ein gelungener Abgleich.
- **Aufgeraeumt wird auch nach dem Abgleich**, nicht nur beim Start und beim Wechsel nach vorn:
  entsteht ein Doppel waehrend die App laeuft, stuende es sonst bis zum naechsten Start da.
- **Ein Nachschlagen, das danebengreifen kann, darf nicht in ein Einfuegen muenden.** Die Artikel
  wurden in der Menge der abgeglichenen Listen gesucht, aber unbedingt angelegt -- wer durch diese
  Einschraenkung fiel, bekam ein **zweites** Objekt mit derselben Kennung. Zwei Objekte mit
  gleicher `id` sind fuer die Oberflaeche derselbe Eintrag: sie stehen doppelt da, und eine
  Wischgeste faerbt beide Zeilen rot. Auffallen tut es erst beim naechsten Start, weil
  `deduplicateShoppingListsAndItems` dort aufraeumt -- der Fehler sieht deshalb aus wie ein
  Anzeigefehler und ist keiner. Gesucht wird jetzt ueber **alle** Artikel; eingeschraenkt bleibt
  nur der Plan.
- **Ist ein Eintrag hier vorhanden und dort spurlos verschwunden, wird er hochgeladen** -- nicht
  geloescht. Ein Eintrag zu viel ist aergerlich, ein verlorener Einkaufszettel schlimmer.
- **Wer lokal leert, muss den geeinigten Stand mitleeren.** "Hier weg, aber im geeinigten Stand
  vorhanden" heisst fuer den Planer: der Nutzer hat geloescht -- und der Server bekommt Grabsteine
  fuer den gesamten Bestand. Genau so sind einmal alle Daten eines Kontos verschwunden.
  `AccountScope.clearSyncedData` leert deshalb beides, und `looksLikeDataLoss` haelt einen
  Abgleich an, der **alles** loeschen wuerde, waehrend lokal nichts mehr steht. Einzelne
  Loeschungen laufen weiter durch; angehalten wird nur der Fall, der nach Datenverlust aussieht.
- **Der geeinigte Stand liegt je Konto getrennt** (`ShoppingSyncState`, Schluessel mit der
  Nutzerkennung). Ohne diese Trennung hielte die App nach einem Kontowechsel die Listen des einen
  Kontos fuer den bekannten Stand des anderen und loeschte sie serverseitig weg.
- **Der Takt wird als Erstes angestossen, nicht als Letztes.** Er stand am Ende einer Kette von
  `await`s in `ContentView.task` -- und ein `.task` bricht ab, sobald seine Ansicht verschwindet.
  Wer in dieser Zeit den Tab wechselte oder am Anmeldeschirm haengenblieb, bekam nie einen Takt,
  und fremde Aenderungen kamen nur beim Herunterziehen an. `startLiveUpdates` ist absichtlich
  mehrfach ungefaehrlich, damit es vor alles gezogen werden kann.
  **Ein Tick, der auf einen laufenden Upload trifft, wird nachgeholt** und nicht verworfen: weil
  jede Speicherung einen Upload anstoesst, traf das beim Tippen oft genug, um wie "kommt nicht
  an" auszusehen. Fuenf Versuche im Sekundenabstand, dann der naechste Tick -- unbegrenzt zu
  warten begruebe die Finanzen und Kalorien darunter.
- **Der Takt holt nur, er schickt nichts.** Solange die App vorn ist, laeuft der volle Abgleich
  alle acht Sekunden (`startLiveUpdates`), im Hintergrund gar nicht -- fremde Aenderungen kommen
  ueber dieses Intervall, nicht ueber einen Draht. Supabase Realtime waere die naechste Stufe.
  **Hinaus geht es dagegen sofort**, siehe unten: haenge das Hochladen am Takt, stuende ein
  gerade erfasster Artikel bis zu acht Sekunden lang nur hier.
- **Artikelbilder liegen in Storage, nicht in der Tabelle** (Bucket `shopping-item-images`,
  Pfad `<list_id>/<item_id>.jpg`). Ein Bild in einer Spalte laedt bei jeder Abfrage mit, und die
  Liste wird alle acht Sekunden abgefragt. Der Pfad traegt die Liste voran, damit die Berechtigung
  im Namen steht: die Richtlinien in Storage lesen den ersten Abschnitt und fragen dieselbe
  Funktion wie ueberall sonst (`is_list_member`).
  **Bilder laufen neben dem Fingerabdruck-Vergleich, nicht darin**: ein neu aufgenommenes Foto
  aendert weder Name noch Menge, der Eintrag gilt also als unveraendert und wuerde nie
  hochgeladen. Verglichen werden dort dieselben drei Staende wie sonst -- hier, dort, und der
  zuletzt geeinigte (`ShoppingSyncState.images`, ein Inhaltsabdruck des Bildes). Der mittlere ist
  auch hier der entscheidende: ohne ihn ist "hier kein Bild" nicht von "hier geloescht" zu
  unterscheiden, und ein entferntes Bild kommt beim naechsten Abgleich zurueck. Ein **ersetztes**
  Bild faellt ueber denselben Abdruck auf; ein Vergleich, der nur auf das Vorhandensein schaut,
  wuerde es uebersehen. Die Vorschau wird beim Empfangen neu gerechnet, statt sie ein zweites Mal
  zu uebertragen. **Loescht jemand ein Bild, verschwindet es ueberall**: der Server bekommt eine
  Loeschung in Storage *und* eine geleerte Spalte, und wer sich ueber dasselbe Bild einig war und
  keinen Pfad mehr sieht, entfernt es ebenfalls. Ein eigenes, noch nicht gesendetes Bild ist davon
  nicht betroffen -- dahinter steht kein geeinigter Abdruck.
  **Der Pfad wird unabhaengig vom Plan uebernommen**, aus demselben Grund: der Artikel gilt als
  unveraendert, es gaebe also kein Anwenden -- und das andere Geraet erfuehre den Pfad nie.
  Dasselbe gilt fuer `created_by`.
- **Wer einen Artikel angelegt hat, steht in `created_by`** und landet beim Anwenden in
  `ShoppingListItem.addedByUserRecordName` -- demselben Feld, das der CloudKit-Weg benutzt, nur
  mit der Supabase-Kennung. Angezeigt wird es ueber `ShoppingMemberDirectory`, das der Abgleich
  mit Mitgliedern und Profilen fuellt; ohne Namen daraus stuende dort nur eine Kennung. Als
  geteilt gilt eine Liste, sobald jemand ausser einem selbst dazugehoert -- sonst traegt jede
  Zeile einer Einzelliste einen Avatar, der immer dieselbe Person zeigt.
- **Jede lokale Aenderung geht sofort hinaus** (`pushLocalChanges`, angestossen aus
  `ModelContext.didSave` in `ContentView` und zusaetzlich aus `notifyShareOfLocalChange`, weil die
  Autosave nach dem Tippen nicht verlaesslich gleich laeuft). Der Weg **fragt den Server nicht**:
  verglichen wird allein hier gegen den zuletzt geeinigten Stand, sonst haenge das Speichern
  wieder an einer Antwort aus dem Netz. Was dabei hier fehlt, aber im geeinigten Stand steht,
  wird als Grabstein gemeldet -- per `PATCH` auf `deleted_at`, nicht als Upsert der ganzen Zeile:
  die alte Zeile liegt hier ja nicht mehr, ein Upsert wuerde die uebrigen Felder mit dem
  ueberschreiben, was das Geraet noch zu wissen glaubt. Dieselbe Bremse wie im vollen Abgleich
  gilt auch hier: sind hier alle weg, wird nichts gemeldet.
  **Dateien bleiben beim Takt** (Artikelbilder, Belege): ob sie hochzuladen sind, entscheidet ein
  Inhaltsabdruck, und ein paar Megabyte gehoeren nicht an jede Speicherung.
- **Vor dem Einladen wird abgeglichen.** Eine gerade angelegte Liste steht noch nicht auf dem
  Server, und dort gilt als Eigentuemer nur, wer in einer Zeile steht. Ohne diesen Schritt
  scheitert das Einladen zu genau der Liste, die man eben erstellt hat -- der haeufigste Fall.
- **Artikel erst nach den Listen**, und nur fuer Listen, die es danach noch gibt: ein Artikel ohne
  seine Liste hat nirgends hin.
- **Der Einkauf ist aus iCloud heraus** -- inzwischen alles: der Container hat vier rein lokale
  Konfigurationen (`settings.store`, `finance.store`, `shopping.store`, `nutrition.store`), der
  alte `default.store` wird nicht mehr geoeffnet.
  **Beide Konfigurationen sind benannt**, und das Gesamtschema entsteht aus ihren Teilmengen
  (`allModels`), nicht daneben von Hand. Mit mehreren Speichern entscheidet SwiftData anhand der
  Konfiguration, wohin ein neu eingefuegtes Objekt gehoert; findet es keine, wirft es
  `Can't assign an object to a store that does not contain the object's entity` -- und zwar erst
  **beim Anlegen**, nicht beim Start. Ein Modell, das in keiner der beiden Listen steht, faellt
  also nirgends auf, bis jemand einen Datensatz dieser Art anlegt.
- **Der Umzug laeuft einmalig beim Start** (`ShoppingStoreMigration`, vor jeder Ansicht -- sonst
  sieht der Nutzer einmal eine leere App). Kopiert wird alles, auch was der Server nicht traegt:
  Bilder, gelernte Regeln samt bevorzugter Einheit, Kaufhistorie, Sortierreihenfolgen. Ohne die
  beiden letzten faengt die App bei null an: Kategorien wieder raten, Vorschlaege blind, der
  Wortschatz der Spracherkennung leer.
  **Ausgelagerte Blobs stehen nicht in der Store-Datei**: `@Attribute(.externalStorage)` legt sie
  in einem Nachbarverzeichnis `.<name>_SUPPORT` ab, und zwar nur die grossen -- kleine schreibt
  Core Data direkt hinein. Wer beim Kopieren nur die `.store` mitnimmt, liest spaeter `nil`, und
  das faellt erst bei den grossen Bildern auf. `AttachedDataRepair` holt nach, was den ersten
  Umzuegen dadurch gefehlt hat; moeglich ist das nur, weil der alte Speicher unberuehrt liegt.
  **Gelesen wird aus einer Kopie** des alten Speichers -- die Datei ist vom laufenden Container
  schon geoeffnet, und zwei Zugriffe auf dieselbe SQLite-Datei sind der zuverlaessige Weg in eine
  Sperre. Die Begleitdateien (`-wal`, `-shm`) gehoeren mitkopiert, sonst fehlt alles, was noch im
  Journal steht. Der **alte Speicher wird nicht angeruehrt** und bleibt als Rueckfall liegen.
  Schlaegt der Umzug fehl, wird er **nicht** als erledigt vermerkt: ein leerer Einkauf ist besser
  zu ertragen als einer, der stillschweigend fuer immer leer bleibt.
- **Die alte Freigabe ueber `CKShare` laeuft noch daneben.** Sie greift auf einen eigenen
  CloudKit-Container zu und ist vom Umzug unberuehrt, aber sie spiegelt jetzt Daten, die
  SwiftData nicht mehr ueber iCloud abgleicht. Sie faellt weg, sobald die Einladungen ueber das
  Konto sich bewaehrt haben.

### Community Layouts

Ein Ladenlayout laesst sich veroeffentlichen (`ShoppingLayoutDetailView` -> Abschnitt
"Community"); die veroeffentlichten stehen unter Layouts verwalten -> Community Layouts, mit
Suche, Sortierung (Beliebt / Neu / Aelteste) und Likes.

- **Ein Community-Layout ist eine Kopiervorlage, kein geteilter Datensatz.** Wer speichert,
  bekommt ein gewoehnliches eigenes Layout mit eigener Kennung; danach verbindet die beiden
  nichts mehr. Deshalb gibt es hier keinen Abgleich, keine Mitgliedschaft und nichts Lokales --
  die Liste wird bei jedem Hinschauen frisch geholt.
- **Aus demselben Grund wird wirklich geloescht statt einen Grabstein zu setzen.** Grabsteine
  gibt es, damit ein Geraet vom Verschwinden erfaehrt, das den Eintrag noch kennt; hier kennt
  ihn keines.
- **Die Kennung ist auf beiden Seiten dieselbe.** "Ist dieses Layout schon veroeffentlicht?"
  beantwortet damit der Server (`layout(id:)`) -- im lokalen Modell steht dafuer kein Feld, und
  es braucht keine Schema-Aenderung.
- **Veroeffentlichen und Aendern sind getrennte Wege**, weil sie es auf dem Server auch sind:
  `like_count` gehoert dem Server, und eine Richtlinie kennt keine Spalten. Deshalb steht das
  Aenderungsrecht auf `name` und `category_names` (`revoke update … grant update (…)`), und ein
  Upsert, der `author_id` mitschreiben muesste, scheiterte daran.
- **Der Fremdschluessel zeigt auf `profiles`, nicht auf `auth.users`** -- nur so kommt der Name
  des Autors in derselben Abfrage mit, statt in einer Runde je Zeile. Ein Konto, das noch nie
  abgeglichen hat, hat dort keine Zeile; ein `before insert`-Trigger legt sie an, sonst
  scheiterte das Veroeffentlichen ausgerechnet beim ersten Mal.
- **Fremde Layouts lassen sich melden und ihre Autoren blockieren** (⋯-Menue im Detail,
  `community_layout_reports`, `community_blocks`). Gefiltert wird **in der Lese-Richtlinie auf
  dem Server**, nicht in der App: wer meldet oder blockiert, sieht das Layout nach dem naechsten
  Laden nicht mehr; drei Meldungen von drei Personen setzen `hidden_at` fuer alle (Trigger), der
  Autor sieht sein Layout weiter und kann es zurueckziehen. Geprueft wird im Supabase-Dashboard
  (`hidden_at` leeren oder Zeile loeschen) -- kein eigenes Admin-Werkzeug, solange es eine
  Handvoll Meldungen sind. Verlangt von App-Review-Richtlinie 1.2 fuer nutzererzeugte Inhalte.
  Die Unterabfragen der Richtlinien stehen in `community_layout_is_own` und
  `community_layout_is_excluded` (`security definer`) -- direkt in den Richtlinien riefen sich
  Meldungen und Layouts gegenseitig auf ("infinite recursion detected in policy").
- **Wer veroeffentlicht, macht seinen Anzeigenamen sichtbar** -- die Richtlinie auf `profiles`
  hat dafuer einen zweiten Zweig (`is_community_layout_author`). Sonst bleibt die Sichtbarkeit
  von Profilen, wie sie war.
- **Sichtbar sind nur die eigenen Likes**, die Zahl steht an der Zeile. Wer wen mag, geht
  niemanden etwas an -- und nach `count(*)` je Zeile liesse sich nicht sortieren.
- **Der Haken sitzt sofort, gesendet wird danach.** Scheitert es, faellt die Anzeige zurueck.
- **Der Suchbegriff darf nicht in Anfuehrungszeichen stehen.** PostgREST setzt bei `ilike` den
  Stern in ein Prozent um -- aber nicht in einem gequoteten Wert: dort steht der Stern fuer sich
  selbst, und die Suche fand nur Namen, die wirklich einen Stern enthalten (also keine). Deshalb
  ohne Anfuehrungszeichen, und stattdessen faellt vorher heraus, was PostgREST als Struktur liest
  oder das Muster veraendern wuerde (`CommunityLayoutSearchFilter`, rein und per `swift`
  pruefbar).
- **Ein Layout aus einer geteilten Liste laesst sich ebenso uebernehmen.** Es steht in der
  Layout-Uebersicht in einem eigenen Abschnitt; Tippen legt eine eigene Kopie an. Beide Wege --
  Community und geteilte Liste -- gehen durch `ShoppingLayoutDuplicator`. Beim Layout einer
  geteilten Liste fahren die **gelernten Regeln mit**: sie zeigen auf Kategorienamen, und die
  sind in der Kopie dieselben; ohne sie faengt die Kopie beim Einordnen wieder bei null an.

### Abgleich der Finanzen mit dem Server

Nach demselben Muster wie der Einkauf: Fingerabdruecke dreier Staende, Grabsteine statt
Loeschungen, `updated_at` vom Server, einzeln hochgeladen. **Die Finanzen sind aus iCloud
heraus**: sie liegen in `finance.store` mit `cloudKitDatabase: .none`, der Umzug lief einmalig
beim Start (`FinanceStoreMigration`, dieselbe Machart wie beim Einkauf -- aus einer Kopie gelesen,
der alte Speicher bleibt unangetastet liegen).

Die **Einstellungen** und `ReceiptMerchantRule` sind seit dem Ende von iCloud geraetegebunden
(`settings.store`): die gelernten Bon-Zuordnungen traegt der Server noch nicht.

- **Finanzen gehoeren einer Person.** Es gibt keine Mitglieder und keine Freigabe; die Richtlinien
  fragen ausschliesslich `owner_id = auth.uid()`. Ein Berechtigungsmodell fuer geteilte Konten
  vorwegzunehmen hiesse, eines zu pflegen, das niemand benutzt.
- **Fuenf Arten von Datensaetzen** (Kategorien, Buchungen, wiederkehrende Buchungen, Budgets,
  Belege) laufen durch denselben Planer wie der Einkauf -- er kennt nur `[UUID: String]` und ist
  deshalb wiederverwendbar.
- **Pfade in Storage werden als `uuid` verglichen, nicht als Text.** `UUID.uuidString` liefert in
  Swift Grossbuchstaben, `auth.uid()::text` kommt klein zurueck -- ein Textvergleich ist damit nie
  wahr, und Upload wie Download werden abgewiesen. Sichtbar wird das als Beleg, der als Zeile
  ankommt und als Datei nie. Bei den Artikelbildern stand zufaellig von Anfang an ein Cast auf
  `uuid`, deshalb sind sie nie aufgefallen.
- **Belege laufen in zwei Schritten**: erst die Zeilen -- wer hat welchen Beleg an welcher
  Buchung --, dann die Dateien in Storage (`finance-attachments`, Pfad
  `<owner_id>/<attachment_id>`, **klein geschrieben**). Getrennt, weil eine Datei mehrere Megabyte hat und der Abgleich
  alle acht Sekunden laeuft. Fuer die Dateien gilt derselbe Dreiervergleich wie bei den
  Artikelbildern, mit dem Inhaltsabdruck als geeinigtem Stand -- ohne ihn ist "hier keine Datei"
  nicht von "hier geloescht" zu trennen. Ein Beleg ohne seine Buchung wird uebersprungen, nicht
  angelegt: er haette nirgends hin, und beim naechsten Durchgang ist sie da.
- Zeichenketten-Felder wie `reminderLeadTimesRaw` oder `limitsRaw` reisen **so, wie sie lokal
  liegen**. Sie hier zu zerlegen hiesse, dieselbe Kodierung an zwei Stellen zu pflegen.

### Finanzen teilen (Gruppen)

Neben den eigenen Buchungen gibt es **Gruppen** (`FinanceGroup`), in denen mehrere Leute
Ausgaben untereinander aufteilen. Einstieg: Finanzen -> Gruppen (`FinanceGroupsView`), je Gruppe
`FinanceGroupDetailView`. Sechs Datensaetze, eigener Motor (`FinanceGroupSyncEngine`, eigener
Schluessel `financeGroupSyncState-`), dieselben Regeln wie ueberall: Dreiervergleich, Grabsteine,
`updated_at` vom Server, Sonde vor dem Holen.

- **Die Kasse ist das gemeinsame Saldo.** Einnahmen (`kind = income`) fuellen sie, Ausgaben
  (`kind = expense`) koennen ganz oder teilweise daraus bezahlt werden (`potAmount`). `amount` ist
  immer der positive Betrag; das Vorzeichen steckt in der Art. Der Rest einer Ausgabe sind
  **Anteile** (`FinanceGroupShare`, je Mitglied eine Zeile) -- was niemand traegt, ist **offen**
  und steht im Reiter "Offen", wo sich jedes Mitglied selbst eintragen kann. Bei einer Einnahme
  sagen die Anteile, wer eingezahlt hat. Die Rechnung dazu (`FinanceGroupLedger`, auch die
  Beitraege je Person und Zeitraum) ist rein und in Cent, damit "10 durch 3" aufgeht.
- **Dieselbe Maske wie in den eigenen Finanzen** (`FinanceGroupTransactionEditor`): Art oben,
  Betrag, Beschreibung, Kategorien als Kacheln, Datum, Belege -- `TransactionTypePicker`,
  `CategoryTile`, `AddCategoryTile`, `ReceiptAttachmentsSection` und `ReceiptKeyboardButton` sind
  dafuer aus `AddTransactionView` heraus sichtbar. Angelegt wird ueber die Leiste unten -- Suche,
  Bon scannen, Plus, dieselbe wie in den Finanzen --, nicht ueber ein Plus in der Leiste oben.
  Der Scan laeuft ueber `receiptCapture(defaultGroupID:)`: die Maske beginnt mit dieser Gruppe
  vorgewaehlt.
- **Die Kategorien gehoeren der Gruppe** (`FinanceGroupCategory`, Tabelle
  `finance_group_categories`): Name und Symbol sind fuer alle Mitglieder dieselben, und die
  Zeile zeigt das Symbol statt eines Pfeils. Vorher waehlte jeder aus seinen eigenen, und die
  anderen sahen nur einen Namen. Eine neue Gruppe **beginnt mit den Kategorien des Anlegers**;
  eine Gruppe ohne Kategorien bekommt sie vom Eigentuemer beim ersten Oeffnen nachgereicht
  (`seedCategoriesIfNeeded`, erst nach einem Abgleich und gegen einen frischen Fetch, damit zwei
  Geraete nicht dieselben anlegen). Umbenennen zieht die Buchungen der Gruppe und die eigene
  Zuordnung mit; die Zuordnungen der anderen entstehen beim naechsten Abgleich neu.
- **Belege haengen an Gruppenbuchungen wie an den eigenen** (`FinanceGroupAttachment`, Eimer
  `finance-group-attachments`, Pfad `<group_id>/<attachment_id>`, damit die Berechtigung im
  Namen steht wie bei den Artikelbildern). Zeilen sofort, Dateien beim Takt, Dreiervergleich
  ueber den Inhaltsabdruck (`attachmentFiles`) -- dieselbe Machart wie `FinanceSyncEngine`. Ein
  angehaengter Bon fuellt Betrag, Titel und Kategorie vor, sofern der Nutzer sie noch nicht
  angefasst hat. **Die Spiegelbuchung traegt den Beleg nicht** -- er gehoert zur Gruppe.
- **Anteile auch als Prozentsatz** (`FinanceGroupSplit`, rein und per `swift` pruefbar):
  vorgeschlagen werden der gleiche Anteil aller Mitglieder (bei dreien 33 %, bei vieren 25 %),
  die Haelfte und alles; jeder andere Wert bis 100 laesst sich tippen. **Prozent heisst immer:
  vom ganzen Betrag** -- 25 EUR von 100 sind 25 %, auch wenn 50 aus der Kasse kommen. Nur der
  gleiche Anteil teilt den Rest ohne Kasse, weil er genau das meint, und beschriftet sich mit
  dem, was dabei herauskommt. Er ist auf den Cent das, was `equalSplit` dem Ersten gibt. Beim
  Uebernehmen deckelt der offene Rest; in der Maske ersetzt "Gleich aufteilen" alle Anteile.
  Beim Uebernehmen kommt **"Rest"** dazu (`claimSuggestions`): der offene Betrag auf den Cent --
  ausser er ist ohnehin alles (dann steht schon "100 %") oder deckt sich mit einem anderen
  Vorschlag; zweimal derselbe Betrag unter zwei Namen verwirrt nur.
  Betrag und Prozentsatz stehen **beide in der Zeile**, der gerade eingegebene gross, der andere
  klein darunter; der Pfeilknopf davor schaltet um und sonst nichts. Die Vorschlaege liegen
  **ueber der Tastatur des Prozentfelds** -- dieselbe Chip-Leiste wie in der Einkaufsliste
  (`SuggestionChipsRow` als `inputAccessoryView` ueber `SuggestionAccessoryController`, jetzt
  mit "Fertig" am rechten Rand fuer Zifferntastaturen), kein Menue, kein Dialog. **Nicht in die
  SwiftUI-Tastaturleiste** (`ToolbarItemGroup(placement: .keyboard)`): die zeichnet eigene
  Chips zerhackt. `PercentInput` ist deshalb ein `UITextField`, laesst nur Ziffern und einen
  Trenner zu und deckelt bei 100. Das Feld hat eine feste Breite, damit der Knopf beim
  Umschalten nicht wandert. **Das Betragsfeld der Zeile ist aus demselben Grund `CentInput`**
  (ebenfalls `UITextField`, Ziffern schieben von rechts herein) und nicht `CentAmountInput`:
  das haengt an der SwiftUI-Tastaturleiste und haette keine Chips. **Die Chips sprechen die
  Waehrung des Feldes**: im Prozentfeld "50 %", im Betragsfeld "100,00 €" (der andere Wert klein
  darunter); "Gleicher Anteil" und "Rest" tragen ihren Namen. Der Rest einer Zeile ist, was nach
  den anderen Zeilen noch uebrig ist, und kommt nur, wenn er sich mit keinem Vorschlag deckt.
  Der Prozentsatz folgt dem Betrag (auch nach "Gleich aufteilen") und umgekehrt; nachgezogen wird
  nur, wenn das Feld nicht ohnehin schon diesen Betrag meint, sonst rundet ein getippter Betrag
  ueber den Prozentsatz auf sich selbst zurueck. `PercentInput` traegt wie `CentAmountInput` ein
  "Fertig" ueber der Zifferntastatur -- Wischen allein reicht nicht.
  Die Reihenfolge der Maske ist Betrag, Beschreibung, Aufteilung, Kategorie, Beleg, Datum und
  Notiz; die eigene Buchungsmaske folgt derselben Ordnung (ohne Aufteilung, mit Tags und
  Wiederholung am Ende).
- **Keine Reiter mehr -- die Gruppe ist gebaut wie die Finanzuebersicht, nur schlanker**: oben
  die Kasse und die Mitglieder, darunter `FinanceGroupOverviewHeader` (Zeitraum `FinancePeriod`,
  Zuklappen, der Dreierschalter Beitraege / Kategorien / Zeitraeume), darunter **immer** die
  Buchungen. Eine angetippte Kategorie oder ein Balken grenzt die Liste ein (mit ✕ im
  Listenkopf); eine Person in den Beitraegen oeffnet ihre Seite und filtert **nicht** -- zwei
  Bedeutungen fuer einen Tipp waren zu viel. **Bewusst weggelassen** gegenueber den Finanzen:
  die drei Kennzahlen (die Kasse steht schon oben, und ein "Saldo" neben ihr verwirrt) und die
  Einnahmen-Seite des Rings (Einnahmen einer Gruppe sind Einzahlungen, die kaum eine Kategorie
  tragen). Der Filterdialog ist **derselbe** (`FinanceAdvancedFilterView`, jetzt mit
  `CategoryChoice` und Schlagworten von aussen, weil Gruppen andere Modelle haben), samt Chips
  ueber der Liste, Sortiermenue und Suche in der Leiste unten. Eine zweite Buchungsliste unter
  den Diagrammen gab es bewusst nicht: sie machte die eigentliche obsolet.
  **Die Oberflaeche darf nicht ueberwaeltigen** -- das ist hier einmal passiert: Kennzahlen,
  Seitenwahl, Personenfilter samt Info-Knopf, Chips, Sortierung und Auswahl-✕ auf einem
  Bildschirm. Wer der Gruppe etwas hinzufuegt, nimmt dafuer etwas weg oder laesst es.
- **Was offen ist, steht als Kapsel ueber die ganze Breite unter der Buchung** ("Offen: 5,00 € –
  Anteil übernehmen", Symbol `person.fill.checkmark`, Pfeil rechts) -- nicht als Textknopf in
  der Beschreibung, der dort abgeschnitten wurde, und nicht als Knopf allein am rechten Rand.
  Kein `Label` in der Kapsel: das liess den Text weg und nur das Symbol stehen. Die erhobene
  Hand ist weg -- sie las sich als "Stopp", nicht als "ich nehme das".
- **Offene Ausgaben sind angepinnt**, nicht ein eigener Reiter: ein eigener Abschnitt "Offen"
  ueber den uebrigen Buchungen, farbig abgesetzt (Grund in der Ausgabenfarbe, Balken am Rand --
  wie nachgetragene Artikel im laufenden Einkauf). Sie ignorieren den Zeitraum, denn sie warten
  auf jemanden; Suche, Kategorie- und Personenauswahl gelten auch fuer sie.
- **Die Kasse ist eine Zeile wie die Mitglieder** (`FinanceGroupShareRow` mit `leading: .pot`):
  rechtsbuendiger Betrag, Prozent darunter, dasselbe Menue (50 %, 100 %) -- bezogen auf den
  ganzen Betrag, waehrend die Mitglieder sich auf den Rest ohne Kasse beziehen. Die haeufigste
  Kategorie ist beim Anlegen vorgewaehlt, wie in den eigenen Finanzen.
- **Die Auswertung sind dieselben Diagramme wie in den eigenen Finanzen**: der Ring nach
  Kategorie (`FinanceCategoryPieChart`, die Reihenfolge der Kategorien kommt jetzt von aussen,
  weil sie aus zwei Modellen stammen kann) und die Balken je Abschnitt
  (`FinanceMonthlyBalanceChart`), gefuettert ueber `FinanceAggregateBuilder` aus den
  Gruppenbuchungen. Getippt auf eine Kategorie stehen ihre Buchungen darunter, die groesste
  zuerst -- "wofuer geht das Geld" ist die Frage, die der Reiter beantwortet.
- **Anteile sind Zeilen, kein Text an der Buchung**: mehrere Leute schreiben gleichzeitig daran,
  und zwei Geraete, die dieselbe Zeichenkette aendern, verlieren einander die Eintraege.
- **Wer einen Anteil traegt, bekommt eine Buchung im eigenen Konto** (`FinanceGroupMirror`,
  `Transaction.groupShareID`). Sie folgt dem Anteil (Betrag, Datum, Titel "Pizza · WG") und
  verschwindet mit ihm. **Angelegt wird sie genau einmal** (`mirrored` im Sync-Stand): loescht
  der Nutzer die Spiegelung, kommt sie nicht wieder. **Beim Verlassen einer Gruppe und bei einer
  von aussen verschwundenen Gruppe bleiben die Buchungen** (`detach`).
  **Die Kategorie der Spiegelung bestimmt der Nutzer selbst** (`FinanceGroupCategoryRule`, je
  Person und Gruppe, ueber den Server abgeglichen -- lokal allein liefen zwei Geraete mit
  verschiedenen Zuordnungen gegeneinander). Ohne Regel die gleichnamige Kategorie; gibt es die
  nicht, sucht `FinanceGroupCategoryResolver` die **aehnlichste** (`FinanceGroupCategoryMatcher`:
  gleicher Name, gemeinsame Woerter -- "Essen" trifft "Essen gehen" --, dann das Modell auf dem
  Geraet mit den Buchungstiteln als Beispiel) und schreibt sie als **automatische** Regel fest
  (`isAutomatic`), damit alle Geraete dasselbe sagen und das Modell nicht bei jedem Takt gefragt
  wird. Findet auch das Modell nichts: "Sonstiges", sonst keine. Die Gruppe zeigt "Kategorien
  pruefen" mit allen automatischen Zuordnungen, bis der Nutzer sie einmal selbst gewaehlt hat.
  **Keine Wortvektoren** (`NLEmbedding`) dafuer: fuer einzelne deutsche Kategorienamen lieferten
  sie Abstaende ohne Bedeutung -- "tanken" lag naeher an "essen gehen" als an "auto". Und keine
  Auffangkategorie: eine erfundene Kategorie "Gruppe" war ausdruecklich nicht gewollt.
- **Rollen wie bei den Listen**: Eigentuemer, Admin, Bearbeiter, Leser (`RemoteShoppingRole`,
  bewusst derselbe Typ, damit `ShoppingMemberDetailView` fuer beide dient -- `subject: .group`
  tauscht nur die Woerter). Leser sehen, Bearbeiter buchen, Admins laden ein, verwalten
  Mitglieder und aendern Name und Symbol; loeschen und uebergeben bleibt beim Eigentuemer
  (`guard_finance_group_deletion`, `guard_finance_group_member_roles`). `is_group_member` gibt es
  in zwei Fassungen (mit und ohne Mindestrolle) statt mit Vorgabewert: sonst ist der Aufruf mit
  einem Argument fuer Postgres mehrdeutig. Bei der Uebergabe erst die Rollen, dann `owner_id`
  -- die Sperre prueft die Spalte, nicht die Mitgliedszeile.
- **Verlassen, nie loeschen** (`leave_finance_group`): erst die Mitgliedschaft auf dem Server,
  dann der geeinigte Stand, dann der lokale Bestand -- sonst schickt der Planer Grabsteine fuer
  eine Gruppe, die anderen gehoert. Der Letzte nimmt die Gruppe mit; geht der Eigentuemer, erbt
  ein Admin, sonst das aelteste Mitglied.
- **Einladen wie bei den Listen** (`create_finance_group_invite`, sechs Ziffern, sieben Tage,
  Rolle am Code, Bremse gegen Raten), aber in **eigenen Tabellen** und mit eigenem Link-Host
  (`yutrack://group-invite?code=`): zwei Tabellen mit sechsstelligen Codes kaemen einander sonst
  in die Quere.
- **Wer eine Gruppe teilt, sieht die Profile der anderen** -- `shares_list_with` fragt auch die
  Gruppenmitglieder; Namen und Farben landen ueber `ShoppingMemberDirectory.merge(profiles:)` im
  selben Verzeichnis wie bei den Listen, die Zugehoerigkeit samt Rolle in
  `FinanceGroupDirectory`. Profilbilder der Gruppenmitglieder kommen wie beim Einkauf nur, wenn
  sich ihr Profil bewegt hat (`profilePhotos` im Gruppenmotor, `merge(profiles:photos:)`).
- **Es gibt genau eine Seite zu einer Person** (`ShoppingMemberDetailView`), ob aus der
  Mitgliederliste in "verwalten" oder per Tipp auf ein Bild in der Gruppe: oben Bild, Name und
  Rolle, dann was sie hier tut (`details` -- `FinanceGroupMemberInsights` mit Zeitraum, Getragenem,
  Eingezahltem und letzten Anteilen, bei Listen `ShoppingListMemberInsights`), darunter Rechte und
  Rauswurf fuer die, die das duerfen. Vorher gab es zwei Blaetter, eines zum Bearbeiten und eines
  zum Anschauen. Die Handgriffe an Gruppenmitgliedern stehen in `FinanceGroupMemberActions`, weil
  zwei Wege zur selben Seite fuehren; `FinanceGroupMemberSheet` ist der Weg aus der Gruppe.
- **Angepinnte Gruppen stehen direkt in der Finanzuebersicht** (`FinanceGroupPinnedRows`, unter
  der Zeile "Gruppen"), mit denselben Zahlen wie die Gruppenuebersicht -- Kasse, offene
  Buchungen, und wie oft man selbst markiert ist (`FinanceGroupSummary`, eine Stelle fuer beide
  Uebersichten). Angepinnt wird per Wisch in der Gruppenuebersicht oder ueber den Schalter in
  "Gruppe verwalten"; der Stand liegt in den `UserDefaults` (`FinanceGroupPins`, rein und per
  `swift` pruefbar) -- was man vorn haben will, entscheidet man auf diesem Geraet.
  **Navigiert wird ueber die Kennung** (`FinanceGroupDestination.group(id)` ->
  `FinanceGroupDestinationView`), nicht ueber das Objekt: aus einer Mitteilung oder einer
  angepinnten Zeile heraus steht die Gruppe noch nicht in der Hand, und eine, die es nicht mehr
  gibt, darf den Weg nicht sprengen. `FinanceView` hat dafuer einen `NavigationPath`; der
  Deep Link `yutrack://finance/group?id=` (aus der Mitteilung) laeuft ueber `pendingFinanceGroupID`
  in `ContentView` -- auch in den Finanz-Tab ohne Pro, der seinen eigenen Stack hat.
- **Mitglieder lassen sich an einer Buchung markieren** ("du musst das noch begleichen"): ein
  Tipp auf das Bild in der Aufteilung (`FinanceGroupShareRow`, Ring und Glocke), sich selbst
  nicht. Die Markierung steht als Kennungsliste an der Buchung (`mentionedUserIDsRaw`,
  `mentioned_user_ids`) und reist mit ihr; im Fingerabdruck steht sie **nur, wenn sie nicht
  leer ist** -- sonst gaelte nach dem Update jede Buchung als beidseitig geaendert. Sortiert und
  ohne Doppel (`FinanceGroupMentions`), damit dieselbe Menge denselben Abdruck ergibt. In der
  Zeile stehen die Markierten mit Bild hinter einem `@`; ist man es selbst, in der Akzentfarbe --
  **bis zum ersten Tipp auf die Buchung** (`FinanceMentionAcknowledgements`, Geraet): danach ist
  die Markierung eine Angabe wie jede andere, und die Zahl an der Gruppe zaehlt sie nicht mehr.
  "Uebernehmen" zaehlt als Tipp. **An der Gruppe steht eine Kapsel fuer alles**
  (`FinanceGroupActivityBadge`: "@1 · 2" -- eine Markierung, zwei weitere neue Buchungen): zwei
  Plaketten nebeneinander sahen unaufgeraeumt aus, und eine markierte Buchung ist ohnehin auch
  neu -- sie zaehlt einmal, als Markierung. Gerechnet wird das in `UnreadIndicators.GroupActivity`.
  **Die Mitteilung schickt der Server**, auf demselben Weg wie neue Artikel: Trigger
  `enqueue_finance_mention_push` -> `finance_mention_push_queue` -> derselbe Takt -> dieselbe
  Edge Function (`flushMentions`, Satz in `mentions.ts`, `node mentions.test.ts`). Ohne
  Ruhezeit -- eine Markierung ist eine Absicht, kein Tippfluss. **Nur wer neu markiert wird**,
  bekommt sie: eine Buchung geht bei jeder Aenderung ganz hinaus, und die schon Markierten
  sollen nicht jedes Mal wieder klingeln. Zwei Schalter wie bei den Artikeln: je Gruppe an der
  Mitgliedschaft (`notify_mentions`, `set_finance_group_notifications`, "Gruppe verwalten"),
  global am Token (`mentions_enabled`, Einstellungen -> Mitteilungen). Die Nutzdaten tragen
  `financeGroupID` und `deepLink` -- die Schluessel stehen in `apns.ts` und muessen zu
  `NotificationPayload` passen.
- **Noch offen**: Salden je Mitglied ("wer schuldet wem"), Belege an der Spiegelbuchung.

### Einkaufslisten und Gruppen verknuepfen

Eine Einkaufsliste gehoert zu **hoechstens einer** Gruppe, eine Gruppe traegt beliebig viele
Listen. Deshalb ist die Verknuepfung eine Spalte an der Liste (`shopping_lists.finance_group_id`,
lokal `ShoppingList.financeGroupID`) und keine eigene Tabelle -- die Kardinalitaet steht im
Schema, und sie reist mit dem gewoehnlichen Listen-Abgleich, ohne eigenen Weg.

- **Hergestellt wird sie von dem, der beides besitzt** -- in "Liste verwalten" (Waehler
  "Finanzgruppe", nur eigene Gruppen) oder in "Gruppe verwalten" (Schalter je eigener Liste).
  Beide schreiben dasselbe Feld. Der Server prueft es (`guard_shopping_list_group_link`): setzen
  darf nur, wer Liste **und** Gruppe besitzt; loesen, wer eines von beiden besitzt -- nach einer
  Uebergabe koennen die Eigentuemer auseinanderfallen, und dann soll keiner an der Verknuepfung
  des anderen haengen.
- **Die Mitglieder gehen in beide Richtungen** (`propagate_*`-Trigger): beim Verknuepfen kommen
  alle, die schon dabei sind, mit derselben Rolle auf die andere Seite, danach jeder, der neu
  beitritt -- ob ueber Einladung oder von einem Admin eingetragen, denn die Trigger haengen an
  den Mitgliedertabellen, nicht an den Funktionen. **Nur das Hinzukommen wird weitergereicht,
  nie das Gehen**: wer eine von drei Listen der Gruppe verlaesst, ist nicht aus der Gruppe
  heraus. Eigentuemer-Zeilen werden nie kopiert; die Rolle "owner" vergibt ohnehin nur die
  Uebergabe. Der Kreis endet von selbst, weil `on conflict do nothing` keine Zeile anlegt und
  ohne angelegte Zeile der Trigger der anderen Seite nicht feuert.
- **Der Fingerabdruck einer Liste ohne Gruppe ist derselbe wie vorher.** Die Kennung kommt nur
  dazu, wenn sie gesetzt ist. Sonst gaelte nach dem Update jede Liste als beidseitig geaendert,
  und `pushLocalChanges` schickte den gesamten Bestand einmal hinaus -- samt fremder Listen.
- **`owner_id` haelt der Server fest** (`keep_shopping_list_owner`): die App schickt beim
  Hochladen immer die eigene Kennung, und bis dahin wurde ein Bearbeiter, der eine fremde Liste
  umbenannte, auf dem Server ihr Eigentuemer. Bewusst still korrigiert statt abgewiesen -- die
  Kennung ist keine Absicht des Nutzers, die Umbenennung dahinter soll ankommen.
- **Eine neue Buchung beginnt in `TransactionComposerView`**, nicht mehr direkt in
  `AddTransactionView`: eine Zeile "Gruppe" am Kopf beider Masken schaltet zwischen eigener und
  Gruppenbuchung um, und der Entwurf (`TransactionDraft`: Art, Betrag, Titel, Datum, Notiz,
  Kategorie, Belege) wandert mit. Die beiden Masken bleiben getrennt -- Kasse und Anteile auf
  der einen, Schlagworte und Wiederholung auf der anderen Seite --, eine gemeinsame Maske haette
  beide Zustaende in einer View getragen. Bearbeiten bleibt bei der jeweiligen Maske.
  **Die Vorgabe gilt schon beim ersten Zeichnen** (`hasChosen`), nicht erst nach `onAppear`:
  sonst blitzt die eigene Maske auf, bevor die der Gruppe kommt. `.id(group.id)` am
  Gruppen-Editor ist noetig, weil ein Wechsel von Gruppe A zu B sonst dieselbe View behaelt und
  ihre `@State` nicht neu aufsetzt.
- **Aus einer verknuepften Liste heraus ist die Gruppe vorgewaehlt** -- fuer "Betrag buchen"
  ueber `TransactionPrefill.groupID`, fuer den Beleg-Scan ueber `receiptCapture(defaultGroupID:)`.
  Vorgewaehlt heisst: umschaltbar, nicht festgeschrieben. Gilt nur, wenn die Gruppe lokal
  vorhanden ist und man darin buchen darf.

### Abgleich der Kalorien mit dem Server

Wieder dasselbe Muster: Fingerabdruecke dreier Staende, Grabsteine statt Loeschungen, `updated_at`
vom Server, einzeln hochgeladen. Die Kalorien liegen in `nutrition.store` mit
`cloudKitDatabase: .none`; der Umzug lief einmalig beim Start (`NutritionStoreMigration`).

Sieben Arten von Datensaetzen laufen durch denselben Planer: Mahlzeiten, Gewicht, Tagesstatus,
Kalorienziele, Rezepte und die beiden gelernten Regeln (Symbol, Portion). Die Regeln fahren
bewusst mit -- ohne sie faengt ein zweites Geraet beim Einordnen und beim Vorschlagen von
Portionen wieder bei null an.

- **Das Koerperprofil wird mit abgeglichen** (`nutrition_profiles`): Zielgewicht, Groesse, Alter,
  Geschlecht, Aktivitaetsgrad. Es liegt in `UserSettings` und damit im iCloud-Speicher -- der
  angezeigte Kalorienzielwert wird daraus aber **gerechnet**, nicht gespeichert. Fehlte das Profil
  auf einem Geraet, galt es dort als unvollstaendig, und `NutritionTargetCalculator` lieferte
  seinen Rueckfallwert (2000 kcal). Das Geraet schrieb den dann ueber
  `saveTodayCalorieTargetSnapshot` als Tagesziel fort -- und weil **das** abgeglichen wird,
  ueberschrieb es die richtige Zahl fuer alle. Ein gerechneter Wert braucht dieselben Eingaben auf
  jedem Geraet, sonst rechnet jedes etwas anderes.
  **Ein unvollstaendiges Profil wird nie hochgeladen, solange auf dem Server ein vollstaendiges
  steht** -- genau das war der Schadensweg. Umgekehrt holt sich ein Geraet ohne Profil das
  vorhandene. Die Entscheidung ist rein und per `swift` pruefbar (`NutritionProfileSync`).
  **Auch das Profil braucht den dritten Stand** (`NutritionSyncState.profile`): vorher gewann bei
  zwei vollstaendigen, verschiedenen Profilen das Geraet, das gerade tickt -- und der Takt tickt
  alle acht Sekunden auf beiden. Ein auf dem iPad eingestelltes Tempo war damit vom iPhone
  ueberschrieben, bevor es der Server je zurueckgab. Jetzt gilt dieselbe Regel wie ueberall: wer
  sich seit dem geeinigten Stand geaendert hat, gewinnt; haben es beide, der Server.
  **Eine eigene Tabelle und nicht `profiles`**: die ist fuer jeden sichtbar, mit dem man eine Liste
  teilt, und Gewicht, Groesse und Alter gehen die nichts an. Mitgeschickt wird ausdruecklich **nur
  der Koerper** -- Theme, Einheiten und Datumsformat gehoeren zum Geraet und bleiben, wo sie sind.
- **`healthSyncFingerprint` bleibt lokal** und steht in keiner Tabelle. Er sagt, was *dieses
  Geraet* zuletzt nach Apple Health geschrieben hat -- verteilt hielte ein zweites Geraet fremde
  Health-Eintraege fuer die eigenen und schriebe nie wieder etwas. Aus demselben Grund kommt er
  beim Umzug mit, aber nie ueber den Server.
- **`learned_at` statt `updated_at`** bei den Regeln: wann eine Regel gelernt wurde, ist eine
  Angabe der App. `updated_at` gehoert dem Server und wird bei jedem Schreiben ueberschrieben --
  beides in eine Spalte zu legen hiesse, den einen Wert mit dem anderen zu verlieren.
- **Hochgeladen wird auch hier sofort** (`pushLocalChanges`), ueber denselben Anstoss aus
  `ModelContext.didSave`. Einzelne Haken in den Schreibpfaden braucht es dafuer nicht: die
  Kalorienansichten sichern ueber die Autosave, und die meldet sich dort verlaesslich.

### Externe Dienste

Einzige Netzwerkabhängigkeit: **OpenFoodFacts** in [FoodProductLookup.swift](YuTrack/FoodProductLookup.swift).
Keine weiteren Endpunkte hinzufügen, ohne das vorher abzustimmen.

## Website

Die oeffentliche Seite liegt unter [web/](web/) im selben Repo: Astro, statisch, gehostet auf
Cloudflare Pages. Xcode sieht den Ordner nicht -- die synchronisierten Gruppen des Projekts
umfassen nur `YuTrack*`, alles andere im Wurzelverzeichnis bleibt fuer den App-Build unsichtbar.

- **Zusammen mit der App im Repo, weil die Datenschutzerklaerung an der App haengt.** Aendert
  sich, welche Daten die App verarbeitet, steht die Aenderung im selben Commit.
- **Zwei Sprachen, Deutsch an der Wurzel, Englisch unter `/en/`.** Das Geruest und die Pfade
  stehen in `web/src/i18n/ui.ts` (`routes` sagt, wo jede Seite in welcher Sprache liegt -- daraus
  kommen Sprachwechsel und `hreflang`), der Text der Startseite in `web/src/i18n/landing.ts`, ihr
  Aufbau einmal in `components/Landing.astro`. Impressum/Datenschutz sind je Sprache eigene
  Seiten ueber `LegalPage.astro`: **Wer die deutsche Datenschutzerklaerung aendert, aendert
  `pages/en/privacy.astro` mit.** Keine automatische Umleitung nach Browsersprache.
- **Die App verlinkt die Seite nur ueber `LegalLinks`** (`YuTrack/LegalLinks.swift`):
  Datenschutzerklaerung und Impressum je App-Sprache, Apples Standard-EULA. Neue Verweise auf
  `yutrack.app` kommen dort dazu, nicht als Literal im View -- aendert sich ein Pfad in
  `web/src/i18n/ui.ts`, aendert er sich an einer Stelle mit.
- **Beitraege sind Markdown-Dateien** (`web/src/content/news/de/` und `en/`), keine Datenbank -- ein Beitrag
  ist damit ein Commit und braucht keinen zweiten Dienst, der laufen und bezahlt werden muss.
  `draft: true` haelt ihn zurueck; `translation:` verknuepft die beiden Sprachfassungen.
- **Die Seite sieht aus wie die App:** iOS-Systemfarben in hell und dunkel, Systemschrift,
  eingerueckte Gruppen mit runden Ecken, durchscheinende Navigationsleiste. Die Farben sind
  Variablen in `web/src/styles/global.css` (`--bg`, `--card`, `--label`, `--label-2`,
  `--separator`, `--fill`, `--orange/--green/--pink/--blue`) -- neue Bausteine nehmen die, keine
  eigenen. Das App-Icon liegt als `web/public/app-icon.png` und ist zugleich Favicon.
- **Keine Schrift von einem fremden Server.** Systemschrift, kein Webfont;
  Google Fonts per CDN uebertruege die IP-Adresse jedes Besuchers an Google. Ebenso: keine Cookies,
  keine Analyse, keine Einbettungen -- deshalb braucht die Seite kein Einwilligungsbanner.
- **`.page` zentriert sich selbst** (`margin-inline: auto`). Eine schmale Textspalte gehoert
  deshalb **in** eine `.page`, nicht als zusaetzliche `max-width` auf dieselbe Box -- sonst rutscht
  sie in die Mitte statt an den linken Rand.
- **Die Oberflaechen in den `Screen*.astro` sind nachgebaut, keine Fotos.** Sie skalieren mit und
  bleiben im Dunkelmodus richtig; vor dem Release gehoeren echte Screenshots dorthin.
- **Impressum und Datenschutz tragen Platzhalter in eckigen Klammern.** Sie sind bewusst nicht
  ausgefuellt -- persoenliche Angaben gehoeren nicht geraten, und der Datenschutztext ist ein
  Entwurf, der geprueft werden muss. Die offene Liste steht in [web/README.md](web/README.md).

## Code-Konventionen

- **UI-Strings deutsch**, Bezeichner englisch. Deutsch ist zugleich der Katalog-Key, die
  englische Übersetzung gehört in denselben Commit – siehe [Lokalisierung](#lokalisierung).
- **Keine Kommentare schreiben.** Weder `//`-Zeilen noch `///`-Doc-Comments, auch nicht „zur
  Sicherheit" oder als Zusammenfassung einer Funktion. Der Code soll durch Benennung und Struktur
  selbst erklären, was er tut. Absolute Ausnahme: eine Stelle, die ohne Kommentar zwangsläufig
  falsch verstanden oder „aufgeräumt" wird – etwa ein Workaround für einen Framework-Bug oder eine
  Reihenfolge, die aus dem Code nicht ableitbar ist. Im Zweifel: kein Kommentar.
  Erklärungen zu einer Änderung gehören in die Antwort im Chat oder in die Commit-Message, nicht
  in den Quelltext. Bestehende Kommentare bleiben unangetastet – nicht neu schreiben, aber auch
  nicht ungefragt löschen.
- **4 Leerzeichen** Einrückung. (Ein paar ältere Zeilen nutzen Tabs – nicht flächendeckend umformatieren.)
- View-Struktur: eine öffentliche `View` pro Feature, Unterkomponenten als `private struct` in derselben Datei.
  Die großen Dateien (`CalorieView.swift` ~4000 Zeilen, `ShoppingListView.swift` ~2300) sind bewusst so
  gewachsen; nicht ungefragt aufteilen.
- Reine Logik als `enum` mit statischen Funktionen (`ShoppingCategoryResolver`, `FoodIconResolver`,
  `ShoppingLayoutRefiler`) – testbar und ohne View-Abhängigkeit.
- Bearbeitungen der Modelle laufen direkt auf den `@Model`-Objekten; `try? context.save()` nur dort,
  wo ein Ergebnis sofort sichtbar sein muss (Intents, Drag & Drop, Refiling).

## Fallstricke

- **Neue Dateien:** `YuTrack/`, `YuTrackWidgets/`, `YuTrackTests/`, `YuTrackUITests/` sind
  `PBXFileSystemSynchronizedRootGroup` – dort angelegte Dateien landen automatisch im Target.
  Die **drei Dateien im Repo-Root** (`AddShoppingListItemIntent.swift`, `FinanceShortcutIntents.swift`,
  `HealthDataSync.swift`) sind dagegen explizite Referenzen in `project.pbxproj`. Neue Root-Dateien
  werden **nicht** automatisch gebaut → lieber unter `YuTrack/` anlegen.
- **Erinnerungen an wiederkehrende Buchungen sind eine Liste**, kein einzelner Wert:
  `RecurringTransaction.reminderLeadTimes` liegt als Minuten-Liste im String `reminderLeadTimesRaw`
  (Muster wie `intervalUnitRawValue`), bearbeitet über `RecurringReminderEditor` – dieselbe
  Komponente in `AddTransactionView` und in den Einstellungen. Die Reihenfolge ist die des Nutzers
  und wird **nicht** sortiert, ein Zeitraum kann nur einmal vorkommen. `reminderLeadTimeMinutes`
  bleibt als Quelle der Migration (Schritt 4) im Modell stehen und wird sonst nicht mehr gelesen.
  **Das Benachrichtigungsbudget je Buchung bleibt bei 12**: iOS stellt nur 64 offene
  Benachrichtigungen je App zu, und mehrere Erinnerungen vervielfachen sie. `pendingReminders`
  plant deshalb die zeitlich nächsten 12 – mit drei Erinnerungen also vier Termine statt zwölf.
- **Kalorienziele:** Anker ist `BMR × activityFactor` (Mifflin-St Jeor), **nicht** die
  Kalorienhistorie. Der aus Gewichtstrend und Protokoll abgeleitete Erhaltungsbedarf darf ihn nur
  um ±25 % verschieben (`plausibleMaintenance`). Vorher war es umgekehrt, und das ging so schief:
  `completeLoggedCalorieDays` haelt jeden geloggten Tag fuer vollstaendig, solange er nicht
  ausdruecklich als unvollstaendig markiert ist -- wer nur das Mittagessen traegt, "erhaelt" sich
  damit angeblich mit 1500 kcal, und daraus wurde ein Ziel von 1300. Das Defizit bzw. der
  Ueberschuss kommt aus einem **Tempo in Prozent des Koerpergewichts je Woche**
  (`WeeklyWeightChangeRate`, 7700 kcal je kg): gespeichert als
  `UserSettings.weeklyWeightChangePercent`, wobei **0 "Empfehlung" heisst** (0,5 % beim Abnehmen,
  0,25 % beim Zunehmen) -- ein Wert fuer beide Richtungen, damit ein Wechsel des Ziels nicht das
  Tempo der anderen Richtung erbt. Die Anpassung aus dem Gewichtstrend ist auf das 1,25-fache des
  geplanten Defizits begrenzt, und unter den Grundumsatz faellt das Ziel nie. Das Tempo reist im
  Koerperprofil mit (`weekly_change_percent`), aus demselben Grund wie die uebrigen Profilwerte.
  Der Aktivitätsgrad kommt aus `UserSettings.activityFactor`, in den Einstellungen
  über `ActivityLevel` wählbar – nicht als Rohzahl in die UI hängen.
- **Zielwerte immer über `NutritionTargetsCache` beziehen**, nie `NutritionTargetCalculator.targets`
  direkt aus einer View heraus: die Berechnung läuft über bis zu 365 Tage Gewichts- und
  Kalorienhistorie (~9 ms bei einem Jahr Daten) und würde bei jeder Body-Auswertung neu laufen.
  Der Cache invalidiert über `NutritionTargetsFingerprint.make(...)`, der auch Änderungen an
  einzelnen Einträgen erfasst – nicht durch etwas Billigeres wie `logs.count` ersetzen, sonst werden
  bearbeitete Einträge nicht bemerkt. Der Tageswechsel steckt ebenfalls im Fingerprint.
- **`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`** ist im App-Target gesetzt: **jeder** Typ ist implizit
  `@MainActor`. Reine Logik ohne UI-Bezug muss deshalb `nonisolated` deklariert werden
  (`ShoppingItemParser`, `ShoppingUnit`, `ShoppingCategoryDefaults`, `FinanceExportBuilder`, …) –
  sonst gibt es beim Aufruf aus `@Sendable`-Closures oder Hintergrund-Tasks Warnungen, die im
  Swift-6-Modus Fehler werden.
- **SwiftUI-`body` nicht zu tief verschachteln.** Der Typechecker steigt sonst mit „unable to
  type-check this expression in reasonable time" aus – und meldet als Folgefehler irreführend
  „Cannot find X in scope" für völlig gesunde Typen. Ob das passiert, hängt von der Maschine ab; ein
  grüner Build hier heißt nicht, dass es in Xcode durchläuft. Verschachtelte Abschnitte in eigene
  `private struct`s ziehen (Vorbild: `ShoppingCompletedSection`).
- **Spracheingabe** hat drei getrennte Schichten – Änderungen jeweils nur in der passenden:
  1. `ShoppingVoiceRecognizer` liefert **nur** Rohtext.
     **Sprechpausen sind bewusst keine Artikelgrenze mehr** – weder über Wanduhr-Zeit (die misst, wann
     Text *eintrifft*, nicht wann gesprochen wurde) noch über Wortzeitstempel. Grenzen kommen aus der
     Grammatik, siehe Punkt 3. **Auf Apples Segmentierung ist ebenfalls kein Verlass**: eine
     `SFSpeechRecognitionTask` beendet sich bei einer Pause nicht zuverlässig, und `formattedString`
     wächst über eine Pause hinweg nicht monoton. Der Session-Wechsel nach `segmentSilence` ist reine
     Hygiene (Minutenlimit, lange Stille). Zusätzlich greift in `applyRecognizedText` eine
     Rückfall-Prüfung für Resets, die schneller kommen als der Monitor tickt – sie verlangt **beides**:
     eine Sprechlücke von `resetGap` **und** ein geändertes erstes Wort. Die Lücke ist dabei
     unverzichtbar: Teilergebnisse eines einzelnen Wortes laufen als „G" → „Guhr" → „Gurke", das erste
     Wort ändert sich also ständig. Ohne die Lücken-Bedingung wird jeder Wortfetzen ein eigener
     Artikel.
     Erst nach `silenceTimeout` ohne jedes neue Wort hört er ganz auf – diese Bremse nicht entfernen,
     sonst läuft das Mikrofon endlos. **`start()` verwirft nie vorhandenen Text** (SwiftUI darf
     `.task` erneut ausführen); der einzige Weg zum Zurücksetzen ist `cancel()`.
     Der Text wird als `completedSegments` + `currentSegment` geführt, **nicht** als ein fortlaufend
     zusammengesetzter String: nur das laufende Segment ist veränderlich, und jede Session hat einen
     `sessionToken`, gegen den eingehende Callbacks geprüft werden. Speech-Callbacks kommen über
     `Task { @MainActor }` und damit nicht garantiert in Reihenfolge – ohne diese Trennung
     überschreibt ein verspätetes Ergebnis der Vorgänger-Session bereits erfassten Text.
  2. `ShoppingUtteranceInterpreter` teilt die Arbeit nach Prüfbarkeit auf:
     Das On-Device-Modell macht **ausschließlich das Zerlegen** – es gibt die Wörter unverändert und
     in Reihenfolge zurück, nur auf Artikel aufgeteilt. Mengen, Einheiten und Namen zieht danach der
     deterministische `ShoppingItemParser.parse` aus jedem Segment.
     Der Grund: Zerlegen ist **verifizierbar**. `verifiedSegments` vergleicht die Wortfolge der
     Antwort mit dem Original (ohne Füllwörter) – verschluckt, erfindet oder formuliert das Modell
     etwas um, wird die Antwort verworfen und die Regeln übernehmen. Früher hat das Modell die volle
     Extraktion gemacht und dabei Artikel verloren und Einheiten erfunden; das ließ sich nicht prüfen.
     Gefragt wird es nur, wenn es etwas zu entscheiden gibt: wenn **ein Abschnitt** mehr als zwei
     Wörter hat. Abschnitte sind die eindeutigen Trenner (Komma, Semikolon, Zeilenumbruch) aus
     `ShoppingItemParser.splitOnItemSeparators` – dieselbe Funktion, die auch der Regel-Pfad nimmt,
     damit beide dieselben Grenzen sehen. Die bekannten Artikel gehen als Kontext in die
     Instruktionen – ohne sie hat das Modell keinen Anhaltspunkt, wo bei „Snack Tomaten Gurke" die
     Grenze liegt.
     **Die Prüfung gehört pro Abschnitt, nicht auf den ganzen Text.** Vorher genügte *ein* Trenner
     irgendwo, um das Modell für alles stumm zu schalten – und weil `ShoppingVoiceRecognizer` seine
     Segmente mit `\n` zusammenfügt, war das nach dem ersten Segmentwechsel bei **jedem** Diktat der
     Fall: „Toast Marmelade Nutella\nJoghurt" wurde zu zwei Artikeln statt vier, weil der Umbruch
     vor „Joghurt" die Entscheidung über den ersten Abschnitt mit erschlagen hat. Ein Trenner löst
     nur die Grenze, an der er steht.
     Umgekehrt ist ein Trenner aber **stärker als das Modell**: `verifiedSegments` verlangt zusätzlich,
     dass die Abschnittsgrenzen eine Teilmenge der Segmentgrenzen sind. Das Modell darf innerhalb
     eines Abschnitts feiner teilen, aber nie über einen Trenner hinweg verkleben – sonst löst es
     eine Grenze auf, die der Nutzer selbst gesetzt hat.
- **Die Segmentierung des Modells nicht nachträglich zerlegen.** Es gab einen Nachlauf, der
  mehrwortige Namen an bekannten Artikeln aufteilte, sobald *jeder* Teil für sich bekannt war. Das
  klingt sicher, ist es aber nicht: einzelne Wörter sind fast immer bekannt, also zerfiel
  „Snack Tomaten" zu „Snack" + „Tomaten" – und zwar genau dann, wenn das Modell die richtige Antwort
  geliefert hatte. Ein nachgelagerter Schritt mit weniger Wissen darf die bessere Quelle nicht
  überstimmen. Mehrwortige Produktnamen sind Sache des Modells (samt `knownItems` im Prompt) und im
  Zweifel des Prüf-Dialogs.
  **Eine unplausible Modellantwort wird verworfen, nicht repariert.** Neben der Wortfolge prüft
  `verifiedSegments` deshalb, dass jedes Segment überhaupt einen Namensanteil hat: „Kleine Pringles
  Dose" kam als `["Kleine", "Pringles", "Dose"]` zurück, und „Dose" allein ist nie ein Artikel,
  sondern eine Einheit. Fällt die Antwort durch, übernimmt der Regel-Pfad – der segmentiert diesen
  Fall besser als jede Reparatur der kaputten Antwort.
  **Ein Segment aus lauter Füllwörtern ist davon ausgenommen** und wird einzeln weggeworfen, nicht
  mitsamt der Antwort: Das Modell gibt „Kaffee Brot Gurken und Tomaten" als
  `["Kaffee", "Brot", "Gurken", "und", "Tomaten"]` zurück – die Artikelgrenzen stimmen, „und" ist
  bloß übrig geblieben und wird vom Wortfolgenvergleich ohnehin ignoriert. Vorher fiel deshalb jeder
  Satz mit „und"/„and" ohne Mengenangabe auf den Regel-Pfad zurück und wurde zu einem einzigen
  Artikel verklebt. Der Unterschied zur Einheit: „Dose" trägt Information und verschiebt die Menge,
  ein Füllwort trägt keine.
- **Der Regel-Pfad segmentiert an bekannten Artikeln** (`ShoppingKnownItemSegmenter`), weil er ohne
  Modellantwort sonst „Snack Tomaten Gurke" zu *einem* Artikel verklebt. Zwei Bedingungen halten ihn
  von der oben beschriebenen Regression fern und dürfen nicht wegfallen:
  1. **Längster Treffer zuerst** – „Coca Cola" gewinnt gegen „Cola", „Snack Tomaten" gegen „Tomaten".
  2. **Nur ein noch leerer Puffer darf einen Artikel beginnen.** Sobald ein unbekanntes Wort kam,
     klebt der Rest des Abschnitts zusammen. Damit bleibt „Snack Tomaten" heil, auch wenn nur
     „Tomaten" bekannt ist – während „Tomaten Snacks" korrekt in zwei Artikel zerfällt.
  Der Vergleich ist **exakt** (normalisiert), nicht per Levenshtein: unscharfe Treffer würden hier
  zu viel trennen. Die Namenskorrektur läuft weiterhin danach.
- **Eine nachgestellte Einheit ohne Menge gehört nicht in den Namen**: „Kleine Pringles Dose" ist
  1 Dose „Kleine Pringles". Das greift erst ab drei Tokens – bei „Schoko Riegel" bliebe sonst nur
  „Schoko" als Name übrig. `Result.unitFollowsName` merkt sich, ob Menge/Einheit vorn oder hinten
  standen; beim Segmentieren hängen sie entsprechend am ersten oder am letzten Artikel
  („eine Dose Bier Milch" vs. „Milch Butter Kleine Pringles Dose").
- **Wo ein Limit gilt, kommen mehrwortige Artikel zuerst** (`ShoppingKnownItemBuilder.prioritized`):
  `contextualStrings` der Erkennung (100) und das Prompt-Vokabular (60). Einwortige Artikel findet
  beides ohnehin, mehrwortige sind der eigentliche Anhaltspunkt.
  3. `ShoppingItemParser` ist derselbe Parser wie der Textimport, kein zweiter Pfad. Änderungen gegen
     `parse(_:)` **und** `parseList(_:)` prüfen, isoliert per `swift` gegen Beispielsätze – und gegen
     jede Sprache in `ShoppingVoiceLanguage.supported`, nicht nur gegen Deutsch.
- **Der Textimport nutzt dieselbe Kette**: `ShoppingListImportView` reicht den **ganzen** Text an
  `importItems(text:)`, das `ShoppingUtteranceInterpreter.interpret` aufruft – also Mengen, Einheiten,
  Kommas, „und", Aufzählungszeichen und Namenskorrektur wie beim Diktat. Nicht wieder auf
  zeilenweises `parse(_:)` zurückbauen. Testfälle: eingefügte Zeilenlisten, `- `/`•`-Bullets,
  Kommas innerhalb einer Zeile.
- **Die Erkennung kennt deinen Wortschatz.** `ShoppingVoiceRecognizer.vocabulary` wird vor `start()`
  gesetzt und landet in `contextualStrings` (Limit 100) – die Erkennung ist damit auf tatsächlich
  gekaufte Artikel vorgespannt. Danach korrigiert `ShoppingNameCorrector` erkannte Namen gegen
  dieselbe Liste (Levenshtein). Die Schwellen sind bewusst streng: **gleicher Anfangsbuchstabe** ist
  Pflicht, und die erlaubte Distanz richtet sich nach dem **längeren** der beiden Wörter (ab 6 Zeichen
  eine Abweichung, ab 9 zwei). Grund: bei kurzen Wörtern ist ein Zeichen Unterschied fast immer ein
  anderes Wort – „Bier"/„Eier", „Reis"/„Eis", „Mehl"/„Mahl". Einen richtig erkannten Namen zu
  verfälschen ist schlimmer, als einen Tippfehler stehen zu lassen: der Nutzer sieht sonst einen
  Artikel, den er nie gesagt hat.
  Quelle ist `ShoppingCategoryRule.displayName` – deshalb muss **jeder** Schreibpfad für Regeln den
  echten Namen mitschreiben, sonst verarmt der Wortschatz.
- **Einheiten werden gelernt, nicht geraten.** Wird ein Artikel mit einer anderen als der
  Standardeinheit angelegt, landet sie in `ShoppingCategoryRule.preferredUnit`; beim nächsten Mal
  füllt `ShoppingUtteranceInterpreter` sie ein, sofern nichts anderes gesagt wurde. Eine ausdrücklich
  genannte Einheit hat immer Vorrang vor der gelernten. `ShoppingKnownItemBuilder` ist die einzige
  Stelle, die diese Liste zusammensetzt – nicht daneben eine zweite bauen.
- **Das Modell darf nie Artikel verlieren:** `verifiedSegments` vergleicht die Wortfolge der Antwort
  mit dem Original (Füllwörter raus, normalisiert) – nur bei exakter Gleichheit wird sie übernommen,
  sonst gewinnt der Regel-Parser. Das deckt Auslassen, Erfinden und Umformulieren in einem ab; ein
  bloßer Vergleich der Anzahl reicht dafür nicht und darf ihn nicht ersetzen.
- **Artikelgrenzen im Regel-Pfad** (`itemGroups`) kommen ausschließlich aus **Mengenangaben** und
  ausdrücklichen Trennern (Komma, Semikolon, Zeilenumbruch, „und"). Eine Menge beginnt einen Artikel,
  außer sie steht am Abschnittsende (nachgestellte Menge: „Gurken 3 Stück").
  **Nicht erneut über Wortarten oder Großschreibung trennen.** Das war da und musste weichen:
  „Snack Tomaten" (ein Produkt) und „Tomaten Snacks" (zwei Artikel) sind grammatisch identisch – das
  ist Weltwissen über Produkte, kein Sprachsignal. `NLTagger` rät zudem auf kontextfreien Ketten
  daneben. Für diese Fälle ist das Modell zuständig.
  `parseList` führt einen Abschnitt, der für sich keinen Artikel ergibt („zwei Kilo"), wieder mit dem
  nächsten zusammen.
- **Mehrdeutige Mengen** (`"Käse dreimal Lachs"`) sind nicht auflösbar. Konvention: eine Menge gehört
  zum **folgenden** Artikel, außer sie steht am Ende eines Abschnitts. Der Prüf-Dialog vor dem
  Hinzufügen ist deshalb Teil des Features, keine Bequemlichkeit – nicht wegoptimieren.
- **Einheiten sind free-form, aber kanonisch.** `ShoppingListItem.unit` bleibt ein `String` (damit
  „Bund" oder „Dose" möglich sind), jede Schreibweise läuft aber durch `ShoppingUnit.canonical(_:)`.
  Der `ShoppingListItem.init` normalisiert selbst – neue Schreibpfade brauchen nichts extra zu tun.
  Neue Synonyme gehören in `ShoppingUnit.canonicalByVariant`, nicht in einen `switch` beim Aufrufer.
  **Imperiale Einheiten (`oz`, `lb`, `fl oz`, `qt`, `gal`) sind gleichberechtigte kanonische Werte**,
  keine Sonderfälle: `ShoppingUnit.converted` rechnet nur um, wenn die gespeicherte Einheit aus dem
  *anderen* System stammt – „1500 g" bleibt im metrischen Modus „1500 g" und wird nicht zu „1,5 kg".
  `fl oz` ist die einzige zweiwortige Einheit und überlebt den Parser nur über `mergeCompoundUnits`
  in `ShoppingItemParser.tokens`; wer eine weitere mehrwortige Einheit ergänzt, prüft den Weg
  Export → Import mit.
- **Ausgaben haben drei Arten, nicht zwei** (`FinanceExpenseKind`): `fixed` sind Buchungen mit
  Vorlage (`recurrenceID`), `regular` sind Buchungen *ohne* Vorlage, die trotzdem verlaesslich
  wiederkehren, `variable` ist der Rest. Erkannt wird `regular` in
  [FinanceRecurrenceDetector.swift](YuTrack/FinanceRecurrenceDetector.swift) an der Verteilung ueber
  die Zeit – gleiche normalisierte Bezeichnung, mindestens drei Tage, ueber mindestens 45 Tage
  verteilt, und dann entweder haeufig (ab sechs) oder in gleichmaessigen Abstaenden.
  **Die Erkennung laeuft ueber ein festes Jahresfenster und ohne die Filter des Nutzers.** Sonst
  wechselt dieselbe Buchung die Gruppe, nur weil man den Zeitraum von 30 Tagen auf ein Jahr stellt –
  ein monatlicher Betrag kommt in 30 Tagen nur einmal vor. Der `FinanceAggregateStore` haelt das
  Ergebnis getrennt vom Aggregat vor (`regularTitles`), damit auch die Listen dieselbe Einordnung
  benutzen wie das Diagramm. Der PDF-Bericht kennt nur seinen eigenen Zeitraum und erkennt deshalb
  darin – bewusst, er soll in sich stimmen.
- **Das Fixkosten-Diagramm ist entfernt** (samt der Dreiteilung der Buchungsliste, die nur daran
  hing). Die **Einteilung** selbst bleibt: `FinanceExpenseKind` und `FinanceRecurrenceDetector`
  tragen jetzt die Prognose, die genau diese Unterscheidung braucht -- fest, regelmaessig, variabel.
  Was im Aggregat je Zeitraum daraus gerechnet wird (`FinanceBalanceBucket.fixedExpenses` und
  Geschwister), liest derzeit niemand mehr; es steht noch, weil es im Aggregat-Builder verwoben ist
  und ein Ausbau mehr Risiko traegt als der Gewinn.
- **Tags an Buchungen liegen als eine Zeichenkette** (`Transaction.tagsRaw`, zerlegt in
  `FinanceTagList`), nicht als eigene Tabelle mit Beziehung -- dieselbe Entscheidung wie bei
  `reminderLeadTimesRaw`: der Abgleich reicht solche Felder unveraendert durch, und eine zweite
  Art von Datensatz haette eine eigene Richtlinie und einen eigenen Grabstein gebraucht.
  Getrennt wird mit **Zeilenumbruch**, nicht mit Komma: "Urlaub, Spanien" ist ein Tag.
  **Wer den Fingerabdruck einer Buchung anfasst, muss beide Seiten anfassen** -- lokal und
  Server. Nennen sie verschiedene Felder, gilt jede Buchung als beidseitig geaendert, und das
  heisst: der Server gewinnt.
- **Budgets zaehlen nach Kategorie *oder* Wortfilter *oder* Tag** -- gleichwertig, und eine
  Buchung zaehlt trotzdem hoechstens einmal, weil die Entscheidung je Buchung genau einmal faellt
  (`FinanceBudgetMatcher`). Der Unterschied zwischen Wortfilter und Tag ist nicht kosmetisch: ein
  Wortfilter trifft **Teile** ("Ticket" nimmt "Konzerttickets" mit), ein Tag zaehlt **ganz**
  ("Auto" nimmt "Autobahn" nicht mit). Ein Tag ist ein gewaehltes Wort, kein Suchbegriff.
- **Die Suche steht nicht im Praedikat.** Sie trifft Titel, Kategorie, Notizen *und* Tags -- das
  waeren vier Terme statt einem, und ab sieben bricht der Typechecker ab. Sie laeuft deshalb wie
  der Beleg-Filter daneben (`FinanceTransactionSearch`, rein und per `swift` pruefbar). Ob
  ueberhaupt nachgefiltert werden muss, sagt `needsPostFilter` -- ohne Suche und ohne
  Beleg-Filter beantwortet die Abfrage allein schon alles.
- **Der Beleg-Filter ("Nur mit Beleg") laeuft neben dem Praedikat, nicht darin** – aus genau dem
  Grund darueber: der groesste Zweig liegt bei sechs Termen, ab sieben bricht der Typechecker ab.
  Die Regel steht an einer Stelle (`FinanceTransactionFilter.includes`), angewandt wird sie von
  jedem, der die Buchungen des Filters durchgeht: Liste, Fixkosten-Gruppen, Aggregate, Anzahl in
  der Kopfzeile und Export. Wer einen weiteren Weg baut, der `descriptor()` benutzt, ruft sie mit
  auf – sonst zeigt er Buchungen ohne Beleg.
  **Daran haengt eine zweite Sache**: ein Filter neben der Abfrage kann eine ganze Seite
  wegfiltern, dann traegt keine Zeile den Nachlade-Ausloeser und die Liste stuende leer, obwohl es
  weitergeht. `FinancePaginationBackstop` laedt in diesem Fall von selbst weiter, bis etwas
  sichtbar ist oder die Abfrage nichts mehr nachliefert. Ohne ihn sieht ein seltener Beleg in
  einem langen Zeitraum wie "keine Buchungen" aus.
  **Und eine dritte**: `showMoreTransactions` darf nicht gegen die Zahl der *passenden* Buchungen
  pruefen, sondern nur dagegen, ob die letzte Abfrage voll war. Die beiden Zahlen sind bei einem
  Filter neben der Abfrage voellig verschiedene Groessenordnungen -- 3 Treffer unter 500 geholten
  Zeilen -- und die Liste hoerte auf zu laden, waehrend oben die richtige Anzahl stand.
- **`ProfileSex.male` hat den rawValue `"Maennlich"`** und dieser rawValue wird im Geschlechts-Picker
  direkt angezeigt ([SettingsView.swift](YuTrack/Views/SettingsView.swift:153)) – sichtbarer ASCII-Ersatz
  in der UI, noch nicht behoben.
- **Finanzen können gesperrt sein** (`UserSettings.financeRequiresBiometrics`). `FinanceLockController`
  lebt in `ContentView` und steckt zusätzlich in der Environment, damit Tab und Einstellungsseite
  **denselben** Zustand teilen – sonst fragt jede Stelle einzeln nach Face ID. Gesperrt wird beim
  Wechsel in den Hintergrund, entsperrt automatisch, sobald der Finanzbereich sichtbar wird. Wer einen
  neuen Weg zu Buchungen baut (Sheet von außen, Deep Link, Widget), muss ihn durch `FinanceLockGate`
  führen oder wie `gatedIncomingReceipt` zurückhalten, bis entsperrt ist. Authentifiziert wird mit
  `.deviceOwnerAuthentication`, nicht mit `.deviceOwnerAuthenticationWithBiometrics`: ohne
  Code-Rückfall sperrt ein defektes Face ID den Nutzer aus seinen eigenen Daten aus.
  Der Inhalt wird **hinter** dem Sperrbildschirm gebaut (`opacity(0)` statt `if/else`) – sonst lädt
  der Finanzbereich erst beim Entsperren und der Nutzer wartet nochmal.
  **Keine Abdeckung an `scenePhase` hängen.** Der Versuch, den Inhalt bei `scenePhase != .active`
  zu verschleiern (App-Umschalter-Vorschau), ist dreimal gescheitert: `evaluatePolicy` meldet den
  Erfolg, während die Face-ID-Animation noch läuft, die Szene bleibt danach sekundenlang auf
  `.inactive` und springt zwischendurch kurz auf `.active` und zurück. Jede Variante – feste Frist,
  Flag bis zum nächsten `.active` – ließ die Abdeckung sichtbar über den längst entsperrten
  Finanzen stehen. Den Schnappschuss deckt der Sperrbildschirm ab, den `lock()` beim Wechsel in den
  Hintergrund auslöst.
- **Live Activity nachziehen:** Jede Änderung an Items, die während des Einkaufsmodus passieren kann,
  muss `ShoppingLiveActivityController.update(...)` aufrufen – sonst driftet die Sperrbildschirm-Ansicht.
- **Das Widget-Target sieht `AppTheme` nicht.** `YuTrackWidgets/` ist eine eigene
  `PBXFileSystemSynchronizedRootGroup`; `UserSettings.swift` gehört nur zum App-Target. Der Akzent
  reist deshalb als `ContentState.themeID` (der `AppTheme`-rawValue) mit und wird im Widget von
  `ShoppingLiveActivityTheme` auf dieselbe Systemfarbe abgebildet. Bewusst die Farbe *nicht* als RGB
  übertragen: `.orange`/`.purple` sind dynamische Systemfarben und sähen in einem der beiden
  Erscheinungsmodi falsch aus. Wer `AppTheme.primaryAccent` ändert oder ein Theme ergänzt, muss
  `ShoppingLiveActivityTheme` mitziehen – ein unbekannter rawValue fällt still auf Standard zurück.
- **`ShoppingLiveActivityAttributes` steht zweimal im Repo** – einmal je Target
  ([ShoppingLiveActivity.swift](YuTrack/ShoppingLiveActivity.swift),
  [YuTrackWidgetsLiveActivity.swift](YuTrackWidgets/YuTrackWidgetsLiveActivity.swift)). Beide
  `ContentState`-Deklarationen müssen feldgleich bleiben, sonst schlägt das Decodieren fehl. Neue
  Felder deshalb **optional** anlegen, damit eine laufende Activity ein Update über einen
  App-Wechsel hinweg übersteht.
- **Das Ende eines Ziehens erkennt SwiftUI nicht – das Verlassen eines Ablageziels schon.**
  `isMovingItem` blendet die leeren Kategorien als Ablageziele ein. Zurückgesetzt wurde es früher
  nur bei einem erfolgreichen Drop; ein abgebrochener Zug ließ die Kategorien bis zum Rückfall nach
  zwölf Sekunden stehen. Jetzt meldet jedes Ablageziel beide Richtungen über
  `dragTargetingChanged(_:)`: Betreten hält den Zustand, Verlassen startet eine kurze Frist
  (1,2 s). Endet der Zug – abgelegt oder losgelassen –, meldet das Ziel unter dem Finger
  `isTargeted == false`, und die Frist läuft ab. Wandert der Finger nur weiter, hebt das Betreten
  des nächsten Ziels sie sofort wieder auf.
  **Nicht auf eine laufende Frist während des Ziehens umbauen**: `isTargeted` feuert nur an den
  Grenzen, nicht fortlaufend – wer über einer Kategorie überlegt, bekäme die Kategorien mitten im
  Zug weggeklappt. Der lange Rückfall bleibt als letzte Sicherung.
- **`SwipeToDeleteView` löscht ohne Rückfrage -- weil nichts verloren geht.** Ein Artikel, der
  weggewischt wird, bekommt `deletedAt` und liegt 30 Tage unter "Zuletzt gelöscht" (⋯-Menü,
  `ShoppingRecentlyDeletedView`, Logik in `ShoppingRecentlyDeleted`). Die frühere Rückfrage gab
  es, weil der Finger beim Scrollen zur Seite driftet; jetzt holt man den Artikel stattdessen
  zurück. Der Wischweg bleibt der kurze (80 pt).
- **Die rote Lösch-Fläche in `SwipeToDeleteView` wird nur gezeichnet, solange gewischt wird.**
  Lag sie dauerhaft unter der Zeile, blitzte sie bei jedem Ein- und Ausblenden auf – beim Abhaken,
  beim Enthaken, beim Umsortieren. Die Zeile verdeckt sie im Ruhezustand nur zufällig; sobald eine
  Animation ihre Deckkraft oder Größe ändert, kommt Rot durch. Nicht wieder bedingungslos zeichnen.
- **Die zuletzt benutzte Liste oeffnet sich erst, wenn der Einkauf-Reiter zu sehen ist** --
  `ShoppingListsHomeView(isActive:)`, einen Frame spaeter (`navigateToInitialListIfNeeded`
  aus `onChange(of: isActive)`), nicht im `.task`. Startet die App auf einem anderen Reiter
  ("Letzte Seite"), lief der Schritt sonst in einem Stapel, der nicht auf dem Schirm war: die
  Auswahl kam an (Zeile grau), der `NavigationStack` verwarf den Schritt, die Liste blieb zu.
  Wer einen weiteren programmatischen Schritt in diesen Stapel baut, macht ihn genauso.
- **Einkaufsmodus beenden legt alle abgehakten Artikel nach "Zuletzt gelöscht"**
  (`finishShoppingMode`) -- abgehakt und gelöscht teilen sich dort eine Liste; der Eintrag sagt,
  was von beidem es war. Zurückgeholt wird ein Artikel immer als **offen**.
- **`deletedAt` ist die einzige Wahrheit darüber, was auf dem Zettel steht.** Wer Artikel zählt,
  zeichnet, verschickt oder an Siri/Widget/Live Activity gibt, nimmt `list.activeItems` oder
  filtert `deletedAt == nil` -- `list.items` und ein nackter `FetchDescriptor<ShoppingListItem>`
  enthalten auch die zuletzt gelöschten. Bewusst **nicht** gefiltert wird, wo gelöschte Artikel
  Wissen sind: Wortschatz für Diktat und Siri, Kategorie-Lernen, Bild-Aufräumen, Migrationen.
  Aufgeräumt wird beim Start (`ShoppingRecentlyDeleted.purgeExpired`), nach 30 Tagen
  (`RecentlyDeletedPolicy.retention`, gilt für alle Bereiche).
- **Gelöschte Buchungen liegen als Schnappschuss in `FinanceTrashEntry`, nicht als Zeile mit
  `deletedAt`.** An `Transaction` hängen Dutzende Abfragen, Aggregate, Budgets und Prädikate an
  der Grenze des Typecheckers -- jede müsste `deletedAt == nil` mitführen, und die erste
  vergessene zeigte Gelöschtes im Saldo. Deshalb friert `FinanceTrash.moveToTrash` die Buchung
  samt Belegen (und bei Gruppenbuchungen samt Anteilen) als JSON ein und löscht sie wie bisher;
  der Abgleich setzt den Grabstein wie immer. `restore` legt sie mit **derselben Kennung** wieder
  an -- der Planer sieht "hier da, dort Grabstein, nicht bekannt" und hebt den Grabstein auf.
  Beide Engines legen auch fremde Löschungen (`plan.deleteLocally`) in den Papierkorb, damit
  jedes Gerät zurückholen kann. Sichtbar in der Finanzübersicht (`FinanceTrashLink`), nur wenn
  etwas drin ist. **Nicht** in den Papierkorb gehen die Aufräumwerkzeuge mit eigener Rückfrage
  (Buchungen nach Zeitraum löschen, Duplikate) -- dort ist die Menge der Zweck.
- **Kalorien-Einträge gehen denselben Weg** (`NutritionTrashEntry`, `NutritionTrash`,
  `NutritionTrashView`; Zeile im Kalorien-Tab unter dem Protokoll, nur wenn etwas drin ist).
  Gewicht, Rezepte, Regeln und Tagesstatus bleiben harte Löschungen: ein Gewicht ist in zehn
  Sekunden neu eingetragen, ein Rezept hat eine eigene Verwaltung mit Rückfrage.
- `YuTrackTests` enthält aktuell nur ein Debug-Dump-Testchen, keine echte Suite.

## Git

Commit-Messages sind kurz und beschreiben das Ergebnis (`"Implement Multiple Lists and layouts"`,
`"Bugfixes and restructuring of shoppinglist ui"`), gemischt Deutsch/Englisch. Nur committen, wenn danach
gefragt wird.

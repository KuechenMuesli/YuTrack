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
- **Die App lernt.** Manuelle Korrekturen werden als Regel gespeichert und beim nächsten Mal angewandt
  (`ShoppingCategoryRule`, `FoodIconRule`, `FoodServingRule`). Ein Fehler soll höchstens einmal passieren.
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
- **CloudKit ist an** (`cloudKitDatabase: .private("iCloud.Paul-Simon.YuTrack")`). Damit gilt für
  jedes `@Model` verbindlich und ohne Ausnahme: jede Property entweder **optional** oder mit
  **Default-Wert**, **keine** `@Attribute(.unique)`, und **jede to-many-`@Relationship` optional** –
  ein leerer Array-Default genügt dort *nicht*, CloudKit lehnt ihn ab. Ein Verstoß fällt nicht beim
  Bauen auf, sondern erst beim Start – dann scheitert der Container.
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
  **Scheitert CloudKit, startet die App lokal weiter** (Rückfall in `YuTrackModelContainer.shared`):
  ohne iCloud-Account oder bei einem unpassenden Schema wäre der Start sonst tot. Der Rückfall
  darf nicht verschwinden – ein `fatalError` beim Start ist bei einer App ohne Sicherung fatal.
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

**SwiftData kann kein CloudKit-Sharing** -- `ModelConfiguration.CloudKitDatabase` kennt im
iOS-26.5-SDK nur `.automatic`, `.none` und `.private(_:)`, keinen `CKShare` und keine geteilte
Datenbank. Kollaborative Listen laufen deshalb **neben** dem SwiftData-Spiegel her, auf rohem
CloudKit ([ShoppingShare.swift](YuTrack/ShoppingShare.swift),
[ShoppingShareSync.swift](YuTrack/ShoppingShareSync.swift),
[ShoppingShareCoordinator.swift](YuTrack/ShoppingShareCoordinator.swift)). Nicht versuchen, das
in den SwiftData-Container zu ziehen -- die API dafuer gibt es nicht.

Aufbau: **eine Zone je geteilter Liste** (`ShoppingList-<uuid>` in der privaten Datenbank des
Eigentuemers), geteilt als **zonenweiter** `CKShare` (`CKShare(recordZoneID:)`, Datensatzname
`CKRecordNameZoneWideShare`). Damit braucht es keine `parent`-Verweise und keine
Hierarchie-Wurzel. Abgeglichen wird mit **zwei `CKSyncEngine`s** -- eine auf der privaten
Datenbank (eigene Freigaben), eine auf der geteilten (fremde Freigaben).

- **Diese Zonen liegen in einem eigenen Container** (`iCloud.Paul-Simon.YuTrack.Sharing`,
  `YuTrackModelContainer.sharingCloudKitContainerIdentifier`) und **nicht** im Container des
  SwiftData-Spiegels. `NSPersistentCloudKitContainer` holt Datenbank-Aenderungen fuer *alle*
  Zonen seiner privaten Datenbank und versucht auch fremde zu importieren
  (`PFCloudKitImporterZoneChangedWorkItem`). Lagen die Freigabe-Zonen daneben, scheiterte der
  Import mit "Zone Not Found", der Spiegel setzte sich mit Grund `ZoneDeleted` komplett
  zurueck und importierte anschliessend alles neu -- und weil CloudKit kein
  `@Attribute(.unique)` erlaubt, entstanden dabei doppelte Listen und doppelte Artikel. Die
  Zonen zurueck in den Hauptcontainer zu legen bringt genau diesen Fehler wieder.
- **Zonen-Identitaet ist der Zonenname, nicht der Owner-Name.** Eine selbst angelegte Zone
  heisst lokal `__defaultOwner__`, kommt vom Server aber mit dem echten Nutzer-Datensatznamen
  zurueck. Wer beides als zwei Zonen fuehrt, bekommt einen zweiten Zustand ohne
  Fingerabdruecke -- und damit jeden Artikel erneut als neu angewendet.
- **`publicPermission` bleibt `.none`.** Sobald sie hoeher steht, lehnt CloudKit
  `addParticipant`/`removeParticipant` ab; einzelne Berechtigungen und das Entfernen von
  Personen sind dann nicht mehr moeglich. Das System-Sheet darf trotzdem auf "Jeder mit dem
  Link" umstellen -- die Teilnehmerliste weist in dem Fall darauf hin.

- **Was gepusht wird, entscheidet ein Fingerabdruck-Vergleich**, nicht SwiftData:
  `ShoppingShareRecords.plan(desired:known:)` stellt den lokalen Stand dem zuletzt hochgeladenen
  gegenueber. SwiftData fuehrt keine Tombstones -- ohne den gemerkten Stand wuesste der Push
  nicht, welcher Artikel geloescht wurde. Der Schritt ist rein und laesst sich isoliert per
  `swift` gegen Beispiele laufen; das ist die einzige Stelle, an der ein Fehler stillschweigend
  Artikel loeschen wuerde.
- **Die Systemfelder jedes Datensatzes werden mitgespeichert** (`ShoppingShareSystemFields`).
  Ein Save ohne den letzten Change-Tag gilt dem Server als Neuanlage und kommt als Konflikt
  zurueck.
- **Erst lesen, dann schreiben**: `hasFetchedRemoteState` haelt eine Zone vom Hochladen ab, bis
  ihr Stand einmal gelesen wurde. Sonst schiebt ein zweites Geraet, das die Liste ueber den
  SwiftData-Abgleich bekommen hat, seinen aelteren Stand ueber die Aenderungen der anderen.
  `registerOwnedZone` setzt das Flag sofort -- die Zone hat der Eigentuemer gerade selbst angelegt.
- **Konflikte entscheidet der Server**: bei `.serverRecordChanged` wird der Serverdatensatz
  uebernommen, nicht der lokale erneut hochgeladen.
- **Das Layout des Eigentuemers reist als Gast-Layout mit.** Der Listen-Datensatz traegt
  `layoutName` und die geordneten Kategorienamen; beim Teilnehmer entsteht daraus ein
  `ShoppingLayout` mit `sharedFromListID` -- es gehoert genau zu dieser Liste, taucht in
  keiner Layout-Uebersicht auf (`ShoppingLayoutsView`, `ShoppingListEditorView`,
  Titelmenue einer anderen Liste) und laesst sich dort nicht bearbeiten -- kenntlich am
  Personen-Symbol im Titelmenue und am gesperrten Punkt "Kategorien (vom Eigentuemer)".
  **Kein Symbol in `navigationTitle`** -- SwiftUI nimmt dort nur schmucklosen Text und
  quittiert jedes `Image` mit "Only unstyled text can be used with navigationTitle(_:)",
  einmal pro Body-Auswertung. Ein Teilnehmer darf trotzdem jedes
  eigene Layout waehlen -- `hasCustomLayoutChoice` merkt sich das, damit die naechste
  Aenderung des Eigentuemers seine Wahl nicht ueberschreibt.
- **Name, Symbol und Layout gehoeren dem Eigentuemer**: ein Teilnehmer traegt den zuletzt
  empfangenen Fingerabdruck des Listen-Datensatzes unveraendert wieder ein, statt ihn
  wegzulassen -- sonst plante der Vergleich ein *Loeschen* dieses Datensatzes.
- **Listen-Datensaetze werden vor Artikeln angewendet** (`listRecordsFirst`). Kaeme ein
  Artikel zuerst, wuerde er gegen die alten Kategorien eingeordnet und landete in
  "Sonstiges".
- **Die Kategorie eines Artikels gilt nur im eigenen Layout.** Kennt das lokale Layout den
  Namen nicht, ordnet `ShoppingCategoryResolver.resolveSynchronously` neu ein. Nach jedem
  Anwenden wird der Fingerabdruck aus dem **lokalen** Objekt gebildet -- sonst schickt das Geraet
  seine Umsortierung sofort zurueck und ueberschreibt die Kategorie des Eigentuemers.
- **`fetchChanges`/`sendChanges` laufen ausschliesslich in `Task.detached`**
  (`requestSync(for:fetchingFirst:)`). CKSyncEngine beendet die App mit "BUG IN CLIENT OF
  CLOUDKIT: Cannot await a call into CKSyncEngine from within a delegate callback", wenn einer
  dieser Aufrufe aus einer Delegate-Rueckmeldung heraus abgewartet wird -- und `requestPush`
  wird ueber `markFetched` aus `handle(_:in:)` heraus aufgerufen, also genau von dort. Ein
  gewoehnliches `Task { }` reicht nicht: es erbt die Task-Locals, an denen die Engine den
  Delegate-Kontext erkennt. Nicht "aufraeumen".
- **Lokale Aenderungen loesen `requestPush(_:)` aus**, entprellt um 400 ms, dazu ein Anstoss
  beim Wechsel in den Vordergrund. `ModelContext.didSave` allein reicht **nicht**:
  `ShoppingListView` sichert nicht selbst, sondern ueberlaesst das der Autosave, und die
  laeuft nicht zuverlaessig gleich nach dem Tippen -- eine Aenderung blieb dann liegen, bis
  zufaellig etwas anderes gesichert hat. Deshalb rufen die Mutationsstellen zusaetzlich
  `notifyShareOfLocalChange(_:)` auf, und `requestPush` sichert vor dem Planen selbst.
  Der uebergebene Grund landet im Log und sagt beim Debuggen, welcher Weg gefeuert hat.
- **Zugriff verloren heisst nicht Daten weg.** Entzieht der Eigentuemer die Freigabe oder
  verlaesst man sie, bleibt die lokale Kopie stehen und wird wieder zu einer privaten Liste
  (`clearShareState`). Das ist die einzige Stelle im Abgleich, die sonst ungefragt Daten
  loeschen wuerde.
- **Eine nur lesbare Liste wird lokal gesperrt** (`ShoppingList.isReadOnlyShare`): Inhalt und
  Bottom-Bar sind `.disabled`, dazu greifen Wachen in `addItem`, `deleteItem`, `handleDrop`,
  `uncompleteItem`, `importParsedItems` und `finishShoppingMode` -- Deep Links und Siri kommen
  an der Oberflaeche vorbei. Die Berechtigung steht nur im `CKShare`, deshalb holt
  `refreshShareMetadata` sie nach dem ersten Lesen einer Zone; ohne das bliebe die Liste bis zum
  Oeffnen des Freigabe-Sheets beschreibbar.
- **Der ausdrueckliche Vollabgleich ist der Boden, nicht die Kuer.** `CKSyncEngine` liefert
  nur, was ihr Aenderungs-Token noch nicht kennt; steht das Token falsch, bleibt eine Zone
  stumm, obwohl der Server die Datensaetze hat. `syncNow()` liest deshalb jede Zone
  zusaetzlich einmal ganz (`recordZoneChanges(inZoneWith:since:nil)`) und wendet sie an --
  bei einer Einkaufsliste sind das ein paar Dutzend Datensaetze. Nicht wegoptimieren: ohne
  das haengt die Sichtbarkeit fremder Aenderungen allein an der Push-Zustellung.
  Geloescht wird dabei bewusst nichts -- ein fehlender Datensatz kann auch einer sein, der
  von hier noch nicht hochgeladen wurde.
- **`registerForRemoteNotifications()` im `YuTrackAppDelegate` ist Pflicht**, und dafuer
  braucht das Target die Capability "Push Notifications" (`aps-environment`). Fehlt sie,
  meldet die Registrierung "Keine gueltige aps-environment-Entitlement-Zeichenkette" und es
  kommt nie eine stille Push-Nachricht an. CKSyncEngine legt
  seine Subscription selbst an, aber ohne APNs-Registrierung stellt das System die stille
  Push-Nachricht nie zu -- fremde Aenderungen kaemen dann nur an, wenn die App selbst
  `fetchChanges` aufruft, also beim Start oder beim Wechsel in den Vordergrund. Fuer stille
  Pushes braucht es keine Erlaubnis des Nutzers, nur `remote-notification` in den
  `UIBackgroundModes`.
- **Vier Dinge muessen zusammen bestehen bleiben**: `CKSharingSupported` in der `Info.plist`,
  der `YuTrackSceneDelegate` (eine angenommene Freigabe erreicht die App **nur** ueber
  `windowScene(_:userDidAcceptCloudKitShareWith:)` -- implementiert ihn keiner, ruft iOS auch die
  App-Delegate-Variante nicht auf, und SwiftUI setzt selbst keinen), das Annehmen per
  `CKContainer.accept(_:)` und die iCloud-Berechtigung.
- **CloudKit benachrichtigt niemanden.** `share.addParticipant(_:)` traegt die Person nur
  serverseitig ein -- es geht weder Mail noch SMS raus. Den `share.url` muss der Eigentuemer
  selbst zustellen; das Freigabe-Sheet bietet ihn deshalb zum Senden und Kopieren an. Auch
  "Link kopieren" im System-Sheet laedt niemanden ein: nur der Versand ueber Nachrichten/Mail
  daraus traegt den Empfaenger als Teilnehmer ein. Wer den Link ohne Einladung oeffnet,
  bekommt eine Absage -- ausser die Freigabe steht auf "Jeder mit dem Link".
- **Den Namen des Eigentuemers gibt es nur beim Annehmen.** `CKShare.Metadata.ownerIdentity`
  traegt ihn; das spaeter geholte `CKShare` liefert fuer `share.owner` oft keine
  Namensbestandteile, und der Teilnehmer sah dann "Unbekannte Person". Der Name wird deshalb
  in `ShoppingShareZoneState.ownerDisplayName` festgehalten und nur ueberschrieben, wenn
  CloudKit wirklich einen liefert. Fuer den eigenen Zugang liefert CloudKit nie einen Namen --
  dort steht "Du".
- **`startSharing()` praesentiert das System-Sheet nicht mehr automatisch.** Bis vor Kurzem
  zwang das Erstellen einer Freigabe sofort durch `UICloudSharingController` -- ein
  zusaetzlicher Wegtipp-Schritt, bevor die eigene Verwaltung (Einladen per Adresse, Link,
  Teilnehmerliste) ueberhaupt sichtbar war. `share` wird jetzt direkt gesetzt, das
  System-Sheet bleibt ueber "Ueber Nachrichten oder Mail teilen" erreichbar. Dazu
  `.sheet(item:onDismiss:)` statt allein auf `cloudSharingControllerDidSaveShare` zu
  vertrauen: der Delegate feuert nur bei einer tatsaechlichen Aenderung im System-Sheet --
  wer es nur ansieht und schliesst, loeste sonst kein `loadShare()` aus und landete im
  falschen (leeren) Zustand.
- Eingeladen und verwaltet wird ueber `UICloudSharingController`
  ([ShoppingShareView.swift](YuTrack/Views/ShoppingShareView.swift)); Teilnehmer, Berechtigung
  (`readOnly`/`readWrite`) und Entfernen stehen zusaetzlich als eigene Liste im Sheet.
  **Nicht** den `preparationHandler`-Initialisierer nehmen -- der ist seit iOS 17 abgekuendigt;
  die Zone und der `CKShare` werden vorher selbst gesichert.
- **"Ist das mein eigener Artikel" darf nicht an `CKContainer.userRecordID()` allein haengen.**
  `CKRecord.creatorUserRecordID` traegt in der **eigenen privaten Datenbank** den Namen
  `__defaultOwner__` statt der echten Nutzer-Kennung, und in einer geteilten Zone kann noch
  eine dritte Form auftreten. Ein Geraet hielt seine eigenen Artikel deshalb fuer die einer
  fremden Person, sobald sie einmal hochgeladen waren -- sichtbar daran, dass der Avatar beim
  Anlegen kurz richtig aussah und nach dem ersten Senden umsprang.
  `isCurrentUser(recordName:in:)` prueft alle Formen: `nil` (noch nie gesendet),
  `__defaultOwner__`, die Container-Kennung und `myParticipantRecordName` aus
  `share.currentUserParticipant`. **`__defaultOwner__` heisst "der angemeldete Nutzer", nicht
  "der Eigentuemer der Zone"** -- CloudKit setzt es auch fuer einen Gast, der in einer fremden
  Zone etwas anlegt. Das einmal auf eigene Zonen einzuschraenken sah plausibel aus und liess
  jeden vom Gast angelegten Artikel nach dem Hochladen auf eine fremde Person kippen; Artikel
  des Gastgebers tragen beim Gast dessen echte Kennung, nie diesen Namen.
- **Die eigene Nutzer-Kennung wird gelesen, nie in einer `@State`-Kopie gehalten.** Ein
  einmaliger Aufloesungsversuch beim Erscheinen der View, der beim ersten Mal scheitert (z. B.
  CloudKit-Konto noch nicht bereit), blieb sonst fuer die gesamte Lebensdauer der View bei
  `nil` stehen -- ein eigener Artikel galt dann dauerhaft als "von jemand anderem", mit
  falschem Namen und falscher Avatar-Farbe. `ShoppingShareSyncService.cachedCurrentUserRecordNameIfKnown`
  liest den zwischengespeicherten Wert stattdessen bei jeder Berechnung frisch; ein
  `refreshToken` in der View sorgt fuer einen Neuzeichner, sobald eine nachtraeglich
  angestossene Aufloesung durchkommt.
- **Wer einen Artikel angelegt hat, steht in `ShoppingListItem.addedByUserRecordName`**
  (`CKRecord.creatorUserRecordID`). Gesetzt wird es an zwei Stellen: beim Anwenden eines
  empfangenen Datensatzes (`apply(_:zones:)`) und beim ersten erfolgreichen Senden eines
  selbst angelegten Artikels (`markCreatorIfNeeded`) -- lokal, vor dem ersten Senden, kennt
  CloudKit den Ersteller noch nicht. Einmal gesetzt wird es **nie** ueberschrieben, auch
  wenn der Artikel spaeter von jemand anderem geaendert wird -- CloudKit schreibt
  `creatorUserRecordID` beim Update ohnehin nicht um, das Feld bliebe sonst nur inkonsistent.
- **Teilnehmer-Avatare zeigen Initialen oder ein selbst gewaehltes Foto, kein echtes
  Apple-ID-Profilbild.** `CKUserIdentity` hat kein Bildfeld -- CloudKit gibt das nicht heraus.
  `ShoppingParticipantAvatar`
  ([ShoppingParticipantAvatar.swift](YuTrack/Views/ShoppingParticipantAvatar.swift)) zeigt
  ohne eigene Wahl einen farbigen Kreis mit Initialen, Farbe ueber denselben Mechanismus wie
  die Finanz-Kategorien (`FinanceCategoryPalette`, stabiler Slot per FNV-1a-Hash ueber die
  Nutzer-Kennung -- **nicht** `hashValue`, der ist pro Prozessstart randomisiert). Verwendet
  in Artikelzeilen geteilter Listen (rechtsbuendig, ueber `ShoppingShareSyncService.shared`s
  Teilnehmerverzeichnis, das `applyShare` fuellt) und in der Teilnehmerliste des
  Freigabe-Sheets.
- **Den eigenen Namen muss man selbst eintragen** (`UserSettings.shareDisplayName`, in
  denselben Einstellungen). CloudKit gibt einem den eigenen Apple-ID-Namen nie heraus -- nur
  andere sehen ihn. Ohne Eintrag stehen die eigenen Artikel auf dem eigenen Geraet als "Du".
  Die abgekuendigten Wege (`discoverUserIdentity`, `userDiscoverability`) sind seit iOS 17 tot,
  die "Meine Karte" der Kontakte gibt es nur auf macOS; `adoptOwnDisplayNameIfPossible()`
  versucht es noch ueber `shareParticipants(forUserRecordIDs:)` mit der eigenen Kennung und
  fuellt hoechstens eine Luecke. Den Namen von den anderen Teilnehmern zurueckzulernen waere
  moeglich (jeder sieht ihn ausser einem selbst), ist aber bewusst **nicht** gebaut -- das
  Eingabefeld ist der einfachere Weg.
  Der eingetragene Name reist im Profil-Datensatz mit und hat beim Anzeigen Vorrang vor dem
  von CloudKit gelieferten -- er ist die einzige Quelle, wenn CloudKit fuer eine Person keine
  Namensbestandteile herausgibt.
- **Farbe und Foto sind eine bewusste Wahl, keine reine Ableitung** -- unter Einstellungen ->
  App -> "Profil in geteilten Listen" waehlbar aus `ShoppingParticipantColorSlot.pickableSlots`
  (12 feste Farbtoene, eine Helligkeitsstufe, damit ein Swatch-Picker sie unterscheidbar
  zeigen kann) und `UserSettings.shareAvatarColorSlot`/`shareAvatarPhotoData`. Beim ersten
  Bedarf zufaellig belegt (`ensureShareAvatarColorSlot`), nicht schon beim App-Start -- wer
  nie teilt, verbraucht nie eine Zufallsfarbe. Das Foto wird beim Hochladen zugeschnitten
  (`ShoppingParticipantPhotoCropView`, Ziehen und Zwei-Finger-Zoom auf einen Kreis) und auf
  160px verkleinert (`ShoppingParticipantAvatarPhoto.edge`), weil es unveraendert in **jede**
  Zone mitgeschickt wird, der die Person angehoert. **Nicht** `image.cgImage` direkt
  zuschneiden -- das ignoriert `imageOrientation` und verzerrt ein Hochformatfoto, dessen rohe
  Pixel quer liegen; erst mit `UIGraphicsImageRenderer` aufrecht zeichnen, dann zuschneiden.
- **Verteilt wird das ueber einen eigenen Datensatztyp je Zone** (`SharedShoppingProfile`,
  Datensatzname `Profile-<userRecordName>`), gepusht und gelesen ueber dieselbe
  Fingerabdruck-Maschinerie wie Liste und Artikel (`ownProfilePayload()` in
  `enqueueLocalChanges()`). Es gibt keinen globalen, geraeteuebergreifenden Ort in CloudKit,
  an dem eine Person "ihr" Profil einmal veroeffentlichen koennte -- Sharing ist zonengebunden,
  also traegt jede Zone ihre eigene Kopie. Eine **nur lesende** Person kann in die Zone gar
  nicht schreiben und damit dort auch kein eigenes Profil ablegen -- ihr Avatar faellt fuer
  diese eine Liste auf den Hash-Rueckfall zurueck, das laesst sich mit CloudKits
  Berechtigungsmodell nicht umgehen.
- Noch nicht mitgeteilt: **Artikelbilder** (`imageData`), das Layout selbst und die gelernten
  Regeln. Geteilt werden Listenname, Listensymbol und Artikel.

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

### Apple Health

Zwei Richtungen, zwei Zustaendige: `HealthProfileService` **liest** (Gewicht, Groesse, Alter,
Geschlecht), `HealthExportService` **schreibt** (Kalorien, Protein, Fett, Kohlenhydrate je
`FoodLog`, dazu jedes selbst erfasste Gewicht). Das Schreiben ist ausdrueckliche Wahl des Nutzers
(`UserSettings.healthExportEnabled`, Einstellungen -> Health App) und braucht neben der
HealthKit-Berechtigung `NSHealthUpdateUsageDescription` in den **Build-Settings** -- nicht von Hand
in `InfoPlist.xcstrings`, sonst fehlt der Text im Bundle.

- **Gewicht mit `source == "Health"` geht nie zurueck.** Es kam von dort; zurueckgeschrieben
  entstuenden fremde Messungen als eigene Datensaetze.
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

### Feature-Landkarte

| Bereich | Einstieg | Kernlogik |
|---|---|---|
| Einkauf | `ShoppingListsHomeView` → `ShoppingListView` | `ShoppingCategoryResolver`, `ShoppingLayoutRefiler`, `ShoppingItemParser` |
| Geteilte Listen | `ShoppingShareView` | `ShoppingShareSyncService`, `ShoppingShareCoordinator`, `ShoppingShareRecords` |
| Finanzen | `FinanceView` → `AddTransactionView` | `RecurringTransactionService`, `FinanceImportService` |
| Kalorien | `CalorieView` → `MealJournalView` → `FoodMacroDetailView` | `FoodProductLookup`, `NutritionTargets`, `NutritionImportService` |
| Einstellungen | `SettingsView` | Import, Kategorien, wiederkehrende Buchungen, Design |
| Sperre Finanzen | `FinanceLockGate` | `FinanceLockController`, `FinanceLockMethod` |
| System-Integration | `AddShoppingListItemIntent.swift`, `FinanceShortcutIntents.swift`, `ShoppingLiveActivity*.swift`, `YuTrackWidgets/` | |
| Homescreen-Widgets | `YuTrackWidgets/CalorieWidget.swift`, `ShoppingWidget.swift` | `WidgetSnapshot.swift` (je Target einmal) |

Datenmodell-Besonderheiten Einkauf: `ShoppingLayout` (Ladenlayout) → `ShoppingCategory` + `ShoppingCategoryRule`;
`ShoppingList` referenziert ein Layout. Ein `ShoppingListItem` speichert `categoryName` als **String**, der
nur innerhalb seines Layouts gültig ist – beim Layout-Wechsel muss `ShoppingLayoutRefiler` laufen.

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

### Swift Charts

- **Den Datensatz eines Charts nie synchron aus seinem eigenen Auswahl-Callback ändern.**
  `chartAngleSelection` meldet die Auswahl, während die Geste noch läuft; wird in diesem Moment die
  Datenquelle oder die Domain von `chartForegroundStyleScale` ausgetauscht, stürzt Charts intern ab
  (Stacktrace ohne Swift-Meldung, nur ein Frame in einer Systembibliothek). Muster: Auswahl **zuerst**
  auf `nil` setzen, die Zustandsänderung dann in `Task { @MainActor in … }` auf den nächsten Turn
  legen – siehe `FinanceCategoryPieChart`.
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
- **Ohne Anmeldung ist die App zu.** Der Anmeldeschirm liegt ueber allem und laesst sich nicht
  ueberspringen -- sobald Daten am Konto haengen, waere ein "Spaeter" die Tuer, hinter der man die
  Daten eines fremden Kontos vor sich haette. Ausgenommen bleibt der Fall, dass
  `com.apple.developer.applesignin` im Provisioning-Profil fehlt: dann gaebe es keinen Weg hinein,
  und die App waere unbenutzbar.
- **Gefragt wird nach dem Namen nur beim Registrieren mit E-Mail.** Nach einer Anmeldung mit Apple
  ausdruecklich nicht -- Apple sieht einen solchen Zwischenschritt als ueberfluessig an, und Apps
  sind daran schon gescheitert. Dort kommt der Name aus der Anmeldung selbst (`fullName`, nur beim
  allerersten Mal, deshalb sofort in den Schluesselbund). Aendern laesst er sich danach in den
  Einstellungen. Wer sich schon einmal angemeldet hatte, bekommt von Apple **nie wieder** einen
  Namen -- dort greift `DisplayNameSuggestion.fromEmail` als Rueckfall, besser ein abgeleiteter
  Name als "Nicht gesetzt". Der Name liegt im Profil auf dem Server und wird beim Start geladen;
  ohne dieses Laden stuende nach jedem Neustart wieder "Nicht gesetzt" da.
- **Der Bestaetigungslink aus der Mail fuehrt zurueck in die App** (`yutrack://auth-callback`,
  eingetragen als Site URL und zusaetzlich bei jedem Versand als `redirect_to` mitgegeben).
  Supabases Voreinstellung ist `localhost:3000` und damit fuer eine App nutzlos. Die fertige
  Sitzung steckt **im Fragment** hinter dem `#` -- das schickt ein Browser nie an einen Server,
  die Token bleiben auf dem Geraet. `AuthCallback.parse` liest sie; die Nutzerkennung steht nur im
  Token selbst und wird dort **gelesen, nicht geprueft** -- pruefen tut sie der Server bei jedem
  Zugriff, hier waere es Theater ohne Schluessel.
- **Eingeladen wird ausschliesslich per Link** (`yutrack://invite?code=…`, sieben Tage gueltig,
  mehrfach einloesbar). `accept_shopping_invite` laeuft als `security definer`, weil der
  Eingeladene auf die Liste in diesem Moment noch kein Recht hat -- eine gewoehnliche Einfuegung
  schluege an der Richtlinie fehl. Das Alphabet des Codes kennt kein `l`, `1`, `o` und `0`: er
  wird vorgelesen und abgetippt, und genau die verwechselt man dabei.
- **Kein Leserecht auf fremde Profile**: sichtbar sind das eigene und die Profile von Leuten, mit
  denen man eine Liste teilt.
- Der Name fuellt `UserSettings.shareDisplayName`, **wenn dort noch nichts steht** -- das ist die
  einzige Quelle, aus der die App den eigenen Apple-ID-Namen ueberhaupt erfaehrt (CloudKit gibt
  ihn nie heraus). Ein selbst eingetragener Name bleibt unangetastet.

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
- **Ein hier geloeschter Eintrag wird dort zum Grabstein** (`deleted_at`), nicht zur entfernten
  Zeile. Sonst erfaehrt ein zweites Geraet nie davon und legt ihn beim naechsten Senden wieder an.
- **Ist ein Eintrag hier vorhanden und dort spurlos verschwunden, wird er hochgeladen** -- nicht
  geloescht. Ein Eintrag zu viel ist aergerlich, ein verlorener Einkaufszettel schlimmer.
- **Der geeinigte Stand liegt je Konto getrennt** (`ShoppingSyncState`, Schluessel mit der
  Nutzerkennung). Ohne diese Trennung hielte die App nach einem Kontowechsel die Listen des einen
  Kontos fuer den bekannten Stand des anderen und loeschte sie serverseitig weg.
- **Fremde Aenderungen kommen ueber ein kurzes Intervall**, nicht ueber einen Draht: solange die
  App vorn ist, laeuft der Abgleich alle acht Sekunden (`startLiveUpdates`), im Hintergrund gar
  nicht. Der eigene Anstoss reicht dafuer nicht -- er feuert nur, wenn man selbst etwas tut.
  Supabase Realtime waere die naechste Stufe; es lohnt sich, sobald mehr als der Einkauf daran
  haengt.
- **Wer einen Artikel angelegt hat, steht in `created_by`** und landet beim Anwenden in
  `ShoppingListItem.addedByUserRecordName` -- demselben Feld, das der CloudKit-Weg benutzt, nur
  mit der Supabase-Kennung. Angezeigt wird es ueber `ShoppingMemberDirectory`, das der Abgleich
  mit Mitgliedern und Profilen fuellt; ohne Namen daraus stuende dort nur eine Kennung. Als
  geteilt gilt eine Liste, sobald jemand ausser einem selbst dazugehoert -- sonst traegt jede
  Zeile einer Einzelliste einen Avatar, der immer dieselbe Person zeigt.
- **Jede lokale Aenderung stoesst den Abgleich an**, entprellt um 800 ms
  (`ShoppingSyncEngine.requestSync`, aufgerufen aus `notifyShareOfLocalChange`). Ohne diesen Weg
  liefe er nur beim Start und beim Wechsel in den Vordergrund -- zwei Geraete nebeneinander saehen
  einander dann nie.
- **Vor dem Einladen wird abgeglichen.** Eine gerade angelegte Liste steht noch nicht auf dem
  Server, und dort gilt als Eigentuemer nur, wer in einer Zeile steht. Ohne diesen Schritt
  scheitert das Einladen zu genau der Liste, die man eben erstellt hat -- der haeufigste Fall.
- **Artikel erst nach den Listen**, und nur fuer Listen, die es danach noch gibt: ein Artikel ohne
  seine Liste hat nirgends hin.
- **Der Einkauf ist aus iCloud heraus.** CloudKit haengt an der *Konfiguration*, nicht am
  einzelnen Modell -- deshalb hat der Container jetzt **zwei**: eine mit iCloud fuer Finanzen und
  Kalorien (`cloudModels`, alter Speicher `default.store`) und eine rein lokale fuer den Einkauf
  (`shoppingModels`, `shopping.store`). Ziel ist, dass auch die erste verschwindet, sobald
  Finanzen und Kalorien ihren eigenen Abgleich haben.
- **Der Umzug laeuft einmalig beim Start** (`ShoppingStoreMigration`, vor jeder Ansicht -- sonst
  sieht der Nutzer einmal eine leere App). Kopiert wird alles, auch was der Server nicht traegt:
  Bilder, gelernte Regeln samt bevorzugter Einheit, Kaufhistorie, Sortierreihenfolgen. Ohne die
  beiden letzten faengt die App bei null an: Kategorien wieder raten, Vorschlaege blind, der
  Wortschatz der Spracherkennung leer.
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

### Externe Dienste

Einzige Netzwerkabhängigkeit: **OpenFoodFacts** in [FoodProductLookup.swift](YuTrack/FoodProductLookup.swift).
Keine weiteren Endpunkte hinzufügen, ohne das vorher abzustimmen.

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
- **Kalorienziele:** `NutritionTargetCalculator` nimmt den Erhaltungsbedarf primär aus Gewichtstrend +
  Kalorienhistorie. Nur solange dafür keine Daten da sind, greift `BMR × activityFactor`
  (Mifflin-St Jeor). Der Aktivitätsgrad kommt aus `UserSettings.activityFactor`, in den Einstellungen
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
- **Das Fixkosten-Diagramm teilt auch die Buchungsliste.** Solange `FinanceChartKind.fixedVsVariable`
  aktiv ist, ersetzt `FinanceFixedVariableSections` die eine Buchungsliste durch drei – „Fixkosten“,
  „Regelmäßig“ und „Variabel“, dieselbe Einteilung wie im Diagramm. Zwei Dinge daran sind kein
  Zufall:
  Die Gruppen enthalten **nur Ausgaben**, weil das Diagramm nur Ausgaben gegenueberstellt – eine
  Einnahme unter „Variabel“ wuerde etwas anderes zeigen als die Summe in der Kopfzeile zaehlt.
  Und der Nachlade-Auslöser haengt an der **sichtbar letzten** Zeile (`paginationTriggerID`), nicht
  an der letzten Zeile der Abfrage: die kann in der oberen Gruppe stehen, erscheint dort sofort und
  laedt sonst in einem Rutsch den ganzen Zeitraum nach.
  Der Filter selbst bleibt unangetastet – `FinanceTransactionFilter.predicate` steht schon dicht an
  der Grenze des Typecheckers (siehe Kommentar dort), ein weiterer Term gehoert da nicht hinein.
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
- **Die rote Lösch-Fläche in `SwipeToDeleteView` wird nur gezeichnet, solange gewischt wird.**
  Lag sie dauerhaft unter der Zeile, blitzte sie bei jedem Ein- und Ausblenden auf – beim Abhaken,
  beim Enthaken, beim Umsortieren. Die Zeile verdeckt sie im Ruhezustand nur zufällig; sobald eine
  Animation ihre Deckkraft oder Größe ändert, kommt Rot durch. Nicht wieder bedingungslos zeichnen.
- **Einkaufsmodus beenden löscht** alle abgehakten Items (`finishShoppingMode`). Das ist gewollt.
- `YuTrackTests` enthält aktuell nur ein Debug-Dump-Testchen, keine echte Suite.

## Git

Commit-Messages sind kurz und beschreiben das Ergebnis (`"Implement Multiple Lists and layouts"`,
`"Bugfixes and restructuring of shoppinglist ui"`), gemischt Deutsch/Englisch. Nur committen, wenn danach
gefragt wird.

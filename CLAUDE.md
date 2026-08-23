# YuTrack

Persönliche iOS-App (SwiftUI + SwiftData) mit drei Bereichen: **Einkaufsliste**, **Finanzen** und **Kalorien/Makros**.
Single-User, deutsche UI, kein Backend – alle Daten liegen lokal in SwiftData.

## Oberste Priorität: UX und Bediengeschwindigkeit

Jede Änderung wird zuerst daran gemessen, wie schnell und reibungslos die eigentliche Aktion geht
(Artikel auf die Liste, Buchung erfassen, Essen tracken). Funktionsumfang ist zweitrangig.

Konkret bedeutet das in diesem Projekt:

- **Kein Blockieren des Eingabeflusses.** Eingabefeld wird sofort geleert, der Eintrag wird optimistisch
  angelegt, teure Arbeit (Kategorie-Klassifikation, Netzwerk, Live Activity) läuft danach asynchron weiter.
  Siehe `addItem()` in [ShoppingListView.swift](YuTrack/Views/ShoppingListView.swift:333).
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
- CloudKit ist noch *aus* (auskommentierte Anleitung in `YuTrackApp.swift`), **aber fest eingeplant**.
  Deshalb gilt für jedes `@Model` verbindlich: jede Property entweder **optional** oder mit
  **Default-Wert**, **keine** `@Attribute(.unique)`, jede `@Relationship` optional bzw. mit leerem
  Array-Default. Die vorhandenen Default-Werte in den Modellen sind genau das – Vorbereitung, nicht Zufall.
  Wo bestehende Modelle das verletzen (`UserSettings.id`, `TransactionCategory.id` mit `.unique`),
  ist das ein bekannter Altlast-Punkt, der beim Aktivieren von Sync fällt.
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

### Einstellungen

`UserSettings` ist ein Singleton (`id == "singleton"`). Zugriff über `SettingsProvider` (Root) oder ein
lokales `@Query` mit demselben Prädikat. `AppTheme` liefert alle Akzentfarben
(`primaryAccent`, `proteinColor`, `incomeColor`, …) – **Farben immer über das Theme beziehen**, nie
hart `.orange`/`.green` schreiben.

### Feature-Landkarte

| Bereich | Einstieg | Kernlogik |
|---|---|---|
| Einkauf | `ShoppingListsHomeView` → `ShoppingListView` | `ShoppingCategoryResolver`, `ShoppingLayoutRefiler`, `ShoppingItemParser` |
| Finanzen | `FinanceView` → `AddTransactionView` | `RecurringTransactionService`, `FinanceImportService` |
| Kalorien | `CalorieView` → `MealJournalView` → `FoodMacroDetailView` | `FoodProductLookup`, `NutritionTargets`, `NutritionImportService` |
| Einstellungen | `SettingsView` | Import, Kategorien, wiederkehrende Buchungen, Design |
| System-Integration | `AddShoppingListItemIntent.swift`, `FinanceShortcutIntents.swift`, `ShoppingLiveActivity*.swift`, `YuTrackWidgets/` | |

Datenmodell-Besonderheiten Einkauf: `ShoppingLayout` (Ladenlayout) → `ShoppingCategory` + `ShoppingCategoryRule`;
`ShoppingList` referenziert ein Layout. Ein `ShoppingListItem` speichert `categoryName` als **String**, der
nur innerhalb seines Layouts gültig ist – beim Layout-Wechsel muss `ShoppingLayoutRefiler` laufen.

`ShoppingDefaultsResolver` ist die einzige Quelle für „welche Liste" – für App-Start, Live Activity und
Siri gleichermaßen. Kaskade: explizit übergebene ID (`resolveList(withID:in:)`) → zuletzt benutzte Liste
(`lastUsedListID`, geteilter `UserDefaults`-Key mit dem `@AppStorage` in `ShoppingListsHomeView`) →
älteste Liste → neu angelegte Standard-Liste. Neue Einstiegspunkte müssen ihn benutzen, statt selbst
eine Liste zu suchen.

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

### Kategorisierung (Einkauf)

Kaskade in `ShoppingCategoryResolver.resolve`:
1. gelernte Regel (`ShoppingCategoryRule`) → gewinnt immer
2. On-Device-LLM über `FoundationModels` (`SystemLanguageModel.default`, deutsche Instruktionen)
3. `NLEmbedding`-Ähnlichkeit mit Schwellenwerten (`resolveSynchronously`)
4. Fallback-Kategorie „Sonstiges“

Beide Modell-Pfade sind optional verfügbar – Code muss ohne sie funktionieren (`#if canImport(FoundationModels)`,
`guard model.isAvailable`).

### Externe Dienste

Einzige Netzwerkabhängigkeit: **OpenFoodFacts** in [FoodProductLookup.swift](YuTrack/FoodProductLookup.swift).
Keine weiteren Endpunkte hinzufügen, ohne das vorher abzustimmen.

## Code-Konventionen

- **UI-Strings deutsch**, Bezeichner englisch.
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
     **Auf Apples Segmentierung ist kein Verlass**: eine `SFSpeechRecognitionTask` beendet sich bei
     einer Sprechpause nicht zuverlässig, und `bestTranscription.formattedString` wächst über eine
     Pause hinweg **nicht monoton** – der Recognizer setzt seinen Text still zurück und liefert nur
     noch die neue Äußerung. Deshalb erkennt der Recognizer Pausen selbst (`segmentSilence`, Monitor
     im Hintergrund) und wechselt die Session aktiv. Zusätzlich greift in `applyRecognizedText` eine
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
  2. `ShoppingUtteranceInterpreter` zerlegt den Text: **zuerst regelbasiert**
     (`ShoppingItemParser.parseList`). Das On-Device-Modell mit `@Generable`-Ausgabe springt nur ein,
     wenn das Ergebnis erkennbar schiefging (kein Artikel, Mengenwort im Namen, Name länger als drei
     Wörter). Diese Reihenfolge ist Absicht: der deterministische Weg ist prüfbar, das Modell hat in
     der Praxis Mengen falsch zugeordnet.
  3. `ShoppingItemParser` ist derselbe Parser wie der Textimport, kein zweiter Pfad. Änderungen gegen
     `parse(_:)` **und** `parseList(_:)` prüfen, isoliert per `swift` gegen Beispielsätze.
- **Der Textimport nutzt dieselbe Kette**: `ShoppingListImportView` reicht den **ganzen** Text an
  `importItems(text:)`, das `ShoppingUtteranceInterpreter.interpret` aufruft – also Mengen, Einheiten,
  Kommas, „und", Aufzählungszeichen und Namenskorrektur wie beim Diktat. Nicht wieder auf
  zeilenweises `parse(_:)` zurückbauen. Testfälle: eingefügte Zeilenlisten, `- `/`•`-Bullets,
  Kommas innerhalb einer Zeile.
- **Die Erkennung kennt deinen Wortschatz.** `ShoppingVoiceRecognizer.vocabulary` wird vor `start()`
  gesetzt und landet in `contextualStrings` (Limit 100) – die Erkennung ist damit auf tatsächlich
  gekaufte Artikel vorgespannt. Danach korrigiert `ShoppingNameCorrector` erkannte Namen gegen
  dieselbe Liste (Levenshtein, Schwelle nach Wortlänge; Wörter unter 4 Zeichen werden nie geraten).
  Quelle ist `ShoppingCategoryRule.displayName` – deshalb muss **jeder** Schreibpfad für Regeln den
  echten Namen mitschreiben, sonst verarmt der Wortschatz.
- **Das Modell darf nie Artikel verlieren:** liefert es weniger Einträge als der Regel-Parser, gilt
  die Antwort als kaputt und der Regel-Parser gewinnt.
- **Sprechpausen sind Artikelgrenzen.** Der Recognizer trennt Sessions mit `\n`, `parseList` behandelt
  das als Trenner – und führt einen Abschnitt, der für sich keinen Artikel ergibt („zwei Kilo"),
  wieder mit dem nächsten zusammen. Diese Information nicht auf ein Leerzeichen einebnen.
- **Mehrdeutige Mengen** (`"Käse dreimal Lachs"`) sind nicht auflösbar. Konvention: eine Menge gehört
  zum **folgenden** Artikel, außer sie steht am Ende eines Abschnitts. Der Prüf-Dialog vor dem
  Hinzufügen ist deshalb Teil des Features, keine Bequemlichkeit – nicht wegoptimieren.
- **Einheiten sind free-form, aber kanonisch.** `ShoppingListItem.unit` bleibt ein `String` (damit
  „Bund" oder „Dose" möglich sind), jede Schreibweise läuft aber durch `ShoppingUnit.canonical(_:)`.
  Der `ShoppingListItem.init` normalisiert selbst – neue Schreibpfade brauchen nichts extra zu tun.
  Neue Synonyme gehören in `ShoppingUnit.canonicalByVariant`, nicht in einen `switch` beim Aufrufer.
- **`ProfileSex.male` hat den rawValue `"Maennlich"`** und dieser rawValue wird im Geschlechts-Picker
  direkt angezeigt ([SettingsView.swift](YuTrack/Views/SettingsView.swift:136)) – sichtbarer ASCII-Ersatz
  in der UI, noch nicht behoben.
- **Live Activity nachziehen:** Jede Änderung an Items, die während des Einkaufsmodus passieren kann,
  muss `ShoppingLiveActivityController.update(...)` aufrufen – sonst driftet die Sperrbildschirm-Ansicht.
- **Einkaufsmodus beenden löscht** alle abgehakten Items (`finishShoppingMode`). Das ist gewollt.
- `YuTrackTests` enthält aktuell nur ein Debug-Dump-Testchen, keine echte Suite.

## Git

Commit-Messages sind kurz und beschreiben das Ergebnis (`"Implement Multiple Lists and layouts"`,
`"Bugfixes and restructuring of shoppinglist ui"`), gemischt Deutsch/Englisch. Nur committen, wenn danach
gefragt wird.

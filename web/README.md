# YuTrack – Website

Die öffentliche Seite zur App: Vorstellung, Neuigkeiten, Impressum und Datenschutz. Statisch
gebaut, gehostet auf Cloudflare Pages.

Sie liegt bewusst im selben Repo wie die App. Xcode sieht den Ordner nicht – die synchronisierten
Gruppen des Projekts umfassen nur `YuTrack*`, ein neuer Ordner im Wurzelverzeichnis bleibt für den
Build unsichtbar. Dafür bleiben Datenschutzerklärung und App-Stand zusammen: Wenn sich ändert,
welche Daten die App verarbeitet, steht die Änderung im selben Commit.

## Warum Astro

Die Seite soll statisch bleiben und trotzdem Beiträge tragen können. Astro baut zu reinem HTML,
liefert von sich aus kein JavaScript aus, und ein Beitrag ist eine Markdown-Datei im Repo. Damit
braucht es keinen zweiten Dienst, der laufen und bezahlt werden muss, und jeder Beitrag lässt sich
vor dem Veröffentlichen ansehen und zurückdrehen.

## Entwickeln

```bash
npm install
npm run dev
```

```bash
npm run build
```

Der Build landet in `dist/`.

> Wenn Stiländerungen im Browser nicht ankommen: den Dev-Server neu starten. Nach größeren
> Sammel-Änderungen an mehreren Komponenten liefert er gelegentlich noch das alte CSS aus,
> während das Markup schon neu ist.

## Zwei Sprachen

Deutsch liegt an der Wurzel (`/`, `/neuigkeiten/`, `/impressum/`, `/datenschutz/`), Englisch
unter `/en/` (`/en/news/`, `/en/legal-notice/`, `/en/privacy/`). Eine automatische Umleitung nach
Browsersprache gibt es nicht; der Wechsel ist der Knopf `EN`/`DE` im Kopf der Seite.

- **Geruest** (Navigation, Fusszeile, Datumsformat, Pfade): `src/i18n/ui.ts`. Dort steht in
  `routes`, wo jede Seite in welcher Sprache liegt – der Sprachwechsel und die `hreflang`-Links
  kommen daraus.
- **Startseite**: Text in `src/i18n/landing.ts`, Aufbau einmal in `components/Landing.astro`.
  Die nachgebauten Bildschirme (`Screen*.astro`) tragen ihre Beschriftung in beiden Sprachen.
- **Impressum und Datenschutz** sind eigene Seiten je Sprache (`src/pages/*.astro` und
  `src/pages/en/*.astro`) über dem gemeinsamen `components/LegalPage.astro`. Wer die deutsche
  Erklärung ändert, ändert die englische mit – sie beschreiben dieselben Datenflüsse, und die
  englische verweist im Zweifel auf die deutsche.

## Einen Beitrag schreiben

Beiträge liegen je Sprache in `src/content/news/de/` und `src/content/news/en/`. Ein Beitrag muss
nicht in beiden Sprachen existieren. Eine Datei anlegen, zum Beispiel `de/2026-10-04-budgets.md`:

```markdown
---
title: "Budgets nach Tag"
date: 2026-10-04
summary: "Ein Satz, der in der Übersicht steht."
draft: false
---

Fließtext in Markdown. Überschriften ab `##`.
```

Der Dateiname wird zur Adresse (`/neuigkeiten/2026-10-04-budgets/` bzw. `/en/news/…/`).
`draft: true` hält den Beitrag zurück, bis das Feld weg ist – so lässt er sich im Repo
vorbereiten, ohne dass er beim nächsten Push öffentlich wird. Sortiert wird nach `date`, nicht
nach Dateiname.

Gibt es den Beitrag in beiden Sprachen, nennt `translation: 2026-10-04-budgets-en` in jeder Datei
den Dateinamen (ohne `.md`) der anderen Fassung – dann führt der Sprachwechsel auf dem Beitrag
dorthin statt in die Übersicht.

## Auf Cloudflare veröffentlichen

Cloudflare Pages, verbunden mit diesem Repository:

| Einstellung | Wert |
|---|---|
| Framework preset | Astro |
| Root directory | `web` |
| Build command | `npm run build` |
| Build output directory | `dist` |
| Node-Version | 20 oder neuer (`NODE_VERSION`) |

Ein Adapter ist nicht nötig: die Seite rechnet nichts zur Laufzeit und soll das auch nicht.
Jeder Push auf `main` baut neu.

## Vor dem ersten Veröffentlichen

- [ ] **Domain** in `astro.config.mjs` eintragen – daran hängen Sitemap und die kanonischen Adressen
- [ ] **Impressum** ausfüllen (`src/pages/impressum.astro`); die Platzhalter in eckigen Klammern
      sind bewusst leer geblieben
- [ ] **Datenschutzerklärung** prüfen lassen (`src/pages/datenschutz.astro`) und die offenen
      Stellen ergänzen: Serverstandort von Supabase, Auftragsverarbeitungsvertrag mit Cloudflare
- [ ] **Echte Screenshots** statt der nachgebauten Oberflächen (`src/components/Screen*.astro`) –
      die sind Markup, kein Foto, und sollen vor dem Release ersetzt werden
- [ ] **App-Store-Knopf** verlinken, sobald es die App gibt (`src/components/StoreButton.astro`)

## Aussehen

Die Seite sieht aus wie die App: iOS-Systemfarben (`systemGroupedBackground`, `secondaryLabel`,
`separator`, `systemOrange` …) in hell und dunkel nach `prefers-color-scheme`, Systemschrift,
eingerückte Gruppen mit runden Ecken, eine durchscheinende Navigationsleiste. Die Werte stehen
als Variablen in `src/styles/global.css` (`--bg`, `--card`, `--label`, `--label-2`, `--separator`,
`--fill`, `--orange/--green/--pink/--blue`, `--accent`). Neue Bausteine nehmen diese Variablen,
keine eigenen Farben. Das App-Icon liegt als `public/app-icon.png` (aus `Assets.xcassets`) und
dient auch als Favicon und Touch-Icon – ändert sich das Icon, hier neu exportieren.

## Datenschutz im Aufbau der Seite

Zwei Entscheidungen hängen daran und sollten nicht beiläufig zurückgedreht werden:

- **Keine Schrift von einem fremden Server.** Die Seite nutzt die Systemschrift (auf Apple-Geräten
  SF Pro – dieselbe wie die App). Google Fonts per CDN einzubinden würde die IP-Adresse jedes
  Besuchers an Google übertragen – dazu gibt es deutsche Rechtsprechung, und es stünde quer zu
  dem, was die Seite über die App behauptet.
- **Keine Cookies, keine Analyse, keine Einbettungen.** Deshalb braucht die Seite auch kein
  Einwilligungsbanner.

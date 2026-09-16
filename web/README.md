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

## Einen Beitrag schreiben

Eine Datei in `src/content/news/` anlegen, zum Beispiel `2026-10-04-budgets.md`:

```markdown
---
title: "Budgets nach Tag"
date: 2026-10-04
summary: "Ein Satz, der in der Übersicht steht."
draft: false
---

Fließtext in Markdown. Überschriften ab `##`.
```

Der Dateiname wird zur Adresse (`/neuigkeiten/2026-10-04-budgets/`). `draft: true` hält den
Beitrag zurück, bis das Feld weg ist – so lässt er sich im Repo vorbereiten, ohne dass er beim
nächsten Push öffentlich wird. Sortiert wird nach `date`, nicht nach Dateiname.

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

## Datenschutz im Aufbau der Seite

Zwei Entscheidungen hängen daran und sollten nicht beiläufig zurückgedreht werden:

- **Keine Schrift von einem fremden Server.** Fraunces wird über `@fontsource-variable` mit der
  Seite ausgeliefert. Google Fonts per CDN einzubinden würde die IP-Adresse jedes Besuchers an
  Google übertragen – dazu gibt es deutsche Rechtsprechung, und es stünde quer zu dem, was die
  Seite über die App behauptet.
- **Keine Cookies, keine Analyse, keine Einbettungen.** Deshalb braucht die Seite auch kein
  Einwilligungsbanner.

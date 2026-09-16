import { defineConfig } from "astro/config";
import sitemap from "@astrojs/sitemap";

export default defineConfig({
    // Die eigene Adresse steht an genau einer Stelle: Sitemap, canonical und die Vorschaubilder
    // haengen daran. **Vor dem ersten Deploy auf die echte Domain aendern.**
    site: "https://yutrack.app",
    // Deutsch an der Wurzel, Englisch unter `/en/`. Die Seiten liegen als eigene Dateien unter
    // `src/pages/en/`; Astro liefert dazu `Astro.currentLocale` und die hreflang-Eintraege der
    // Sitemap. Eine automatische Umleitung nach Browsersprache gibt es absichtlich nicht.
    i18n: {
        defaultLocale: "de",
        locales: ["de", "en"],
        routing: { prefixDefaultLocale: false },
    },
    integrations: [
        sitemap({
            i18n: { defaultLocale: "de", locales: { de: "de-DE", en: "en-US" } },
        }),
    ],
    // Cloudflare Pages liefert statische Dateien aus -- es braucht keinen Adapter, solange die
    // Seite nichts zur Laufzeit rechnet. Genau das ist hier der Fall und soll es bleiben.
    output: "static",
});

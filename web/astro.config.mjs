import { defineConfig } from "astro/config";
import sitemap from "@astrojs/sitemap";

export default defineConfig({
    // Die eigene Adresse steht an genau einer Stelle: Sitemap, canonical und die Vorschaubilder
    // haengen daran. **Vor dem ersten Deploy auf die echte Domain aendern.**
    site: "https://yutrack.app",
    integrations: [sitemap()],
    // Cloudflare Pages liefert statische Dateien aus -- es braucht keinen Adapter, solange die
    // Seite nichts zur Laufzeit rechnet. Genau das ist hier der Fall und soll es bleiben.
    output: "static",
});

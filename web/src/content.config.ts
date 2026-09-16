import { defineCollection, z } from "astro:content";
import { glob } from "astro/loaders";

// Neuigkeiten sind Markdown-Dateien im Repo, keine Datenbank. Ein Beitrag ist damit ein Commit --
// er laesst sich vorher ansehen, zurueckdrehen und braucht keinen zweiten Dienst, der laufen und
// bezahlt werden muss. Cloudflare baut die Seite bei jedem Push neu.
//
// Je Sprache ein Ordner (`de/`, `en/`); die Kennung eines Beitrags ist `de/2026-09-11-...`. Ein
// Beitrag muss nicht in beiden Sprachen vorliegen. Gibt es ihn doch, nennt `translation` den
// Dateinamen der anderen Fassung, damit der Sprachwechsel dort landet statt in der Uebersicht.
const news = defineCollection({
    loader: glob({ base: "./src/content/news", pattern: "**/*.md" }),
    schema: z.object({
        title: z.string(),
        date: z.coerce.date(),
        summary: z.string(),
        draft: z.boolean().default(false),
        translation: z.string().optional(),
    }),
});

export const collections = { news };

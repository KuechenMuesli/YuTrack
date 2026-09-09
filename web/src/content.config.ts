import { defineCollection, z } from "astro:content";
import { glob } from "astro/loaders";

// Neuigkeiten sind Markdown-Dateien im Repo, keine Datenbank. Ein Beitrag ist damit ein Commit --
// er laesst sich vorher ansehen, zurueckdrehen und braucht keinen zweiten Dienst, der laufen und
// bezahlt werden muss. Cloudflare baut die Seite bei jedem Push neu.
const news = defineCollection({
    loader: glob({ base: "./src/content/news", pattern: "**/*.md" }),
    schema: z.object({
        title: z.string(),
        date: z.coerce.date(),
        summary: z.string(),
        draft: z.boolean().default(false),
    }),
});

export const collections = { news };

import { getCollection, type CollectionEntry } from "astro:content";
import type { Lang } from "./ui";

export type Post = CollectionEntry<"news">;

export function langOf(post: Post): Lang {
    return post.id.startsWith("en/") ? "en" : "de";
}

export function slugOf(post: Post): string {
    return post.id.replace(/^(de|en)\//, "");
}

// Entwuerfe bleiben liegen, bis das Feld weg ist -- so laesst sich ein Beitrag im Repo
// vorbereiten, ohne dass er beim naechsten Push oeffentlich wird.
export async function publishedPosts(lang: Lang): Promise<Post[]> {
    const posts = await getCollection("news", (post) => !post.data.draft && langOf(post) === lang);
    return posts.sort((a, b) => b.data.date.getTime() - a.data.date.getTime());
}

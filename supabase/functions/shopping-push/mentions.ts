// Der Satz einer Markierung, in denselben zwei Sprachen wie `text.ts`. Rein und ohne Netz:
// `node mentions.test.ts` prueft ihn gegen Beispiele.

import { type Language, language } from "./text.ts";

interface Phrases {
    someone: string;
    sentence: (who: string, title: string, amount: string) => string;
}

const phrases: Record<Language, Phrases> = {
    de: {
        someone: "Jemand",
        sentence: (who, title, amount) => `${who} hat dich bei „${title}“ (${amount}) markiert.`,
    },
    en: {
        someone: "Someone",
        sentence: (who, title, amount) => `${who} mentioned you on “${title}” (${amount}).`,
    },
};

export function formatAmount(amount: number, lang: Language): string {
    return new Intl.NumberFormat(lang === "en" ? "en-US" : "de-DE", { style: "currency", currency: "EUR" })
        .format(amount);
}

export function mentionBody(
    actorName: string | null,
    title: string,
    amount: number,
    locale: string | null | undefined,
): string {
    const lang = language(locale);
    const p = phrases[lang];
    const who = actorName && actorName.trim().length > 0 ? actorName : p.someone;
    const shownTitle = title.trim().length > 0 ? title : (lang === "en" ? "a transaction" : "einer Buchung");
    return p.sentence(who, shownTitle, formatAmount(amount, lang));
}

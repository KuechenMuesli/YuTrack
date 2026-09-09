// Der Satz, der auf dem Sperrbildschirm steht. Er entsteht hier und nicht in der App, weil die App
// in genau dem Moment zu ist -- deshalb liegt hier auch die Sprache. Zwei sind es, dieselben zwei,
// die die App hat; eine weitere ist ein weiterer Eintrag in `phrases` und sonst nichts.
//
// Rein und ohne Netz: `node text.test.ts` prueft ihn gegen Beispiele.

export type Language = "de" | "en";

export const namedItemLimit = 3;

interface Phrases {
    someone: string;
    join: (first: string, second: string) => string;
    andOthers: (first: string, others: number) => string;
    andMore: (listed: string) => string;
    sentence: (who: string, what: string, list: string, several: boolean) => string;
}

const phrases: Record<Language, Phrases> = {
    de: {
        someone: "Jemand",
        join: (first, second) => `${first} und ${second}`,
        andOthers: (first, others) => `${first} und ${others} weitere`,
        andMore: (listed) => `${listed} und weitere`,
        sentence: (who, what, list, several) =>
            `${who} ${several ? "haben" : "hat"} ${what} zu ${list} hinzugefügt.`,
    },
    en: {
        someone: "Someone",
        join: (first, second) => `${first} and ${second}`,
        andOthers: (first, others) => `${first} and ${others} others`,
        andMore: (listed) => `${listed} and more`,
        sentence: (who, what, list) => `${who} added ${what} to ${list}.`,
    },
};

export function language(locale: string | null | undefined): Language {
    return (locale ?? "").toLowerCase().startsWith("en") ? "en" : "de";
}

export function who(names: string[], lang: Language): string {
    const p = phrases[lang];
    if (names.length === 0) return p.someone;
    if (names.length === 1) return names[0];
    if (names.length === 2) return p.join(names[0], names[1]);
    return p.andOthers(names[0], names.length - 1);
}

export function what(items: string[], lang: Language): string {
    const p = phrases[lang];
    if (items.length > namedItemLimit) {
        return p.andMore(items.slice(0, namedItemLimit).join(", "));
    }
    if (items.length === 1) return items[0];
    if (items.length === 2) return p.join(items[0], items[1]);
    return p.join(items.slice(0, -1).join(", "), items[items.length - 1]);
}

export function body(
    names: string[],
    items: string[],
    listName: string,
    locale: string | null | undefined,
): string | null {
    if (items.length === 0) return null;
    const lang = language(locale);
    return phrases[lang].sentence(who(names, lang), what(items, lang), listName, names.length > 1);
}

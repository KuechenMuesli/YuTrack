// Zwei Sprachen, eine Quelle fuer alles, was das Geruest der Seite sagt: Navigation, Fusszeile,
// Datumsformat und die Pfade, unter denen dieselbe Seite in der anderen Sprache liegt. Deutsch
// wohnt an der Wurzel, Englisch unter `/en/` -- so bleiben die bestehenden Adressen stehen.
export type Lang = "de" | "en";

export const langs: Lang[] = ["de", "en"];

export const locale: Record<Lang, string> = { de: "de-DE", en: "en-US" };
export const ogLocale: Record<Lang, string> = { de: "de_DE", en: "en_US" };

// Welche Seiten es gibt und wo sie in jeder Sprache liegen. Die Schluessel sind sprachneutral;
// der Sprachwechsel im Kopf der Seite springt ueber sie zur Entsprechung.
export const routes = {
    home: { de: "/", en: "/en/" },
    features: { de: "/#funktionen", en: "/en/#features" },
    news: { de: "/neuigkeiten/", en: "/en/news/" },
    imprint: { de: "/impressum/", en: "/en/legal-notice/" },
    privacy: { de: "/datenschutz/", en: "/en/privacy/" },
} as const;

export type RouteKey = keyof typeof routes;

export function newsPath(lang: Lang, slug: string): string {
    return `${routes.news[lang]}${slug}/`;
}

export function otherLang(lang: Lang): Lang {
    return lang === "de" ? "en" : "de";
}

export const ui = {
    de: {
        skip: "Zum Inhalt springen",
        mainNav: "Hauptnavigation",
        legalNav: "Rechtliches",
        features: "Funktionen",
        news: "Neuigkeiten",
        imprint: "Impressum",
        privacy: "Datenschutz",
        claim: "Einkaufsliste, Finanzen und Kalorien in einer App.",
        switchLabel: "English version",
        switchShort: "EN",
        storeSoon: "Bald im App Store",
    },
    en: {
        skip: "Skip to content",
        mainNav: "Main navigation",
        legalNav: "Legal",
        features: "Features",
        news: "News",
        imprint: "Legal notice",
        privacy: "Privacy",
        claim: "Shopping list, finances and calories in one app.",
        switchLabel: "Deutsche Version",
        switchShort: "DE",
        storeSoon: "Coming to the App Store",
    },
} satisfies Record<Lang, Record<string, string>>;

export function dateFormatter(lang: Lang): Intl.DateTimeFormat {
    return new Intl.DateTimeFormat(locale[lang], { dateStyle: "long" });
}

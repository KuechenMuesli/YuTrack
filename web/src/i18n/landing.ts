import type { Lang } from "./ui";

// Der Text der Startseite, je Sprache einmal. Das Markup dazu steht in `components/Landing.astro`
// und ist fuer beide Sprachen dasselbe -- so aendert eine Korrektur am Aufbau nicht zwei Dateien.
export interface Feature {
    id: string;
    eyebrow: string;
    title: string;
    text: string;
    bullets: string[];
    screenLabel: string;
}

export interface LandingCopy {
    title: string;
    description: string;
    hero: { title: string; lead: string; note: string; screenLabel: string };
    features: Feature[];
    values: { eyebrow: string; title: string; items: { title: string; text: string }[] };
    closing: { title: string; leadBefore: string; leadLink: string; leadAfter: string };
}

export const landing: Record<Lang, LandingCopy> = {
    de: {
        title: "YuTrack – Einkaufsliste, Finanzen und Kalorien",
        description:
            "Eine App für den Einkauf, das Haushaltsbuch und das Essenstagebuch. Listen teilen, Buchungen erfassen, Kalorien tracken – schnell, auf Deutsch, ohne Werbung.",
        hero: {
            title: "Drei Dinge, die du täglich machst. Eine App, die dich lässt.",
            lead: "Artikel auf die Einkaufsliste. Ausgabe erfassen. Essen tracken. YuTrack ist darauf gebaut, dass genau das in Sekunden geht – und nicht in fünf Schritten.",
            note: "Für iPhone und iPad. Auf Deutsch und Englisch.",
            screenLabel: "Einkaufsliste mit Kategorien und einem neu hinzugefügten Artikel",
        },
        features: [
            {
                id: "funktionen",
                eyebrow: "Einkauf",
                title: "Eine Liste, an der zwei Leute gleichzeitig schreiben",
                text: "Tippen, fertig – der Artikel steht sofort da und sortiert sich selbst in die Kategorie ein, die zu deinem Markt passt. Wer die Liste mit dir teilt, sieht ihn Sekunden später; was jemand anderes nachträgt, während du an der Kasse stehst, steht farbig hervorgehoben da.",
                bullets: [
                    "Diktieren geht auch: „zwei Kilo Hackfleisch, Gurken und Kaffee“ sind drei Artikel",
                    "Die Reihenfolge der Kategorien folgt deinem Laden, nicht dem Alphabet",
                    "Über Siri, das Widget oder den Sperrbildschirm, ohne die App zu öffnen",
                ],
                screenLabel: "Diktierte Artikel, in Menge, Einheit und Name zerlegt",
            },
            {
                id: "finanzen",
                eyebrow: "Finanzen",
                title: "Wo das Geld hingeht, ohne Tabellen",
                text: "Buchungen in zwei Tippern, Kategorien nach Häufigkeit vorsortiert. Belege fotografieren, Budgets setzen, wiederkehrende Zahlungen einmal anlegen. Und wenn dir das zu privat ist: Der Bereich lässt sich hinter Face ID legen.",
                bullets: [
                    "Fixkosten, regelmäßige und variable Ausgaben getrennt ausgewertet",
                    "Budgets nach Kategorie, Stichwort oder Tag",
                    "Import aus CSV, Export als CSV und PDF-Bericht",
                ],
                screenLabel: "Finanzübersicht mit Saldo, Budget und letzten Buchungen",
            },
            {
                id: "kalorien",
                eyebrow: "Kalorien",
                title: "Ziele, die sich an dir orientieren",
                text: "Kalorien und Makros tracken, per Barcode oder aus deinen Rezepten. Die Zielwerte rechnet YuTrack aus deinem tatsächlichen Gewichtsverlauf und dem, was du gegessen hast – nicht aus einer Formel, die dich nicht kennt.",
                bullets: [
                    "Barcode scannen, Portionen werden gelernt",
                    "Gewichtstrend statt Tageswert",
                    "Schreibt auf Wunsch nach Apple Health",
                ],
                screenLabel: "Kalorienübersicht mit Ring und Makronährstoffen",
            },
        ],
        values: {
            eyebrow: "Deine Daten",
            title: "Kein Tracking. Keine Werbung. Kein Weiterverkauf.",
            items: [
                {
                    title: "Zuerst auf dem Gerät",
                    text: "Alles, was du eingibst, wird sofort lokal gespeichert. Der Abgleich mit dem Server läuft danach – nicht davor. Ohne Netz funktioniert die App weiter.",
                },
                {
                    title: "Ein Konto, kein Profil",
                    text: "Anmelden kannst du dich mit Apple oder per E-Mail. Es gibt keine Benutzernamen, keine Freundeslisten und keine Analyse deines Verhaltens.",
                },
                {
                    title: "Löschen heißt löschen",
                    text: "Das Konto lässt sich in der App selbst löschen. Danach ist es weg, samt Bildern und Belegen – nicht in einem Papierkorb, den nur wir sehen.",
                },
            ],
        },
        closing: {
            title: "Bald im App Store",
            leadBefore: "YuTrack ist in Entwicklung. Was zuletzt dazugekommen ist, steht bei den ",
            leadLink: "Neuigkeiten",
            leadAfter: ".",
        },
    },
    en: {
        title: "YuTrack – Shopping list, finances and calories",
        description:
            "One app for the groceries, the household budget and the food diary. Share lists, log expenses, track calories – fast, private, no ads.",
        hero: {
            title: "Three things you do every day. One app that gets out of the way.",
            lead: "Add an item to the list. Log an expense. Track a meal. YuTrack is built so that each of those takes seconds – not five taps and a menu.",
            note: "For iPhone and iPad. In English and German.",
            screenLabel: "Shopping list with categories and a freshly added item",
        },
        features: [
            {
                id: "features",
                eyebrow: "Shopping",
                title: "One list two people can write on at once",
                text: "Type it and it's there – the item sorts itself into the category that matches your store. Anyone sharing the list sees it seconds later, and whatever someone else adds while you're standing at the checkout shows up highlighted.",
                bullets: [
                    "Dictation works too: “two kilos of ground beef, cucumbers and coffee” becomes three items",
                    "Categories follow the order of your store, not the alphabet",
                    "From Siri, the widget or the Lock Screen, without opening the app",
                ],
                screenLabel: "Dictated items, split into quantity, unit and name",
            },
            {
                id: "finances",
                eyebrow: "Finances",
                title: "Where the money goes, without spreadsheets",
                text: "Log a transaction in two taps, with categories sorted by how often you use them. Photograph receipts, set budgets, create recurring payments once. And if that feels too private: the whole section can sit behind Face ID.",
                bullets: [
                    "Fixed, recurring and variable spending evaluated separately",
                    "Budgets by category, keyword or tag",
                    "Import from CSV, export as CSV and PDF report",
                ],
                screenLabel: "Finance overview with balance, budget and recent transactions",
            },
            {
                id: "calories",
                eyebrow: "Calories",
                title: "Targets that adapt to you",
                text: "Track calories and macros by barcode or from your own recipes. YuTrack derives your targets from your actual weight trend and what you have eaten – not from a formula that has never met you.",
                bullets: [
                    "Scan a barcode; portion sizes are remembered",
                    "Weight trend instead of a single day's number",
                    "Writes to Apple Health if you want it to",
                ],
                screenLabel: "Calorie overview with ring and macronutrients",
            },
        ],
        values: {
            eyebrow: "Your data",
            title: "No tracking. No ads. Nothing sold on.",
            items: [
                {
                    title: "On your device first",
                    text: "Everything you enter is saved locally right away. Syncing with the server happens afterwards – never before. Without a connection the app keeps working.",
                },
                {
                    title: "An account, not a profile",
                    text: "Sign in with Apple or by e-mail. There are no usernames, no friend lists and no analysis of how you use the app.",
                },
                {
                    title: "Delete means delete",
                    text: "You can delete your account from inside the app. Then it's gone, pictures and receipts included – not parked in a trash can only we can see.",
                },
            ],
        },
        closing: {
            title: "Coming to the App Store",
            leadBefore: "YuTrack is in development. What has landed most recently is in the ",
            leadLink: "news",
            leadAfter: ".",
        },
    },
};

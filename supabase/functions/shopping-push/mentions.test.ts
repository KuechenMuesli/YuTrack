import { mentionBody } from "./mentions.ts";

function check(name: string, actual: string, expected: string) {
    if (actual !== expected) {
        console.error(`FEHLER ${name}\n  erwartet: ${expected}\n  bekommen: ${actual}`);
        process.exitCode = 1;
    } else {
        console.log(`ok ${name}`);
    }
}

check("de", mentionBody("Paul", "Pizza", 12.5, "de"), "Paul hat dich bei „Pizza“ (12,50\u00a0€) markiert.");
check("en", mentionBody("Paul", "Pizza", 12.5, "en-US"), "Paul mentioned you on “Pizza” (€12.50).");
check("ohne Namen", mentionBody(null, "Pizza", 3, "de"), "Jemand hat dich bei „Pizza“ (3,00\u00a0€) markiert.");
check("ohne Titel", mentionBody("Anna", "  ", 3, "de"), "Anna hat dich bei „einer Buchung“ (3,00\u00a0€) markiert.");

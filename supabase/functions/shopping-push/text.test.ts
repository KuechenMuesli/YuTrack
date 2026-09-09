import { body, who, what, language } from "./text.ts";

let failures = 0;
function check(label, actual, expected) {
    if (actual === expected) {
        console.log(`ok   ${label}: ${actual}`);
    } else {
        failures++;
        console.log(`FAIL ${label}\n     erwartet: ${expected}\n     bekommen: ${actual}`);
    }
}

const liste = "Wocheneinkauf";

check("1 Artikel", body(["Oliver"], ["Brot"], liste, "de"),
      "Oliver hat Brot zu Wocheneinkauf hinzugefügt.");
check("2 Artikel", body(["Oliver"], ["Brot", "Äpfel"], liste, "de"),
      "Oliver hat Brot und Äpfel zu Wocheneinkauf hinzugefügt.");
check("3 Artikel", body(["Oliver"], ["Brot", "Äpfel", "Eier"], liste, "de"),
      "Oliver hat Brot, Äpfel und Eier zu Wocheneinkauf hinzugefügt.");
check("4 Artikel", body(["Oliver"], ["Brot", "Äpfel", "Eier", "Milch"], liste, "de"),
      "Oliver hat Brot, Äpfel, Eier und weitere zu Wocheneinkauf hinzugefügt.");
check("ohne Namen", body([], ["Brot"], liste, "de"),
      "Jemand hat Brot zu Wocheneinkauf hinzugefügt.");
check("zwei Personen", body(["Oliver", "Anna"], ["Brot", "Eier"], liste, "de"),
      "Oliver und Anna haben Brot und Eier zu Wocheneinkauf hinzugefügt.");
check("drei Personen", body(["Oliver", "Anna", "Max"], ["Brot"], liste, "de"),
      "Oliver und 2 weitere haben Brot zu Wocheneinkauf hinzugefügt.");
check("keine Artikel", body(["Oliver"], [], liste, "de"), null);

check("englisch 3", body(["Oliver"], ["Bread", "Apples", "Eggs"], "Groceries", "en-US"),
      "Oliver added Bread, Apples and Eggs to Groceries.");
check("englisch >3", body(["Oliver"], ["a", "b", "c", "d"], "Groceries", "en"),
      "Oliver added a, b, c and more to Groceries.");
check("englisch zwei Personen", body(["Oliver", "Anna"], ["Bread"], "Groceries", "en"),
      "Oliver and Anna added Bread to Groceries.");
check("englisch drei Personen", body(["Oliver", "Anna", "Max"], ["Bread"], "Groceries", "en"),
      "Oliver and 2 others added Bread to Groceries.");

check("Sprache leer", language(null), "de");
check("Sprache de-DE", language("de-DE"), "de");
check("Sprache en-GB", language("en-GB"), "en");
check("Sprache unbekannt", language("fr-FR"), "de");

check("who leer", who([], "de"), "Jemand");
check("what einer", what(["Brot"], "de"), "Brot");

console.log(failures === 0 ? "\nAlle Pruefungen bestanden." : `\n${failures} Pruefung(en) fehlgeschlagen.`);
process.exitCode = failures === 0 ? 0 : 1;

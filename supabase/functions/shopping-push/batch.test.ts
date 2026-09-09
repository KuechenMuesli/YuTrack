import { dueListIDs, deliveries, chunked } from "./batch.ts";

let failures = 0;
function check(label, actual, expected) {
    const a = JSON.stringify(actual), e = JSON.stringify(expected);
    if (a === e) console.log(`ok   ${label}: ${a}`);
    else { failures++; console.log(`FAIL ${label}\n     erwartet: ${e}\n     bekommen: ${a}`); }
}

const now = Date.parse("2026-09-09T12:00:00Z");
const at = (secondsAgo) => new Date(now - secondsAgo * 1000).toISOString();

const L1 = "11111111-1111-1111-1111-111111111111";
const L2 = "22222222-2222-2222-2222-222222222222";
const paul = "aaaaaaaa-0000-0000-0000-000000000000";
const anna = "bbbbbbbb-0000-0000-0000-000000000000";
const max  = "cccccccc-0000-0000-0000-000000000000";

const row = (id, list, actor, name, secondsAgo) =>
    ({ item_id: id, list_id: list, actor_id: actor, item_name: name, created_at: at(secondsAgo) });

// Ruhezeit: eine Liste, in der vor 5 Sekunden noch etwas kam, wartet.
check("Ruhezeit haelt an",
    dueListIDs([row("i1", L1, anna, "Brot", 90), row("i2", L1, anna, "Milch", 5)], now),
    []);
check("Ruhezeit abgelaufen",
    dueListIDs([row("i1", L1, anna, "Brot", 90), row("i2", L1, anna, "Milch", 61)], now),
    [L1]);
check("nur die faellige Liste",
    dueListIDs([row("i1", L1, anna, "Brot", 90), row("i2", L2, anna, "Milch", 3)], now),
    [L1]);

const members = [
    { list_id: L1, user_id: paul, notify_new_items: true },
    { list_id: L1, user_id: anna, notify_new_items: true },
    { list_id: L1, user_id: max,  notify_new_items: false },
];

// Anna schreibt, Paul bekommt die Mitteilung -- Anna selbst nicht, Max hat es abgeschaltet.
const d1 = deliveries([row("i1", L1, anna, "Brot", 90), row("i2", L1, anna, "Äpfel", 80)], members);
check("nur an die anderen", d1.map(d => d.userID), [paul]);
check("Artikel im Stapel", d1[0].itemNames, ["Brot", "Äpfel"]);
check("Urheber im Stapel", d1[0].actorIDs, [anna]);

// Beide schreiben: jeder hoert nur vom anderen.
const d2 = deliveries([row("i1", L1, anna, "Brot", 90), row("i2", L1, paul, "Milch", 80)], members);
check("beide bekommen etwas", d2.map(d => d.userID).sort(), [paul, anna].sort());
check("Paul hoert von Anna", d2.find(d => d.userID === paul).itemNames, ["Brot"]);
check("Anna hoert von Paul", d2.find(d => d.userID === anna).itemNames, ["Milch"]);

// Nur eigene Artikel: keine Mitteilung.
check("nur eigene",
    deliveries([row("i1", L1, paul, "Brot", 90)], members).map(d => d.userID),
    [anna]);

// Reihenfolge nach Ankunft, Stapel begrenzt.
const many = ["a","b","c","d","e","f"].map((n, i) => row("i"+i, L1, anna, n, 90 - i));
const d3 = deliveries(many, members).find(d => d.userID === paul);
check("Stapel begrenzt", d3.itemNames, ["a", "b", "c", "d"]);

// Ohne bekannten Urheber bleibt der Stapel trotzdem stehen.
const d4 = deliveries([row("i1", L1, null, "Brot", 90)], members);
check("ohne Urheber", d4.map(d => [d.userID, d.actorIDs]).sort(), [[anna, []], [paul, []]].sort());

// Abgehakt wird in Haeppchen, damit die URL nicht zu lang wird -- und **vollstaendig**: eine
// Zeile, die dabei durchfaellt, meldet sich alle 30 Sekunden erneut beim Nutzer.
check("Haeppchen teilt", chunked([1, 2, 3, 4, 5], 2), [[1, 2], [3, 4], [5]]);
check("Haeppchen vollstaendig", chunked([1, 2, 3, 4, 5], 2).flat(), [1, 2, 3, 4, 5]);
check("Haeppchen exakt", chunked([1, 2, 3, 4], 2), [[1, 2], [3, 4]]);
check("Haeppchen leer", chunked([], 100), []);
check("Haeppchen eins", chunked([1], 100), [[1]]);

console.log(failures === 0 ? "\nAlle Pruefungen bestanden." : `\n${failures} Pruefung(en) fehlgeschlagen.`);
process.exitCode = failures === 0 ? 0 : 1;

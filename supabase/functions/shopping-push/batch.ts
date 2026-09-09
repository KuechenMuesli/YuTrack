// Wer bekommt worueber eine Mitteilung? Rein und ohne Netz, damit sich genau das isoliert pruefen
// laesst -- die Regeln darin sind dieselben wie in der App: eigene Artikel zaehlen nie, und
// mehrere kurz nacheinander werden zu einem Satz.

import { namedItemLimit } from "./text.ts";

export interface QueueRow {
    item_id: string;
    list_id: string;
    actor_id: string | null;
    item_name: string;
    created_at: string;
}

export interface Member {
    list_id: string;
    user_id: string;
    notify_new_items: boolean;
}

export interface Delivery {
    userID: string;
    listID: string;
    itemNames: string[];
    actorIDs: string[];
}

export const quietWindowMs = 60_000;
const keptItemNames = namedItemLimit + 1;
const keptActorNames = 4;

// Eine Liste ist erst faellig, wenn ihr juengster Artikel die Ruhezeit hinter sich hat. Solange
// noch etwas nachkommt, wartet die ganze Liste -- das ist die Ruhezeit: nicht ein Zeitgeber je
// Artikel, sondern einer je Liste, den jeder weitere Artikel nach hinten schiebt.
export function dueListIDs(rows: QueueRow[], now: number, windowMs = quietWindowMs): string[] {
    const newest = new Map<string, number>();
    for (const row of rows) {
        const at = Date.parse(row.created_at);
        newest.set(row.list_id, Math.max(newest.get(row.list_id) ?? 0, at));
    }
    return [...newest.entries()]
        .filter(([, at]) => now - at >= windowMs)
        .map(([listID]) => listID)
        .sort();
}

export function deliveries(rows: QueueRow[], members: Member[]): Delivery[] {
    const byList = new Map<string, QueueRow[]>();
    for (const row of rows) {
        const existing = byList.get(row.list_id);
        if (existing) existing.push(row);
        else byList.set(row.list_id, [row]);
    }

    const result: Delivery[] = [];
    for (const [listID, listRows] of byList) {
        const ordered = [...listRows].sort((a, b) => Date.parse(a.created_at) - Date.parse(b.created_at));

        for (const member of members) {
            if (member.list_id !== listID || !member.notify_new_items) continue;

            // Was man selbst aufgeschrieben hat, meldet niemand zurueck. Dieselbe Regel wie bei
            // den ungelesenen Artikeln in der App.
            const own = ordered.filter((row) => row.actor_id !== member.user_id);
            if (own.length === 0) continue;

            const itemNames: string[] = [];
            const actorIDs: string[] = [];
            for (const row of own) {
                if (itemNames.length < keptItemNames) itemNames.push(row.item_name);
                if (row.actor_id && !actorIDs.includes(row.actor_id) && actorIDs.length < keptActorNames) {
                    actorIDs.push(row.actor_id);
                }
            }

            result.push({ userID: member.user_id, listID, itemNames, actorIDs });
        }
    }
    return result;
}

// Tausend Kennungen in einer Abfrage ergeben eine URL, die kein Server mehr annimmt. Abgehakt
// wird trotzdem ueber die Kennungen und nicht ueber einen Zeitpunkt -- warum, steht in `index.ts`.
export function chunked<Element>(elements: Element[], size: number): Element[][] {
    if (size < 1) return elements.length > 0 ? [elements] : [];
    const chunks: Element[][] = [];
    for (let index = 0; index < elements.length; index += size) {
        chunks.push(elements.slice(index, index + size));
    }
    return chunks;
}

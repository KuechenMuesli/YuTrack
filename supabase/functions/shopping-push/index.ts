// Leert die Warteschlange und schickt, was faellig ist. Aufgerufen vom Takt (pg_cron, alle 30
// Sekunden); die Ruhezeit von 60 Sekunden steckt in `dueListIDs`, nicht im Takt.
//
// Vermerkt wird **immer**, auch wenn ein Versand fehlschlaegt. Sonst liefe ein dauerhaft kaputtes
// Geraetetoken alle 30 Sekunden erneut durch und schickte allen anderen dieselbe Mitteilung noch
// einmal. Die Liste selbst bleibt ohnehin die vollstaendige Wahrheit.

import { createClient } from "npm:@supabase/supabase-js@2";
import { chunked, deliveries, dueListIDs, type Member, type QueueRow } from "./batch.ts";
import { body } from "./text.ts";
import {
    type ApnsEnvironment,
    configFromEnv,
    createProviderToken,
    isDeadToken,
    providerTokenMaxAgeMs,
    send,
} from "./apns.ts";

function environment(device: DeviceRow): ApnsEnvironment {
    return device.environment === "production" ? "production" : "sandbox";
}

interface DeviceRow {
    token: string;
    user_id: string;
    environment: string;
    locale: string | null;
}

// Ausdruecklich der eigene Schluessel und **nicht** das eingespritzte
// `SUPABASE_SERVICE_ROLE_KEY`: dieses Projekt benutzt die neuen Schluessel (`sb_publishable_…`,
// `sb_secret_…`), und was die Plattform unter dem alten Namen hinterlegt, ist der abgeloeste
// Legacy-Schluessel -- vorhanden, solange er nicht abgeschaltet ist, und danach still wertlos.
// Ein Name, der mit `SUPABASE_` beginnt, laesst sich ausserdem gar nicht als Secret setzen.
const secretKey = Deno.env.get("YUTRACK_SUPABASE_SECRET_KEY") ?? "";
const cronSecret = Deno.env.get("PUSH_CRON_SECRET") ?? "";
const maximumRowsPerRun = 1000;
const markChunkSize = 100;

const supabase = createClient(Deno.env.get("SUPABASE_URL") ?? "", secretKey, {
    auth: { persistSession: false, autoRefreshToken: false },
});

// Nur der Takt darf hier hinein. `verify_jwt` steht auf `false` -- es liesse ohnehin jedes
// gueltige Token durch, auch das oeffentliche. Der Ausweis ist deshalb ein eigenes Geheimnis und
// nicht der Projektschluessel: was den Aufruf erlaubt und was die Datenbank oeffnet, sind zwei
// verschiedene Dinge, und ein Wechsel des Schluessel-Schemas geht den Takt nichts an.
function authorized(request: Request): boolean {
    return cronSecret.length > 0 && request.headers.get("x-yutrack-cron") === cronSecret;
}

async function providerToken(): Promise<string> {
    const { data: stored } = await supabase
        .from("apns_provider_token")
        .select("token, created_at")
        .eq("id", true)
        .maybeSingle();

    if (stored && Date.now() - Date.parse(stored.created_at) < providerTokenMaxAgeMs) {
        return stored.token as string;
    }

    const token = await createProviderToken(configFromEnv());
    await supabase
        .from("apns_provider_token")
        .upsert({ id: true, token, created_at: new Date().toISOString() });
    return token;
}

async function deliver(dueRows: QueueRow[], listIDs: string[]): Promise<number> {
    const [lists, members] = await Promise.all([
        supabase.from("shopping_lists").select("id, name").in("id", listIDs).is("deleted_at", null),
        supabase.from("shopping_list_members").select("list_id, user_id, notify_new_items").in("list_id", listIDs),
    ]);

    const listNames = new Map<string, string>(
        (lists.data ?? []).map((list) => [list.id as string, (list.name as string) ?? ""]),
    );
    const plan = deliveries(dueRows, (members.data ?? []) as Member[])
        .filter((delivery) => listNames.has(delivery.listID));
    if (plan.length === 0) return 0;

    const actorIDs = [...new Set(plan.flatMap((delivery) => delivery.actorIDs))];
    const recipients = [...new Set(plan.map((delivery) => delivery.userID))];

    const tokens = await supabase
        .from("push_tokens")
        .select("token, user_id, environment, locale")
        .in("user_id", recipients)
        .eq("shopping_items_enabled", true);

    const devicesByUser = new Map<string, DeviceRow[]>();
    for (const device of (tokens.data ?? []) as DeviceRow[]) {
        const existing = devicesByUser.get(device.user_id);
        if (existing) existing.push(device);
        else devicesByUser.set(device.user_id, [device]);
    }
    if (devicesByUser.size === 0) return 0;

    const names = new Map<string, string | null>();
    if (actorIDs.length > 0) {
        const profiles = await supabase.from("profiles").select("id, display_name").in("id", actorIDs);
        for (const profile of profiles.data ?? []) {
            names.set(profile.id as string, profile.display_name as string | null);
        }
    }

    // Erst hier, nicht davor: solange nichts zu senden ist, wird kein Provider-Token gebraucht --
    // und jedes erzeugte zaehlt gegen Apples Grenze.
    const config = configFromEnv();
    const jwt = await providerToken();

    let sent = 0;
    for (const delivery of plan) {
        const devices = devicesByUser.get(delivery.userID) ?? [];
        if (devices.length === 0) continue;

        const listName = listNames.get(delivery.listID) ?? "";
        const actorNames = delivery.actorIDs
            .map((id) => names.get(id))
            .filter((name): name is string => typeof name === "string" && name.trim().length > 0);

        for (const device of devices) {
            const text = body(actorNames, delivery.itemNames, listName, device.locale);
            if (!text) continue;

            const result = await send(
                config,
                jwt,
                device.token,
                environment(device),
                { title: listName, body: text, listID: delivery.listID },
            );

            if (result.status === 200) {
                sent += 1;
            } else if (isDeadToken(result)) {
                // Ein Token, das Apple nicht mehr kennt, kommt nie wieder zurueck.
                await supabase.from("push_tokens").delete().eq("token", device.token);
            } else {
                console.error(`[shopping-push] APNs ${result.status}: ${result.reason ?? "?"}`);
            }
        }
    }
    return sent;
}

// Abgehakt wird ueber die Kennungen der Zeilen, die eben verarbeitet wurden -- **nicht** ueber
// "alles bis zum juengsten Zeitpunkt". `created_at` hat in Postgres Mikrosekunden, `Date.parse`
// schneidet auf Millisekunden ab: der so gebildete Grenzwert liegt vor der juengsten Zeile, und
// genau die blieb offen. Sie wurde damit bei jedem Takt erneut verschickt und stand ausserdem im
// naechsten Stapel noch einmal mit drin.
//
// Gibt zurueck, wie viele Zeilen nicht vermerkt werden konnten. Die Zahl steht in der Antwort und
// damit in `net._http_response` -- eine Zeile, die offen bleibt, meldet sich sonst alle 30
// Sekunden beim Nutzer und nirgends sonst.
async function markSent(itemIDs: string[]): Promise<number> {
    const sentAt = new Date().toISOString();
    let unmarked = 0;

    for (const chunk of chunked(itemIDs, markChunkSize)) {
        const { error } = await supabase
            .from("shopping_push_queue")
            .update({ sent_at: sentAt })
            .in("item_id", chunk);
        if (error) {
            unmarked += chunk.length;
            console.error("[shopping-push] Nicht vermerkt:", error.message);
        }
    }
    return unmarked;
}

async function flush(): Promise<Record<string, number>> {
    const { data: pending, error } = await supabase
        .from("shopping_push_queue")
        .select("item_id, list_id, actor_id, item_name, created_at")
        .is("sent_at", null)
        .order("created_at", { ascending: true })
        .limit(maximumRowsPerRun);
    if (error) throw error;

    const rows = (pending ?? []) as QueueRow[];
    if (rows.length === maximumRowsPerRun) {
        console.warn("[shopping-push] Warteschlange am Limit -- es koennen Artikel unerwaehnt bleiben");
    }
    if (rows.length === 0) return { faellig: 0, gesendet: 0, nichtVermerkt: 0 };

    const due = new Set(dueListIDs(rows, Date.now()));
    const dueRows = rows.filter((row) => due.has(row.list_id));
    if (dueRows.length === 0) return { faellig: 0, gesendet: 0, nichtVermerkt: 0 };

    const listIDs = [...due];
    const sent = await deliver(dueRows, listIDs);
    const unmarked = await markSent(dueRows.map((row) => row.item_id));

    // Aufgeraeumt wird nebenbei: die erledigten Zeilen werden sonst nie wieder angesehen.
    await supabase
        .from("shopping_push_queue")
        .delete()
        .lt("sent_at", new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString());

    return { faellig: dueRows.length, gesendet: sent, nichtVermerkt: unmarked };
}

Deno.serve(async (request) => {
    if (!authorized(request)) {
        return new Response("unauthorized", { status: 401 });
    }

    try {
        return Response.json(await flush());
    } catch (error) {
        console.error("[shopping-push]", error);
        return Response.json({ fehler: String(error) }, { status: 500 });
    }
});

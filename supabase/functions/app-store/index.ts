// Der Stand des Abos, aus dem App Store in `subscriptions`. Zwei Wege hinein, ein Weg hinaus:
//
//   POST /app-store/notifications  -- App Store Server Notifications (V2). Apple ruft hier an,
//                                     wenn sich an einem Abo etwas tut: Kauf, Verlaengerung,
//                                     Ablauf, Kulanz, Rueckerstattung.
//   POST /app-store/transactions   -- die App, direkt nach einem Kauf oder beim Wiederherstellen,
//                                     mit dem signierten Kauf aus StoreKit. Damit steht der Stand
//                                     sofort, nicht erst, wenn Apples Nachricht eintrifft -- und
//                                     ein Kauf, dessen Nachricht nie ankam, findet trotzdem hin.
//
// Beide laufen durch dieselbe Pruefung (`apple.ts`) und dieselbe Ableitung (`subscription.ts`)
// und schreiben ueber `apply_app_store_subscription` -- mit dem Secret-Key, denn Nutzer haben
// auf `subscriptions` bewusst kein Schreibrecht.
//
// `verify_jwt` steht auf `false`: Apple schickt kein Token, und die App weist sich mit ihrem
// Zugriffstoken aus, das hier selbst geprueft wird.

import { createClient } from "npm:@supabase/supabase-js@2";
import { AppleVerificationError, type NotificationPayload, verifySignedPayload } from "./apple.ts";
import {
    notificationOwner,
    type RenewalInfo,
    subscriptionRow,
    type SubscriptionState,
    subscriptionState,
    type TransactionInfo,
    UnsupportedPurchaseError,
} from "./subscription.ts";

// Derselbe Schluessel wie in `shopping-push`, aus demselben Grund: das eingespritzte
// `SUPABASE_SERVICE_ROLE_KEY` ist der abgeloeste Legacy-Schluessel.
const secretKey = Deno.env.get("YUTRACK_SUPABASE_SECRET_KEY") ?? "";
const expectedBundleID = Deno.env.get("APP_STORE_BUNDLE_ID") ?? Deno.env.get("APNS_BUNDLE_ID") ?? "";
const allowedEnvironments = new Set(["Production", "Sandbox"]);

const supabase = createClient(Deno.env.get("SUPABASE_URL") ?? "", secretKey, {
    auth: { persistSession: false, autoRefreshToken: false },
});

class RequestError extends Error {
    constructor(readonly status: number, message: string) {
        super(message);
    }
}

function checkOrigin(bundleID: string | undefined, environment: string | undefined): void {
    if (!expectedBundleID) {
        throw new RequestError(500, "APP_STORE_BUNDLE_ID ist nicht gesetzt.");
    }
    if (bundleID !== expectedBundleID) {
        throw new RequestError(400, `Der Kauf gehoert zu einer anderen App: ${bundleID ?? "?"}.`);
    }
    if (!environment || !allowedEnvironments.has(environment)) {
        throw new RequestError(400, `Unbekannte Umgebung: ${environment ?? "?"}.`);
    }
}

async function knownOwner(originalTransactionID: string): Promise<string | null> {
    const { data, error } = await supabase
        .from("subscriptions")
        .select("user_id, signed_at")
        .eq("original_transaction_id", originalTransactionID)
        .order("signed_at", { ascending: false, nullsFirst: false })
        .limit(1)
        .maybeSingle();
    if (error) throw new RequestError(500, `subscriptions nicht lesbar: ${error.message}`);
    return (data?.user_id as string | undefined) ?? null;
}

interface Applied {
    applied: boolean;
    state: SubscriptionState;
}

async function apply(userID: string, transaction: TransactionInfo, renewal: RenewalInfo | null): Promise<Applied> {
    const state = subscriptionState(transaction, renewal, Date.now());
    const { data, error } = await supabase.rpc(
        "apply_app_store_subscription",
        subscriptionRow(userID, transaction, state),
    );
    if (error) throw new RequestError(500, `subscriptions nicht geschrieben: ${error.message}`);
    return { applied: data === true, state };
}

// Apple wiederholt eine Nachricht, solange keine 2xx-Antwort kommt -- bis zu einem Tag lang.
// Deshalb antwortet alles, was **an dieser Nachricht** nicht stimmt (kein Nutzer, unbekannter
// Typ), trotzdem mit 200: eine Wiederholung aenderte daran nichts. Nur wenn der Server selbst
// gerade nicht kann (Datenbank, fehlendes Secret), lohnt sich Apples Wiederholung.
async function handleNotification(request: Request): Promise<Response> {
    const body = await request.json().catch(() => null) as { signedPayload?: string } | null;
    if (!body?.signedPayload) {
        throw new RequestError(400, "signedPayload fehlt.");
    }

    const notification = await verifySignedPayload<NotificationPayload>(body.signedPayload);

    // Apples Probe-Nachricht ("Test") und die Zusammenfassungen von Massenverlaengerungen tragen
    // keinen Kauf. Sie werden vermerkt und sonst nichts.
    if (!notification.data?.signedTransactionInfo) {
        await record(notification, null, null, false);
        return Response.json({ vermerkt: true, angewandt: false });
    }

    checkOrigin(notification.data.bundleId, notification.data.environment);

    const transaction = await verifySignedPayload<TransactionInfo>(notification.data.signedTransactionInfo);
    const renewal = notification.data.signedRenewalInfo
        ? await verifySignedPayload<RenewalInfo>(notification.data.signedRenewalInfo)
        : null;

    const owner = notificationOwner(await knownOwner(transaction.originalTransactionId), transaction);
    if (!owner) {
        console.warn(`[app-store] Kein Nutzer zu Kauf ${transaction.originalTransactionId} (${notification.notificationType}).`);
        await record(notification, transaction, null, false);
        return Response.json({ vermerkt: true, angewandt: false, grund: "kein Nutzer" });
    }

    let applied = false;
    try {
        applied = (await apply(owner, transaction, renewal)).applied;
    } catch (error) {
        if (!(error instanceof UnsupportedPurchaseError)) throw error;
        console.warn(`[app-store] ${error.message} (${transaction.originalTransactionId})`);
    }
    await record(notification, transaction, owner, applied);
    return Response.json({ vermerkt: true, angewandt: applied });
}

async function record(
    notification: NotificationPayload,
    transaction: TransactionInfo | null,
    userID: string | null,
    applied: boolean,
): Promise<void> {
    const { error } = await supabase.from("app_store_notifications").upsert({
        notification_uuid: notification.notificationUUID,
        notification_type: notification.notificationType,
        subtype: notification.subtype ?? null,
        environment: notification.data?.environment ?? null,
        original_transaction_id: transaction?.originalTransactionId ?? null,
        user_id: userID,
        applied,
    });
    if (error) console.error("[app-store] Nachricht nicht vermerkt:", error.message);
}

async function callerID(request: Request): Promise<string> {
    const token = request.headers.get("authorization")?.replace(/^Bearer\s+/i, "").trim();
    if (!token) throw new RequestError(401, "Nicht angemeldet.");

    const { data, error } = await supabase.auth.getUser(token);
    if (error || !data.user) throw new RequestError(401, "Die Anmeldung ist abgelaufen.");
    return data.user.id;
}

// Der Kauf gehoert dem, der ihn einreicht. Wer den signierten Kauf in der Hand hat, hat ihn von
// StoreKit auf seinem Geraet bekommen -- also unter seiner Apple-ID. Trug der Kauf bisher ein
// anderes Konto (geloescht und neu angelegt, zweites Konto), wandert er mit; die alte Zeile
// entfernt `apply_app_store_subscription`. Ein Kauf, ein Konto.
async function handleTransaction(request: Request): Promise<Response> {
    const userID = await callerID(request);

    const body = await request.json().catch(() => null) as { signedTransaction?: string; signedRenewalInfo?: string } | null;
    if (!body?.signedTransaction) {
        throw new RequestError(400, "signedTransaction fehlt.");
    }

    const transaction = await verifySignedPayload<TransactionInfo>(body.signedTransaction);
    checkOrigin(transaction.bundleId, transaction.environment);

    const renewal = body.signedRenewalInfo
        ? await verifySignedPayload<RenewalInfo>(body.signedRenewalInfo)
        : null;

    const { applied, state } = await apply(userID, transaction, renewal);
    return Response.json({
        angewandt: applied,
        status: state.status,
        product_id: transaction.productId,
        expires_at: state.expiresAt,
    });
}

function route(request: Request): ((request: Request) => Promise<Response>) | null {
    if (request.method !== "POST") return null;
    const path = new URL(request.url).pathname.replace(/\/+$/, "");
    if (path.endsWith("/notifications")) return handleNotification;
    if (path.endsWith("/transactions")) return handleTransaction;
    return null;
}

Deno.serve(async (request) => {
    const handler = route(request);
    if (!handler) {
        return new Response("not found", { status: 404 });
    }

    try {
        return await handler(request);
    } catch (error) {
        if (error instanceof AppleVerificationError || error instanceof UnsupportedPurchaseError) {
            console.warn("[app-store] Abgewiesen:", error.message);
            return Response.json({ fehler: error.message }, { status: 400 });
        }
        if (error instanceof RequestError) {
            if (error.status >= 500) console.error("[app-store]", error.message);
            return Response.json({ fehler: error.message }, { status: error.status });
        }
        console.error("[app-store]", error);
        return Response.json({ fehler: String(error) }, { status: 500 });
    }
});

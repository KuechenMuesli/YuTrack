// Was aus einem Kauf fuer `subscriptions` folgt. Rein und ohne Netz: `node subscription.test.ts`
// prueft es gegen Beispiele.
//
// Der Stand wird aus den **Daten** des Kaufs abgeleitet, nicht aus dem Typ der Notification.
// Zwei Dutzend Typen und Untertypen auf vier Zustaende abzubilden liefe frueher oder spaeter
// auseinander; Ablauf, Kulanzfrist und Widerruf stehen dagegen als Zeitpunkte im Kauf selbst,
// und `is_pro_user` prueft `expires_at` ohnehin gegen die Uhr.

export type SubscriptionStatus = "none" | "active" | "grace" | "expired";

// Die Felder aus Apples `JWSTransactionDecodedPayload`, soweit hier gebraucht. Zeiten in
// Millisekunden seit 1970, wie Apple sie liefert.
export interface TransactionInfo {
    transactionId: string;
    originalTransactionId: string;
    productId: string;
    bundleId: string;
    type: string;
    environment: string;
    signedDate: number;
    purchaseDate?: number;
    expiresDate?: number;
    revocationDate?: number;
    appAccountToken?: string;
}

// Aus `JWSRenewalInfoDecodedPayload`. Die Kulanzfrist steht nur hier, nicht am Kauf.
export interface RenewalInfo {
    originalTransactionId?: string;
    gracePeriodExpiresDate?: number;
    signedDate?: number;
}

export interface SubscriptionState {
    status: SubscriptionStatus;
    expiresAt: string | null;
}

export class UnsupportedPurchaseError extends Error {}

const autoRenewable = "Auto-Renewable Subscription";
const nonConsumable = "Non-Consumable";

function iso(milliseconds: number): string {
    return new Date(milliseconds).toISOString();
}

// Widerruf schlaegt alles; danach zaehlt der Ablauf, dann die Kulanzfrist. Ein Kauf ohne Ablauf
// (einmaliger Kauf) gilt unbegrenzt. Andere Kaufarten kennt die App nicht -- eher ablehnen, als
// aus einem Verbrauchsartikel ein Abo zu machen.
export function subscriptionState(
    transaction: TransactionInfo,
    renewal: RenewalInfo | null,
    now: number,
): SubscriptionState {
    if (transaction.revocationDate !== undefined) {
        return { status: "expired", expiresAt: iso(transaction.revocationDate) };
    }

    if (transaction.type === nonConsumable) {
        return { status: "active", expiresAt: null };
    }

    if (transaction.type !== autoRenewable || transaction.expiresDate === undefined) {
        throw new UnsupportedPurchaseError(`Unerwartete Kaufart: ${transaction.type}`);
    }

    if (transaction.expiresDate > now) {
        return { status: "active", expiresAt: iso(transaction.expiresDate) };
    }

    const grace = renewal?.gracePeriodExpiresDate;
    if (grace !== undefined && grace > now) {
        return { status: "grace", expiresAt: iso(grace) };
    }

    return { status: "expired", expiresAt: iso(transaction.expiresDate) };
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Wem eine Notification gehoert. Zuerst die Zeile, die diese Kaufkennung schon traegt: sie ist
// die Zuordnung, die zuletzt ein Geraet mit dieser Kennung bewiesen hat. Erst danach das
// `appAccountToken` aus dem Kauf -- die Nutzerkennung, die die App beim Kauf mitgegeben hat.
// Waere es umgekehrt, zoege jede Verlaengerung einen wiederhergestellten Kauf zurueck zu dem
// Konto, unter dem er einmal getaetigt wurde.
export function notificationOwner(
    knownOwner: string | null,
    transaction: TransactionInfo,
): string | null {
    if (knownOwner) return knownOwner;
    const token = transaction.appAccountToken?.toLowerCase();
    return token && uuidPattern.test(token) ? token : null;
}

export interface SubscriptionRow {
    target: string;
    new_status: SubscriptionStatus;
    new_product_id: string;
    new_expires_at: string | null;
    new_original_transaction_id: string;
    new_environment: string;
    new_signed_at: string;
}

export function subscriptionRow(
    userID: string,
    transaction: TransactionInfo,
    state: SubscriptionState,
): SubscriptionRow {
    return {
        target: userID,
        new_status: state.status,
        new_product_id: transaction.productId,
        new_expires_at: state.expiresAt,
        new_original_transaction_id: transaction.originalTransactionId,
        new_environment: transaction.environment,
        new_signed_at: iso(transaction.signedDate),
    };
}

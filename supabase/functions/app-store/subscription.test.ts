import { notificationOwner, subscriptionRow, subscriptionState } from "./subscription.ts";

let failures = 0;
function check(label, actual, expected) {
    const a = JSON.stringify(actual), e = JSON.stringify(expected);
    if (a === e) console.log(`ok   ${label}: ${a}`);
    else { failures++; console.log(`FAIL ${label}\n     erwartet: ${e}\n     bekommen: ${a}`); }
}
function throws(label, run) {
    try { run(); failures++; console.log(`FAIL ${label}: keine Ausnahme`); }
    catch (error) { console.log(`ok   ${label}: ${error.message}`); }
}

const now = Date.parse("2026-09-15T12:00:00Z");
const day = 24 * 60 * 60 * 1000;
const paul = "aaaaaaaa-0000-0000-0000-000000000000";
const anna = "bbbbbbbb-0000-0000-0000-000000000000";

const subscription = (overrides = {}) => ({
    transactionId: "2000000900000001",
    originalTransactionId: "2000000900000000",
    productId: "Paul-Simon.YuTrack.pro.monthly",
    bundleId: "Paul-Simon.YuTrack",
    type: "Auto-Renewable Subscription",
    environment: "Sandbox",
    signedDate: now - 60 * 1000,
    purchaseDate: now - 10 * day,
    expiresDate: now + 20 * day,
    appAccountToken: paul,
    ...overrides,
});

check("laufendes Abo ist aktiv",
    subscriptionState(subscription(), null, now),
    { status: "active", expiresAt: new Date(now + 20 * day).toISOString() });

check("abgelaufen ohne Kulanz",
    subscriptionState(subscription({ expiresDate: now - day }), null, now),
    { status: "expired", expiresAt: new Date(now - day).toISOString() });

check("abgelaufen, aber in der Kulanzfrist",
    subscriptionState(subscription({ expiresDate: now - day }), { gracePeriodExpiresDate: now + 15 * day }, now),
    { status: "grace", expiresAt: new Date(now + 15 * day).toISOString() });

check("Kulanzfrist selbst abgelaufen",
    subscriptionState(subscription({ expiresDate: now - 20 * day }), { gracePeriodExpiresDate: now - 4 * day }, now),
    { status: "expired", expiresAt: new Date(now - 20 * day).toISOString() });

check("Kulanzfrist zaehlt nicht, solange das Abo noch laeuft",
    subscriptionState(subscription(), { gracePeriodExpiresDate: now + 40 * day }, now),
    { status: "active", expiresAt: new Date(now + 20 * day).toISOString() });

check("Rueckerstattung schlaegt alles",
    subscriptionState(subscription({ revocationDate: now - 60 * 1000 }), { gracePeriodExpiresDate: now + 40 * day }, now),
    { status: "expired", expiresAt: new Date(now - 60 * 1000).toISOString() });

check("Einmalkauf gilt unbegrenzt",
    subscriptionState(subscription({ type: "Non-Consumable", expiresDate: undefined }), null, now),
    { status: "active", expiresAt: null });

throws("Verbrauchsartikel wird abgelehnt",
    () => subscriptionState(subscription({ type: "Consumable", expiresDate: undefined }), null, now));

throws("Abo ohne Ablaufdatum wird abgelehnt",
    () => subscriptionState(subscription({ expiresDate: undefined }), null, now));

check("bekannte Zeile gewinnt ueber das Token",
    notificationOwner(anna, subscription()), anna);
check("ohne bekannte Zeile zaehlt das Token",
    notificationOwner(null, subscription()), paul);
check("Token wird kleingeschrieben",
    notificationOwner(null, subscription({ appAccountToken: paul.toUpperCase() })), paul);
check("kein Token, keine Zeile: niemand",
    notificationOwner(null, subscription({ appAccountToken: undefined })), null);
check("ein Token, das keine UUID ist, zaehlt nicht",
    notificationOwner(null, subscription({ appAccountToken: "irgendwas" })), null);

check("Zeile fuer den Server",
    subscriptionRow(paul, subscription(), subscriptionState(subscription(), null, now)),
    {
        target: paul,
        new_status: "active",
        new_product_id: "Paul-Simon.YuTrack.pro.monthly",
        new_expires_at: new Date(now + 20 * day).toISOString(),
        new_original_transaction_id: "2000000900000000",
        new_environment: "Sandbox",
        new_signed_at: new Date(now - 60 * 1000).toISOString(),
    });

if (failures > 0) { console.log(`\n${failures} Pruefung(en) fehlgeschlagen`); process.exit(1); }
console.log("\nalles ok");

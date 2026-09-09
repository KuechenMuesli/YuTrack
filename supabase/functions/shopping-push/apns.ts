// Der Weg zu Apple. Zwei Dinge daran sind keine Formalie:
//
//   * Ein Geraetetoken gilt nur in **einer** Umgebung. Ein Build aus Xcode spricht die Sandbox,
//     TestFlight und App Store die Produktion. Am falschen Host antwortet APNs mit
//     "BadDeviceToken" und sonst nichts -- deshalb reist die Umgebung am Token mit.
//   * Das Provider-Token darf hoechstens alle 20 Minuten erneuert werden, sonst weist Apple es
//     mit "TooManyProviderTokenUpdates" ab. Die Funktion laeuft in kurzlebigen Isolaten, ein
//     Zwischenspeicher im Prozess reicht dafuer nicht -- es liegt in der Datenbank.

import { importPKCS8, SignJWT } from "npm:jose@5";

export type ApnsEnvironment = "sandbox" | "production";

export interface ApnsConfig {
    keyID: string;
    teamID: string;
    bundleID: string;
    privateKeyPEM: string;
}

export interface ApnsResult {
    status: number;
    reason?: string;
}

export const providerTokenMaxAgeMs = 45 * 60 * 1000;

export function configFromEnv(): ApnsConfig {
    const keyID = Deno.env.get("APNS_KEY_ID") ?? "";
    const teamID = Deno.env.get("APNS_TEAM_ID") ?? "";
    const bundleID = Deno.env.get("APNS_BUNDLE_ID") ?? "";
    const encoded = Deno.env.get("APNS_PRIVATE_KEY_BASE64") ?? "";

    if (!keyID || !teamID || !bundleID || !encoded) {
        throw new Error("APNS_KEY_ID, APNS_TEAM_ID, APNS_BUNDLE_ID und APNS_PRIVATE_KEY_BASE64 muessen gesetzt sein");
    }

    return { keyID, teamID, bundleID, privateKeyPEM: new TextDecoder().decode(decodeBase64(encoded)) };
}

function decodeBase64(value: string): Uint8Array {
    const binary = atob(value.replace(/\s/g, ""));
    return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

export async function createProviderToken(config: ApnsConfig): Promise<string> {
    const key = await importPKCS8(config.privateKeyPEM, "ES256");
    return await new SignJWT({})
        .setProtectedHeader({ alg: "ES256", kid: config.keyID })
        .setIssuer(config.teamID)
        .setIssuedAt()
        .sign(key);
}

function host(environment: ApnsEnvironment): string {
    return environment === "production"
        ? "https://api.push.apple.com"
        : "https://api.sandbox.push.apple.com";
}

export interface PushMessage {
    title: string;
    body: string;
    listID: string;
}

export async function send(
    config: ApnsConfig,
    providerToken: string,
    deviceToken: string,
    environment: ApnsEnvironment,
    message: PushMessage,
): Promise<ApnsResult> {
    const payload = {
        aps: {
            alert: { title: message.title, body: message.body },
            sound: "default",
        },
        // Dieselben beiden Schluessel wie bei den lokalen Mitteilungen: der eine sagt, fuer welche
        // Liste sie gilt (still, wenn man gerade darauf schaut), der andere, wohin ein Tippen
        // fuehrt -- derselbe Deep Link wie in den Widgets.
        shoppingListID: message.listID,
        deepLink: `yutrack://shopping?list=${message.listID}`,
    };

    const response = await fetch(`${host(environment)}/3/device/${deviceToken}`, {
        method: "POST",
        headers: {
            authorization: `bearer ${providerToken}`,
            "apns-topic": config.bundleID,
            "apns-push-type": "alert",
            "apns-priority": "10",
        },
        body: JSON.stringify(payload),
    });

    if (response.status === 200) {
        await response.body?.cancel();
        return { status: 200 };
    }

    const text = await response.text();
    let reason: string | undefined;
    try {
        reason = JSON.parse(text)?.reason;
    } catch {
        reason = text.slice(0, 200);
    }
    return { status: response.status, reason };
}

// Ein Token, das Apple nicht mehr kennt, kommt nie wieder zurueck -- es aufzuheben hiesse, bei
// jedem Durchgang erneut dagegen zu laufen.
export function isDeadToken(result: ApnsResult): boolean {
    return result.status === 410 ||
        result.reason === "BadDeviceToken" ||
        result.reason === "Unregistered" ||
        result.reason === "DeviceTokenNotForTopic";
}

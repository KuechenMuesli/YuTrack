// Prueft, dass ein JWS wirklich von Apple stammt. Alles, was der App Store schickt -- die
// Notification selbst, der Kauf darin, die Verlaengerungsdaten, und was die App nach einem Kauf
// einreicht --, ist so ein JWS: Kopf, Inhalt, Signatur, dazu im Kopf die Zertifikatskette
// (`x5c`), die bis zu Apples Wurzel reicht.
//
// Geprueft wird in dieser Reihenfolge, und keine davon ist entbehrlich:
//   1. Die Kette endet in einem Zertifikat, das **byteweise** der hier hinterlegten Apple Root
//      CA G3 entspricht. Ohne den Vergleich koennte jeder eine eigene Kette bauen.
//   2. Jedes Glied ist vom naechsten unterschrieben und zum Zeitpunkt der Signatur gueltig
//      (`signedDate`, nicht jetzt: eine alte Notification traegt Zertifikate, die inzwischen
//      abgelaufen sein duerfen).
//   3. Blatt und Zwischenzertifikat tragen die OIDs, die Apple fuer genau diesen Zweck vergibt
//      -- ein anderes, von Apple ausgestelltes Zertifikat (etwa fuer Push) darf hier nicht
//      unterschreiben.
//   4. Die Signatur selbst passt zum Blatt.
// Erst danach gilt der Inhalt als Apples Wort, und erst danach werden `bundleId` und Umgebung
// dagegen gehalten.
//
// Bewusst ohne Apples Bibliothek: sie zieht `jsonwebtoken`, `node-fetch` und OCSP-Abfragen
// hinterher, und dieser Weg hier ist ueberschaubar genug, um ihn zu lesen. `apple.test.ts`
// prueft ihn gegen eine selbst gebaute Kette -- `npx deno test --allow-all apple.test.ts`.

import * as x509 from "npm:@peculiar/x509@1.12.3";

// https://www.apple.com/certificateauthority/AppleRootCA-G3.cer, gueltig bis 2039.
// SHA-256: 63343ABFB89A6A03EBB57E9B3F5FA7BE7C4F5C756F3017B3A8C488C3653E9179
const appleRootCAG3 =
    "MIICQzCCAcmgAwIBAgIILcX8iNLFS5UwCgYIKoZIzj0EAwMwZzEbMBkGA1UEAwwSQXBwbGUgUm9v" +
    "dCBDQSAtIEczMSYwJAYDVQQLDB1BcHBsZSBDZXJ0aWZpY2F0aW9uIEF1dGhvcml0eTETMBEGA1UE" +
    "CgwKQXBwbGUgSW5jLjELMAkGA1UEBhMCVVMwHhcNMTQwNDMwMTgxOTA2WhcNMzkwNDMwMTgxOTA2" +
    "WjBnMRswGQYDVQQDDBJBcHBsZSBSb290IENBIC0gRzMxJjAkBgNVBAsMHUFwcGxlIENlcnRpZmlj" +
    "YXRpb24gQXV0aG9yaXR5MRMwEQYDVQQKDApBcHBsZSBJbmMuMQswCQYDVQQGEwJVUzB2MBAGByqG" +
    "SM49AgEGBSuBBAAiA2IABJjpLz1AcqTtkyJygRMc3RCV8cWjTnHcFBbZDuWmBSp3ZHtfTjjTuxxE" +
    "tX/1H7YyYl3J6YRbTzBPEVoA/VhYDKX1DyxNB0cTddqXl5dvMVztK517IDvYuVTZXpmkOlEKMaNC" +
    "MEAwHQYDVR0OBBYEFLuw3qFYM4iapIqZ3r6966/ayySrMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0P" +
    "AQH/BAQDAgEGMAoGCCqGSM49BAMDA2gAMGUCMQCD6cHEFl4aXTQY2e3v9GwOAEZLuN+yRhHFD/3m" +
    "eoyhpmvOwgPUnPWTxnS4at+qIxUCMG1mihDK1A3UT82NQz60imOlM27jbdoXt2QfyFMm+YhidDkL" +
    "F1vLUagM6BgD56KyKA==";

export const appleRootCertificates: string[] = [appleRootCAG3];

// Apple-eigene Erweiterungen: das Blatt darf Kaeufe unterschreiben, der Aussteller ist die
// Worldwide Developer Relations CA. Beide prueft auch Apples eigene Bibliothek.
const receiptSigningOID = "1.2.840.113635.100.6.11.1";
const wwdrIntermediateOID = "1.2.840.113635.100.6.2.1";

export interface VerifyOptions {
    // Base64 (DER) der Wurzeln, die gelten. Im Betrieb Apples; im Test eine eigene.
    rootCertificates?: string[];
    // Rueckfall, wenn der Inhalt kein `signedDate` traegt.
    now?: Date;
}

export class AppleVerificationError extends Error {}

function base64URLDecode(text: string): Uint8Array<ArrayBuffer> {
    const padded = text.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - (text.length % 4)) % 4);
    const binary = atob(padded);
    const bytes = new Uint8Array(new ArrayBuffer(binary.length));
    for (let index = 0; index < binary.length; index += 1) {
        bytes[index] = binary.charCodeAt(index);
    }
    return bytes;
}

function decodeJSON<T>(segment: string, what: string): T {
    try {
        return JSON.parse(new TextDecoder().decode(base64URLDecode(segment))) as T;
    } catch {
        throw new AppleVerificationError(`${what} ist kein JSON.`);
    }
}

function sameBytes(a: ArrayBuffer, b: ArrayBuffer): boolean {
    if (a.byteLength !== b.byteLength) return false;
    const left = new Uint8Array(a);
    const right = new Uint8Array(b);
    for (let index = 0; index < left.length; index += 1) {
        if (left[index] !== right[index]) return false;
    }
    return true;
}

interface Header {
    alg?: string;
    x5c?: string[];
}

async function verifyChain(chain: x509.X509Certificate[], roots: x509.X509Certificate[], date: Date): Promise<void> {
    if (chain.length < 3) {
        throw new AppleVerificationError("Die Zertifikatskette ist zu kurz.");
    }

    const presentedRoot = chain[chain.length - 1];
    if (!roots.some((root) => sameBytes(root.rawData, presentedRoot.rawData))) {
        throw new AppleVerificationError("Die Kette endet nicht bei Apples Wurzel.");
    }

    for (let index = 0; index < chain.length; index += 1) {
        const certificate = chain[index];
        const issuer = chain[index + 1] ?? certificate;
        const valid = await certificate.verify({ publicKey: issuer, date });
        if (!valid) {
            throw new AppleVerificationError(`Zertifikat ${index} der Kette ist ungueltig.`);
        }
    }

    if (!chain[0].getExtension(receiptSigningOID)) {
        throw new AppleVerificationError("Das Blattzertifikat darf keine Kaeufe unterschreiben.");
    }
    if (!chain[1].getExtension(wwdrIntermediateOID)) {
        throw new AppleVerificationError("Das Zwischenzertifikat ist nicht Apples WWDR-CA.");
    }
}

// Liest einen JWS und gibt den Inhalt zurueck -- **nur**, wenn alles oben stimmt. Der Typ des
// Inhalts ist Sache des Aufrufers; hier steht allein, dass Apple ihn unterschrieben hat.
export async function verifySignedPayload<T extends { signedDate?: number }>(
    jws: string,
    options: VerifyOptions = {},
): Promise<T> {
    const segments = jws.split(".");
    if (segments.length !== 3) {
        throw new AppleVerificationError("Kein JWS: drei Teile erwartet.");
    }
    const [headerSegment, payloadSegment, signatureSegment] = segments;

    const header = decodeJSON<Header>(headerSegment, "Der Kopf");
    if (header.alg !== "ES256") {
        throw new AppleVerificationError(`Unerwarteter Algorithmus: ${header.alg ?? "?"}.`);
    }
    if (!Array.isArray(header.x5c) || header.x5c.length === 0) {
        throw new AppleVerificationError("Der Kopf traegt keine Zertifikatskette.");
    }

    const payload = decodeJSON<T>(payloadSegment, "Der Inhalt");
    const date = typeof payload.signedDate === "number" ? new Date(payload.signedDate) : (options.now ?? new Date());

    let chain: x509.X509Certificate[];
    let roots: x509.X509Certificate[];
    try {
        chain = header.x5c.map((certificate) => new x509.X509Certificate(certificate));
        roots = (options.rootCertificates ?? appleRootCertificates).map((root) => new x509.X509Certificate(root));
    } catch {
        throw new AppleVerificationError("Ein Zertifikat der Kette laesst sich nicht lesen.");
    }

    await verifyChain(chain, roots, date);

    const key = await chain[0].publicKey.export();
    const signature = base64URLDecode(signatureSegment);
    const signed = new TextEncoder().encode(`${headerSegment}.${payloadSegment}`);
    const valid = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, signature, signed);
    if (!valid) {
        throw new AppleVerificationError("Die Signatur passt nicht zum Zertifikat.");
    }

    return payload;
}

// Die Huelle einer Server Notification (V2), soweit hier gebraucht.
export interface NotificationPayload {
    notificationType: string;
    subtype?: string;
    notificationUUID: string;
    signedDate?: number;
    data?: {
        bundleId?: string;
        environment?: string;
        signedTransactionInfo?: string;
        signedRenewalInfo?: string;
        status?: number;
    };
    summary?: unknown;
    externalPurchaseToken?: unknown;
}

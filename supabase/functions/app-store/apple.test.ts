// Prueft `verifySignedPayload` gegen eine selbst gebaute Kette: Wurzel -> Zwischenzertifikat
// (mit Apples WWDR-OID) -> Blatt (mit Apples Kauf-OID). Die Wurzel wird dem Pruefer als die
// geltende untergeschoben; alles andere laeuft wie im Betrieb.
//
//   npx deno test --allow-all apple.test.ts

import * as x509 from "npm:@peculiar/x509@1.12.3";
import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { AppleVerificationError, appleRootCertificates, verifySignedPayload } from "./apple.ts";

const algorithm = { name: "ECDSA", namedCurve: "P-256", hash: "SHA-256" };
const receiptSigningOID = "1.2.840.113635.100.6.11.1";
const wwdrIntermediateOID = "1.2.840.113635.100.6.2.1";
const derNull = new Uint8Array([0x05, 0x00]);

const notBefore = new Date("2026-01-01T00:00:00Z");
const notAfter = new Date("2027-01-01T00:00:00Z");
const signedDate = Date.parse("2026-09-15T12:00:00Z");

interface Chain {
    leafKeys: CryptoKeyPair;
    x5c: string[];
    root: string;
}

function base64(buffer: ArrayBuffer): string {
    return btoa(String.fromCharCode(...new Uint8Array(buffer)));
}

function base64URL(bytes: Uint8Array): string {
    return base64(bytes.buffer as ArrayBuffer).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function buildChain(options: { leafOID?: string; intermediateOID?: string } = {}): Promise<Chain> {
    const rootKeys = await crypto.subtle.generateKey(algorithm, true, ["sign", "verify"]);
    const intermediateKeys = await crypto.subtle.generateKey(algorithm, true, ["sign", "verify"]);
    const leafKeys = await crypto.subtle.generateKey(algorithm, true, ["sign", "verify"]);

    const root = await x509.X509CertificateGenerator.createSelfSigned({
        serialNumber: "01",
        name: "CN=Test Root CA",
        notBefore,
        notAfter,
        signingAlgorithm: algorithm,
        keys: rootKeys,
        extensions: [new x509.BasicConstraintsExtension(true, 2, true)],
    });

    const intermediate = await x509.X509CertificateGenerator.create({
        serialNumber: "02",
        subject: "CN=Test WWDR",
        issuer: root.subject,
        notBefore,
        notAfter,
        signingAlgorithm: algorithm,
        publicKey: intermediateKeys.publicKey,
        signingKey: rootKeys.privateKey,
        extensions: [
            new x509.BasicConstraintsExtension(true, 0, true),
            new x509.Extension(options.intermediateOID ?? wwdrIntermediateOID, false, derNull),
        ],
    });

    const leaf = await x509.X509CertificateGenerator.create({
        serialNumber: "03",
        subject: "CN=Test Receipt Signer",
        issuer: intermediate.subject,
        notBefore,
        notAfter,
        signingAlgorithm: algorithm,
        publicKey: leafKeys.publicKey,
        signingKey: intermediateKeys.privateKey,
        extensions: [new x509.Extension(options.leafOID ?? receiptSigningOID, false, derNull)],
    });

    return {
        leafKeys,
        x5c: [base64(leaf.rawData), base64(intermediate.rawData), base64(root.rawData)],
        root: base64(root.rawData),
    };
}

async function sign(chain: Chain, payload: Record<string, unknown>, signingKey = chain.leafKeys.privateKey): Promise<string> {
    const encoder = new TextEncoder();
    const header = base64URL(encoder.encode(JSON.stringify({ alg: "ES256", x5c: chain.x5c })));
    const body = base64URL(encoder.encode(JSON.stringify(payload)));
    const signature = await crypto.subtle.sign(algorithm, signingKey, encoder.encode(`${header}.${body}`));
    return `${header}.${body}.${base64URL(new Uint8Array(signature))}`;
}

const transaction = {
    transactionId: "2000000900000001",
    originalTransactionId: "2000000900000000",
    productId: "Paul-Simon.YuTrack.pro.monthly",
    bundleId: "Paul-Simon.YuTrack",
    type: "Auto-Renewable Subscription",
    environment: "Sandbox",
    signedDate,
    expiresDate: signedDate + 30 * 24 * 60 * 60 * 1000,
};

Deno.test("eine stimmige Kette geht durch", async () => {
    const chain = await buildChain();
    const jws = await sign(chain, transaction);
    const payload = await verifySignedPayload<typeof transaction>(jws, { rootCertificates: [chain.root] });
    assertEquals(payload.originalTransactionId, transaction.originalTransactionId);
    assertEquals(payload.productId, transaction.productId);
});

Deno.test("ein veraenderter Inhalt faellt durch", async () => {
    const chain = await buildChain();
    const jws = await sign(chain, transaction);
    const [header, , signature] = jws.split(".");
    const forged = base64URL(new TextEncoder().encode(JSON.stringify({ ...transaction, productId: "gratis" })));
    await assertRejects(
        () => verifySignedPayload(`${header}.${forged}.${signature}`, { rootCertificates: [chain.root] }),
        AppleVerificationError,
        "Signatur",
    );
});

Deno.test("eine fremde Wurzel faellt durch", async () => {
    const chain = await buildChain();
    const other = await buildChain();
    const jws = await sign(chain, transaction);
    await assertRejects(
        () => verifySignedPayload(jws, { rootCertificates: [other.root] }),
        AppleVerificationError,
        "Wurzel",
    );
});

Deno.test("gegen Apples echte Wurzel faellt die Testkette durch", async () => {
    const chain = await buildChain();
    const jws = await sign(chain, transaction);
    await assertRejects(() => verifySignedPayload(jws), AppleVerificationError, "Wurzel");
    assertEquals(appleRootCertificates.length, 1);
});

Deno.test("ein Blatt ohne Apples Kauf-OID faellt durch", async () => {
    const chain = await buildChain({ leafOID: "1.2.840.113635.100.6.11.9" });
    const jws = await sign(chain, transaction);
    await assertRejects(
        () => verifySignedPayload(jws, { rootCertificates: [chain.root] }),
        AppleVerificationError,
        "Blattzertifikat",
    );
});

Deno.test("ein Zwischenzertifikat ohne WWDR-OID faellt durch", async () => {
    const chain = await buildChain({ intermediateOID: "1.2.840.113635.100.6.2.9" });
    const jws = await sign(chain, transaction);
    await assertRejects(
        () => verifySignedPayload(jws, { rootCertificates: [chain.root] }),
        AppleVerificationError,
        "WWDR",
    );
});

Deno.test("eine Signatur mit fremdem Schluessel faellt durch", async () => {
    const chain = await buildChain();
    const stranger = await crypto.subtle.generateKey(algorithm, true, ["sign", "verify"]);
    const jws = await sign(chain, transaction, stranger.privateKey);
    await assertRejects(
        () => verifySignedPayload(jws, { rootCertificates: [chain.root] }),
        AppleVerificationError,
        "Signatur",
    );
});

Deno.test("Zertifikate muessen zum Zeitpunkt der Signatur gueltig sein", async () => {
    const chain = await buildChain();
    const jws = await sign(chain, { ...transaction, signedDate: Date.parse("2028-01-01T00:00:00Z") });
    await assertRejects(
        () => verifySignedPayload(jws, { rootCertificates: [chain.root] }),
        AppleVerificationError,
        "ungueltig",
    );
});

Deno.test("kein JWS, kein Inhalt", async () => {
    await assertRejects(() => verifySignedPayload("abc"), AppleVerificationError, "drei Teile");
    await assertRejects(() => verifySignedPayload("a.b.c"), AppleVerificationError, "JSON");
});

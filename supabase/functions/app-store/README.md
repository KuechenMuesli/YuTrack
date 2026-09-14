# app-store

Schreibt den Stand des Abos aus dem App Store in `subscriptions`. Die App liest ihn weiter allein
ueber `own_entitlement`; hier kommt er herein.

## Wie es zusammenhaengt

Zwei Wege hinein, dieselbe Pruefung, derselbe Schreibweg:

1. **`POST /app-store/transactions`** -- die App, direkt nach einem Kauf und beim
   Wiederherstellen. Sie schickt den Kauf so, wie StoreKit ihn signiert hat
   (`jwsRepresentation`), mit ihrem Zugriffstoken. Der Kauf gehoert dem, der ihn einreicht.
   Erst wenn der Server geantwortet hat, ruft die App `finish()` -- ein Kauf, den der Server
   nie gesehen hat, bleibt offen und kommt beim naechsten Start wieder (`Transaction.unfinished`).
2. **`POST /app-store/notifications`** -- App Store Server Notifications V2. Apple ruft hier an,
   wenn sich am Abo etwas tut: Verlaengerung, Ablauf, Kulanzfrist, Rueckerstattung, Kuendigung.
   Der Nutzer ergibt sich aus der Zeile, die die Kaufkennung schon traegt, sonst aus dem
   `appAccountToken`, das die App beim Kauf mitgibt (die Nutzerkennung).

Beide Wege pruefen den JWS gegen Apples Wurzelzertifikat (`apple.ts`: Kette, Gueltigkeit, Apples
OIDs, Signatur), leiten den Stand aus den Zeitpunkten im Kauf ab (`subscription.ts`: Widerruf,
Ablauf, Kulanzfrist) und schreiben ueber `apply_app_store_subscription` -- mit dem Secret-Key,
denn Nutzer haben auf `subscriptions` kein Schreibrecht. Eine aeltere Nachricht ueberschreibt
keinen neueren Stand (`signed_at`), und ein Kauf gehoert zu genau einem Konto.

Pruefungen ohne Netz, direkt in diesem Ordner:

```bash
node subscription.test.ts
npx deno test --allow-all apple.test.ts
```

Der zweite Lauf baut sich eine eigene Zertifikatskette und prueft, dass genau sie durchgeht --
und dass veraenderter Inhalt, fremde Wurzeln, fehlende OIDs und abgelaufene Zertifikate abgewiesen
werden.

## Einmalige Einrichtung

**1. Produkte in App Store Connect.** Eine Abo-Gruppe "YuTrack Pro" mit zwei Produkten; die
Kennungen stehen in `ProProduct` in der App und muessen genau so heissen:

- `Paul-Simon.YuTrack.pro.monthly`
- `Paul-Simon.YuTrack.pro.yearly`

Anzeigename und Preis kommen aus App Store Connect; die App zeigt `displayName` und
`displayPrice`. Ohne angelegte Produkte liefert `Product.products(for:)` eine leere Liste, und
das Kaufblatt sagt "Die Preise konnten gerade nicht geladen werden."

**2. Der Zugang zur Datenbank.** Derselbe Schluessel wie bei `shopping-push`,
`YUTRACK_SUPABASE_SECRET_KEY` -- ist schon gesetzt. Die Bundle-Kennung nimmt die Funktion aus
`APNS_BUNDLE_ID` (ebenfalls gesetzt); wer sie getrennt halten will, setzt `APP_STORE_BUNDLE_ID`.

**3. Ausrollen.**

```bash
supabase db push
supabase functions deploy app-store
```

`supabase config push` dabei **nicht** aufrufen (siehe `shopping-push/README.md`); `verify_jwt =
false` aus `config.toml` nimmt `functions deploy` von selbst mit.

**4. Die Adresse bei Apple hinterlegen.** App Store Connect -> App -> App-Informationen ->
App Store Server Notifications, Version 2, fuer **Produktion und Sandbox dieselbe** Adresse:

```
https://<projekt>.supabase.co/functions/v1/app-store/notifications
```

## Nachsehen, ob es laeuft

In App Store Connect gibt es "Testbenachrichtigung anfordern"; sie landet mit Typ `TEST` in
`app_store_notifications`:

```sql
select notification_type, subtype, environment, user_id, applied, received_at
  from public.app_store_notifications order by received_at desc limit 20;
select user_id, status, product_id, expires_at, environment, signed_at
  from public.subscriptions order by updated_at desc limit 20;
```

`applied = false` bei einer Nachricht mit Kauf heisst: kein Nutzer gefunden (kein
`appAccountToken`, keine bekannte Kaufkennung) oder eine aeltere Nachricht als der Stand.
Ein `400` in den Logs der Funktion heisst: Signatur, Kette oder Bundle-Kennung passten nicht.

## Sandbox und Produktion

Ein Kauf traegt seine Umgebung, und beide werden angenommen und in `subscriptions.environment`
vermerkt -- ein Sandbox-Kauf aus TestFlight schaltet Pro also frei. Wer das in Produktion nicht
will, laesst `Sandbox` in `allowedEnvironments` (`index.ts`) weg.

**Eine StoreKit-Konfigurationsdatei in Xcode geht hier nicht durch**: Xcode signiert solche
Kaeufe mit einem eigenen Zertifikat, nicht mit Apples. Der Server weist sie ab (`400`), der Kauf
bleibt offen, und das Blatt zeigt den Fehler. Ausprobiert wird mit einem Sandbox-Tester
(App Store Connect -> Nutzer und Zugriff -> Sandbox) auf einem Geraet.

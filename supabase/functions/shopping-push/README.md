# shopping-push

Schickt die Mitteilung "X hat Y zu Liste Z hinzugefuegt" an die anderen Mitglieder einer geteilten
Einkaufsliste -- auch wenn die App dort zu ist. Solange sie laeuft, holt der Abgleich die Artikel
selbst; ein Geraet mit dunklem Bildschirm erfaehrt davon nur ueber APNs.

## Wie es zusammenhaengt

1. Ein Trigger auf `shopping_items` legt bei jedem **neuen** Artikel eine Zeile in
   `shopping_push_queue` (nur bei Listen mit mehr als einem Mitglied).
2. `pg_cron` ruft diese Funktion alle 30 Sekunden auf.
3. Die Funktion nimmt eine Liste erst, wenn deren **juengster** Artikel 60 Sekunden alt ist. Das
   ist die Ruhezeit: wer drei Sachen hintereinander aufschreibt, loest eine Mitteilung aus, nicht
   drei.
4. Gesendet wird je Empfaenger und Geraet; eigene Artikel meldet niemand zurueck.

`text.ts` und `batch.ts` sind rein und ohne Netz. Ihre Pruefungen laufen ohne Deno und ohne
Docker, direkt in diesem Ordner:

```bash
node text.test.ts && node batch.test.ts
```

## Einmalige Einrichtung

Vier Werte fuer APNs sind bereits gesetzt (`supabase secrets list`):
`APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_BUNDLE_ID`, `APNS_PRIVATE_KEY_BASE64`.

Zwei fehlen noch.

**1. Der Zugang zur Datenbank.** Die Funktion nimmt ausdruecklich einen selbst gesetzten
Schluessel und nicht das eingespritzte `SUPABASE_SERVICE_ROLE_KEY`: dieses Projekt benutzt die
neuen Schluessel (`sb_publishable_…` fuer die App, `sb_secret_…` hier), und was die Plattform
unter dem alten Namen hinterlegt, ist der abgeloeste Legacy-Schluessel -- vorhanden, solange er
nicht abgeschaltet ist, und danach still wertlos. Ein Secret-Name, der mit `SUPABASE_` beginnt,
laesst sich ohnehin nicht setzen. Der Schluessel steht unter Project Settings -> API keys ->
Secret keys:

```bash
supabase secrets set YUTRACK_SUPABASE_SECRET_KEY=sb_secret_...
```

**2. Der Ausweis des Taktes.** Er ist ein eigenes Geheimnis und ausdruecklich nicht der
Projektschluessel: was den Aufruf erlaubt und was die Datenbank oeffnet, sind zwei verschiedene
Dinge -- so geht ein Wechsel des Schluessel-Schemas den Takt nichts an. Einen zufaelligen Wert
erzeugen:

```bash
openssl rand -hex 32
```

Denselben Wert an zwei Stellen hinterlegen. Erst als Secret der Funktion:

```bash
supabase secrets set PUSH_CRON_SECRET=<der-zufallswert>
```

Und dann im Vault, damit `pg_cron` ihn mitschicken kann -- einmal im SQL-Editor des Projekts:

```sql
select vault.create_secret(
    '<derselbe-zufallswert>',
    'push_cron_secret',
    'Ausweis fuer den Takt, der shopping-push aufruft'
);
```

Danach:

```bash
supabase db push
supabase functions deploy shopping-push
```

`supabase config push` dabei **nicht** aufrufen: es schickt den ganzen `[auth]`-Block mit und
setzt `site_url` und `enable_confirmations` auf die Voreinstellung zurueck -- die Anmeldung waere
danach kaputt.

## Nachsehen, ob es laeuft

```sql
select jobname, schedule, active from cron.job;
select status_code, content, created from net._http_response order by created desc limit 5;
select * from public.shopping_push_queue order by created_at desc limit 20;
```

Eine Antwort `{"faellig":0,"gesendet":0,"nichtVermerkt":0}` heisst: der Takt laeuft, es war nur
nichts faellig. Steht dort `nichtVermerkt` groesser als 0, sind Zeilen offen geblieben -- die
gehen beim naechsten Takt erneut hinaus.
`401 unauthorized` heisst: `PUSH_CRON_SECRET` und der Vault-Eintrag `push_cron_secret` sind nicht
derselbe Wert. Ein Fehler beim Lesen der Tabellen heisst: `YUTRACK_SUPABASE_SECRET_KEY` fehlt oder
ist kein Secret-Key.

## Sandbox und Produktion

Ein Geraetetoken gilt nur in der Umgebung, in der es entstanden ist -- aus Xcode die Sandbox, aus
TestFlight und App Store die Produktion. Die App liest das aus dem eingebetteten Provisioning-Profil
und schickt es als `push_tokens.environment` mit. Am falschen Host antwortet APNs mit
`BadDeviceToken`, und die Funktion loescht das Token dann; nach dem Wechsel von Xcode auf TestFlight
kommt beim naechsten Start ein neues.

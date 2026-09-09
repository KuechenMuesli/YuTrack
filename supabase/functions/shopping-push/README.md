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

Die Umgebungswerte sind bereits gesetzt (`supabase secrets list`):
`APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_BUNDLE_ID`, `APNS_PRIVATE_KEY_BASE64`.

Der Takt ruft die Funktion mit dem Service-Role-Schluessel auf. Der darf nicht in einer Migration
stehen -- die liegt im Repo -- und kommt deshalb in den Vault. Einmal im SQL-Editor des Projekts
(Schluessel unter Project Settings -> API keys -> `service_role`):

```sql
select vault.create_secret(
    '<service-role-key>',
    'service_role_key',
    'Ruft shopping-push aus pg_cron auf'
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

Eine Antwort `{"faellig":0,"gesendet":0}` heisst: der Takt laeuft, es war nur nichts faellig.

## Sandbox und Produktion

Ein Geraetetoken gilt nur in der Umgebung, in der es entstanden ist -- aus Xcode die Sandbox, aus
TestFlight und App Store die Produktion. Die App liest das aus dem eingebetteten Provisioning-Profil
und schickt es als `push_tokens.environment` mit. Am falschen Host antwortet APNs mit
`BadDeviceToken`, und die Funktion loescht das Token dann; nach dem Wechsel von Xcode auf TestFlight
kommt beim naechsten Start ein neues.

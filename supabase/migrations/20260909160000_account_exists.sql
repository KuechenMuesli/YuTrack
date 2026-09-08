-- Damit die Anmeldemaske weiss, ob sie nach einem Passwort oder nach einem neuen Konto fragen
-- soll. Ohne diese Auskunft muesste der Nutzer selbst sagen, was er ist -- obwohl der Server es
-- laengst weiss.
--
-- Der Preis steht hier, damit er nicht vergessen wird: wer den Schluessel aus der App hat, kann
-- damit auch fremde Adressen durchprobieren und erfaehrt, ob sie ein Konto haben. GoTrue
-- verweigert genau deshalb jede solche Auskunft. Fuer diese App ist der Tausch bewusst gemacht:
-- die Alternative waere ein zusaetzlicher Schritt fuer jeden, der sich anmeldet.
--
-- Zurueck kommt ausschliesslich ja oder nein -- keine Kennung, kein Name, kein Zeitpunkt.
create or replace function public.account_exists(check_email text)
returns boolean
language sql
security definer
set search_path = public
as $$
    select exists(
        select 1 from auth.users
        where lower(email) = lower(trim(check_email))
    );
$$;

revoke all on function public.account_exists(text) from public;
grant execute on function public.account_exists(text) to anon, authenticated;

-- Vorbereitung der bezahlten Funktionen. Bezahlt ist alles ausser der Einkaufsliste; wer nicht
-- zahlt, kann keine Liste **anlegen**, aber in der Liste eines zahlenden Nutzers ganz normal
-- mitmachen.
--
-- Nichts davon greift, solange `paid_features_enforced` auf `false` steht. Das ist Absicht: die
-- Bezahlwege gibt es noch nicht, und eine Schranke ohne Weg dahinter sperrt den Nutzer aus seinen
-- eigenen Daten aus. Umgelegt wird sie an **einer** Stelle, nicht an zwoelf.

create table if not exists public.app_settings (
    id boolean primary key default true check (id),
    paid_features_enforced boolean not null default false,
    updated_at timestamptz not null default now()
);

insert into public.app_settings (id) values (true) on conflict (id) do nothing;

alter table public.app_settings enable row level security;

-- Lesen darf jeder: die App muss wissen, ob sie eine Schranke ueberhaupt zeigen soll. Schreiben
-- niemand -- die Zeile wird von Hand oder vom Dienst umgelegt.
drop policy if exists "Einstellungen lesen" on public.app_settings;
create policy "Einstellungen lesen" on public.app_settings
    for select using (true);

-- Der Stand des Abos. Bewusst eine eigene Tabelle und nicht eine Spalte an `profiles`: Profile
-- sind fuer alle sichtbar, mit denen man eine Liste teilt -- was jemand bezahlt, geht die anderen
-- nichts an.
create table if not exists public.subscriptions (
    user_id uuid primary key references auth.users on delete cascade,
    status text not null default 'none' check (status in ('none', 'active', 'grace', 'expired')),
    product_id text,
    expires_at timestamptz,
    updated_at timestamptz not null default now()
);

alter table public.subscriptions enable row level security;

drop policy if exists "Eigenes Abo lesen" on public.subscriptions;
create policy "Eigenes Abo lesen" on public.subscriptions
    for select using (user_id = auth.uid());

-- **Kein** Schreibrecht fuer Nutzer, auch nicht auf die eigene Zeile: ein Abo, das der Client
-- setzen kann, ist keins. Geschrieben wird es spaeter aus den App-Store-Server-Notifications
-- heraus, also mit dem Secret-Key.

drop trigger if exists subscriptions_touch on public.subscriptions;
create trigger subscriptions_touch
    before update on public.subscriptions
    for each row execute function public.touch_updated_at();

-- Die eine Frage, an der alles haengt. `security definer`, weil sie aus Richtlinien heraus
-- gestellt wird und dabei auf Tabellen mit eigenen Richtlinien zugreift -- sonst laeuft das in
-- eine Rekursion, genau wie bei `is_list_member`.
--
-- Solange nicht erzwungen wird, ist **jeder** berechtigt. Der Zweig steht bewusst zuerst: er ist
-- die Antwort, solange es nichts zu kaufen gibt.
create or replace function public.is_pro_user(target uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
    select
        not coalesce((select paid_features_enforced from public.app_settings where id), false)
        or exists (
            select 1
              from public.subscriptions s
             where s.user_id = target
               and s.status in ('active', 'grace')
               and (s.expires_at is null or s.expires_at > now())
        );
$$;

-- Was die App wissen muss, in einem Ruf: wird ueberhaupt erzwungen, und ist dieser Nutzer
-- berechtigt. Zwei getrennte Abfragen waeren zwei Staende, die kurz auseinanderlaufen koennen --
-- und die Antwort auf beides steht ohnehin in derselben Funktion.
-- `has_subscription` ist **nicht** dasselbe wie `is_pro`: solange nichts erzwungen wird, gilt
-- jeder als berechtigt, hat aber deswegen noch kein Abo. Ohne die dritte Spalte laesst sich der
-- tatsaechliche Stand des Kontos nirgends ablesen -- und ein Schalter dafuer haette nie eine
-- andere Antwort bekommen als "an".
-- Der Rueckgabetyp gehoert zur Signatur, `create or replace` kann ihn nicht aendern.
drop function if exists public.own_entitlement();

create or replace function public.own_entitlement()
returns table (enforced boolean, is_pro boolean, has_subscription boolean)
language sql
stable
security definer
set search_path = public
as $$
    select
        coalesce((select paid_features_enforced from public.app_settings where id), false),
        public.is_pro_user(auth.uid()),
        exists (
            select 1
              from public.subscriptions s
             where s.user_id = auth.uid()
               and s.status in ('active', 'grace')
               and (s.expires_at is null or s.expires_at > now())
        );
$$;

-- Anlegen darf nur, wer zahlt. Mitmachen darf jeder -- die uebrigen Richtlinien bleiben deshalb
-- unangetastet: Lesen, Aendern und die Artikel haengen weiter allein an der Mitgliedschaft.
drop policy if exists "Listen anlegen" on public.shopping_lists;
create policy "Listen anlegen" on public.shopping_lists
    for insert with check (owner_id = auth.uid() and public.is_pro_user(auth.uid()));

-- Und beitreten darf man nur zu einer Liste, die jemand verwaltet, der zahlt. Geprueft wird beim
-- Beitreten und nicht bei jedem Zugriff: eine Pruefung an den Lese-Richtlinien traefe mitten im
-- Einkauf zu, wenn ein Abo an der Kasse auslaeuft. Was mit einer laufenden Liste geschieht, deren
-- Eigentuemer aufhoert zu zahlen, ist eine offene Produktentscheidung -- hier steht bewusst nur
-- die Schranke am Eingang.
create or replace function public.accept_shopping_invite(invite_code text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
    invite public.shopping_list_invites;
    recent_failures int;
    list_owner uuid;
begin
    select count(*) into recent_failures
      from public.shopping_invite_attempts
     where user_id = auth.uid()
       and attempted_at > now() - interval '15 minutes';

    if recent_failures >= 10 then
        raise exception 'Zu viele Versuche. Warte ein paar Minuten.' using errcode = 'P0005';
    end if;

    select * into invite
      from public.shopping_list_invites
     where code = invite_code
       and revoked_at is null
       and expires_at > now();

    -- Ein ungueltiger Code liefert `null` statt einer Ausnahme: eine Ausnahme macht die ganze
    -- Transaktion rueckgaengig, samt dem gerade gezaehlten Fehlversuch.
    if not found then
        insert into public.shopping_invite_attempts (user_id) values (auth.uid());
        return null;
    end if;

    select owner_id into list_owner from public.shopping_lists where id = invite.list_id;

    if not public.is_pro_user(list_owner) then
        raise exception 'Diese Liste wird gerade von niemandem verwaltet, der YuTrack Pro hat.'
            using errcode = 'P0006';
    end if;

    insert into public.shopping_list_members (list_id, user_id, role)
    values (invite.list_id, auth.uid(), invite.role)
    on conflict (list_id, user_id) do update set role = excluded.role;

    update public.shopping_list_invites
       set accepted_by = coalesce(accepted_by, auth.uid()),
           accepted_at = coalesce(accepted_at, now())
     where code = invite_code;

    delete from public.shopping_invite_attempts where user_id = auth.uid();

    return invite.list_id;
end;
$$;

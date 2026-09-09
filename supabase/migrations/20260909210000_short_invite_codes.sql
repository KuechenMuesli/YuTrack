-- Sechsstellige Zifferncodes statt zehn Zeichen aus einem 32er-Alphabet. Ein Code wird
-- vorgelesen und abgetippt, dafuer sind Ziffern die einfachste Form.
--
-- Die Rechnung dahinter ist eine andere als bei einem Passwort. Eine Million Moeglichkeiten
-- waeren fuer sich genommen zu wenig -- durchprobiert sind sie in Minuten. Drei Dinge zusammen
-- machen sie tragfaehig: der Code gilt sieben Tage, er laesst sich zurueckziehen, und wer raet,
-- wird gebremst (`shopping_invite_attempts`). **Ohne die Bremse ist der kurze Code nicht
-- vertretbar** -- wer sie ausbaut, muss den Code wieder verlaengern.

alter table public.shopping_list_invites
    add column if not exists revoked_at timestamptz;

create index if not exists shopping_list_invites_active_idx
    on public.shopping_list_invites (list_id, revoked_at);

-- Gezaehlt werden Fehlversuche je Konto. Gefuellt wird die Tabelle ausschliesslich aus
-- `accept_shopping_invite`; niemand liest oder schreibt sie direkt, deshalb gibt es keine
-- Richtlinie, die etwas erlaubt -- eingeschaltete RLS ohne Policy heisst: nur `security definer`.
create table if not exists public.shopping_invite_attempts (
    id bigserial primary key,
    user_id uuid not null references auth.users on delete cascade,
    attempted_at timestamptz not null default now()
);

create index if not exists shopping_invite_attempts_user_idx
    on public.shopping_invite_attempts (user_id, attempted_at desc);

alter table public.shopping_invite_attempts enable row level security;

-- Der Code entsteht jetzt im Server und nicht mehr im Geraet: bei sechs Ziffern ist ein
-- Zusammenstoss moeglich, und nur der Server sieht, welche Codes gerade vergeben sind.
--
-- Je Liste gibt es hoechstens **einen** gueltigen Code. Ein neuer zieht den alten zurueck --
-- sonst haette der Eigentuemer eine Sammlung von Links, von denen er keinen mehr zuordnen kann.
drop function if exists public.create_shopping_invite(uuid, text, text);

create or replace function public.create_shopping_invite(target_list uuid, invite_role text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
    candidate text;
begin
    if not public.is_list_owner(target_list) then
        raise exception 'Nur der Eigentuemer kann einladen' using errcode = '42501';
    end if;
    if invite_role not in ('editor', 'viewer') then
        raise exception 'Unbekannte Rolle' using errcode = '22023';
    end if;

    insert into public.shopping_list_members (list_id, user_id, role)
    values (target_list, auth.uid(), 'owner')
    on conflict (list_id, user_id) do update set role = 'owner';

    update public.shopping_list_invites
       set revoked_at = now()
     where list_id = target_list and revoked_at is null;

    for attempt in 1..50 loop
        candidate := lpad((floor(random() * 1000000))::int::text, 6, '0');

        -- Ein abgelaufener oder zurueckgezogener Code darf wieder vergeben werden: sonst
        -- verbraucht sich der kleine Vorrat mit der Zeit.
        delete from public.shopping_list_invites
         where code = candidate
           and (expires_at < now() or revoked_at is not null);

        begin
            insert into public.shopping_list_invites (code, list_id, role, created_by)
            values (candidate, target_list, invite_role, auth.uid());
            return candidate;
        exception when unique_violation then
            null;
        end;
    end loop;

    raise exception 'Es liess sich kein freier Code finden' using errcode = 'P0004';
end;
$$;

-- Ein ungueltiger Code liefert `null` statt einer Ausnahme. Der Grund ist nicht Geschmack: eine
-- Ausnahme macht die ganze Transaktion rueckgaengig, **auch den gerade gezaehlten Fehlversuch**.
-- Die Bremse haette dann nie gebremst. Nur der Fall, der selbst nichts schreibt -- zu viele
-- Versuche --, darf abbrechen.
create or replace function public.accept_shopping_invite(invite_code text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
    invite public.shopping_list_invites;
    recent_failures int;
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

    if not found then
        insert into public.shopping_invite_attempts (user_id) values (auth.uid());
        return null;
    end if;

    insert into public.shopping_list_members (list_id, user_id, role)
    values (invite.list_id, auth.uid(), invite.role)
    on conflict (list_id, user_id) do update set role = excluded.role;

    -- Nur der erste Einloeser wird vermerkt; der Code bleibt gueltig, damit ein Link an mehrere
    -- Personen gehen kann.
    update public.shopping_list_invites
       set accepted_by = coalesce(accepted_by, auth.uid()),
           accepted_at = coalesce(accepted_at, now())
     where code = invite_code;

    -- Wer hineingefunden hat, faengt bei null an: alte Fehlversuche sollen den naechsten
    -- Beitritt nicht bremsen.
    delete from public.shopping_invite_attempts where user_id = auth.uid();

    return invite.list_id;
end;
$$;

-- Die alten zehnstelligen Codes gelten nicht mehr: sie stammen aus einem Alphabet, das die App
-- nicht mehr eingibt, und ein Code, der sich nicht eintippen laesst, ist keiner.
update public.shopping_list_invites
   set revoked_at = now()
 where revoked_at is null and length(code) <> 6;

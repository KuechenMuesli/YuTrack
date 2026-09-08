-- Benutzernamen und zwei Wege, jemanden auf eine Liste zu holen: ueber seinen Namen oder ueber
-- einen Link. Beides braucht Funktionen mit `security definer`, weil der Eingeladene auf die
-- Liste noch keinerlei Recht hat -- eine gewoehnliche Einfuegung schluege an der Richtlinie fehl,
-- bevor sie ihn zum Mitglied machen koennte.

alter table public.profiles
    add column if not exists username text;

-- Klein geschrieben, damit "Paul" und "paul" nicht zwei Personen sind. Anfang und Ende sind
-- Buchstabe oder Ziffer, doppelte Punkte sind verboten -- das sind die ueblichen Quellen fuer
-- Namen, die gleich aussehen und es nicht sind. Bewusst zwei einfache Ausdruecke statt eines
-- klugen mit Lookahead: die Regel steht so auch im Client (`Username.isValid`), und beide
-- muessen dasselbe sagen.
alter table public.profiles
    drop constraint if exists profiles_username_format;
alter table public.profiles
    add constraint profiles_username_format
    check (
        username is null
        or (username ~ '^[a-z0-9][a-z0-9_.]{1,18}[a-z0-9]$' and username !~ '\.\.')
    );

create unique index if not exists profiles_username_key on public.profiles (username);

-- Ohne Namen kein Treffer: `username is null` faellt aus jeder Suche heraus, sonst faende ein
-- leerer Suchbegriff jedes Konto, das seinen Namen noch nicht gesetzt hat.
create or replace function public.is_username_available(candidate text)
returns boolean
language sql
security definer
set search_path = public
as $$
    select candidate is not null
       and lower(candidate) ~ '^[a-z0-9][a-z0-9_.]{1,18}[a-z0-9]$'
       and lower(candidate) !~ '\.\.'
       and not exists (
           select 1 from public.profiles p
           where p.username = lower(candidate)
             and p.id <> coalesce(auth.uid(), '00000000-0000-0000-0000-000000000000'::uuid)
       );
$$;

-- Die Suche laeuft ueber diese Funktion und nicht ueber ein offenes Leserecht auf `profiles`:
-- sie gibt genau drei Felder heraus und nur bei einem exakten Treffer. Ein Leserecht auf die
-- ganze Tabelle waere ein Verzeichnis aller Konten.
create or replace function public.find_profile_by_username(candidate text)
returns table (id uuid, username text, display_name text)
language sql
security definer
set search_path = public
as $$
    select p.id, p.username, p.display_name
    from public.profiles p
    where p.username is not null and p.username = lower(candidate)
    limit 1;
$$;

drop policy if exists "Profile lesen" on public.profiles;
-- Sichtbar ist das eigene Profil und das von Leuten, mit denen man eine Liste teilt. Fuer alles
-- andere gibt es die Suche oben.
create policy "Profile lesen" on public.profiles
    for select using (
        id = auth.uid()
        or exists (
            select 1
            from public.shopping_list_members mine
            join public.shopping_list_members theirs on theirs.list_id = mine.list_id
            where mine.user_id = auth.uid() and theirs.user_id = public.profiles.id
        )
    );

create table if not exists public.shopping_list_invites (
    code text primary key,
    list_id uuid not null references public.shopping_lists on delete cascade,
    role text not null default 'editor' check (role in ('editor', 'viewer')),
    created_by uuid not null references auth.users on delete cascade,
    created_at timestamptz not null default now(),
    -- Ein Link, der ewig gilt, ist ein Schluessel unter der Fussmatte.
    expires_at timestamptz not null default now() + interval '7 days',
    accepted_by uuid references auth.users on delete set null,
    accepted_at timestamptz
);

create index if not exists shopping_list_invites_list_idx on public.shopping_list_invites (list_id);

alter table public.shopping_list_invites enable row level security;

-- Kein Leserecht fuer Eingeladene: wer den Code hat, loest ihn ueber die Funktion ein. Ein
-- Leserecht auf die Tabelle hiesse, dass sich fremde Codes auflisten liessen.
drop policy if exists "Einladungen des Eigentuemers" on public.shopping_list_invites;
create policy "Einladungen des Eigentuemers" on public.shopping_list_invites
    for all using (public.is_list_member(list_id, 'owner'))
    with check (public.is_list_member(list_id, 'owner'));

create or replace function public.create_shopping_invite(target_list uuid, invite_role text, code text)
returns text
language plpgsql
security definer
set search_path = public
as $$
begin
    if not public.is_list_member(target_list, 'owner') then
        raise exception 'Nur der Eigentuemer kann einladen' using errcode = '42501';
    end if;
    if invite_role not in ('editor', 'viewer') then
        raise exception 'Unbekannte Rolle' using errcode = '22023';
    end if;

    insert into public.shopping_list_invites (code, list_id, role, created_by)
    values (code, target_list, invite_role, auth.uid());

    return code;
end;
$$;

-- Der Rueckgabewert ist die Liste, nicht bloss "hat geklappt": das Geraet muss danach wissen,
-- welche Liste es abholen soll.
create or replace function public.accept_shopping_invite(invite_code text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
    invite public.shopping_list_invites;
begin
    select * into invite from public.shopping_list_invites where code = invite_code;

    -- `not found` und nicht `invite is null`: ein Datensatz gilt nur dann als null, wenn jedes
    -- einzelne Feld null ist -- eine gefundene Zeile mit leeren Feldern waere sonst "nicht da".
    if not found then
        raise exception 'Diese Einladung gibt es nicht' using errcode = 'P0002';
    end if;
    if invite.expires_at < now() then
        raise exception 'Diese Einladung ist abgelaufen' using errcode = 'P0003';
    end if;

    insert into public.shopping_list_members (list_id, user_id, role)
    values (invite.list_id, auth.uid(), invite.role)
    on conflict (list_id, user_id) do update set role = excluded.role;

    -- Nur der erste Einlöser wird vermerkt; der Code bleibt bis zum Ablauf gueltig, damit ein
    -- Link an mehrere Personen gehen kann.
    update public.shopping_list_invites
    set accepted_by = coalesce(accepted_by, auth.uid()),
        accepted_at = coalesce(accepted_at, now())
    where code = invite_code;

    return invite.list_id;
end;
$$;

create or replace function public.invite_user_by_username(target_list uuid, candidate text, invite_role text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
    target_user uuid;
begin
    if not public.is_list_member(target_list, 'owner') then
        raise exception 'Nur der Eigentuemer kann einladen' using errcode = '42501';
    end if;
    if invite_role not in ('editor', 'viewer') then
        raise exception 'Unbekannte Rolle' using errcode = '22023';
    end if;

    select p.id into target_user from public.profiles p where p.username = lower(candidate);

    if target_user is null then
        raise exception 'Diesen Benutzernamen gibt es nicht' using errcode = 'P0002';
    end if;

    insert into public.shopping_list_members (list_id, user_id, role)
    values (target_list, target_user, invite_role)
    on conflict (list_id, user_id) do update set role = excluded.role;

    return target_user;
end;
$$;

-- Finanzen teilen: Gruppen, in denen mehrere Leute Ausgaben untereinander aufteilen.
--
-- Eine Gruppe hat eine **Kasse** (das gemeinsame Saldo): Einzahlungen der Mitglieder fuellen
-- sie, Ausgaben koennen ganz oder teilweise aus ihr bezahlt werden. Was nicht aus der Kasse
-- kommt, tragen Mitglieder als **Anteile** -- wer sie traegt, sagt der, der die Ausgabe anlegt,
-- oder ein Mitglied traegt sich spaeter selbst ein ("offene Buchungen"). Was niemand traegt,
-- bleibt offen.
--
-- Das Muster ist das der Einkaufslisten: Mitglieder, Einladungscode, Grabsteine statt
-- Loeschungen, `updated_at` vom Server. Die Anteile stehen als eigene Zeilen und nicht als Text
-- an der Buchung, weil mehrere Leute gleichzeitig daran schreiben -- zwei Geraete, die dieselbe
-- Zeichenkette aendern, verlieren einander die Eintraege.

create table if not exists public.finance_groups (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    name text not null default '',
    emoji text not null default '',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.finance_group_members (
    group_id uuid not null references public.finance_groups on delete cascade,
    user_id uuid not null references auth.users on delete cascade,
    role text not null default 'member' check (role in ('owner', 'member')),
    joined_at timestamptz not null default now(),
    primary key (group_id, user_id)
);

create index if not exists finance_group_members_user_idx on public.finance_group_members (user_id);

-- `amount` ist immer der positive Betrag; die Art sagt, wohin das Geld floss. Bei einer Ausgabe
-- ist `pot_amount` der Teil aus der Kasse, bei einer Einzahlung geht der ganze Betrag hinein
-- und `pot_amount` ist gleich `amount`.
create table if not exists public.finance_group_transactions (
    id uuid primary key,
    group_id uuid not null references public.finance_groups on delete cascade,
    created_by uuid references auth.users on delete set null,
    kind text not null default 'expense' check (kind in ('expense', 'deposit')),
    title text not null default '',
    amount double precision not null default 0,
    pot_amount double precision not null default 0,
    date timestamptz not null default now(),
    category text not null default '',
    notes text not null default '',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create index if not exists finance_group_transactions_group_idx
    on public.finance_group_transactions (group_id, deleted_at);

-- `group_id` steht doppelt (auch an der Buchung), damit die Richtlinie ohne Verbund auskommt.
create table if not exists public.finance_group_shares (
    id uuid primary key,
    transaction_id uuid not null references public.finance_group_transactions on delete cascade,
    group_id uuid not null references public.finance_groups on delete cascade,
    user_id uuid not null references auth.users on delete cascade,
    amount double precision not null default 0,
    created_by uuid references auth.users on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create index if not exists finance_group_shares_group_idx
    on public.finance_group_shares (group_id, deleted_at);

-- Der private Spiegel eines Anteils: die Buchung im eigenen Konto weiss, aus welchem Anteil sie
-- entstand, damit sie ihm folgt und mit ihm verschwindet.
alter table public.transactions
    add column if not exists group_share_id uuid;

drop trigger if exists finance_groups_touch on public.finance_groups;
create trigger finance_groups_touch before update on public.finance_groups
    for each row execute function public.touch_updated_at();

drop trigger if exists finance_group_transactions_touch on public.finance_group_transactions;
create trigger finance_group_transactions_touch before update on public.finance_group_transactions
    for each row execute function public.touch_updated_at();

drop trigger if exists finance_group_shares_touch on public.finance_group_shares;
create trigger finance_group_shares_touch before update on public.finance_group_shares
    for each row execute function public.touch_updated_at();

-- Der Eigentuemer zaehlt ueberall als Mitglied, wie bei den Listen.
create or replace function public.add_group_owner_as_member()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    insert into public.finance_group_members (group_id, user_id, role)
    values (new.id, new.owner_id, 'owner')
    on conflict (group_id, user_id) do update set role = 'owner';
    return new;
end;
$$;

drop trigger if exists finance_groups_owner_member on public.finance_groups;
create trigger finance_groups_owner_member
    after insert on public.finance_groups
    for each row execute function public.add_group_owner_as_member();

create or replace function public.is_group_member(target uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
    select exists (
        select 1 from public.finance_group_members m
        where m.group_id = target and m.user_id = auth.uid()
    );
$$;

create or replace function public.is_group_owner(target uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
    select exists (
        select 1 from public.finance_groups g
        where g.id = target and g.owner_id = auth.uid()
    );
$$;

alter table public.finance_groups enable row level security;
alter table public.finance_group_members enable row level security;
alter table public.finance_group_transactions enable row level security;
alter table public.finance_group_shares enable row level security;

drop policy if exists "Gruppen lesen" on public.finance_groups;
create policy "Gruppen lesen" on public.finance_groups
    for select using (owner_id = auth.uid() or public.is_group_member(id));
drop policy if exists "Gruppen anlegen" on public.finance_groups;
create policy "Gruppen anlegen" on public.finance_groups
    for insert with check (owner_id = auth.uid());
-- Name und Symbol aendert der Eigentuemer; loeschen ebenso. Mitglieder gehen ueber
-- `leave_finance_group` hinaus.
drop policy if exists "Gruppen aendern" on public.finance_groups;
create policy "Gruppen aendern" on public.finance_groups
    for update using (owner_id = auth.uid()) with check (owner_id = auth.uid());

-- Mitglieder lesen einander; geschrieben wird nur ueber Funktionen und den Trigger.
drop policy if exists "Gruppenmitglieder lesen" on public.finance_group_members;
create policy "Gruppenmitglieder lesen" on public.finance_group_members
    for select using (public.is_group_member(group_id));

drop policy if exists "Gruppenbuchungen" on public.finance_group_transactions;
create policy "Gruppenbuchungen" on public.finance_group_transactions
    for all using (public.is_group_member(group_id)) with check (public.is_group_member(group_id));

drop policy if exists "Gruppenanteile" on public.finance_group_shares;
create policy "Gruppenanteile" on public.finance_group_shares
    for all using (public.is_group_member(group_id)) with check (public.is_group_member(group_id));

-- Wer eine Gruppe teilt, sieht die Profile der anderen -- dieselbe Funktion, die schon die
-- Listen und die Profilbilder fragen.
create or replace function public.shares_list_with(other uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
    select other = auth.uid() or exists (
        select 1
        from public.shopping_list_members mine
        join public.shopping_list_members theirs on theirs.list_id = mine.list_id
        where mine.user_id = auth.uid() and theirs.user_id = other
    ) or exists (
        select 1
        from public.finance_group_members mine
        join public.finance_group_members theirs on theirs.group_id = mine.group_id
        where mine.user_id = auth.uid() and theirs.user_id = other
    );
$$;

-- Einladungen: derselbe sechsstellige Code wie bei den Listen, mit derselben Bremse. Eigene
-- Tabellen, weil zwei Tabellen mit sechsstelligen Codes einander sonst in die Quere kaemen.
create table if not exists public.finance_group_invites (
    code text primary key,
    group_id uuid not null references public.finance_groups on delete cascade,
    created_by uuid not null references auth.users on delete cascade,
    created_at timestamptz not null default now(),
    expires_at timestamptz not null default now() + interval '7 days',
    revoked_at timestamptz,
    accepted_by uuid references auth.users on delete set null,
    accepted_at timestamptz
);

create index if not exists finance_group_invites_group_idx
    on public.finance_group_invites (group_id, revoked_at);

create table if not exists public.finance_group_invite_attempts (
    id bigserial primary key,
    user_id uuid not null references auth.users on delete cascade,
    attempted_at timestamptz not null default now()
);

create index if not exists finance_group_invite_attempts_user_idx
    on public.finance_group_invite_attempts (user_id, attempted_at desc);

alter table public.finance_group_invites enable row level security;
alter table public.finance_group_invite_attempts enable row level security;

drop policy if exists "Gruppeneinladungen" on public.finance_group_invites;
create policy "Gruppeneinladungen" on public.finance_group_invites
    for all using (public.is_group_owner(group_id)) with check (public.is_group_owner(group_id));

create or replace function public.create_finance_group_invite(target_group uuid)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
    candidate text;
begin
    if not public.is_group_owner(target_group) then
        raise exception 'Nur der Eigentümer kann einladen' using errcode = '42501';
    end if;

    update public.finance_group_invites
       set revoked_at = now()
     where group_id = target_group and revoked_at is null;

    for attempt in 1..50 loop
        candidate := lpad((floor(random() * 1000000))::int::text, 6, '0');

        delete from public.finance_group_invites
         where code = candidate
           and (expires_at < now() or revoked_at is not null);

        begin
            insert into public.finance_group_invites (code, group_id, created_by)
            values (candidate, target_group, auth.uid());
            return candidate;
        exception when unique_violation then
            null;
        end;
    end loop;

    raise exception 'Es ließ sich kein freier Code finden' using errcode = 'P0004';
end;
$$;

create or replace function public.accept_finance_group_invite(invite_code text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
    invite public.finance_group_invites;
    recent_failures int;
begin
    select count(*) into recent_failures
      from public.finance_group_invite_attempts
     where user_id = auth.uid()
       and attempted_at > now() - interval '15 minutes';

    if recent_failures >= 10 then
        raise exception 'Zu viele Versuche. Warte ein paar Minuten.' using errcode = 'P0005';
    end if;

    select * into invite
      from public.finance_group_invites
     where code = invite_code
       and revoked_at is null
       and expires_at > now();

    if not found then
        insert into public.finance_group_invite_attempts (user_id) values (auth.uid());
        return null;
    end if;

    insert into public.finance_group_members (group_id, user_id, role)
    values (invite.group_id, auth.uid(), 'member')
    on conflict (group_id, user_id) do nothing;

    update public.finance_group_invites
       set accepted_by = coalesce(accepted_by, auth.uid()),
           accepted_at = coalesce(accepted_at, now())
     where code = invite_code;

    delete from public.finance_group_invite_attempts where user_id = auth.uid();

    return invite.group_id;
end;
$$;

-- Verlassen statt loeschen, wie bei den Listen: geht der Eigentuemer, erbt irgendwer; geht der
-- Letzte, ist die Gruppe weg.
create or replace function public.leave_finance_group(target_group uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
    successor uuid;
    remaining int;
begin
    if not exists (
        select 1 from public.finance_group_members m
        where m.group_id = target_group and m.user_id = auth.uid()
    ) then
        return true;
    end if;

    select count(*) into remaining
      from public.finance_group_members m
     where m.group_id = target_group and m.user_id <> auth.uid();

    if remaining = 0 then
        update public.finance_groups
           set owner_id = auth.uid(), deleted_at = now()
         where id = target_group;
        delete from public.finance_group_members
         where group_id = target_group and user_id = auth.uid();
        return true;
    end if;

    if public.is_group_owner(target_group) then
        select m.user_id into successor
          from public.finance_group_members m
         where m.group_id = target_group and m.user_id <> auth.uid()
         order by m.joined_at
         limit 1;

        update public.finance_groups set owner_id = successor where id = target_group;
        update public.finance_group_members set role = 'owner'
         where group_id = target_group and user_id = successor;
    end if;

    delete from public.finance_group_members
     where group_id = target_group and user_id = auth.uid();
    return true;
end;
$$;

notify pgrst, 'reload schema';

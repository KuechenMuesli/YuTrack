-- Gruppen verwalten wie Listen: vier Rollen (Eigentuemer, Admin, Bearbeiter, Leser), Einladungen
-- mit Rolle, Uebergabe des Eigentums, Sperren gegen Selbstbefoerderung. Dazu "Einnahme" statt
-- "Einzahlung" als zweite Art der Buchung und die Zuordnung der Gruppenkategorien zu den eigenen.

-- Rollen wie bei den Listen. Wer bisher "member" war, ist Bearbeiter.
alter table public.finance_group_members drop constraint if exists finance_group_members_role_check;
update public.finance_group_members set role = 'editor' where role = 'member';
alter table public.finance_group_members
    add constraint finance_group_members_role_check
    check (role in ('owner', 'admin', 'editor', 'viewer'));

-- Die Rangfolge steht an einer Stelle; eine unbekannte Rolle faellt nach unten durch. Zwei
-- Fassungen statt eines Vorgabewerts: mit Vorgabe waere `is_group_member(x)` fuer Postgres
-- mehrdeutig, und die Richtlinien der ersten Migration rufen genau so.
create or replace function public.is_group_member(target uuid, minimum_role text)
returns boolean
language sql
security definer
set search_path = public
as $$
    select exists (
        select 1
        from public.finance_group_members m
        where m.group_id = target
          and m.user_id = auth.uid()
          and case minimum_role
                  when 'owner' then m.role = 'owner'
                  when 'admin' then m.role in ('owner', 'admin')
                  when 'editor' then m.role in ('owner', 'admin', 'editor')
                  else true
              end
    );
$$;

create or replace function public.is_group_member(target uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
    select public.is_group_member(target, 'viewer');
$$;

create or replace function public.is_group_admin(target uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
    select public.is_group_owner(target) or public.is_group_member(target, 'admin');
$$;

-- Name und Symbol aendern Admins; loeschen (Grabstein) nur der Eigentuemer -- die Richtlinie
-- kennt keine Spalten, deshalb ein Trigger.
drop policy if exists "Gruppen aendern" on public.finance_groups;
create policy "Gruppen aendern" on public.finance_groups
    for update using (public.is_group_admin(id)) with check (public.is_group_admin(id));

create or replace function public.guard_finance_group_deletion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if new.deleted_at is not null and old.deleted_at is null and new.owner_id <> auth.uid() then
        raise exception 'Nur der Eigentümer kann die Gruppe löschen' using errcode = '42501';
    end if;
    if new.owner_id <> old.owner_id and old.owner_id <> auth.uid() then
        raise exception 'Den Eigentümer bestimmt nur die Übergabe' using errcode = '42501';
    end if;
    return new;
end;
$$;

drop trigger if exists finance_groups_guard_deletion on public.finance_groups;
create trigger finance_groups_guard_deletion
    before update on public.finance_groups
    for each row execute function public.guard_finance_group_deletion();

-- Buchungen und Anteile schreiben Bearbeiter, lesen alle Mitglieder.
drop policy if exists "Gruppenbuchungen" on public.finance_group_transactions;
create policy "Gruppenbuchungen lesen" on public.finance_group_transactions
    for select using (public.is_group_member(group_id));
create policy "Gruppenbuchungen schreiben" on public.finance_group_transactions
    for insert with check (public.is_group_member(group_id, 'editor'));
create policy "Gruppenbuchungen aendern" on public.finance_group_transactions
    for update using (public.is_group_member(group_id, 'editor')) with check (public.is_group_member(group_id, 'editor'));

drop policy if exists "Gruppenanteile" on public.finance_group_shares;
create policy "Gruppenanteile lesen" on public.finance_group_shares
    for select using (public.is_group_member(group_id));
create policy "Gruppenanteile schreiben" on public.finance_group_shares
    for insert with check (public.is_group_member(group_id, 'editor'));
create policy "Gruppenanteile aendern" on public.finance_group_shares
    for update using (public.is_group_member(group_id, 'editor')) with check (public.is_group_member(group_id, 'editor'));

-- Mitglieder verwalten Admins -- mit denselben Sperren wie bei den Listen.
drop policy if exists "Gruppenmitglieder verwalten" on public.finance_group_members;
create policy "Gruppenmitglieder verwalten" on public.finance_group_members
    for all using (public.is_group_admin(group_id)) with check (public.is_group_admin(group_id));

create or replace function public.guard_finance_group_member_roles()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if tg_op in ('INSERT', 'UPDATE') then
        if new.role = 'owner' and not public.is_group_owner(new.group_id) then
            raise exception 'Den Eigentümer bestimmt nur die Übergabe' using errcode = '42501';
        end if;
    end if;
    if tg_op in ('UPDATE', 'DELETE') then
        if old.role = 'owner' and not public.is_group_owner(old.group_id) then
            raise exception 'Die Rolle des Eigentümers ändert nur er selbst' using errcode = '42501';
        end if;
    end if;
    if tg_op = 'DELETE' then
        return old;
    end if;
    return new;
end;
$$;

drop trigger if exists finance_group_members_guard_roles on public.finance_group_members;
create trigger finance_group_members_guard_roles
    before insert or update or delete on public.finance_group_members
    for each row execute function public.guard_finance_group_member_roles();

create or replace function public.transfer_finance_group_ownership(target_group uuid, new_owner uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
begin
    if not public.is_group_owner(target_group) then
        raise exception 'Nur der Eigentümer kann übergeben' using errcode = '42501';
    end if;
    if new_owner = auth.uid() then
        return new_owner;
    end if;
    if not exists (
        select 1 from public.finance_group_members m
        where m.group_id = target_group and m.user_id = new_owner
    ) then
        raise exception 'Diese Person gehört nicht zur Gruppe' using errcode = 'P0002';
    end if;

    -- Erst die Rollen, solange der Aufrufer noch Eigentuemer ist -- die Sperre prueft
    -- `finance_groups.owner_id` --, dann die Spalte.
    update public.finance_group_members set role = 'owner'
     where group_id = target_group and user_id = new_owner;
    update public.finance_group_members set role = 'admin'
     where group_id = target_group and user_id = auth.uid();
    update public.finance_groups set owner_id = new_owner where id = target_group;

    return (select g.owner_id from public.finance_groups g where g.id = target_group);
end;
$$;

-- Einladungen tragen eine Rolle; Admins duerfen einladen und die Einladung sehen.
alter table public.finance_group_invites
    add column if not exists role text not null default 'editor' check (role in ('editor', 'viewer'));

drop policy if exists "Gruppeneinladungen" on public.finance_group_invites;
create policy "Gruppeneinladungen" on public.finance_group_invites
    for all using (public.is_group_admin(group_id)) with check (public.is_group_admin(group_id));

drop function if exists public.create_finance_group_invite(uuid);
create or replace function public.create_finance_group_invite(target_group uuid, invite_role text default 'editor')
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
    candidate text;
begin
    if not public.is_group_admin(target_group) then
        raise exception 'Dafür fehlen dir die Rechte' using errcode = '42501';
    end if;
    if invite_role not in ('editor', 'viewer') then
        raise exception 'Unbekannte Rolle' using errcode = '22023';
    end if;

    update public.finance_group_invites
       set revoked_at = now()
     where group_id = target_group and revoked_at is null;

    for attempt in 1..50 loop
        candidate := lpad((floor(random() * 1000000))::int::text, 6, '0');
        delete from public.finance_group_invites
         where code = candidate and (expires_at < now() or revoked_at is not null);
        begin
            insert into public.finance_group_invites (code, group_id, created_by, role)
            values (candidate, target_group, auth.uid(), invite_role);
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
     where user_id = auth.uid() and attempted_at > now() - interval '15 minutes';
    if recent_failures >= 10 then
        raise exception 'Zu viele Versuche. Warte ein paar Minuten.' using errcode = 'P0005';
    end if;

    select * into invite
      from public.finance_group_invites
     where code = invite_code and revoked_at is null and expires_at > now();
    if not found then
        insert into public.finance_group_invite_attempts (user_id) values (auth.uid());
        return null;
    end if;

    insert into public.finance_group_members (group_id, user_id, role)
    values (invite.group_id, auth.uid(), invite.role)
    on conflict (group_id, user_id) do nothing;

    update public.finance_group_invites
       set accepted_by = coalesce(accepted_by, auth.uid()),
           accepted_at = coalesce(accepted_at, now())
     where code = invite_code;

    delete from public.finance_group_invite_attempts where user_id = auth.uid();
    return invite.group_id;
end;
$$;

-- Verlassen: geht der Eigentuemer, erbt ein Admin, sonst irgendwer; der Letzte nimmt die Gruppe
-- mit. Der Trigger oben laesst die eigene Zeile des Eigentuemers durch, weil er noch Eigentuemer
-- ist, solange `owner_id` auf ihn zeigt -- deshalb erst die Rollen, dann `owner_id`.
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
        update public.finance_groups set owner_id = auth.uid() where id = target_group;
        update public.finance_groups set deleted_at = now() where id = target_group;
        delete from public.finance_group_members
         where group_id = target_group and user_id = auth.uid();
        return true;
    end if;

    if public.is_group_owner(target_group) then
        select m.user_id into successor
          from public.finance_group_members m
         where m.group_id = target_group and m.user_id <> auth.uid()
         order by (m.role = 'admin') desc, m.joined_at
         limit 1;

        update public.finance_group_members set role = 'owner'
         where group_id = target_group and user_id = successor;
        update public.finance_group_members set role = 'admin'
         where group_id = target_group and user_id = auth.uid();
        update public.finance_groups set owner_id = successor where id = target_group;
    end if;

    delete from public.finance_group_members
     where group_id = target_group and user_id = auth.uid();
    return true;
end;
$$;

-- "Einnahme" statt "Einzahlung": alles, was in die Kasse kommt, ist eine Einnahme der Gruppe --
-- ob von einem Mitglied (dann traegt es einen Anteil) oder von aussen.
alter table public.finance_group_transactions drop constraint if exists finance_group_transactions_kind_check;
update public.finance_group_transactions set kind = 'income' where kind = 'deposit';
alter table public.finance_group_transactions
    add constraint finance_group_transactions_kind_check check (kind in ('expense', 'income'));

-- Wie eine Kategorie der Gruppe in den **eigenen** Finanzen heisst -- je Person, deshalb
-- `owner_id` und keine Mitgliedschaft.
create table if not exists public.finance_group_category_rules (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    group_id uuid not null references public.finance_groups on delete cascade,
    group_category text not null default '',
    own_category text not null default '',
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create index if not exists finance_group_category_rules_owner_idx
    on public.finance_group_category_rules (owner_id, group_id);

drop trigger if exists finance_group_category_rules_touch on public.finance_group_category_rules;
create trigger finance_group_category_rules_touch before update on public.finance_group_category_rules
    for each row execute function public.touch_updated_at();

alter table public.finance_group_category_rules enable row level security;
drop policy if exists "Eigene Kategoriezuordnungen" on public.finance_group_category_rules;
create policy "Eigene Kategoriezuordnungen" on public.finance_group_category_rules
    for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

notify pgrst, 'reload schema';

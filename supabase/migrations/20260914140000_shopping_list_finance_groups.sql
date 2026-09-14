-- Einkaufslisten und Finanzgruppen verknuepfen: eine Liste gehoert zu hoechstens einer Gruppe,
-- eine Gruppe kann beliebig viele Listen tragen. Deshalb eine Spalte an der Liste und keine
-- eigene Tabelle -- die Kardinalitaet steht damit im Schema.
--
-- Die Verknuepfung stellt her, wer **beides** besitzt; loesen darf, wer eines von beiden besitzt.
-- Und sie gilt in beide Richtungen fuer die Mitglieder: wer in der Liste ist, ist in der Gruppe,
-- und umgekehrt -- beim Verknuepfen fuer alle, die schon dabei sind, danach fuer jeden, der
-- neu dazukommt. Nur das Hinzukommen wird weitergereicht, nie das Gehen: wer eine von drei
-- Listen der Gruppe verlaesst, ist deshalb nicht aus der Gruppe heraus.

alter table public.shopping_lists
    add column if not exists finance_group_id uuid references public.finance_groups on delete set null;

create index if not exists shopping_lists_finance_group_idx
    on public.shopping_lists (finance_group_id)
    where finance_group_id is not null;

create or replace function public.guard_shopping_list_group_link()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if public.is_deleting_account() then
        return new;
    end if;
    if tg_op = 'UPDATE' and new.finance_group_id is not distinct from old.finance_group_id then
        return new;
    end if;
    if new.finance_group_id is null then
        if tg_op = 'UPDATE'
           and not public.is_list_owner(new.id)
           and not public.is_group_owner(old.finance_group_id) then
            raise exception 'Die Verknüpfung löst nur der Eigentümer der Liste oder der Gruppe'
                using errcode = '42501';
        end if;
        return new;
    end if;
    if tg_op = 'UPDATE' and not public.is_list_owner(new.id) then
        raise exception 'Eine Liste verknüpft nur ihr Eigentümer' using errcode = '42501';
    end if;
    if tg_op = 'INSERT' and new.owner_id <> auth.uid() then
        raise exception 'Eine Liste verknüpft nur ihr Eigentümer' using errcode = '42501';
    end if;
    if not exists (
        select 1 from public.finance_groups g
        where g.id = new.finance_group_id and g.deleted_at is null and g.owner_id = auth.uid()
    ) then
        raise exception 'Verknüpfen lässt sich nur eine eigene Gruppe' using errcode = '42501';
    end if;
    return new;
end;
$$;

drop trigger if exists shopping_lists_guard_group_link on public.shopping_lists;
create trigger shopping_lists_guard_group_link
    before insert or update of finance_group_id on public.shopping_lists
    for each row execute function public.guard_shopping_list_group_link();

-- Beim Verknuepfen kommen alle, die schon dabei sind, auf die jeweils andere Seite -- mit
-- derselben Rolle. Eigentuemer-Zeilen bleiben aussen vor: beide Seiten haben ihren schon, und
-- die Rolle "owner" vergibt ohnehin nur die Uebergabe. Wer schon drin ist, behaelt seine Rolle.
create or replace function public.propagate_shopping_list_group_link()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if new.finance_group_id is null or new.deleted_at is not null then
        return new;
    end if;
    if tg_op = 'UPDATE' and new.finance_group_id is not distinct from old.finance_group_id then
        return new;
    end if;

    insert into public.finance_group_members (group_id, user_id, role)
    select new.finance_group_id, m.user_id, m.role
      from public.shopping_list_members m
     where m.list_id = new.id and m.role <> 'owner'
    on conflict (group_id, user_id) do nothing;

    insert into public.shopping_list_members (list_id, user_id, role)
    select new.id, m.user_id, m.role
      from public.finance_group_members m
     where m.group_id = new.finance_group_id and m.role <> 'owner'
    on conflict (list_id, user_id) do nothing;

    return new;
end;
$$;

drop trigger if exists shopping_lists_propagate_group_link on public.shopping_lists;
create trigger shopping_lists_propagate_group_link
    after insert or update of finance_group_id on public.shopping_lists
    for each row execute function public.propagate_shopping_list_group_link();

-- Wer danach zu einer verknuepften Liste kommt, kommt auch in die Gruppe -- und wer in die
-- Gruppe kommt, in jede ihrer Listen. `on conflict do nothing` legt keine Zeile an, und ohne
-- angelegte Zeile feuert der Trigger der anderen Seite nicht: so endet der Kreis von selbst.
create or replace function public.propagate_list_member_to_group()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
    linked_group uuid;
begin
    if new.role = 'owner' then
        return new;
    end if;
    select l.finance_group_id into linked_group
      from public.shopping_lists l
     where l.id = new.list_id and l.deleted_at is null;
    if linked_group is null then
        return new;
    end if;
    if exists (select 1 from public.finance_groups g where g.id = linked_group and g.deleted_at is null) then
        insert into public.finance_group_members (group_id, user_id, role)
        values (linked_group, new.user_id, new.role)
        on conflict (group_id, user_id) do nothing;
    end if;
    return new;
end;
$$;

drop trigger if exists shopping_list_members_propagate_to_group on public.shopping_list_members;
create trigger shopping_list_members_propagate_to_group
    after insert on public.shopping_list_members
    for each row execute function public.propagate_list_member_to_group();

create or replace function public.propagate_group_member_to_lists()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if new.role = 'owner' then
        return new;
    end if;
    insert into public.shopping_list_members (list_id, user_id, role)
    select l.id, new.user_id, new.role
      from public.shopping_lists l
     where l.finance_group_id = new.group_id and l.deleted_at is null
    on conflict (list_id, user_id) do nothing;
    return new;
end;
$$;

drop trigger if exists finance_group_members_propagate_to_lists on public.finance_group_members;
create trigger finance_group_members_propagate_to_lists
    after insert on public.finance_group_members
    for each row execute function public.propagate_group_member_to_lists();

-- Nebenbefund beim Pruefen der Sperre oben: `owner_id` liess sich von jedem Bearbeiter
-- umschreiben, und die App schickt beim Hochladen immer die eigene Kennung -- wer eine fremde
-- Liste umbenannte, wurde auf dem Server ihr Eigentuemer. Den Eigentuemer bestimmt nur die
-- Uebergabe (`transfer_shopping_list_ownership`, `leave_shopping_list` -- beide rufen als der
-- bisherige Eigentuemer). Bewusst still statt laut: die Kennung ist kein Wunsch des Nutzers,
-- sondern eine Beigabe der Zeile, und die Umbenennung dahinter soll ankommen.
create or replace function public.keep_shopping_list_owner()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if new.owner_id <> old.owner_id and old.owner_id <> auth.uid() then
        new.owner_id := old.owner_id;
    end if;
    return new;
end;
$$;

drop trigger if exists shopping_lists_keep_owner on public.shopping_lists;
create trigger shopping_lists_keep_owner
    before update of owner_id on public.shopping_lists
    for each row execute function public.keep_shopping_list_owner();

notify pgrst, 'reload schema';

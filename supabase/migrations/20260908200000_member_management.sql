-- Mitglieder verwalten darf, wer die Liste besitzt -- gepruft ueber `is_list_owner`, damit auch
-- der Fall traegt, in dem die Mitgliedschaft des Eigentuemers fehlt.
drop policy if exists "Mitglieder verwalten" on public.shopping_list_members;
create policy "Mitglieder verwalten" on public.shopping_list_members
    for all using (public.is_list_owner(list_id))
    with check (public.is_list_owner(list_id));

-- Der Eigentuemer bleibt Eigentuemer: ihm die Rolle zu nehmen hinterliesse eine Liste, die
-- niemand mehr verwalten kann.
create or replace function public.protect_list_owner()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
    owner uuid;
begin
    select l.owner_id into owner from public.shopping_lists l where l.id = coalesce(new.list_id, old.list_id);

    if tg_op = 'DELETE' and old.user_id = owner then
        raise exception 'Der Eigentuemer kann nicht entfernt werden' using errcode = '42501';
    end if;
    if tg_op = 'UPDATE' and new.user_id = owner and new.role <> 'owner' then
        raise exception 'Der Eigentuemer behaelt seine Rolle' using errcode = '42501';
    end if;

    return coalesce(new, old);
end;
$$;

drop trigger if exists shopping_list_members_protect_owner on public.shopping_list_members;
create trigger shopping_list_members_protect_owner
    before update or delete on public.shopping_list_members
    for each row execute function public.protect_list_owner();

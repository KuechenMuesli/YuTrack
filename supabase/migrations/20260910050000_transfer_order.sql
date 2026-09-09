-- Die Uebergabe scheiterte an einer aelteren Sperre: `protect_list_owner` verbietet, der Zeile des
-- Eigentuemers eine andere Rolle als "owner" zu geben -- und genau das war der erste Schritt der
-- Uebergabe. Der Eigentuemer steht dabei in `shopping_lists.owner_id`, also entscheidet die
-- **Reihenfolge**, ob die Sperre greift.
--
-- Richtig ist: zuerst die Spalte an der Liste, dann die Rollen.
--   1. `owner_id` auf den neuen Eigentuemer -- ab hier zeigt `protect_list_owner` auf ihn.
--   2. Seine Zeile auf "owner" -- die Sperre laesst das zu, weil Zeile und `owner_id` nun passen.
--   3. Die eigene Zeile auf "admin" -- sie gehoert jetzt nicht mehr dem Eigentuemer.
--
-- Dass Schritt 2 und 3 trotzdem durch `guard_shopping_member_roles` kommen, liegt daran, dass
-- `is_list_owner` auch die Mitgliedszeile prueft: der Aufrufer steht dort bis Schritt 3 noch als
-- "owner" und gilt so lange als Eigentuemer. Wer diese Reihenfolge umstellt, bricht eine der
-- beiden Sperren -- sie sind gegenlaeufig.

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
        raise exception 'Der Eigentümer kann nicht entfernt werden' using errcode = '42501';
    end if;
    if tg_op = 'UPDATE' and new.user_id = owner and new.role <> 'owner' then
        raise exception 'Der Eigentümer behält seine Rolle' using errcode = '42501';
    end if;

    return coalesce(new, old);
end;
$$;

create or replace function public.transfer_shopping_list_ownership(target_list uuid, new_owner uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
begin
    if not public.is_list_owner(target_list) then
        raise exception 'Nur der Eigentümer kann übergeben' using errcode = '42501';
    end if;
    if new_owner = auth.uid() then
        return new_owner;
    end if;
    if not exists (
        select 1 from public.shopping_list_members m
        where m.list_id = target_list and m.user_id = new_owner
    ) then
        raise exception 'Diese Person gehört nicht zur Liste' using errcode = 'P0002';
    end if;

    update public.shopping_lists
       set owner_id = new_owner
     where id = target_list;

    update public.shopping_list_members
       set role = 'owner'
     where list_id = target_list and user_id = new_owner;

    update public.shopping_list_members
       set role = 'admin'
     where list_id = target_list and user_id = auth.uid();

    return (select l.owner_id from public.shopping_lists l where l.id = target_list);
end;
$$;

notify pgrst, 'reload schema';

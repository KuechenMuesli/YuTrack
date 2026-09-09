-- Das Loeschen des Kontos scheiterte an den eigenen Sperren. `delete from auth.users` kaskadiert
-- in `shopping_list_members`, und dort steht `protect_list_owner`: sie verbietet, den Eigentuemer
-- aus seiner Liste zu nehmen. Beim Loeschen des Kontos ist genau das aber die Absicht -- die
-- Liste geht ohnehin mit.
--
-- Der Ausweg ist eine Kennzeichnung fuer die Dauer der Transaktion. `set_config(..., true)` gilt
-- nur bis zum Ende der Transaktion und kann nicht in eine andere Sitzung durchschlagen; ein
-- Aufraeumen von Hand braucht es nicht. Beide Sperren fragen sie ab, bevor sie urteilen.
create or replace function public.is_deleting_account()
returns boolean
language sql
stable
as $$
    select coalesce(current_setting('yutrack.deleting_account', true), '') = 'on';
$$;

create or replace function public.protect_list_owner()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
    owner uuid;
    tombstoned boolean;
begin
    if public.is_deleting_account() then
        return coalesce(new, old);
    end if;

    select l.owner_id, l.deleted_at is not null into owner, tombstoned
      from public.shopping_lists l
     where l.id = coalesce(new.list_id, old.list_id);

    if tombstoned then
        return coalesce(new, old);
    end if;

    if tg_op = 'DELETE' and old.user_id = owner then
        raise exception 'Der Eigentümer kann nicht entfernt werden' using errcode = '42501';
    end if;
    if tg_op = 'UPDATE' and new.user_id = owner and new.role <> 'owner' then
        raise exception 'Der Eigentümer behält seine Rolle' using errcode = '42501';
    end if;

    return coalesce(new, old);
end;
$$;

create or replace function public.guard_shopping_member_roles()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if public.is_deleting_account() then
        if tg_op = 'DELETE' then
            return old;
        end if;
        return new;
    end if;

    if tg_op in ('INSERT', 'UPDATE') then
        if new.role = 'owner' and not public.is_list_owner(new.list_id) then
            raise exception 'Den Eigentümer bestimmt nur die Übergabe' using errcode = '42501';
        end if;
    end if;

    if tg_op in ('UPDATE', 'DELETE') then
        if old.role = 'owner' and not public.is_list_owner(old.list_id) then
            raise exception 'Die Rolle des Eigentümers ändert nur er selbst' using errcode = '42501';
        end if;
    end if;

    if tg_op = 'DELETE' then
        return old;
    end if;
    return new;
end;
$$;

-- Dateien haengen an keinem Fremdschluessel und gehen sonst nie weg. `owner` ist in neueren
-- Fassungen von Storage leer -- deshalb zusaetzlich `owner_id` und, weil das immer noch nicht
-- alles trifft, der Ordner im Pfad: Profilbild und Belege liegen unter der Nutzerkennung,
-- Artikelbilder unter der Liste.
create or replace function public.delete_own_account()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
    caller uuid := auth.uid();
begin
    if caller is null then
        raise exception 'Nicht angemeldet' using errcode = '42501';
    end if;

    perform set_config('yutrack.deleting_account', 'on', true);

    delete from storage.objects
     where owner = caller
        or owner_id = caller::text
        or (
            bucket_id in ('profile-photos', 'finance-attachments')
            and (storage.foldername(name))[1] = caller::text
        )
        or (
            bucket_id = 'shopping-item-images'
            and (storage.foldername(name))[1] in (
                select l.id::text from public.shopping_lists l where l.owner_id = caller
            )
        );

    delete from auth.users where id = caller;
end;
$$;

revoke all on function public.delete_own_account() from public;
grant execute on function public.delete_own_account() to authenticated;

notify pgrst, 'reload schema';

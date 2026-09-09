-- Verlassen ging serverseitig gar nicht: seit den Admin-Rollen darf nur ein Admin an
-- `shopping_list_members` schreiben, ein Bearbeiter also nicht einmal die eigene Zeile loeschen.
-- Die Richtlinie filtert das still weg -- die Anfrage kommt als Erfolg zurueck und hat nichts
-- getan. Genau deshalb liegt das Verlassen jetzt in einer Funktion mit erhoehten Rechten, wie das
-- Annehmen einer Einladung auch.
--
-- Sie regelt zugleich die Nachfolge: geht der Eigentuemer, uebernimmt ein Admin, sonst irgendein
-- Mitglied. Geht der Letzte, wird die Liste zum Grabstein -- vorher nicht.

-- Eine geloeschte Liste braucht keinen Eigentuemer mehr. Ohne diese Ausnahme laesst sich die
-- letzte Mitgliedszeile nicht entfernen, und das Verlassen bliebe genau im letzten Fall stecken.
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

create or replace function public.leave_shopping_list(target_list uuid)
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
        select 1 from public.shopping_list_members m
        where m.list_id = target_list and m.user_id = auth.uid()
    ) then
        -- Schon draussen. Kein Fehler: das Ergebnis ist genau das gewuenschte.
        return true;
    end if;

    select count(*) into remaining
      from public.shopping_list_members m
     where m.list_id = target_list and m.user_id <> auth.uid();

    if remaining = 0 then
        -- Der Letzte macht das Licht aus. `owner_id` zeigt vorher auf den Aufrufer, damit die
        -- Sperre gegen fremdes Loeschen ihn durchlaesst.
        update public.shopping_lists
           set owner_id = auth.uid()
         where id = target_list;

        update public.shopping_lists
           set deleted_at = now()
         where id = target_list;

        delete from public.shopping_list_members
         where list_id = target_list and user_id = auth.uid();
        return true;
    end if;

    if public.is_list_owner(target_list) then
        -- Ein Admin zuerst, sonst irgendwer -- innerhalb einer Stufe zufaellig, damit nicht
        -- immer dieselbe Person die Liste erbt.
        select m.user_id into successor
          from public.shopping_list_members m
         where m.list_id = target_list and m.user_id <> auth.uid()
         order by case m.role when 'admin' then 0 when 'editor' then 1 else 2 end, random()
         limit 1;

        -- Dieselbe Reihenfolge wie bei der Uebergabe, und aus demselben Grund: erst die Spalte,
        -- dann die Zeile des Nachfolgers. Andersherum weist `protect_list_owner` sie ab.
        update public.shopping_lists
           set owner_id = successor
         where id = target_list;

        update public.shopping_list_members
           set role = 'owner'
         where list_id = target_list and user_id = successor;
    end if;

    delete from public.shopping_list_members
     where list_id = target_list and user_id = auth.uid();

    return true;
end;
$$;

notify pgrst, 'reload schema';

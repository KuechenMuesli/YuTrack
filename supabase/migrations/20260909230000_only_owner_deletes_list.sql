-- Eine geteilte Liste zu verlassen und sie zu loeschen sind zwei verschiedene Dinge. Bisher war
-- es dasselbe: wer bearbeiten darf, durfte auch `deleted_at` setzen -- und damit war die Liste
-- fuer alle weg, auch fuer den Eigentuemer.
--
-- Die Richtlinie allein reicht dafuer nicht: sie kennt keine Spalten, und ein Bearbeiter muss
-- Name, Emoji und Kategorien aendern duerfen. Ein Spaltenrecht reicht auch nicht, denn es haengt
-- nicht an der Zeile -- der Eigentuemer muss ja loeschen koennen. Bleibt der Trigger.
create or replace function public.guard_shopping_list_deletion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if new.deleted_at is distinct from old.deleted_at
       and new.deleted_at is not null
       and not public.is_list_owner(new.id) then
        raise exception 'Nur der Eigentuemer kann eine Liste loeschen'
            using errcode = '42501';
    end if;
    return new;
end;
$$;

drop trigger if exists shopping_lists_guard_deletion on public.shopping_lists;
create trigger shopping_lists_guard_deletion
    before update on public.shopping_lists
    for each row execute function public.guard_shopping_list_deletion();

-- Bewusst laut statt still: ein aelteres Geraet, das eine fremde Liste loeschen will, bekommt
-- eine Abfuhr und meldet sie als fehlgeschlagenen Abgleich. Still ignoriert saehe wie ein
-- gelungener Abgleich aus -- und beim naechsten Blick waere die Liste doch weg.

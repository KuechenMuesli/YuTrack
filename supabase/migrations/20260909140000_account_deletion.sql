-- Ein Konto muss sich aus der App heraus loeschen lassen -- der App Store verlangt das, sobald
-- man sich registrieren kann.
--
-- `security definer`, weil `auth.users` niemandem sonst gehoert: der Aufrufer darf seine eigene
-- Zeile dort nicht anruehren. Geloescht wird ausschliesslich `auth.uid()`, also der Aufrufer
-- selbst; alles andere haengt per `on delete cascade` daran und geht mit.
--
-- Die Dateien in Storage haengen **nicht** am Fremdschluessel und muessen von Hand weg. Sonst
-- bliebe das Profilbild eines geloeschten Kontos liegen, und niemand koennte es je entfernen.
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
        raise exception 'Nicht angemeldet';
    end if;

    delete from storage.objects where owner = caller;
    delete from auth.users where id = caller;
end;
$$;

revoke all on function public.delete_own_account() from public;
grant execute on function public.delete_own_account() to authenticated;

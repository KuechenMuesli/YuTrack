-- Storage laesst kein `delete` auf `storage.objects` mehr zu: "Direct deletion from storage
-- tables is not allowed. Use the Storage API instead." Das Aufraeumen der Dateien gehoert damit
-- nicht mehr hierher -- die App raeumt vor dem Aufruf ueber die Storage-API auf, und diese
-- Funktion loescht nur noch das Konto.
--
-- Die Kennzeichnung fuer die Dauer der Transaktion bleibt: ohne sie blockt `protect_list_owner`
-- die Kaskade in `shopping_list_members`.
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

    delete from auth.users where id = caller;
end;
$$;

revoke all on function public.delete_own_account() from public;
grant execute on function public.delete_own_account() to authenticated;

notify pgrst, 'reload schema';

-- Zwei Fehler in der Einladung.
--
-- Erstens hiess der Parameter wie die Spalte: in `values (code, ...)` ist nicht mehr zu
-- erkennen, ob die Spalte oder der Parameter gemeint ist. PL/pgSQL bricht so etwas ab.
--
-- Zweitens haengt das Recht zu Einladen an der Mitgliedschaft, und die entsteht nur ueber den
-- Trigger beim **Einfuegen** einer Liste. Wird eine Liste per Upsert angelegt und dabei zur
-- Aktualisierung, feuert kein Insert-Trigger -- der Eigentuemer stand dann nicht in der eigenen
-- Mitgliederliste und durfte zu seiner eigenen Liste niemanden einladen.

drop function if exists public.create_shopping_invite(uuid, text, text);

-- Nachtrag fuer alles, was schon da ist: jede Liste bekommt ihren Eigentuemer als Mitglied.
insert into public.shopping_list_members (list_id, user_id, role)
select l.id, l.owner_id, 'owner'
from public.shopping_lists l
where not exists (
    select 1 from public.shopping_list_members m
    where m.list_id = l.id and m.user_id = l.owner_id
)
on conflict (list_id, user_id) do update set role = 'owner';

-- Der Eigentuemer zaehlt ab jetzt auch dann, wenn die Mitgliedschaft fehlt: die Spalte
-- `owner_id` ist die Wahrheit, die Mitgliedschaft nur ihre Abbildung.
create or replace function public.is_list_owner(target uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
    select exists (
        select 1 from public.shopping_lists l
        where l.id = target and l.owner_id = auth.uid()
    ) or exists (
        select 1 from public.shopping_list_members m
        where m.list_id = target and m.user_id = auth.uid() and m.role = 'owner'
    );
$$;

create or replace function public.create_shopping_invite(target_list uuid, invite_role text, invite_code text)
returns text
language plpgsql
security definer
set search_path = public
as $$
begin
    if not public.is_list_owner(target_list) then
        raise exception 'Nur der Eigentuemer kann einladen' using errcode = '42501';
    end if;
    if invite_role not in ('editor', 'viewer') then
        raise exception 'Unbekannte Rolle' using errcode = '22023';
    end if;

    -- Die eigene Mitgliedschaft nachtragen, falls sie fehlt: sonst sieht der Eigentuemer seine
    -- Liste nach dem naechsten Abgleich selbst nicht mehr, denn die Artikel-Richtlinien fragen
    -- ausschliesslich die Mitgliedschaft ab.
    insert into public.shopping_list_members (list_id, user_id, role)
    values (target_list, auth.uid(), 'owner')
    on conflict (list_id, user_id) do update set role = 'owner';

    insert into public.shopping_list_invites (code, list_id, role, created_by)
    values (invite_code, target_list, invite_role, auth.uid());

    return invite_code;
end;
$$;

drop policy if exists "Einladungen des Eigentuemers" on public.shopping_list_invites;
create policy "Einladungen des Eigentuemers" on public.shopping_list_invites
    for all using (public.is_list_owner(list_id))
    with check (public.is_list_owner(list_id));

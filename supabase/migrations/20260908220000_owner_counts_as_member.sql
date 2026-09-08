-- Der Eigentuemer zaehlt ueberall als Mitglied, nicht nur bei den Listen.
--
-- Die Listen-Richtlinien pruefen "owner_id = auth.uid() oder Mitglied", die Artikel-Richtlinien
-- nur die Mitgliedschaft. Fehlt dem Eigentuemer die Mitgliedszeile -- etwa weil eine Liste per
-- Upsert zur Aktualisierung wurde oder das Eigentum spaeter umgeschrieben wurde --, darf er seine
-- eigene Liste anlegen und aendern, ihre Artikel aber weder lesen noch schreiben. Von aussen
-- sieht das aus, als kaeme nur beim Eigentuemer nichts an.
--
-- Statt jede Richtlinie einzeln zu erweitern, zieht die Antwort an eine Stelle: wer die Liste
-- besitzt, ist Mitglied. Die Mitgliedszeile bleibt trotzdem noetig, denn aus ihr liest die App,
-- wer zu einer Liste gehoert -- deshalb der Nachtrag darunter.

create or replace function public.is_list_member(target uuid, minimum_role text default 'viewer')
returns boolean
language sql
security definer
set search_path = public
as $$
    select exists (
        select 1 from public.shopping_lists l
        where l.id = target and l.owner_id = auth.uid()
    ) or exists (
        select 1
        from public.shopping_list_members m
        where m.list_id = target
          and m.user_id = auth.uid()
          and case minimum_role
                  when 'owner' then m.role = 'owner'
                  when 'editor' then m.role in ('owner', 'editor')
                  else true
              end
    );
$$;

-- Nachtrag fuer alles, was schon da ist: jede Liste bekommt ihren Eigentuemer als Mitglied.
-- Wiederholbar, und es korrigiert auch eine Rolle, die nach einem Eigentuemerwechsel falsch steht.
insert into public.shopping_list_members (list_id, user_id, role)
select l.id, l.owner_id, 'owner'
from public.shopping_lists l
where l.deleted_at is null
on conflict (list_id, user_id) do update set role = 'owner';

-- Wer nicht mehr Eigentuemer ist, behaelt die Rolle nicht: sonst haette eine Liste zwei.
update public.shopping_list_members m
set role = 'editor'
from public.shopping_lists l
where m.list_id = l.id and m.role = 'owner' and m.user_id <> l.owner_id;

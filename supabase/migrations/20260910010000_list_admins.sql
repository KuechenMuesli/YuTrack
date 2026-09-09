-- Eine dritte Stufe zwischen Eigentuemer und Bearbeiter: ein **Admin** darf alles, was der
-- Eigentuemer darf, ausser der Liste ihren Eigentuemer nehmen -- also einladen, Mitglieder
-- verwalten, Name, Symbol und Layout aendern. Loeschen bleibt beim Eigentuemer.

alter table public.shopping_list_members
    drop constraint if exists shopping_list_members_role_check;

alter table public.shopping_list_members
    add constraint shopping_list_members_role_check
    check (role in ('owner', 'admin', 'editor', 'viewer'));

-- Die Rangfolge steht an genau einer Stelle. Eine unbekannte Rolle faellt nach unten durch, nie
-- nach oben: was der Server nicht kennt, darf nichts.
create or replace function public.is_list_member(target uuid, minimum_role text default 'viewer')
returns boolean
language sql
security definer
set search_path = public
as $$
    select exists (
        select 1
        from public.shopping_list_members m
        where m.list_id = target
          and m.user_id = auth.uid()
          and case minimum_role
                  when 'owner' then m.role = 'owner'
                  when 'admin' then m.role in ('owner', 'admin')
                  when 'editor' then m.role in ('owner', 'admin', 'editor')
                  else true
              end
    );
$$;

create or replace function public.is_list_admin(target uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
    select public.is_list_owner(target) or public.is_list_member(target, 'admin');
$$;

-- Mitglieder verwalten duerfen jetzt auch Admins. Was sie **nicht** duerfen, steht im Trigger
-- darunter: an die Zeile des Eigentuemers kommt nur der Eigentuemer selbst, und die Rolle
-- "owner" laesst sich ueberhaupt nur ueber die Uebergabe vergeben.
drop policy if exists "Mitglieder verwalten" on public.shopping_list_members;
create policy "Mitglieder verwalten" on public.shopping_list_members
    for all using (public.is_list_admin(list_id))
    with check (public.is_list_admin(list_id));

create or replace function public.guard_shopping_member_roles()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    -- Getrennt geschachtelt statt in einer Bedingung: bei DELETE ist `new` nicht belegt, bei
    -- INSERT ist es `old` -- ein Zugriff auf das jeweils andere bricht die Funktion ab.
    if tg_op in ('INSERT', 'UPDATE') then
        -- Ohne diese Sperre setzt sich ein Admin selbst auf "owner", und die Liste hat zwei.
        if new.role = 'owner' and not public.is_list_owner(new.list_id) then
            raise exception 'Den Eigentuemer bestimmt nur die Uebergabe' using errcode = '42501';
        end if;
    end if;

    if tg_op in ('UPDATE', 'DELETE') then
        -- Und ohne diese entzieht ein Admin dem Eigentuemer seine Liste.
        if old.role = 'owner' and not public.is_list_owner(old.list_id) then
            raise exception 'Die Rolle des Eigentuemers aendert nur er selbst' using errcode = '42501';
        end if;
    end if;

    if tg_op = 'DELETE' then
        return old;
    end if;
    return new;
end;
$$;

drop trigger if exists shopping_list_members_guard_roles on public.shopping_list_members;
create trigger shopping_list_members_guard_roles
    before insert or update or delete on public.shopping_list_members
    for each row execute function public.guard_shopping_member_roles();

-- Einladen darf jetzt auch ein Admin.
create or replace function public.create_shopping_invite(target_list uuid, invite_role text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
    candidate text;
begin
    if not public.is_list_admin(target_list) then
        raise exception 'Dafuer fehlen dir die Rechte' using errcode = '42501';
    end if;
    if invite_role not in ('editor', 'viewer') then
        raise exception 'Unbekannte Rolle' using errcode = '22023';
    end if;

    update public.shopping_list_invites
       set revoked_at = now()
     where list_id = target_list and revoked_at is null;

    for attempt in 1..50 loop
        candidate := lpad((floor(random() * 1000000))::int::text, 6, '0');

        delete from public.shopping_list_invites
         where code = candidate
           and (expires_at < now() or revoked_at is not null);

        begin
            insert into public.shopping_list_invites (code, list_id, role, created_by)
            values (candidate, target_list, invite_role, auth.uid());
            return candidate;
        exception when unique_violation then
            null;
        end;
    end loop;

    raise exception 'Es liess sich kein freier Code finden' using errcode = 'P0004';
end;
$$;

-- Die Uebergabe laeuft als eine Funktion, weil sie zwei Dinge zugleich richtig stellen muss:
-- die Spalte `owner_id` an der Liste und die Rollen der beiden Beteiligten. Getrennt gemacht
-- gaebe es zwischendrin einen Zustand, in dem die Liste zwei Eigentuemer hat oder keinen.
--
-- Die Reihenfolge ist dabei nicht beliebig: die Mitgliederzeilen zuerst, solange der Aufrufer
-- noch Eigentuemer ist -- sonst weist der Trigger oben seine eigene Uebergabe ab.
create or replace function public.transfer_shopping_list_ownership(target_list uuid, new_owner uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
    if not public.is_list_owner(target_list) then
        raise exception 'Nur der Eigentuemer kann uebergeben' using errcode = '42501';
    end if;
    if new_owner = auth.uid() then
        return;
    end if;
    if not exists (
        select 1 from public.shopping_list_members m
        where m.list_id = target_list and m.user_id = new_owner
    ) then
        raise exception 'Diese Person gehoert nicht zur Liste' using errcode = 'P0002';
    end if;

    update public.shopping_list_members
       set role = 'admin'
     where list_id = target_list and user_id = auth.uid();

    update public.shopping_list_members
       set role = 'owner'
     where list_id = target_list and user_id = new_owner;

    update public.shopping_lists
       set owner_id = new_owner
     where id = target_list;
end;
$$;

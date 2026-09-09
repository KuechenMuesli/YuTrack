-- Meldungen, die der Nutzer liest, in richtigem Deutsch. Die ASCII-Schreibweise der frueheren
-- Migrationen war fuer Kommentare gedacht und ist dort auch in Ordnung -- in eine Fehlermeldung
-- gehoert sie nicht, und einen technischen Grund dafuer gibt es nicht: Postgres und PostgREST
-- reichen UTF-8 unveraendert durch.
--
-- Ausserdem gibt die Uebergabe jetzt zurueck, wem die Liste danach gehoert. Mit `returns void`
-- laesst sich ein stiller Nichtstun-Fall nicht von einem Erfolg unterscheiden -- die App kann so
-- nachsehen, statt es zu glauben.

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
        raise exception 'Nur der Eigentümer kann eine Liste löschen' using errcode = '42501';
    end if;
    return new;
end;
$$;

create or replace function public.guard_shopping_member_roles()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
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
        raise exception 'Dafür fehlen dir die Rechte' using errcode = '42501';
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

    raise exception 'Es ließ sich kein freier Code finden' using errcode = 'P0004';
end;
$$;

create or replace function public.accept_shopping_invite(invite_code text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
    invite public.shopping_list_invites;
    recent_failures int;
begin
    select count(*) into recent_failures
      from public.shopping_invite_attempts
     where user_id = auth.uid()
       and attempted_at > now() - interval '15 minutes';

    if recent_failures >= 10 then
        raise exception 'Zu viele Versuche. Warte ein paar Minuten.' using errcode = 'P0005';
    end if;

    select * into invite
      from public.shopping_list_invites
     where code = invite_code
       and revoked_at is null
       and expires_at > now();

    if not found then
        insert into public.shopping_invite_attempts (user_id) values (auth.uid());
        return null;
    end if;

    insert into public.shopping_list_members (list_id, user_id, role)
    values (invite.list_id, auth.uid(), invite.role)
    on conflict (list_id, user_id) do update set role = excluded.role;

    update public.shopping_list_invites
       set accepted_by = coalesce(accepted_by, auth.uid()),
           accepted_at = coalesce(accepted_at, now())
     where code = invite_code;

    delete from public.shopping_invite_attempts where user_id = auth.uid();

    return invite.list_id;
end;
$$;

-- Der Rueckgabetyp aendert sich, deshalb erst weg. `create or replace` kann das nicht.
drop function if exists public.transfer_shopping_list_ownership(uuid, uuid);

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

    -- Die Mitgliederzeilen zuerst, solange der Aufrufer noch Eigentuemer ist: sonst weist die
    -- Sperre in `guard_shopping_member_roles` seine eigene Uebergabe ab.
    update public.shopping_list_members
       set role = 'admin'
     where list_id = target_list and user_id = auth.uid();

    update public.shopping_list_members
       set role = 'owner'
     where list_id = target_list and user_id = new_owner;

    update public.shopping_lists
       set owner_id = new_owner
     where id = target_list;

    -- Wer die Liste danach besitzt, aus der Zeile gelesen und nicht aus dem Parameter: nur so
    -- sagt die Antwort etwas ueber das, was wirklich passiert ist.
    return (select l.owner_id from public.shopping_lists l where l.id = target_list);
end;
$$;

notify pgrst, 'reload schema';

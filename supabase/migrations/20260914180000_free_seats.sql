-- Plaetze fuer Personen ohne Pro -- in Einkaufslisten **und** Finanzgruppen nach derselben Regel:
-- je Mitglied mit YuTrack Pro koennen drei Personen ohne Pro mitmachen. Eine Liste mit einem
-- Pro-Mitglied traegt drei, mit zweien sechs. Wer eingeladen wird, braucht also kein Abo -- fuer
-- die Gruppen ist das neu, bisher war der ganze Finanzbereich bezahlt.
--
-- Zwei Stellen setzen die Regel durch:
--   * **Am Eingang**: ein Beitritt ohne Pro auf einen belegten Platz wird abgewiesen, mit
--     Meldung. Die Person sieht sofort, warum -- statt einer Liste, die sie nicht aendern darf.
--   * **Im Betrieb**: laeuft ein Abo aus oder kommen Mitglieder ueber eine verknuepfte Liste
--     herein, koennen mehr Personen ohne Pro drin sein, als Plaetze da sind. Dann werden **alle**
--     ohne Pro schreibgeschuetzt (`is_list_writable`, `is_group_writable`), bis wieder Platz ist.
--     Nicht nur die letzten: wer "zu viel" ist, liesse sich nicht fair bestimmen. Wer Pro hat,
--     schreibt weiter.
--
-- Die Regel loest die bisherige ab, nach der eine Liste am Abo ihres **Eigentuemers** hing: der
-- Eigentuemer ist jetzt ein Pro-Mitglied wie jedes andere. Anlegen bleibt bezahlt.
--
-- Solange `paid_features_enforced` aus ist, gilt jeder als Pro -- dann ist niemand "ohne Pro",
-- kein Platz belegt, und nichts davon greift.

create or replace function public.free_seats_per_pro_member()
returns int
language sql
immutable
as $$
    select 3;
$$;

create or replace function public.shopping_list_seats(target uuid)
returns table (pro_members int, taken int, capacity int)
language sql
security definer
stable
set search_path = public
as $$
    with members as (
        select public.is_pro_user(m.user_id) as is_pro
          from public.shopping_list_members m
         where m.list_id = target
    )
    select
        (count(*) filter (where is_pro))::int,
        (count(*) filter (where not is_pro))::int,
        (count(*) filter (where is_pro) * public.free_seats_per_pro_member())::int
      from members;
$$;

create or replace function public.finance_group_seats(target uuid)
returns table (pro_members int, taken int, capacity int)
language sql
security definer
stable
set search_path = public
as $$
    with members as (
        select public.is_pro_user(m.user_id) as is_pro
          from public.finance_group_members m
         where m.group_id = target
    )
    select
        (count(*) filter (where is_pro))::int,
        (count(*) filter (where not is_pro))::int,
        (count(*) filter (where is_pro) * public.free_seats_per_pro_member())::int
      from members;
$$;

create or replace function public.is_list_writable(list uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
    select public.is_pro_user(auth.uid())
        or (select s.taken <= s.capacity from public.shopping_list_seats(list) s);
$$;

create or replace function public.is_group_writable(target uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
    select public.is_pro_user(auth.uid())
        or (select s.taken <= s.capacity from public.finance_group_seats(target) s);
$$;

-- Was die App zeigt: fuer jede Liste und Gruppe, in der man ist, wie viele Plaetze es gibt und
-- wie viele belegt sind. Nur Zahlen -- wer davon Pro hat, bleibt Sache der Person.
create or replace function public.own_seats()
returns table (kind text, id uuid, pro_members int, taken int, capacity int)
language sql
security definer
stable
set search_path = public
as $$
    select 'list'::text, m.list_id, s.pro_members, s.taken, s.capacity
      from public.shopping_list_members m
      cross join lateral public.shopping_list_seats(m.list_id) s
     where m.user_id = auth.uid()
    union all
    select 'group'::text, m.group_id, s.pro_members, s.taken, s.capacity
      from public.finance_group_members m
      cross join lateral public.finance_group_seats(m.group_id) s
     where m.user_id = auth.uid();
$$;

-- Der Eingang: ohne Pro nur auf einen freien Platz. Wer schon drin ist, kommt immer durch --
-- ein zweiter Klick auf denselben Link darf nicht an der Regel scheitern.
create or replace function public.accept_shopping_invite(invite_code text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
    invite public.shopping_list_invites;
    recent_failures int;
    seats record;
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

    if not public.is_pro_user(auth.uid()) and not exists (
        select 1 from public.shopping_list_members m
        where m.list_id = invite.list_id and m.user_id = auth.uid()
    ) then
        select * into seats from public.shopping_list_seats(invite.list_id);
        if seats.taken >= seats.capacity then
            raise exception 'In dieser Liste ist kein Platz mehr frei: je Mitglied mit YuTrack Pro können drei Personen ohne Pro mitmachen.'
                using errcode = 'P0006';
        end if;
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

create or replace function public.accept_finance_group_invite(invite_code text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
    invite public.finance_group_invites;
    recent_failures int;
    seats record;
begin
    select count(*) into recent_failures
      from public.finance_group_invite_attempts
     where user_id = auth.uid() and attempted_at > now() - interval '15 minutes';
    if recent_failures >= 10 then
        raise exception 'Zu viele Versuche. Warte ein paar Minuten.' using errcode = 'P0005';
    end if;

    select * into invite
      from public.finance_group_invites
     where code = invite_code and revoked_at is null and expires_at > now();
    if not found then
        insert into public.finance_group_invite_attempts (user_id) values (auth.uid());
        return null;
    end if;

    if not public.is_pro_user(auth.uid()) and not exists (
        select 1 from public.finance_group_members m
        where m.group_id = invite.group_id and m.user_id = auth.uid()
    ) then
        select * into seats from public.finance_group_seats(invite.group_id);
        if seats.taken >= seats.capacity then
            raise exception 'In dieser Gruppe ist kein Platz mehr frei: je Mitglied mit YuTrack Pro können drei Personen ohne Pro mitmachen.'
                using errcode = 'P0006';
        end if;
    end if;

    insert into public.finance_group_members (group_id, user_id, role)
    values (invite.group_id, auth.uid(), invite.role)
    on conflict (group_id, user_id) do nothing;

    update public.finance_group_invites
       set accepted_by = coalesce(accepted_by, auth.uid()),
           accepted_at = coalesce(accepted_at, now())
     where code = invite_code;

    delete from public.finance_group_invite_attempts where user_id = auth.uid();
    return invite.group_id;
end;
$$;

-- Gruppen anlegen bleibt bezahlt, wie bei den Listen. Mitmachen nicht mehr.
drop policy if exists "Gruppen anlegen" on public.finance_groups;
create policy "Gruppen anlegen" on public.finance_groups
    for insert with check (owner_id = auth.uid() and public.is_pro_user(auth.uid()));

-- Schreiben in einer Gruppe nur mit Platz -- dieselbe Stelle wie bei den Artikeln der Listen.
-- Lesen bleibt frei, und Verlassen laeuft ohnehin an den Richtlinien vorbei.
drop policy if exists "Gruppenbuchungen schreiben" on public.finance_group_transactions;
create policy "Gruppenbuchungen schreiben" on public.finance_group_transactions
    for insert with check (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id));
drop policy if exists "Gruppenbuchungen aendern" on public.finance_group_transactions;
create policy "Gruppenbuchungen aendern" on public.finance_group_transactions
    for update using (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id))
    with check (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id));

drop policy if exists "Gruppenanteile schreiben" on public.finance_group_shares;
create policy "Gruppenanteile schreiben" on public.finance_group_shares
    for insert with check (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id));
drop policy if exists "Gruppenanteile aendern" on public.finance_group_shares;
create policy "Gruppenanteile aendern" on public.finance_group_shares
    for update using (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id))
    with check (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id));

drop policy if exists "Gruppenkategorien schreiben" on public.finance_group_categories;
create policy "Gruppenkategorien schreiben" on public.finance_group_categories
    for insert with check (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id));
drop policy if exists "Gruppenkategorien aendern" on public.finance_group_categories;
create policy "Gruppenkategorien aendern" on public.finance_group_categories
    for update using (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id))
    with check (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id));

drop policy if exists "Gruppenbelege schreiben" on public.finance_group_attachments;
create policy "Gruppenbelege schreiben" on public.finance_group_attachments
    for insert with check (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id));
drop policy if exists "Gruppenbelege aendern" on public.finance_group_attachments;
create policy "Gruppenbelege aendern" on public.finance_group_attachments
    for update using (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id))
    with check (public.is_group_member(group_id, 'editor') and public.is_group_writable(group_id));

notify pgrst, 'reload schema';

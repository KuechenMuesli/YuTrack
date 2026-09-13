-- Gruppen bekommen eigene Kategorien und Belege.
--
-- Kategorien sind gemeinsam: alle Mitglieder sehen dieselbe Kachel mit demselben Symbol. Bisher
-- waehlte jeder aus seinen eigenen, und die anderen sahen nur einen Namen. Wie eine
-- Gruppenkategorie in den eigenen Finanzen heisst, sagt weiterhin `finance_group_category_rules`.
--
-- Belege liegen in einem eigenen Eimer unter der Gruppe (`<group_id>/<attachment_id>`), damit
-- die Berechtigung im Pfad steht -- dieselbe Machart wie die Artikelbilder der Listen.

create table if not exists public.finance_group_categories (
    id uuid primary key,
    group_id uuid not null references public.finance_groups on delete cascade,
    name text not null default '',
    emoji text not null default '',
    sort_order integer not null default 0,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create index if not exists finance_group_categories_group_idx
    on public.finance_group_categories (group_id, deleted_at);

create table if not exists public.finance_group_attachments (
    id uuid primary key,
    transaction_id uuid not null references public.finance_group_transactions on delete cascade,
    group_id uuid not null references public.finance_groups on delete cascade,
    created_by uuid references auth.users on delete set null,
    file_name text not null default '',
    type_identifier text not null default '',
    storage_path text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create index if not exists finance_group_attachments_group_idx
    on public.finance_group_attachments (group_id, deleted_at);

drop trigger if exists finance_group_categories_touch on public.finance_group_categories;
create trigger finance_group_categories_touch before update on public.finance_group_categories
    for each row execute function public.touch_updated_at();

drop trigger if exists finance_group_attachments_touch on public.finance_group_attachments;
create trigger finance_group_attachments_touch before update on public.finance_group_attachments
    for each row execute function public.touch_updated_at();

alter table public.finance_group_categories enable row level security;
alter table public.finance_group_attachments enable row level security;

-- Lesen alle Mitglieder, schreiben Bearbeiter -- wer buchen darf, darf auch eine Kategorie
-- anlegen und einen Beleg anhaengen.
drop policy if exists "Gruppenkategorien lesen" on public.finance_group_categories;
create policy "Gruppenkategorien lesen" on public.finance_group_categories
    for select using (public.is_group_member(group_id));
drop policy if exists "Gruppenkategorien schreiben" on public.finance_group_categories;
create policy "Gruppenkategorien schreiben" on public.finance_group_categories
    for insert with check (public.is_group_member(group_id, 'editor'));
drop policy if exists "Gruppenkategorien aendern" on public.finance_group_categories;
create policy "Gruppenkategorien aendern" on public.finance_group_categories
    for update using (public.is_group_member(group_id, 'editor')) with check (public.is_group_member(group_id, 'editor'));

drop policy if exists "Gruppenbelege lesen" on public.finance_group_attachments;
create policy "Gruppenbelege lesen" on public.finance_group_attachments
    for select using (public.is_group_member(group_id));
drop policy if exists "Gruppenbelege schreiben" on public.finance_group_attachments;
create policy "Gruppenbelege schreiben" on public.finance_group_attachments
    for insert with check (public.is_group_member(group_id, 'editor'));
drop policy if exists "Gruppenbelege aendern" on public.finance_group_attachments;
create policy "Gruppenbelege aendern" on public.finance_group_attachments
    for update using (public.is_group_member(group_id, 'editor')) with check (public.is_group_member(group_id, 'editor'));

insert into storage.buckets (id, name, public)
values ('finance-group-attachments', 'finance-group-attachments', false)
on conflict (id) do nothing;

drop policy if exists "Gruppenbelege Dateien lesen" on storage.objects;
create policy "Gruppenbelege Dateien lesen" on storage.objects
    for select using (
        bucket_id = 'finance-group-attachments'
        and public.is_group_member(((storage.foldername(name))[1])::uuid)
    );

drop policy if exists "Gruppenbelege Dateien schreiben" on storage.objects;
create policy "Gruppenbelege Dateien schreiben" on storage.objects
    for insert with check (
        bucket_id = 'finance-group-attachments'
        and public.is_group_member(((storage.foldername(name))[1])::uuid, 'editor')
    );

drop policy if exists "Gruppenbelege Dateien ersetzen" on storage.objects;
create policy "Gruppenbelege Dateien ersetzen" on storage.objects
    for update using (
        bucket_id = 'finance-group-attachments'
        and public.is_group_member(((storage.foldername(name))[1])::uuid, 'editor')
    );

drop policy if exists "Gruppenbelege Dateien loeschen" on storage.objects;
create policy "Gruppenbelege Dateien loeschen" on storage.objects
    for delete using (
        bucket_id = 'finance-group-attachments'
        and public.is_group_member(((storage.foldername(name))[1])::uuid, 'editor')
    );

-- Mit dem Konto gehen die eigenen Gruppen (Fremdschluessel auf den Eigentuemer) -- ihre Belege
-- muessen mit, sonst bleiben sie als Dateien ohne Zeile liegen.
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
        )
        or (
            bucket_id = 'finance-group-attachments'
            and (storage.foldername(name))[1] in (
                select g.id::text from public.finance_groups g where g.owner_id = caller
            )
        );

    delete from auth.users where id = caller;
end;
$$;

revoke all on function public.delete_own_account() from public;
grant execute on function public.delete_own_account() to authenticated;

notify pgrst, 'reload schema';

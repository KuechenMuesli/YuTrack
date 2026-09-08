-- Profilbilder liegen in Storage, der Pfad steht im Profil. Wie ueberall: die Datei traegt die
-- Nutzerkennung voran, und verglichen wird als `uuid` -- ein Textvergleich waere wegen der
-- Schreibweise von `uuidString` nie wahr.

alter table public.profiles
    add column if not exists avatar_path text,
    add column if not exists avatar_color_slot_dummy int;

alter table public.profiles
    drop column if exists avatar_color_slot_dummy;

insert into storage.buckets (id, name, public)
values ('profile-photos', 'profile-photos', false)
on conflict (id) do nothing;

-- Sichtbar ist das eigene Bild und das von Leuten, mit denen man eine Liste teilt -- dieselbe
-- Grenze wie beim Profil selbst. Ein Verzeichnis aller Gesichter waere etwas anderes.
create or replace function public.shares_list_with(other uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
    select other = auth.uid() or exists (
        select 1
        from public.shopping_list_members mine
        join public.shopping_list_members theirs on theirs.list_id = mine.list_id
        where mine.user_id = auth.uid() and theirs.user_id = other
    );
$$;

drop policy if exists "Profilbilder lesen" on storage.objects;
create policy "Profilbilder lesen" on storage.objects
    for select using (
        bucket_id = 'profile-photos'
        and public.shares_list_with(((storage.foldername(name))[1])::uuid)
    );

drop policy if exists "Eigenes Profilbild schreiben" on storage.objects;
create policy "Eigenes Profilbild schreiben" on storage.objects
    for insert with check (
        bucket_id = 'profile-photos'
        and ((storage.foldername(name))[1])::uuid = auth.uid()
    );

drop policy if exists "Eigenes Profilbild ersetzen" on storage.objects;
create policy "Eigenes Profilbild ersetzen" on storage.objects
    for update using (
        bucket_id = 'profile-photos'
        and ((storage.foldername(name))[1])::uuid = auth.uid()
    );

drop policy if exists "Eigenes Profilbild loeschen" on storage.objects;
create policy "Eigenes Profilbild loeschen" on storage.objects
    for delete using (
        bucket_id = 'profile-photos'
        and ((storage.foldername(name))[1])::uuid = auth.uid()
    );

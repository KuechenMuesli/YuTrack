-- Artikelbilder liegen in Storage, nicht in der Tabelle. Ein Bild in einer Spalte laedt bei jeder
-- Abfrage mit, auch wenn nur der Name gebraucht wird -- und die Liste wird alle acht Sekunden
-- abgefragt.
--
-- Der Pfad ist `<list_id>/<item_id>`: damit steht die Berechtigung im Namen. Die Richtlinien
-- lesen den ersten Abschnitt und fragen dieselbe Funktion wie ueberall sonst.

insert into storage.buckets (id, name, public)
values ('shopping-item-images', 'shopping-item-images', false)
on conflict (id) do nothing;

alter table public.shopping_items
    add column if not exists image_path text;

drop policy if exists "Artikelbilder lesen" on storage.objects;
create policy "Artikelbilder lesen" on storage.objects
    for select using (
        bucket_id = 'shopping-item-images'
        and public.is_list_member(((storage.foldername(name))[1])::uuid)
    );

drop policy if exists "Artikelbilder schreiben" on storage.objects;
create policy "Artikelbilder schreiben" on storage.objects
    for insert with check (
        bucket_id = 'shopping-item-images'
        and public.is_list_member(((storage.foldername(name))[1])::uuid, 'editor')
    );

drop policy if exists "Artikelbilder ersetzen" on storage.objects;
create policy "Artikelbilder ersetzen" on storage.objects
    for update using (
        bucket_id = 'shopping-item-images'
        and public.is_list_member(((storage.foldername(name))[1])::uuid, 'editor')
    );

drop policy if exists "Artikelbilder loeschen" on storage.objects;
create policy "Artikelbilder loeschen" on storage.objects
    for delete using (
        bucket_id = 'shopping-item-images'
        and public.is_list_member(((storage.foldername(name))[1])::uuid, 'editor')
    );

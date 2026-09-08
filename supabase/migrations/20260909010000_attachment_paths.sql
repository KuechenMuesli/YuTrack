-- Der Vergleich lief ueber Text, und `UUID.uuidString` ist in Swift gross geschrieben, waehrend
-- `auth.uid()::text` klein zurueckkommt. Damit war die Bedingung nie wahr: jeder Upload und jeder
-- Download eines Belegs wurde abgewiesen -- die Zeile kam an, die Datei nie.
--
-- Als `uuid` verglichen spielt die Schreibweise keine Rolle. Bei den Artikelbildern steht es
-- zufaellig schon so, deshalb sind die nie aufgefallen.

drop policy if exists "Eigene Belege select" on storage.objects;
drop policy if exists "Eigene Belege insert" on storage.objects;
drop policy if exists "Eigene Belege update" on storage.objects;
drop policy if exists "Eigene Belege delete" on storage.objects;

create policy "Eigene Belege select" on storage.objects
    for select using (
        bucket_id = 'finance-attachments'
        and ((storage.foldername(name))[1])::uuid = auth.uid()
    );

create policy "Eigene Belege insert" on storage.objects
    for insert with check (
        bucket_id = 'finance-attachments'
        and ((storage.foldername(name))[1])::uuid = auth.uid()
    );

create policy "Eigene Belege update" on storage.objects
    for update using (
        bucket_id = 'finance-attachments'
        and ((storage.foldername(name))[1])::uuid = auth.uid()
    );

create policy "Eigene Belege delete" on storage.objects
    for delete using (
        bucket_id = 'finance-attachments'
        and ((storage.foldername(name))[1])::uuid = auth.uid()
    );

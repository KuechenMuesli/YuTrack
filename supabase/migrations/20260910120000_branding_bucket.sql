-- Ein Bild in einer E-Mail braucht eine Adresse, die jeder Mail-Client ohne Anmeldung erreicht.
-- Ein `data:`-Bild waere die Alternative, wird aber von Gmail und Outlook entfernt -- dort saehe
-- man dann ein kaputtes Bild statt eines Logos. Deshalb ein oeffentlicher Eimer.
--
-- Oeffentlich heisst hier wirklich oeffentlich: der Inhalt ist das Logo, nichts sonst. Nichts,
-- was zu einem Konto gehoert, gehoert hier hinein.
insert into storage.buckets (id, name, public)
values ('branding', 'branding', true)
on conflict (id) do update set public = true;

-- Hochladen darf nur, wer den Dienstschluessel hat -- also die Kommandozeile, nicht die App.
-- Deshalb steht hier keine Schreibrichtlinie: ohne sie kommt `authenticated` nicht hinein, und
-- `service_role` umgeht die Richtlinien ohnehin.
drop policy if exists "Branding lesen" on storage.objects;
create policy "Branding lesen" on storage.objects
    for select using (bucket_id = 'branding');

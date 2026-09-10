-- `tag_filters` steht schon in `20260910090000_transaction_tags.sql`, ist auf dem Projekt aber nie
-- angelegt worden: die Migration war zum Zeitpunkt des Push nur die halbe -- `transactions.tags`
-- war drin, der Teil fuer die Budgets kam danach dazu. `supabase db push` geht nach der Version,
-- nicht nach dem Inhalt, und ueberspringt eine bereits vermerkte Datei. Deshalb hier noch einmal
-- als eigene Migration; eine angewendete nachtraeglich zu aendern wirkt nie.
--
-- Ohne die Spalte scheiterte in der App das *Dekodieren* der Antwort, und `fetched` bricht danach
-- still ab: Budgets kamen auf keinem zweiten Geraet mehr an, und hochgeladen wurde auch nichts
-- mehr -- die Zeilen auf dem Server standen seitdem still.
alter table public.finance_budgets
    add column if not exists tag_filters text not null default '';

notify pgrst, 'reload schema';

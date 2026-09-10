-- Was an einer wiederkehrenden Buchung haengt, haengt an jeder ihrer Instanzen: die Schlagworte
-- beschreiben, was hier wiederkehrt, und ein Vertrag als Beleg gehoert zu jedem Monat.
--
-- `tags` an der Vorlage, wie `reminder_lead_times` als eine Zeichenkette -- die App fuehrt sie
-- ebenso (`FinanceTagList`), und der Abgleich reicht solche Felder unveraendert durch.
alter table public.recurring_transactions
    add column if not exists tags text not null default '';

-- `shared_id` markiert einen Beleg, der zur ganzen Wiederholung gehoert. Jede Kopie an einer
-- Instanz traegt denselben Wert; daran erkennt die App, welche Instanz ihn noch nicht hat. Der
-- Beleg haengt weiterhin an genau einer Buchung -- ein zweiter Elternteil haette jede Abfrage,
-- jeden Filter und die Storage-Pfade mit betroffen.
alter table public.transaction_attachments
    add column if not exists shared_id uuid;

create index if not exists transaction_attachments_shared_idx
    on public.transaction_attachments (shared_id) where shared_id is not null;

notify pgrst, 'reload schema';

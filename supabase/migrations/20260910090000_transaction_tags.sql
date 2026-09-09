-- Schlagworte an einer Buchung, null bis beliebig viele. Sie liegen als **eine** Zeichenkette in
-- der Zeile und nicht als eigene Tabelle: die App fuehrt sie ebenso (`FinanceTagList`), und der
-- Abgleich reicht solche Felder unveraendert durch -- dieselbe Entscheidung wie bei
-- `reminderLeadTimesRaw`. Eine zweite Art von Datensatz haette eine eigene Richtlinie und einen
-- eigenen Grabstein gebraucht, fuer eine Handvoll Woerter je Buchung.

alter table public.transactions
    add column if not exists tags text not null default '';

notify pgrst, 'reload schema';

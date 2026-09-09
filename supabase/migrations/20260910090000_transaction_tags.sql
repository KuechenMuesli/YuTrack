-- Schlagworte an einer Buchung, null bis beliebig viele. Sie liegen als **eine** Zeichenkette in
-- der Zeile und nicht als eigene Tabelle: die App fuehrt sie ebenso (`FinanceTagList`), und der
-- Abgleich reicht solche Felder unveraendert durch -- dieselbe Entscheidung wie bei
-- `reminderLeadTimesRaw`. Eine zweite Art von Datensatz haette eine eigene Richtlinie und einen
-- eigenen Grabstein gebraucht, fuer eine Handvoll Woerter je Buchung.

alter table public.transactions
    add column if not exists tags text not null default '';


-- Ein Budget kann zusaetzlich nach Tags zaehlen. Wie die Kategorien und die Wortfilter als eine
-- Zeichenkette -- die App fuehrt sie ebenso, und der Abgleich reicht das Feld durch.
alter table public.finance_budgets
    add column if not exists tag_filters text not null default '';

notify pgrst, 'reload schema';

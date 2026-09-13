-- Das Tempo zum Koerperprofil: Prozent des Koerpergewichts je Woche. Null heisst "nicht gewaehlt"
-- und faellt in der App auf die Empfehlung der jeweiligen Richtung zurueck -- so braucht es nur
-- einen Wert, und wer nie etwas eingestellt hat, bekommt beim Zunehmen nicht das Abnehm-Tempo.
--
-- Gehoert aus demselben Grund hierher wie die uebrigen Profilwerte: der Zielwert wird daraus
-- **gerechnet**, und ein Geraet ohne diesen Wert rechnete etwas anderes als das mit.
alter table public.nutrition_profiles
    add column if not exists weekly_change_percent double precision not null default 0;

notify pgrst, 'reload schema';

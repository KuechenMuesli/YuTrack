-- Ob eine Kategoriezuordnung von selbst entstand (Namensvergleich oder das Modell auf dem
-- Geraet) oder vom Nutzer gewaehlt wurde. Die automatischen zeigt die Gruppe zum Pruefen an.
alter table public.finance_group_category_rules
    add column if not exists is_automatic boolean not null default false;

notify pgrst, 'reload schema';

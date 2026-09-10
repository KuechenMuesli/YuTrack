-- Das Koerperprofil, an dem die Kalorienziele haengen: Zielgewicht, Groesse, Alter, Geschlecht,
-- Aktivitaetsgrad.
--
-- **Warum ueberhaupt.** Der angezeigte Zielwert wird gerechnet, nicht gespeichert -- aus diesem
-- Profil plus Gewichts- und Kalorienhistorie. Die Historie wird laengst abgeglichen, das Profil
-- lag bisher aber allein in `UserSettings` und damit allein in iCloud. Fehlte es auf einem Geraet,
-- galt es dort als unvollstaendig, und die App zeigte ihren Rueckfallwert von 2000 kcal statt des
-- gerechneten. Schlimmer noch: dieses Geraet schrieb die 2000 in `daily_calorie_targets` und
-- ueberschrieb damit die richtige Zahl fuer alle.
--
-- **Eine eigene Tabelle und nicht `profiles`.** Die ist fuer jeden sichtbar, mit dem man eine
-- Liste teilt -- Gewicht, Groesse und Alter gehen die nichts an. Hier liest und schreibt
-- ausschliesslich der Eigentuemer.
--
-- **Nur der Koerper, nicht die Einstellungen.** Theme, Einheiten und Datumsformat gehoeren zum
-- Geraet und bleiben, wo sie sind.
create table if not exists public.nutrition_profiles (
    user_id uuid primary key references auth.users on delete cascade,
    target_weight_kg double precision not null default 0,
    height_cm double precision not null default 0,
    age_years integer not null default 0,
    sex text not null default '',
    activity_factor double precision not null default 1.35,
    updated_at timestamptz not null default now()
);

alter table public.nutrition_profiles enable row level security;

drop policy if exists "Eigenes Koerperprofil" on public.nutrition_profiles;
create policy "Eigenes Koerperprofil" on public.nutrition_profiles
    for all using (user_id = auth.uid()) with check (user_id = auth.uid());

drop trigger if exists nutrition_profiles_touch on public.nutrition_profiles;
create trigger nutrition_profiles_touch before update on public.nutrition_profiles
    for each row execute function public.touch_updated_at();

notify pgrst, 'reload schema';

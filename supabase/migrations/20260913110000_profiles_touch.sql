-- `updated_at` an den Profilen lief bisher nur beim Anlegen: kein Trigger, und die App schickt
-- die Spalte nicht mit. Damit liess sich nicht sagen, ob das Profilbild eines anderen noch das
-- alte ist -- sein Pfad bleibt bei einem neuen Bild derselbe --, und die App holte jedes Bild
-- bei jedem Takt aufs Neue. Jetzt sagt der Zeitstempel, wann sich die Zeile zuletzt bewegt hat.
drop trigger if exists profiles_touch on public.profiles;
create trigger profiles_touch before update on public.profiles
    for each row execute function public.touch_updated_at();

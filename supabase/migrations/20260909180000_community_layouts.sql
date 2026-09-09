-- Veroeffentlichte Ladenlayouts. Anders als eine Einkaufsliste gehoert ein Community-Layout
-- niemandem gemeinsam: es ist eine Kopiervorlage. Wer es speichert, bekommt eine eigene Kopie und
-- aendert damit nichts mehr am Original -- deshalb reisen hier nur Name und Kategorien, keine
-- Mitgliedschaft und kein Abgleich.
--
-- Aus demselben Grund wird hier wirklich geloescht statt einen Grabstein zu setzen: Grabsteine
-- gibt es, damit ein Geraet vom Verschwinden erfaehrt, das den Eintrag noch kennt. Community-
-- Layouts liegen nirgends lokal, sie werden bei jedem Hinschauen frisch geholt.

create table if not exists public.community_layouts (
    -- Dieselbe Kennung wie das lokale Layout des Autors. Damit beantwortet die App die Frage
    -- "ist dieses Layout schon veroeffentlicht?" ohne ein zusaetzliches Feld im lokalen Modell.
    id uuid primary key,
    -- Der Fremdschluessel zeigt auf `profiles` und nicht auf `auth.users`, damit der Name des
    -- Autors in derselben Abfrage mitkommt.
    author_id uuid not null references public.profiles on delete cascade,
    name text not null default '',
    category_names text[] not null default '{}',
    like_count integer not null default 0,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table if not exists public.community_layout_likes (
    layout_id uuid not null references public.community_layouts on delete cascade,
    user_id uuid not null references auth.users on delete cascade,
    created_at timestamptz not null default now(),
    primary key (layout_id, user_id)
);

create index if not exists community_layouts_popular_idx
    on public.community_layouts (like_count desc, created_at desc);
create index if not exists community_layouts_created_at_idx
    on public.community_layouts (created_at desc);
create index if not exists community_layout_likes_user_idx
    on public.community_layout_likes (user_id);

drop trigger if exists community_layouts_touch on public.community_layouts;
create trigger community_layouts_touch
    before update on public.community_layouts
    for each row execute function public.touch_updated_at();

-- Ein Konto, das noch nie abgeglichen hat, hat in `profiles` keine Zeile. Ohne diesen Schritt
-- scheiterte das Veroeffentlichen ausgerechnet beim ersten Mal am Fremdschluessel.
create or replace function public.ensure_layout_author_profile()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    insert into public.profiles (id) values (new.author_id)
    on conflict (id) do nothing;
    return new;
end;
$$;

drop trigger if exists community_layouts_ensure_profile on public.community_layouts;
create trigger community_layouts_ensure_profile
    before insert on public.community_layouts
    for each row execute function public.ensure_layout_author_profile();

-- Die Zahl steht an der Zeile und nicht in einer Unterabfrage: sortiert wird nach ihr, und eine
-- Sortierung ueber ein `count(*)` je Zeile laesst sich nicht indizieren.
create or replace function public.refresh_community_layout_likes()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
    target uuid;
begin
    -- Beim Loeschen ist `new` nicht belegt; ein Zugriff darauf bricht die Funktion ab, statt
    -- nur null zu liefern. Deshalb die Fallunterscheidung statt eines `coalesce`.
    if tg_op = 'DELETE' then
        target := old.layout_id;
    else
        target := new.layout_id;
    end if;

    update public.community_layouts
       set like_count = (select count(*) from public.community_layout_likes where layout_id = target)
     where id = target;
    return null;
end;
$$;

drop trigger if exists community_layout_likes_count on public.community_layout_likes;
create trigger community_layout_likes_count
    after insert or delete on public.community_layout_likes
    for each row execute function public.refresh_community_layout_likes();

alter table public.community_layouts enable row level security;
alter table public.community_layout_likes enable row level security;

-- Veroeffentlicht heisst veroeffentlicht: jeder Angemeldete darf lesen. Geschrieben wird nur die
-- eigene Zeile.
drop policy if exists "Community Layouts lesen" on public.community_layouts;
create policy "Community Layouts lesen" on public.community_layouts
    for select using (auth.uid() is not null);

drop policy if exists "Eigenes Layout veroeffentlichen" on public.community_layouts;
create policy "Eigenes Layout veroeffentlichen" on public.community_layouts
    for insert with check (author_id = auth.uid());

drop policy if exists "Eigenes Layout aendern" on public.community_layouts;
create policy "Eigenes Layout aendern" on public.community_layouts
    for update using (author_id = auth.uid()) with check (author_id = auth.uid());

drop policy if exists "Eigenes Layout zurueckziehen" on public.community_layouts;
create policy "Eigenes Layout zurueckziehen" on public.community_layouts
    for delete using (author_id = auth.uid());

-- Die Zahl gehoert dem Server. Eine Richtlinie kennt keine Spalten -- der Autor duerfte sonst
-- seine eigene Zeile hochzaehlen. Deshalb das Recht auf die Spalten, die er wirklich aendern darf.
revoke update on public.community_layouts from authenticated;
grant update (name, category_names) on public.community_layouts to authenticated;

-- Gebraucht wird nur, ob man selbst geliked hat: die Zahl steht an der Zeile. Wer wen mag, geht
-- niemanden etwas an.
drop policy if exists "Eigene Likes lesen" on public.community_layout_likes;
create policy "Eigene Likes lesen" on public.community_layout_likes
    for select using (user_id = auth.uid());

drop policy if exists "Eigenes Like setzen" on public.community_layout_likes;
create policy "Eigenes Like setzen" on public.community_layout_likes
    for insert with check (user_id = auth.uid());

drop policy if exists "Eigenes Like entfernen" on public.community_layout_likes;
create policy "Eigenes Like entfernen" on public.community_layout_likes
    for delete using (user_id = auth.uid());

-- Wer ein Layout veroeffentlicht, zeigt seinen Namen daneben -- das ist der Sinn der Sache. Sonst
-- bleibt die Sichtbarkeit von Profilen, wie sie war. Als `security definer`, damit die Richtlinie
-- auf `profiles` nicht ueber eine Tabelle mit eigener Richtlinie laeuft.
create or replace function public.is_community_layout_author(candidate uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
    select exists (
        select 1 from public.community_layouts cl where cl.author_id = candidate
    );
$$;

drop policy if exists "Profile lesen" on public.profiles;
create policy "Profile lesen" on public.profiles
    for select using (
        public.shares_list_with(id)
        or public.is_community_layout_author(id)
    );

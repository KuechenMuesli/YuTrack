-- Einkaufslisten und ihre Artikel. Der lokale Speicher der App bleibt die Quelle fuer die
-- Oberflaeche; diese Tabellen sind der gemeinsame Stand zwischen Geraeten und Personen.
--
-- Zwei Dinge unterscheiden das Schema von einem naiven Abbild der App-Modelle:
--   * `updated_at` ist der einzige Schluessel fuer den Abgleich -- ein Geraet holt, was seit
--     seinem letzten Stand neuer ist. Der Trigger setzt es serverseitig, damit eine falsch
--     gestellte Geraeteuhr den Abgleich nicht zerlegt.
--   * `deleted_at` statt `DELETE`: ohne Grabstein erfaehrt ein Geraet nie, dass ein Artikel weg
--     ist -- es kennt ihn noch und wuerde ihn beim naechsten Push wieder anlegen.

create table if not exists public.profiles (
    id uuid primary key references auth.users on delete cascade,
    display_name text,
    avatar_color_slot smallint,
    updated_at timestamptz not null default now()
);

create table if not exists public.shopping_lists (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    name text not null default '',
    emoji text,
    layout_name text,
    category_names text[] not null default '{}',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.shopping_list_members (
    list_id uuid not null references public.shopping_lists on delete cascade,
    user_id uuid not null references auth.users on delete cascade,
    role text not null default 'editor' check (role in ('owner', 'editor', 'viewer')),
    created_at timestamptz not null default now(),
    primary key (list_id, user_id)
);

create table if not exists public.shopping_items (
    id uuid primary key,
    list_id uuid not null references public.shopping_lists on delete cascade,
    name text not null default '',
    quantity double precision not null default 1,
    unit text,
    category_name text not null default '',
    is_completed boolean not null default false,
    sort_order integer not null default 0,
    created_by uuid references auth.users on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create index if not exists shopping_lists_updated_at_idx on public.shopping_lists (updated_at);
create index if not exists shopping_items_list_updated_at_idx on public.shopping_items (list_id, updated_at);
create index if not exists shopping_list_members_user_idx on public.shopping_list_members (user_id);

-- Die Uhr des Servers entscheidet. Ein Geraet mit falsch gestellter Uhr wuerde sonst entweder
-- alles ueberschreiben oder nie wieder abgeholt werden.
create or replace function public.touch_updated_at()
returns trigger
language plpgsql
as $$
begin
    new.updated_at = now();
    return new;
end;
$$;

drop trigger if exists shopping_lists_touch on public.shopping_lists;
create trigger shopping_lists_touch
    before update on public.shopping_lists
    for each row execute function public.touch_updated_at();

drop trigger if exists shopping_items_touch on public.shopping_items;
create trigger shopping_items_touch
    before update on public.shopping_items
    for each row execute function public.touch_updated_at();

-- Wer eine Liste sehen darf, steht in `shopping_list_members`. Die Funktion kapselt das, weil sie
-- in jeder Richtlinie gebraucht wird -- und weil eine Richtlinie, die selbst wieder auf eine
-- Tabelle mit Richtlinie zugreift, sonst in eine Rekursion laeuft.
create or replace function public.is_list_member(target uuid, minimum_role text default 'viewer')
returns boolean
language sql
security definer
set search_path = public
as $$
    select exists (
        select 1
        from public.shopping_list_members m
        where m.list_id = target
          and m.user_id = auth.uid()
          and case minimum_role
                  when 'owner' then m.role = 'owner'
                  when 'editor' then m.role in ('owner', 'editor')
                  else true
              end
    );
$$;

alter table public.profiles enable row level security;
alter table public.shopping_lists enable row level security;
alter table public.shopping_list_members enable row level security;
alter table public.shopping_items enable row level security;

drop policy if exists "Profile lesen" on public.profiles;
create policy "Profile lesen" on public.profiles
    for select using (true);
drop policy if exists "Eigenes Profil schreiben" on public.profiles;
create policy "Eigenes Profil schreiben" on public.profiles
    for insert with check (id = auth.uid());
drop policy if exists "Eigenes Profil aendern" on public.profiles;
create policy "Eigenes Profil aendern" on public.profiles
    for update using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "Listen lesen" on public.shopping_lists;
create policy "Listen lesen" on public.shopping_lists
    for select using (owner_id = auth.uid() or public.is_list_member(id));
drop policy if exists "Listen anlegen" on public.shopping_lists;
create policy "Listen anlegen" on public.shopping_lists
    for insert with check (owner_id = auth.uid());
drop policy if exists "Listen aendern" on public.shopping_lists;
create policy "Listen aendern" on public.shopping_lists
    for update using (owner_id = auth.uid() or public.is_list_member(id, 'editor'))
    with check (owner_id = auth.uid() or public.is_list_member(id, 'editor'));
drop policy if exists "Listen loeschen" on public.shopping_lists;
create policy "Listen loeschen" on public.shopping_lists
    for delete using (owner_id = auth.uid());

drop policy if exists "Mitglieder lesen" on public.shopping_list_members;
create policy "Mitglieder lesen" on public.shopping_list_members
    for select using (user_id = auth.uid() or public.is_list_member(list_id));
drop policy if exists "Mitglieder verwalten" on public.shopping_list_members;
create policy "Mitglieder verwalten" on public.shopping_list_members
    for all using (public.is_list_member(list_id, 'owner'))
    with check (public.is_list_member(list_id, 'owner'));

drop policy if exists "Artikel lesen" on public.shopping_items;
create policy "Artikel lesen" on public.shopping_items
    for select using (public.is_list_member(list_id));
drop policy if exists "Artikel anlegen" on public.shopping_items;
create policy "Artikel anlegen" on public.shopping_items
    for insert with check (public.is_list_member(list_id, 'editor'));
drop policy if exists "Artikel aendern" on public.shopping_items;
create policy "Artikel aendern" on public.shopping_items
    for update using (public.is_list_member(list_id, 'editor'))
    with check (public.is_list_member(list_id, 'editor'));

-- Der Eigentuemer ist von Anfang an Mitglied, sonst sieht er seine eigene Liste beim naechsten
-- Abgleich nicht mehr -- die Artikel-Richtlinien fragen ausschliesslich die Mitgliedschaft ab.
create or replace function public.add_owner_as_member()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    insert into public.shopping_list_members (list_id, user_id, role)
    values (new.id, new.owner_id, 'owner')
    on conflict (list_id, user_id) do update set role = 'owner';
    return new;
end;
$$;

drop trigger if exists shopping_lists_owner_member on public.shopping_lists;
create trigger shopping_lists_owner_member
    after insert on public.shopping_lists
    for each row execute function public.add_owner_as_member();

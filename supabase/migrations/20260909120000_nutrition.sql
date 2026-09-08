-- Kalorien, Gewicht und alles, was daran haengt. Wie die Finanzen gehoeren sie genau einer
-- Person: keine Mitglieder, keine Freigabe, die Richtlinien fragen nur nach dem Eigentuemer.
--
-- Wie ueberall: `updated_at` setzt der Server, geloescht wird mit `deleted_at`.
--
-- Was der Server bewusst NICHT traegt, ist `health_sync_fingerprint`. Er sagt, was dieses Geraet
-- zuletzt nach Apple Health geschrieben hat -- das ist der Stand eines Geraets, nicht der des
-- Eintrags. Ueber den Server verteilt hielte ein zweites Geraet fremde Health-Eintraege fuer die
-- eigenen und schriebe nie wieder etwas.

create table if not exists public.food_logs (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    name text not null default '',
    calories integer not null default 0,
    date timestamptz not null default now(),
    barcode text,
    serving_description text,
    protein_grams double precision,
    fat_grams double precision,
    carbohydrate_grams double precision,
    icon text,
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.weight_logs (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    weight_kilograms double precision not null default 0,
    date timestamptz not null default now(),
    source text not null default '',
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.food_log_day_statuses (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    date timestamptz not null default now(),
    is_complete boolean not null default false,
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.daily_calorie_targets (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    day_key bigint not null default 0,
    date timestamptz not null default now(),
    calories integer not null default 0,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.custom_food_recipes (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    name text not null default '',
    unit_name text not null default '',
    calories integer not null default 0,
    protein_grams double precision,
    fat_grams double precision,
    carbohydrate_grams double precision,
    ingredients_json text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

-- `learned_at` und nicht `updated_at`: wann eine Regel gelernt wurde, ist eine Angabe der App --
-- `updated_at` gehoert dem Server und wird bei jedem Schreiben ueberschrieben.
create table if not exists public.food_icon_rules (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    key text not null default '',
    icon text not null default '',
    product_name text not null default '',
    barcode text,
    learned_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.food_serving_rules (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    key text not null default '',
    title text not null default '',
    default_quantity double precision not null default 1,
    unit text not null default '',
    gram_equivalent double precision,
    learned_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create index if not exists food_logs_owner_date_idx on public.food_logs (owner_id, date);
create index if not exists weight_logs_owner_date_idx on public.weight_logs (owner_id, date);
create index if not exists daily_calorie_targets_owner_day_idx on public.daily_calorie_targets (owner_id, day_key);

do $$
declare
    t text;
begin
    foreach t in array array[
        'food_logs', 'weight_logs', 'food_log_day_statuses', 'daily_calorie_targets',
        'custom_food_recipes', 'food_icon_rules', 'food_serving_rules'
    ] loop
        execute format('drop trigger if exists %I_touch on public.%I', t, t);
        execute format(
            'create trigger %I_touch before update on public.%I for each row execute function public.touch_updated_at()',
            t, t
        );
        execute format('alter table public.%I enable row level security', t);
        execute format('drop policy if exists "Eigene Ernaehrungsdaten" on public.%I', t);
        execute format(
            'create policy "Eigene Ernaehrungsdaten" on public.%I for all using (owner_id = auth.uid()) with check (owner_id = auth.uid())',
            t
        );
    end loop;
end;
$$;

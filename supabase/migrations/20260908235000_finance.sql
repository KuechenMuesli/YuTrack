-- Finanzen. Anders als der Einkauf gehoeren sie genau einer Person: es gibt keine Mitglieder und
-- keine Freigabe, die Richtlinien fragen nur nach dem Eigentuemer. Sollte spaeter doch jemand
-- Konten teilen wollen, ist das eine eigene Entscheidung -- sie hier vorwegzunehmen hiesse, ein
-- Berechtigungsmodell zu pflegen, das niemand benutzt.
--
-- Wie beim Einkauf: `updated_at` setzt der Server, geloescht wird mit `deleted_at`.

create table if not exists public.transaction_categories (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    name text not null default '',
    emoji text not null default '',
    sort_order integer not null default 0,
    monthly_budget double precision not null default 0,
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.transactions (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    title text not null default '',
    amount double precision not null default 0,
    date timestamptz not null default now(),
    category text not null default '',
    notes text not null default '',
    recurrence_id uuid,
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.recurring_transactions (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    title text not null default '',
    amount double precision not null default 0,
    category text not null default '',
    start_date timestamptz not null default now(),
    interval_value integer not null default 1,
    interval_unit text not null default 'month',
    is_active boolean not null default true,
    reminder_lead_times text not null default '',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.finance_budgets (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    name text not null default '',
    sort_order integer not null default 0,
    category_names text not null default '',
    title_filters text not null default '',
    limits text not null default '',
    selected_period text not null default '',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

-- Belege gehoeren zu einer Buchung; die Datei selbst liegt in Storage, hier steht nur, dass es
-- sie gibt. Ein Bild in einer Spalte laedt bei jeder Abfrage mit.
create table if not exists public.transaction_attachments (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    transaction_id uuid not null references public.transactions on delete cascade,
    file_name text not null default '',
    type_identifier text not null default '',
    storage_path text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create index if not exists transactions_owner_updated_idx on public.transactions (owner_id, updated_at);
create index if not exists transactions_owner_date_idx on public.transactions (owner_id, date);
create index if not exists transaction_attachments_transaction_idx on public.transaction_attachments (transaction_id);

drop trigger if exists transaction_categories_touch on public.transaction_categories;
create trigger transaction_categories_touch before update on public.transaction_categories
    for each row execute function public.touch_updated_at();

drop trigger if exists transactions_touch on public.transactions;
create trigger transactions_touch before update on public.transactions
    for each row execute function public.touch_updated_at();

drop trigger if exists recurring_transactions_touch on public.recurring_transactions;
create trigger recurring_transactions_touch before update on public.recurring_transactions
    for each row execute function public.touch_updated_at();

drop trigger if exists finance_budgets_touch on public.finance_budgets;
create trigger finance_budgets_touch before update on public.finance_budgets
    for each row execute function public.touch_updated_at();

drop trigger if exists transaction_attachments_touch on public.transaction_attachments;
create trigger transaction_attachments_touch before update on public.transaction_attachments
    for each row execute function public.touch_updated_at();

alter table public.transaction_categories enable row level security;
alter table public.transactions enable row level security;
alter table public.recurring_transactions enable row level security;
alter table public.finance_budgets enable row level security;
alter table public.transaction_attachments enable row level security;

do $$
declare
    t text;
begin
    foreach t in array array[
        'transaction_categories', 'transactions', 'recurring_transactions',
        'finance_budgets', 'transaction_attachments'
    ] loop
        execute format('drop policy if exists "Eigene Finanzdaten" on public.%I', t);
        execute format(
            'create policy "Eigene Finanzdaten" on public.%I for all using (owner_id = auth.uid()) with check (owner_id = auth.uid())',
            t
        );
    end loop;
end;
$$;

-- Belege in Storage, Pfad `<owner_id>/<attachment_id>`: die Berechtigung steht damit im Namen.
insert into storage.buckets (id, name, public)
values ('finance-attachments', 'finance-attachments', false)
on conflict (id) do nothing;

do $$
declare
    action text;
begin
    foreach action in array array['select', 'insert', 'update', 'delete'] loop
        execute format('drop policy if exists "Eigene Belege %s" on storage.objects', action);
    end loop;
end;
$$;

create policy "Eigene Belege select" on storage.objects
    for select using (bucket_id = 'finance-attachments' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "Eigene Belege insert" on storage.objects
    for insert with check (bucket_id = 'finance-attachments' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "Eigene Belege update" on storage.objects
    for update using (bucket_id = 'finance-attachments' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "Eigene Belege delete" on storage.objects
    for delete using (bucket_id = 'finance-attachments' and (storage.foldername(name))[1] = auth.uid()::text);

alter table public.transactions
    add column if not exists savings_pot_id uuid;

alter table public.recurring_transactions
    add column if not exists savings_pot_id uuid,
    add column if not exists excluded_from_fixed_costs boolean not null default false;

create table if not exists public.finance_savings_pots (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    name text not null default '',
    emoji text not null default '🐷',
    base_amount double precision not null default 0,
    sort_order integer not null default 0,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.finance_savings_pot_transfers (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    pot_id uuid not null,
    title text not null default '',
    amount double precision not null default 0,
    date timestamptz not null default now(),
    notes text not null default '',
    plan_id uuid,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.finance_investments (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    name text not null default '',
    emoji text not null default '📈',
    initial_invested_amount double precision not null default 0,
    sort_order integer not null default 0,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.finance_investment_entries (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    investment_id uuid not null,
    title text not null default '',
    amount double precision not null default 0,
    date timestamptz not null default now(),
    notes text not null default '',
    plan_id uuid,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.finance_recurring_plans (
    id uuid primary key,
    owner_id uuid not null references auth.users on delete cascade,
    target_kind text not null default 'savingsPot',
    target_id uuid not null,
    title text not null default '',
    amount double precision not null default 0,
    start_date timestamptz not null default now(),
    interval_value integer not null default 1,
    interval_unit text not null default 'month',
    is_active boolean not null default true,
    excluded_from_fixed_costs boolean not null default false,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz
);

create table if not exists public.finance_account_states (
    user_id uuid primary key references auth.users on delete cascade,
    balance_offset double precision not null default 0,
    fixed_costs_enabled boolean not null default true,
    fixed_costs_horizon_mode text not null default 'nextIncome',
    fixed_costs_cutoff_day integer not null default 1,
    fixed_costs_rolling_days integer not null default 30,
    fixed_costs_prorate_long_intervals boolean not null default false,
    fixed_costs_income_selection text not null default '',
    updated_at timestamptz not null default now()
);

create index if not exists finance_savings_pots_owner_updated_idx
    on public.finance_savings_pots (owner_id, updated_at);
create index if not exists finance_savings_pot_transfers_owner_updated_idx
    on public.finance_savings_pot_transfers (owner_id, updated_at);
create index if not exists finance_savings_pot_transfers_owner_pot_idx
    on public.finance_savings_pot_transfers (owner_id, pot_id);
create index if not exists finance_investments_owner_updated_idx
    on public.finance_investments (owner_id, updated_at);
create index if not exists finance_investment_entries_owner_updated_idx
    on public.finance_investment_entries (owner_id, updated_at);
create index if not exists finance_investment_entries_owner_investment_idx
    on public.finance_investment_entries (owner_id, investment_id);
create index if not exists finance_recurring_plans_owner_updated_idx
    on public.finance_recurring_plans (owner_id, updated_at);

drop trigger if exists finance_savings_pots_touch on public.finance_savings_pots;
create trigger finance_savings_pots_touch before update on public.finance_savings_pots
    for each row execute function public.touch_updated_at();

drop trigger if exists finance_savings_pot_transfers_touch on public.finance_savings_pot_transfers;
create trigger finance_savings_pot_transfers_touch before update on public.finance_savings_pot_transfers
    for each row execute function public.touch_updated_at();

drop trigger if exists finance_investments_touch on public.finance_investments;
create trigger finance_investments_touch before update on public.finance_investments
    for each row execute function public.touch_updated_at();

drop trigger if exists finance_investment_entries_touch on public.finance_investment_entries;
create trigger finance_investment_entries_touch before update on public.finance_investment_entries
    for each row execute function public.touch_updated_at();

drop trigger if exists finance_recurring_plans_touch on public.finance_recurring_plans;
create trigger finance_recurring_plans_touch before update on public.finance_recurring_plans
    for each row execute function public.touch_updated_at();

drop trigger if exists finance_account_states_touch on public.finance_account_states;
create trigger finance_account_states_touch before update on public.finance_account_states
    for each row execute function public.touch_updated_at();

alter table public.finance_savings_pots enable row level security;
alter table public.finance_savings_pot_transfers enable row level security;
alter table public.finance_investments enable row level security;
alter table public.finance_investment_entries enable row level security;
alter table public.finance_recurring_plans enable row level security;
alter table public.finance_account_states enable row level security;

do $$
declare
    t text;
begin
    foreach t in array array[
        'finance_savings_pots',
        'finance_savings_pot_transfers',
        'finance_investments',
        'finance_investment_entries',
        'finance_recurring_plans'
    ] loop
        execute format('drop policy if exists "Eigene Finanzdaten" on public.%I', t);
        execute format(
            'create policy "Eigene Finanzdaten" on public.%I for all using (owner_id = auth.uid()) with check (owner_id = auth.uid())',
            t
        );
    end loop;
end;
$$;

drop policy if exists "Eigener Kontostand" on public.finance_account_states;
create policy "Eigener Kontostand" on public.finance_account_states
    for all using (user_id = auth.uid()) with check (user_id = auth.uid());

notify pgrst, 'reload schema';

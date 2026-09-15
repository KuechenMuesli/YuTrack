-- Melden und Blockieren fuer Community Layouts (App-Review-Richtlinie 1.2: wer Inhalte anderer
-- zeigt, braucht einen Weg, sie zu melden, ihre Urheber auszublenden, und muss Gemeldetes
-- pruefen). Gefiltert wird auf dem Server, in der Lese-Richtlinie: die App laedt einfach neu.
--
--   * Wer meldet, sieht das Layout sofort nicht mehr.
--   * Wer einen Autor blockiert, sieht keines seiner Layouts mehr.
--   * Drei Meldungen von drei Personen verstecken ein Layout fuer alle (`hidden_at`), bis jemand
--     im Supabase-Dashboard entscheidet -- `hidden_at` leeren oder das Layout loeschen.
--   * Der Autor sieht sein verstecktes Layout weiter, damit er es zurueckziehen kann.

alter table public.community_layouts
    add column if not exists hidden_at timestamptz;

create table if not exists public.community_layout_reports (
    id uuid primary key default gen_random_uuid(),
    layout_id uuid not null references public.community_layouts on delete cascade,
    reporter_id uuid not null references auth.users on delete cascade,
    reason text not null default '',
    created_at timestamptz not null default now(),
    unique (layout_id, reporter_id)
);

create table if not exists public.community_blocks (
    user_id uuid not null references auth.users on delete cascade,
    blocked_user_id uuid not null references auth.users on delete cascade,
    created_at timestamptz not null default now(),
    primary key (user_id, blocked_user_id)
);

alter table public.community_layout_reports enable row level security;
alter table public.community_blocks enable row level security;

drop policy if exists "Eigene Meldungen" on public.community_layout_reports;
create policy "Eigene Meldungen" on public.community_layout_reports
    for all using (reporter_id = auth.uid()) with check (reporter_id = auth.uid());

drop policy if exists "Eigene Blockierungen" on public.community_blocks;
create policy "Eigene Blockierungen" on public.community_blocks
    for all using (user_id = auth.uid()) with check (user_id = auth.uid());

-- Die Lese-Richtlinie traegt die drei Ausschluesse. Die Unterabfragen laufen als der Leser und
-- treffen ueber dessen eigene Richtlinien nur seine eigenen Meldungen und Blockierungen.
drop policy if exists "Community Layouts lesen" on public.community_layouts;
create policy "Community Layouts lesen" on public.community_layouts
    for select using (
        auth.uid() is not null
        and (
            author_id = auth.uid()
            or (
                hidden_at is null
                and not exists (
                    select 1 from public.community_layout_reports r
                     where r.layout_id = community_layouts.id and r.reporter_id = auth.uid()
                )
                and not exists (
                    select 1 from public.community_blocks b
                     where b.user_id = auth.uid() and b.blocked_user_id = community_layouts.author_id
                )
            )
        )
    );

-- Ein eigenes Layout melden ergibt keinen Sinn und verschwaende es fuer niemanden.
drop policy if exists "Eigene Meldungen" on public.community_layout_reports;
create policy "Eigene Meldungen" on public.community_layout_reports
    for all
    using (reporter_id = auth.uid())
    with check (
        reporter_id = auth.uid()
        and not exists (
            select 1 from public.community_layouts l
             where l.id = layout_id and l.author_id = auth.uid()
        )
    );

create or replace function public.hide_reported_community_layout()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if (select count(distinct reporter_id) from public.community_layout_reports where layout_id = new.layout_id) >= 3 then
        update public.community_layouts
           set hidden_at = coalesce(hidden_at, now())
         where id = new.layout_id;
    end if;
    return null;
end;
$$;

drop trigger if exists community_layout_reports_hide on public.community_layout_reports;
create trigger community_layout_reports_hide
    after insert on public.community_layout_reports
    for each row execute function public.hide_reported_community_layout();

create index if not exists community_layout_reports_layout_idx on public.community_layout_reports (layout_id);

notify pgrst, 'reload schema';

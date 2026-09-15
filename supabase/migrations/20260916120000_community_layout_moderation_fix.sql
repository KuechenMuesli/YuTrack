-- Die Richtlinien der Migration davor riefen sich gegenseitig auf: Meldungen fragten die Layouts
-- (ist es mein eigenes?), die Layouts fragten die Meldungen (habe ich es gemeldet?) -- Postgres
-- meldet "infinite recursion detected in policy". Der Ausweg ist derselbe wie bei
-- `is_list_member`: die Unterabfragen laufen in `security definer`-Funktionen und damit an den
-- Richtlinien vorbei.

create or replace function public.community_layout_is_own(layout uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
    select exists (
        select 1 from public.community_layouts l
         where l.id = layout and l.author_id = auth.uid()
    );
$$;

create or replace function public.community_layout_is_excluded(layout uuid, author uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
    select exists (
        select 1 from public.community_layout_reports r
         where r.layout_id = layout and r.reporter_id = auth.uid()
    ) or exists (
        select 1 from public.community_blocks b
         where b.user_id = auth.uid() and b.blocked_user_id = author
    );
$$;

drop policy if exists "Community Layouts lesen" on public.community_layouts;
create policy "Community Layouts lesen" on public.community_layouts
    for select using (
        auth.uid() is not null
        and (
            author_id = auth.uid()
            or (hidden_at is null and not public.community_layout_is_excluded(id, author_id))
        )
    );

drop policy if exists "Eigene Meldungen" on public.community_layout_reports;
create policy "Eigene Meldungen" on public.community_layout_reports
    for all
    using (reporter_id = auth.uid())
    with check (reporter_id = auth.uid() and not public.community_layout_is_own(layout_id));

notify pgrst, 'reload schema';

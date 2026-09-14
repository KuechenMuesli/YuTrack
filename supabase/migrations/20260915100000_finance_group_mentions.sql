-- Mitglieder an einer Gruppenbuchung markieren -- "du musst das noch begleichen". Die Markierung
-- steht als Liste von Kennungen an der Buchung und reist mit ihr; wer markiert wird, sieht es in
-- der Gruppe und bekommt eine Mitteilung, wenn er sie eingeschaltet hat.
--
-- Der Weg der Mitteilung ist derselbe wie bei neuen Artikeln: Trigger -> Warteschlange -> Takt
-- -> Edge Function -> APNs. Ohne Ruhezeit: eine Markierung ist eine Absicht, kein Tippfluss.

alter table public.finance_group_transactions
    add column if not exists mentioned_user_ids uuid[] not null default '{}';

-- Der Schalter je Gruppe steht an der Mitgliedschaft (die Person, alle ihre Geraete), der
-- globale am Geraetetoken -- dieselbe Aufteilung wie bei den Artikeln.
alter table public.finance_group_members
    add column if not exists notify_mentions boolean not null default true;

alter table public.push_tokens
    add column if not exists mentions_enabled boolean not null default true;

create or replace function public.set_finance_group_notifications(target_group uuid, enabled boolean)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
    changed integer;
begin
    update public.finance_group_members
       set notify_mentions = coalesce(enabled, true)
     where group_id = target_group
       and user_id = auth.uid();

    get diagnostics changed = row_count;
    return changed > 0;
end;
$$;

-- Ein weiterer Schalter am Token. Aeltere Apps rufen ohne ihn -- der Vorgabewert faengt sie auf.
drop function if exists public.register_push_token(text, text, text, boolean);
create or replace function public.register_push_token(
    device_token text,
    apns_environment text,
    device_locale text,
    shopping_enabled boolean,
    mentions_enabled boolean default true
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
    if auth.uid() is null then
        raise exception 'Nicht angemeldet';
    end if;

    insert into public.push_tokens (token, user_id, environment, locale, shopping_items_enabled, mentions_enabled, updated_at)
    values (
        device_token,
        auth.uid(),
        coalesce(nullif(apns_environment, ''), 'sandbox'),
        coalesce(nullif(device_locale, ''), 'de'),
        coalesce(shopping_enabled, true),
        coalesce(mentions_enabled, true),
        now()
    )
    on conflict (token) do update
        set user_id = excluded.user_id,
            environment = excluded.environment,
            locale = excluded.locale,
            shopping_items_enabled = excluded.shopping_items_enabled,
            mentions_enabled = excluded.mentions_enabled,
            updated_at = now();
end;
$$;

create table if not exists public.finance_mention_push_queue (
    transaction_id uuid not null references public.finance_group_transactions on delete cascade,
    user_id uuid not null references auth.users on delete cascade,
    group_id uuid not null references public.finance_groups on delete cascade,
    actor_id uuid references auth.users on delete set null,
    created_at timestamptz not null default now(),
    sent_at timestamptz,
    primary key (transaction_id, user_id)
);

create index if not exists finance_mention_push_queue_pending_idx
    on public.finance_mention_push_queue (created_at)
    where sent_at is null;

alter table public.finance_mention_push_queue enable row level security;

-- Nur, wer **neu** markiert wird: eine Buchung wird bei jeder Aenderung ganz hochgeladen, und
-- die schon Markierten sollen nicht jedes Mal wieder eine Mitteilung bekommen. Sich selbst
-- markiert niemand -- der Aktor faellt heraus.
create or replace function public.enqueue_finance_mention_push()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
    actor uuid;
    previous uuid[];
    mentioned uuid;
begin
    if new.deleted_at is not null then
        return new;
    end if;
    previous := case when tg_op = 'UPDATE' then old.mentioned_user_ids else '{}'::uuid[] end;
    actor := coalesce(auth.uid(), new.created_by);

    foreach mentioned in array new.mentioned_user_ids loop
        if mentioned = any (previous) or mentioned = actor then
            continue;
        end if;
        if not exists (
            select 1 from public.finance_group_members m
            where m.group_id = new.group_id and m.user_id = mentioned and m.notify_mentions
        ) then
            continue;
        end if;
        insert into public.finance_mention_push_queue (transaction_id, user_id, group_id, actor_id)
        values (new.id, mentioned, new.group_id, actor)
        on conflict (transaction_id, user_id) do update
            set actor_id = excluded.actor_id, created_at = now(), sent_at = null;
    end loop;
    return new;
end;
$$;

drop trigger if exists finance_group_transactions_enqueue_mentions on public.finance_group_transactions;
create trigger finance_group_transactions_enqueue_mentions
    after insert or update of mentioned_user_ids on public.finance_group_transactions
    for each row execute function public.enqueue_finance_mention_push();

notify pgrst, 'reload schema';

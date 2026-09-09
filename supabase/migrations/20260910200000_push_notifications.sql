-- Mitteilungen ueber neue Artikel, wenn die App zu ist. Solange sie laeuft, holt der Abgleich die
-- Artikel selbst -- ein Geraet mit dunklem Bildschirm erfaehrt davon nur ueber APNs.
--
-- Drei Teile: die Gerätetoken, eine Warteschlange mit Ruhezeit, und ein Takt, der sie leert.

create table if not exists public.push_tokens (
    token text primary key,
    user_id uuid not null references auth.users on delete cascade,
    -- Ein Token gilt nur in der Umgebung, in der es entstanden ist: ein Build aus Xcode spricht
    -- die Sandbox, TestFlight und App Store die Produktion. Wer an den falschen Host schickt,
    -- bekommt "BadDeviceToken" zurueck und merkt sonst nichts.
    environment text not null default 'sandbox' check (environment in ('sandbox', 'production')),
    locale text not null default 'de',
    -- Der globale Schalter gehoert zum Geraet -- welche Mitteilungen hier ankommen sollen,
    -- entscheidet man auf diesem Geraet. Der Schalter je Liste steht dagegen an der
    -- Mitgliedschaft: der gehoert zur Person und gilt auf allen ihren Geraeten.
    shopping_items_enabled boolean not null default true,
    updated_at timestamptz not null default now()
);

create index if not exists push_tokens_user_idx on public.push_tokens (user_id);

alter table public.push_tokens enable row level security;

drop policy if exists "Eigene Token lesen" on public.push_tokens;
create policy "Eigene Token lesen" on public.push_tokens
    for select using (user_id = auth.uid());

-- Geschrieben wird nur ueber die beiden Funktionen darunter. Ein Token kann das Konto wechseln
-- (dasselbe Geraet, jemand anderes meldet sich an), und eine gewoehnliche Richtlinie liesse das
-- nicht zu: die alte Zeile gehoert dann noch dem vorigen Konto. Wer das Token vorzeigt, hat es
-- von APNs fuer genau diese App auf genau diesem Geraet bekommen.
create or replace function public.register_push_token(
    device_token text,
    apns_environment text,
    device_locale text,
    shopping_enabled boolean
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

    insert into public.push_tokens (token, user_id, environment, locale, shopping_items_enabled, updated_at)
    values (
        device_token,
        auth.uid(),
        coalesce(nullif(apns_environment, ''), 'sandbox'),
        coalesce(nullif(device_locale, ''), 'de'),
        coalesce(shopping_enabled, true),
        now()
    )
    on conflict (token) do update
        set user_id = excluded.user_id,
            environment = excluded.environment,
            locale = excluded.locale,
            shopping_items_enabled = excluded.shopping_items_enabled,
            updated_at = now();
end;
$$;

-- Beim Abmelden. Ohne diesen Schritt bekaeme der Vorige weiter Mitteilungen auf ein Geraet, das
-- ihm nicht mehr gehoert.
create or replace function public.forget_push_token(device_token text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
    delete from public.push_tokens
    where token = device_token
      and user_id = auth.uid();
end;
$$;

-- Der Schalter je Liste. Er steht an der Mitgliedschaft und nicht am Geraet: er sagt, ob **diese
-- Person** ueber diese Liste etwas hoeren will, und das muss der Server wissen -- er entscheidet,
-- an wen er ueberhaupt schickt.
alter table public.shopping_list_members
    add column if not exists notify_new_items boolean not null default true;

-- Ueber eine eigene Funktion und nicht ueber eine Richtlinie: an `shopping_list_members` darf
-- sonst nur ein Admin schreiben, und ein zweiter Schreibweg fuer die eigene Zeile waere zugleich
-- ein Weg, sich selbst eine andere Rolle zu geben.
create or replace function public.set_shopping_list_notifications(target_list uuid, enabled boolean)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
    changed integer;
begin
    update public.shopping_list_members
    set notify_new_items = coalesce(enabled, true)
    where list_id = target_list
      and user_id = auth.uid();

    get diagnostics changed = row_count;
    return changed > 0;
end;
$$;

-- Die Warteschlange. Ohne sie gaebe es keine Ruhezeit: wer drei Sachen hintereinander
-- aufschreibt, loeste sonst drei Mitteilungen aus.
create table if not exists public.shopping_push_queue (
    item_id uuid primary key references public.shopping_items on delete cascade,
    list_id uuid not null references public.shopping_lists on delete cascade,
    actor_id uuid references auth.users on delete set null,
    item_name text not null default '',
    -- Die Uhr des Servers, nicht die des Geraets: die Ruhezeit misst, wann der Artikel **hier**
    -- ankam. Eine falsch gestellte Geraeteuhr haette sie sonst entweder sofort abgelaufen oder
    -- nie.
    created_at timestamptz not null default now(),
    sent_at timestamptz
);

create index if not exists shopping_push_queue_pending_idx
    on public.shopping_push_queue (list_id, created_at)
    where sent_at is null;

-- Niemand ausser dem Dienst selbst hat hier etwas zu suchen: die Zeilen nennen fremde Artikel und
-- die Personen dahinter. Eingeschaltete Sicherheit ohne Richtlinie heisst genau das -- nur
-- `service_role` kommt daran vorbei.
alter table public.shopping_push_queue enable row level security;

create or replace function public.enqueue_shopping_push()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if new.deleted_at is not null or new.is_completed then
        return new;
    end if;

    -- In einer Liste, die man allein fuehrt, gibt es niemanden zu benachrichtigen.
    if (select count(*) from public.shopping_list_members m where m.list_id = new.list_id) < 2 then
        return new;
    end if;

    insert into public.shopping_push_queue (item_id, list_id, actor_id, item_name)
    values (new.id, new.list_id, coalesce(new.created_by, auth.uid()), new.name)
    on conflict (item_id) do nothing;

    return new;
end;
$$;

-- Nur beim Einfuegen. Ein Upsert, der eine vorhandene Zeile trifft, ist ein UPDATE und loest
-- nichts aus -- sonst meldete jedes Abhaken den Artikel noch einmal.
drop trigger if exists shopping_items_enqueue_push on public.shopping_items;
create trigger shopping_items_enqueue_push
    after insert on public.shopping_items
    for each row execute function public.enqueue_shopping_push();

-- Das Provider-Token fuer APNs. Apple weist ein zu haeufig erneuertes Token mit
-- "TooManyProviderTokenUpdates" ab -- hoechstens alle 20 Minuten ein neues. Ein Zwischenspeicher
-- im Prozess reicht dafuer nicht: die Funktion laeuft in kurzlebigen Isolaten, ein kaltes wuerde
-- jedes Mal ein neues erzeugen. Deshalb steht es hier.
create table if not exists public.apns_provider_token (
    id boolean primary key default true check (id),
    token text not null,
    created_at timestamptz not null default now()
);

alter table public.apns_provider_token enable row level security;

-- Der Takt, der die Warteschlange leert. Die Ruhezeit selbst steckt in der Funktion: sie nimmt
-- eine Liste erst, wenn deren juengster Artikel 60 Sekunden alt ist. Ein kuerzerer Takt als die
-- Ruhezeit ist noetig, damit die Mitteilung nicht bis zu einer Minute zu spaet kommt.
create extension if not exists pg_cron;
create extension if not exists pg_net;

-- Der Ausweis des Taktes steht im Vault und nicht hier: eine Migration liegt im Repo. Er ist ein
-- eigenes Geheimnis und ausdruecklich nicht der Projektschluessel -- was den Aufruf erlaubt und
-- was die Datenbank oeffnet, sind zwei verschiedene Dinge, und der Wechsel auf die neuen
-- Schluessel (`sb_publishable_…`, `sb_secret_…`) geht den Takt damit nichts an. Angelegt wird er
-- einmal von Hand, siehe supabase/functions/shopping-push/README.md.
do $$
begin
    perform cron.unschedule('shopping-push-flush');
exception
    when others then null;
end;
$$;

select cron.schedule(
    'shopping-push-flush',
    '30 seconds',
    $$
    select net.http_post(
        url := 'https://ofeldknwelqlfqlooiii.supabase.co/functions/v1/shopping-push',
        headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'x-yutrack-cron', (
                select decrypted_secret from vault.decrypted_secrets where name = 'push_cron_secret'
            )
        ),
        body := '{}'::jsonb,
        timeout_milliseconds := 20000
    );
    $$
);

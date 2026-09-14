-- Der Stand des Abos kommt jetzt aus dem App Store. Geschrieben wird er von der Edge Function
-- `app-store` -- aus den App Store Server Notifications (V2) und aus den Kaeufen, die die App
-- nach dem Kauf selbst einreicht --, und zwar ausschliesslich mit dem Secret-Key ueber
-- `apply_app_store_subscription`. Die App liest weiter allein `own_entitlement`.
--
-- Der Platzhalter `set_own_subscription` geht damit. Ein Abo, das der Client setzen kann, ist
-- keins; und zum Ausprobieren gibt es jetzt den echten Weg ueber die Sandbox.

alter table public.subscriptions
    add column if not exists original_transaction_id text,
    add column if not exists environment text,
    add column if not exists signed_at timestamptz;

-- Ueber die Kennung des urspruenglichen Kaufs findet eine Notification ihren Nutzer, auch wenn
-- sie kein `appAccountToken` traegt. Nicht eindeutig: dieselbe Kennung darf von einem Konto zu
-- einem anderen wandern (Konto geloescht, neu angelegt, Kaeufe wiederhergestellt); die Funktion
-- unten raeumt die alte Zeile dabei weg.
create index if not exists subscriptions_original_transaction_idx
    on public.subscriptions (original_transaction_id);

-- Was aus dem App Store hereinkam, zum Nachsehen. Ohne diese Tabelle liesse sich nicht sagen, ob
-- eine Notification je angekommen ist -- Apple zeigt das nirgends. Keine Richtlinien: nur der
-- Secret-Key liest und schreibt hier.
create table if not exists public.app_store_notifications (
    notification_uuid text primary key,
    notification_type text not null,
    subtype text,
    environment text,
    original_transaction_id text,
    user_id uuid,
    applied boolean not null default false,
    received_at timestamptz not null default now()
);

alter table public.app_store_notifications enable row level security;

-- Der eine Schreibweg. Vergleicht `signed_at`, damit eine verspaetete aeltere Nachricht einen
-- neueren Stand nicht ueberschreibt -- Apple stellt nicht in Reihenfolge zu, und die App reicht
-- ihre Kaeufe unabhaengig davon ein. Ein Kauf gehoert zu genau einem Konto: eine Zeile mit
-- derselben Kaufkennung an einem anderen Konto wird entfernt, sonst haetten zwei Konten ein Abo.
create or replace function public.apply_app_store_subscription(
    target uuid,
    new_status text,
    new_product_id text,
    new_expires_at timestamptz,
    new_original_transaction_id text,
    new_environment text,
    new_signed_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
    current_signed_at timestamptz;
begin
    if target is null then
        return false;
    end if;

    select signed_at into current_signed_at
      from public.subscriptions
     where user_id = target;

    if current_signed_at is not null and new_signed_at is not null and current_signed_at > new_signed_at then
        return false;
    end if;

    delete from public.subscriptions
     where original_transaction_id = new_original_transaction_id
       and user_id <> target;

    insert into public.subscriptions (
        user_id, status, product_id, expires_at, original_transaction_id, environment, signed_at
    )
    values (
        target, new_status, new_product_id, new_expires_at,
        new_original_transaction_id, new_environment, new_signed_at
    )
    on conflict (user_id) do update
        set status = excluded.status,
            product_id = excluded.product_id,
            expires_at = excluded.expires_at,
            original_transaction_id = excluded.original_transaction_id,
            environment = excluded.environment,
            signed_at = excluded.signed_at;

    return true;
end;
$$;

revoke execute on function public.apply_app_store_subscription(uuid, text, text, timestamptz, text, text, timestamptz) from public;
revoke execute on function public.apply_app_store_subscription(uuid, text, text, timestamptz, text, text, timestamptz) from anon, authenticated;
grant execute on function public.apply_app_store_subscription(uuid, text, text, timestamptz, text, text, timestamptz) to service_role;

drop function if exists public.set_own_subscription(boolean);

notify pgrst, 'reload schema';

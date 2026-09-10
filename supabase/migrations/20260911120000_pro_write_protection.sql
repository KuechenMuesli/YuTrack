-- Was mit einer geteilten Liste geschieht, deren Eigentuemer aufhoert zu zahlen: sie wird
-- **schreibgeschuetzt**, bis wieder jemand mit Pro sie besitzt. Gelesen wird weiter -- der
-- Einkaufszettel bleibt sichtbar, und niemand verliert seine Daten.
--
-- Die Pruefung haengt ausdruecklich **nicht** an den Lese-Richtlinien. Die traefe mitten im
-- Einkauf zu, wenn das Abo an der Kasse auslaeuft, und der Zettel waere im Laden weg.
--
-- Der Ausweg bleibt offen: `transfer_shopping_list_ownership` und `leave_shopping_list` laufen
-- als `security definer` und damit an den Richtlinien vorbei. Ein Eigentuemer, der nicht mehr
-- zahlt, kann seine Liste also an jemanden uebergeben, der zahlt -- und niemand sitzt in einer
-- Liste fest, die er nicht mehr aendern darf.

create or replace function public.is_list_writable(list uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
    select public.is_pro_user((select owner_id from public.shopping_lists where id = list));
$$;

-- Damit die App den Grund **zeigen** kann, statt eine Aenderung ins Leere laufen zu lassen: eine
-- berechnete Spalte, die PostgREST auf Anfrage mitliefert (`select=*,owner_is_pro`). Ohne sie
-- schriebe das Geraet munter weiter und der Abgleich schluege still fehl.
create or replace function public.owner_is_pro(l public.shopping_lists)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
    select public.is_pro_user(l.owner_id);
$$;

-- Schreiben nur, wenn die Liste schreibbar ist. Lesen und Loeschen bleiben unangetastet: den
-- eigenen Bestand aufzuraeumen muss immer moeglich sein.
drop policy if exists "Listen aendern" on public.shopping_lists;
create policy "Listen aendern" on public.shopping_lists
    for update using (
        (owner_id = auth.uid() or public.is_list_member(id, 'editor'))
        and public.is_list_writable(id)
    )
    with check (
        (owner_id = auth.uid() or public.is_list_member(id, 'editor'))
        and public.is_list_writable(id)
    );

drop policy if exists "Artikel anlegen" on public.shopping_items;
create policy "Artikel anlegen" on public.shopping_items
    for insert with check (
        public.is_list_member(list_id, 'editor') and public.is_list_writable(list_id)
    );

drop policy if exists "Artikel aendern" on public.shopping_items;
create policy "Artikel aendern" on public.shopping_items
    for update using (
        public.is_list_member(list_id, 'editor') and public.is_list_writable(list_id)
    )
    with check (
        public.is_list_member(list_id, 'editor') and public.is_list_writable(list_id)
    );

-- Der Stand des Abos zum Ausprobieren, solange es nichts zu kaufen gibt.
--
-- **Das hier muss weg, sobald StoreKit steht.** Bis dahin gibt es keinen anderen Weg, eine Zeile
-- in `subscriptions` entstehen zu lassen, und ohne eine solche Zeile laesst sich weder die
-- Schranke noch dieser Schreibschutz ueberhaupt ausprobieren. Danach schreibt allein die
-- Server-Notification mit dem Secret-Key -- ein Abo, das der Client setzen kann, ist keins.
create or replace function public.set_own_subscription(active boolean)
returns boolean
language sql
security definer
set search_path = public
as $$
    insert into public.subscriptions (user_id, status, product_id, expires_at)
    values (
        auth.uid(),
        case when active then 'active' else 'none' end,
        case when active then 'debug.manual' else null end,
        null
    )
    on conflict (user_id) do update
        set status = excluded.status,
            product_id = excluded.product_id,
            expires_at = excluded.expires_at
    returning status = 'active';
$$;

revoke execute on function public.set_own_subscription(boolean) from public;
grant execute on function public.set_own_subscription(boolean) to authenticated;

notify pgrst, 'reload schema';

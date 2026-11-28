-- ============================================================
-- J-STORE: Post-launch features — single combined migration
-- Covers all additions made after the initial schema:
--
--   1.  seller_id_card_back          — id_document_back_url on seller_applications
--   2.  payment_verifications fix    — nullable order_id, add order_group_id
--   3.  order_groups pickup columns  — payment_phone, payment_amount, payment_link
--   4.  reject_pickup_payment        — secure RPC wrapper
--   5.  deliveries extra columns     — seller_ready_at, dual-confirm flags
--   6.  delivery_wallet_transactions — table + RLS
--   7.  delivery earnings trigger    — credit_delivery_agent (fee - 500)
--   8.  delivery status guard        — guard_delivery_status_transition
--   9.  commission rate → 10%
--  10.  mark_delivery_ready          — seller/admin RPC
--  11.  confirm_delivery_received    — buyer confirms = escrow release
--  12.  confirm_order_receipt        — alias kept for backwards compat
--  13.  auto_release_delivered_escrow
--  14.  notify_seller_on_delivery_update trigger
--  15.  notify_staff_on_courier_claim trigger
--  16.  seller_stores address columns
--  17.  get_courier_deliveries       — full version with seller info
--  18.  get_admin_deliveries         — full version with seller info + ready_at
--  19.  get_delivery_agent_earnings
--  20.  platform_ledger table + RLS
--  21.  release_order_escrow         — with ledger recording
--  22.  credit_delivery_agent updated — with ledger recording
--  23.  get_platform_ledger_summary
--  24.  get_best_sellers
--  25.  get_active_product_boosts
--  26.  get_product_reviews
--  27.  get_product_rating_stats
--  28.  get_reviewable_items
--  29.  auto_assign_courier
--  30.  get_platform_revenue_stats
--  31.  notifications staff insert policy
-- ============================================================

-- ── 1. seller_applications — id_document_back_url ────────────────────────
alter table public.seller_applications
  add column if not exists id_document_back_url text;

-- ── 2. payment_verifications — make order_id nullable ────────────────────
alter table public.payment_verifications
  alter column order_id drop not null;

alter table public.payment_verifications
  add column if not exists order_group_id uuid
    references public.order_groups(id) on delete cascade;

create index if not exists pv_order_group_idx
  on public.payment_verifications(order_group_id);

-- ── 3. order_groups — pickup flow columns ────────────────────────────────
alter table public.order_groups
  add column if not exists payment_phone  text,
  add column if not exists payment_amount numeric(12,2),
  add column if not exists payment_link   text;

-- ── 4. reject_pickup_payment ─────────────────────────────────────────────
create or replace function public.reject_pickup_payment(
  p_group  uuid,
  p_reason text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor uuid := auth.uid();
  v_group public.order_groups%rowtype;
begin
  if v_actor is null or not public.is_staff(v_actor) then
    raise exception 'Access denied';
  end if;

  select * into v_group from public.order_groups where id = p_group for update;
  if not found then raise exception 'Order group not found'; end if;

  if v_group.payment_status <> 'pending' then
    raise exception 'Order is no longer pending (current: %)', v_group.payment_status;
  end if;

  perform public.restore_order_group_inventory(p_group);

  update public.order_groups set payment_status = 'failed' where id = p_group;

  update public.orders
  set status = 'cancelled',
      cancelled_reason = coalesce(nullif(trim(p_reason), ''), 'Pickup payment not completed')
  where order_group_id = p_group and status in ('pending', 'confirmed');

  insert into public.notifications (user_id, title, body)
  values (
    v_group.buyer_id,
    'Payment not completed',
    'Payment for order ' || v_group.group_number ||
    ' was not completed. The order has been cancelled and your reserved stock has been released.' ||
    case when nullif(trim(p_reason), '') is not null then ' Reason: ' || trim(p_reason) else '' end
  );
end;
$$;

revoke all on function public.reject_pickup_payment(uuid, text) from public, anon;
grant execute on function public.reject_pickup_payment(uuid, text) to authenticated;

-- ── 5. deliveries — extra columns ────────────────────────────────────────
alter table public.deliveries
  add column if not exists seller_ready_at          timestamptz,
  add column if not exists seller_confirmed_pickup  boolean not null default false,
  add column if not exists courier_confirmed_pickup boolean not null default false;

-- ── 6. delivery_wallet_transactions table ─────────────────────────────────
create table if not exists public.delivery_wallet_transactions (
  id                    uuid    primary key default gen_random_uuid(),
  delivery_id           uuid    not null references public.deliveries(id) on delete cascade,
  delivery_personnel_id uuid    not null references public.delivery_personnel(id) on delete cascade,
  type                  text    not null check (type in ('delivery_fee','withdrawal','bonus','adjustment')),
  amount                numeric(12,2) not null,
  description           text,
  created_at            timestamptz not null default now()
);

alter table public.delivery_wallet_transactions enable row level security;

create index if not exists dwt_personnel_idx
  on public.delivery_wallet_transactions(delivery_personnel_id);

drop policy if exists "Delivery agents read own wallet"
  on public.delivery_wallet_transactions;
create policy "Delivery agents read own wallet"
  on public.delivery_wallet_transactions for select
  to authenticated
  using (exists (
    select 1 from public.delivery_personnel dp
    where dp.id = delivery_personnel_id and dp.user_id = auth.uid()
  ));

drop policy if exists "Staff manage delivery wallet"
  on public.delivery_wallet_transactions;
create policy "Staff manage delivery wallet"
  on public.delivery_wallet_transactions for all
  to authenticated
  using (public.is_staff(auth.uid()))
  with check (public.is_staff(auth.uid()));

-- ── 7. delivery status guard trigger ──────────────────────────────────────
create or replace function public.guard_delivery_status_transition()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if old.status = new.status then return new; end if;

  if new.status = 'delivered'
     and old.status not in ('assigned','picked_up','in_transit') then
    raise exception 'Delivery cannot be marked as delivered without being assigned and picked up first';
  end if;

  if new.status = 'in_transit'
     and old.status not in ('picked_up','assigned') then
    raise exception 'Delivery cannot be in transit without being picked up first';
  end if;

  if new.status = 'picked_up' and old.status not in ('assigned') then
    raise exception 'Delivery cannot be picked up without being assigned first';
  end if;

  if new.status <> 'unassigned' and new.delivery_personnel_id is null then
    raise exception 'Cannot change delivery status without a delivery agent assigned';
  end if;

  return new;
end;
$$;

drop trigger if exists deliveries_status_guard on public.deliveries;
create trigger deliveries_status_guard
  before update of status on public.deliveries
  for each row
  when (old.status is distinct from new.status)
  execute function public.guard_delivery_status_transition();

-- ── 8. commission rate default → 10% ──────────────────────────────────────
alter table public.seller_stores
  alter column commission_rate set default 10.00;

update public.seller_stores
  set commission_rate = 10.00
  where commission_rate = 5.00;

-- ── 9. seller_stores — address columns ────────────────────────────────────
alter table public.seller_stores
  add column if not exists store_city    text,
  add column if not exists store_address text;

-- ── 10. delivery_personnel — city column ──────────────────────────────────
alter table public.delivery_personnel
  add column if not exists city text;

-- ── 11. platform_ledger table ─────────────────────────────────────────────
create table if not exists public.platform_ledger (
  id             uuid    primary key default gen_random_uuid(),
  entry_type     text    not null check (entry_type in (
                   'payment_received','escrow_held','escrow_released',
                   'commission_earned','seller_paid',
                   'delivery_fee_received','delivery_agent_paid'
                 )),
  order_group_id uuid    references public.order_groups(id) on delete set null,
  order_id       uuid    references public.orders(id) on delete set null,
  delivery_id    uuid    references public.deliveries(id) on delete set null,
  amount         numeric(14,2) not null,
  description    text,
  created_at     timestamptz not null default now()
);

alter table public.platform_ledger enable row level security;

drop policy if exists "Staff read platform ledger" on public.platform_ledger;
create policy "Staff read platform ledger"
  on public.platform_ledger for select
  to authenticated
  using (public.is_staff(auth.uid()));

drop policy if exists "Staff insert platform ledger" on public.platform_ledger;
create policy "Staff insert platform ledger"
  on public.platform_ledger for insert
  to authenticated
  with check (public.is_staff(auth.uid()));

create index if not exists pl_order_group_idx on public.platform_ledger(order_group_id);
create index if not exists pl_created_at_idx  on public.platform_ledger(created_at desc);

-- ── 12. notifications — staff insert policy ───────────────────────────────
drop policy if exists "Staff insert notifications" on public.notifications;
create policy "Staff insert notifications"
  on public.notifications for insert
  to authenticated
  with check (public.is_staff(auth.uid()));

-- ═══════════════════════════════════════════════════════════════════════════
-- FUNCTIONS & TRIGGERS
-- Drop with CASCADE where needed, then recreate cleanly.
-- ═══════════════════════════════════════════════════════════════════════════

-- ── 13. credit_delivery_agent ─────────────────────────────────────────────
drop trigger if exists deliveries_credit_agent on public.deliveries;
drop function if exists public.credit_delivery_agent() cascade;

create or replace function public.credit_delivery_agent()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_fee          numeric;
  v_earnings     numeric;
  v_platform_cut numeric := 500;
begin
  if new.status <> 'delivered' or old.status = 'delivered' then return new; end if;
  if new.delivery_personnel_id is null then return new; end if;

  v_fee      := coalesce(new.delivery_fee, 0);
  v_earnings := greatest(v_fee - v_platform_cut, 0);

  if v_earnings > 0 then
    insert into public.delivery_wallet_transactions
      (delivery_id, delivery_personnel_id, type, amount, description)
    values
      (new.id, new.delivery_personnel_id, 'delivery_fee', v_earnings,
       'Delivery fee (platform cut: ' || v_platform_cut || ' XAF)');
  end if;

  if v_fee > 0 then
    insert into public.platform_ledger (entry_type, delivery_id, amount, description)
    values ('delivery_agent_paid', new.id, v_earnings,
            'Agent: ' || v_earnings || ' XAF | Platform: ' || v_platform_cut || ' XAF');
  end if;

  return new;
exception when others then
  return new;
end;
$$;

create trigger deliveries_credit_agent
  after update of status on public.deliveries
  for each row
  when (new.status = 'delivered' and old.status <> 'delivered')
  execute function public.credit_delivery_agent();

-- ── 14. notify_seller_on_delivery_update trigger ──────────────────────────
create or replace function public.notify_seller_on_delivery_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_store_owner uuid;
  v_order_number text;
  v_msg text;
begin
  select s.owner_id, o.order_number
    into v_store_owner, v_order_number
    from public.orders o
    join public.seller_stores s on s.id = o.store_id
   where o.id = new.order_id;

  if v_store_owner is null then return new; end if;

  v_msg := case new.status
    when 'assigned'   then 'A courier has been assigned to order #' || v_order_number || '.'
    when 'picked_up'  then 'Order #' || v_order_number || ' has been picked up by the courier.'
    when 'in_transit' then 'Order #' || v_order_number || ' is now in transit.'
    when 'delivered'  then 'Order #' || v_order_number || ' has been delivered to the customer!'
    when 'failed'     then 'Delivery failed for order #' || v_order_number || '. Contact admin.'
    else null
  end;

  if v_msg is not null then
    begin
      insert into public.notifications (user_id, title, body, related_order_id)
      values (v_store_owner, 'Delivery update', v_msg, new.order_id);
    exception when others then null;
    end;
  end if;

  return new;
end;
$$;

drop trigger if exists deliveries_notify_seller on public.deliveries;
create trigger deliveries_notify_seller
  after update of status on public.deliveries
  for each row
  when (old.status is distinct from new.status)
  execute function public.notify_seller_on_delivery_update();

-- ── 15. notify_staff_on_courier_claim trigger ─────────────────────────────
create or replace function public.notify_staff_on_courier_claim()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_courier_name text;
  v_order_number text;
begin
  if old.delivery_personnel_id is not null then return new; end if;
  if new.delivery_personnel_id is null then return new; end if;

  select p.display_name into v_courier_name
  from public.delivery_personnel dp
  join public.profiles p on p.id = dp.user_id
  where dp.id = new.delivery_personnel_id;

  select o.order_number into v_order_number
  from public.orders o where o.id = new.order_id;

  insert into public.notifications (user_id, title, body)
  select ur.user_id,
         'Delivery claimed',
         coalesce(v_courier_name, 'A courier') || ' claimed order #' ||
         coalesce(v_order_number, new.order_id::text)
  from public.user_roles ur
  where ur.role in ('admin', 'super_admin');

  return new;
exception when others then
  return new;
end;
$$;

drop trigger if exists deliveries_notify_staff_on_claim on public.deliveries;
create trigger deliveries_notify_staff_on_claim
  after update of delivery_personnel_id on public.deliveries
  for each row
  when (old.delivery_personnel_id is null and new.delivery_personnel_id is not null)
  execute function public.notify_staff_on_courier_claim();

-- ── 16. mark_delivery_ready ───────────────────────────────────────────────
create or replace function public.mark_delivery_ready(
  p_delivery_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor       uuid := auth.uid();
  v_delivery    public.deliveries%rowtype;
  v_store_owner uuid;
begin
  if v_actor is null then raise exception 'Not authenticated'; end if;

  select * into v_delivery from public.deliveries where id = p_delivery_id for update;
  if not found then raise exception 'Delivery not found'; end if;

  if not public.is_staff(v_actor) then
    select s.owner_id into v_store_owner
    from public.orders o
    join public.seller_stores s on s.id = o.store_id
    where o.id = v_delivery.order_id;

    if v_store_owner is null or v_store_owner <> v_actor then
      raise exception 'Only the seller or an admin can mark this delivery as ready';
    end if;
  end if;

  update public.deliveries set seller_ready_at = now() where id = p_delivery_id;

  -- Notify assigned courier
  if v_delivery.delivery_personnel_id is not null then
    insert into public.notifications (user_id, title, body)
    select dp.user_id, 'Order ready for pickup',
           'The seller confirmed the order is ready. Proceed to collect it.'
    from public.delivery_personnel dp
    where dp.id = v_delivery.delivery_personnel_id;
  end if;

  -- Notify buyer
  insert into public.notifications (user_id, title, body)
  select g.buyer_id, 'Order ready for pickup',
         'Your order has been prepared and is ready for the courier.'
  from public.orders o
  join public.order_groups g on g.id = o.order_group_id
  where o.id = v_delivery.order_id;
end;
$$;

revoke all on function public.mark_delivery_ready(uuid) from public, anon;
grant execute on function public.mark_delivery_ready(uuid) to authenticated;

-- ── 17. auto_assign_courier ───────────────────────────────────────────────
create or replace function public.auto_assign_courier(
  p_order_id  uuid,
  p_city      text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_courier_id  uuid;
  v_delivery_id uuid;
begin
  -- City match first, then global fallback, both least-loaded
  select dp.id into v_courier_id
    from public.delivery_personnel dp
   where dp.is_approved = true
     and lower(trim(coalesce(dp.city, ''))) = lower(trim(p_city))
   order by (
     select count(*) from public.deliveries d
     where d.delivery_personnel_id = dp.id
       and d.status in ('assigned','picked_up','in_transit')
   ) asc, dp.created_at asc
   limit 1;

  if v_courier_id is null then
    select dp.id into v_courier_id
      from public.delivery_personnel dp
     where dp.is_approved = true
     order by (
       select count(*) from public.deliveries d
       where d.delivery_personnel_id = dp.id
         and d.status in ('assigned','picked_up','in_transit')
     ) asc, dp.created_at asc
     limit 1;
  end if;

  if v_courier_id is null then return null; end if;

  update public.deliveries
     set delivery_personnel_id = v_courier_id,
         status                = 'assigned',
         assigned_at           = now()
   where order_id = p_order_id and status = 'unassigned'
  returning id into v_delivery_id;

  if v_delivery_id is null then return null; end if;

  insert into public.notifications (user_id, title, body)
  select dp.user_id, 'New delivery assigned',
         'A new order in ' || p_city || ' has been assigned to you.'
    from public.delivery_personnel dp where dp.id = v_courier_id;

  return v_courier_id;
end;
$$;

grant execute on function public.auto_assign_courier(uuid, text) to authenticated;

-- ── 18. release_order_escrow ──────────────────────────────────────────────
create or replace function public.release_order_escrow(
  p_group uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor      uuid := auth.uid();
  v_group      public.order_groups%rowtype;
  v_order      record;
  v_commission numeric;
  v_seller_amt numeric;
begin
  if v_actor is null or not public.is_staff(v_actor) then
    raise exception 'Access denied';
  end if;

  select * into v_group from public.order_groups where id = p_group for update;
  if not found then raise exception 'Order group not found'; end if;

  if v_group.payment_status not in ('held_in_escrow','confirmed') then
    raise exception 'Order group is not in escrow (current: %)', v_group.payment_status;
  end if;

  insert into public.platform_ledger (entry_type, order_group_id, amount, description)
  values ('escrow_released', p_group, v_group.total,
          'Escrow released for ' || v_group.group_number);

  update public.order_groups set payment_status = 'released' where id = p_group;

  update public.orders
  set status = 'completed'
  where order_group_id = p_group
    and status in ('confirmed','delivered','shipped','out_for_delivery','processing','pending');

  for v_order in
    select o.id, o.subtotal, o.commission_rate_snapshot
    from public.orders o where o.order_group_id = p_group
  loop
    v_commission := round(v_order.subtotal * v_order.commission_rate_snapshot / 100, 2);
    v_seller_amt := v_order.subtotal - v_commission;
    insert into public.platform_ledger (entry_type, order_group_id, order_id, amount, description)
    values
      ('commission_earned', p_group, v_order.id, v_commission, '10% commission'),
      ('seller_paid',       p_group, v_order.id, v_seller_amt, 'Net to seller wallet');
  end loop;

  if v_group.delivery_fee_total > 0 then
    insert into public.platform_ledger (entry_type, order_group_id, amount, description)
    values ('delivery_fee_received', p_group, v_group.delivery_fee_total,
            'Delivery fee held by platform');
  end if;

  insert into public.notifications (user_id, title, body)
  values (v_group.buyer_id, 'Payment released',
          'Your payment for order ' || v_group.group_number || ' has been released to the seller. Thank you!');
end;
$$;

revoke all on function public.release_order_escrow(uuid) from public, anon;
grant execute on function public.release_order_escrow(uuid) to authenticated;

-- ── 19. confirm_delivery_received (buyer = escrow release) ────────────────
create or replace function public.confirm_delivery_received(
  p_order_group_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_buyer  uuid := auth.uid();
  v_group  public.order_groups%rowtype;
  v_order  record;
  v_commission numeric;
  v_seller_amt numeric;
begin
  if v_buyer is null then raise exception 'Not authenticated'; end if;

  select * into v_group
  from public.order_groups
  where id = p_order_group_id and buyer_id = v_buyer
  for update;

  if not found then raise exception 'Order not found or does not belong to you'; end if;

  if v_group.payment_status not in ('held_in_escrow','confirmed') then
    raise exception 'Order cannot be confirmed in its current state: %', v_group.payment_status;
  end if;

  insert into public.platform_ledger (entry_type, order_group_id, amount, description)
  values ('escrow_released', p_order_group_id, v_group.total,
          'Escrow released by buyer confirmation');

  update public.order_groups set payment_status = 'released' where id = p_order_group_id;

  update public.orders
  set status = 'completed'
  where order_group_id = p_order_group_id
    and status in ('confirmed','delivered','shipped','out_for_delivery','processing','pending');

  for v_order in
    select o.id, o.subtotal, o.commission_rate_snapshot
    from public.orders o where o.order_group_id = p_order_group_id
  loop
    v_commission := round(v_order.subtotal * v_order.commission_rate_snapshot / 100, 2);
    v_seller_amt := v_order.subtotal - v_commission;
    insert into public.platform_ledger (entry_type, order_group_id, order_id, amount, description)
    values
      ('commission_earned', p_order_group_id, v_order.id, v_commission, '10% commission'),
      ('seller_paid',       p_order_group_id, v_order.id, v_seller_amt, 'Net to seller wallet');
  end loop;

  if v_group.delivery_fee_total > 0 then
    insert into public.platform_ledger (entry_type, order_group_id, amount, description)
    values ('delivery_fee_received', p_order_group_id, v_group.delivery_fee_total,
            'Delivery fee held by platform');
  end if;

  insert into public.notifications (user_id, title, body)
  values (v_buyer, 'Delivery confirmed',
          'Your delivery has been confirmed. Payment released to the seller. Thank you!');
end;
$$;

revoke all on function public.confirm_delivery_received(uuid) from public, anon;
grant execute on function public.confirm_delivery_received(uuid) to authenticated;

-- ── 20. confirm_order_receipt — alias for backwards compat ────────────────
create or replace function public.confirm_order_receipt(
  p_order_group_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.confirm_delivery_received(p_order_group_id);
end;
$$;

revoke all on function public.confirm_order_receipt(uuid) from public, anon;
grant execute on function public.confirm_order_receipt(uuid) to authenticated;

-- ── 21. auto_release_delivered_escrow ─────────────────────────────────────
create or replace function public.auto_release_delivered_escrow()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_group record;
begin
  for v_group in
    select og.id, og.buyer_id, og.group_number
    from public.order_groups og
    where og.payment_status in ('held_in_escrow','confirmed')
      and exists (
        select 1 from public.orders o
        join public.deliveries d on d.order_id = o.id
        where o.order_group_id = og.id
          and d.status = 'delivered'
          and d.delivered_at < now() - interval '7 days'
      )
  loop
    update public.order_groups set payment_status = 'released' where id = v_group.id;
    update public.orders set status = 'completed'
    where order_group_id = v_group.id
      and status in ('confirmed','delivered','shipped','out_for_delivery');
    insert into public.notifications (user_id, title, body)
    values (v_group.buyer_id, 'Order completed',
            'Your order ' || v_group.group_number || ' auto-completed 7 days after delivery.');
  end loop;
end;
$$;

-- ── 22. get_courier_deliveries ────────────────────────────────────────────
drop function if exists public.get_courier_deliveries() cascade;

create function public.get_courier_deliveries()
returns table (
  id                     uuid,
  order_id               uuid,
  delivery_personnel_id  uuid,
  status                 public.delivery_status,
  assigned_at            timestamptz,
  picked_up_at           timestamptz,
  delivered_at           timestamptz,
  proof_photo_url        text,
  customer_signature_url text,
  delivery_fee           numeric,
  created_at             timestamptz,
  updated_at             timestamptz,
  order_total            numeric,
  ship_recipient         text,
  ship_phone             text,
  ship_city              text,
  ship_quarter           text,
  ship_landmark          text,
  seller_store_name      text,
  seller_city            text,
  seller_address         text,
  seller_ready           boolean
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_personnel uuid;
  v_staff     boolean := public.is_staff(auth.uid());
begin
  select dp.id into v_personnel
    from public.delivery_personnel dp
   where dp.user_id = auth.uid() and dp.is_approved;

  if v_personnel is null and not v_staff then return; end if;

  return query
    select d.id, d.order_id, d.delivery_personnel_id, d.status,
           d.assigned_at, d.picked_up_at, d.delivered_at,
           d.proof_photo_url, d.customer_signature_url, d.delivery_fee,
           d.created_at, d.updated_at,
           o.total,
           g.shipping_recipient_name, g.shipping_phone,
           g.shipping_city, g.shipping_quarter, g.shipping_landmark,
           ss.store_name, ss.store_city, ss.store_address,
           (d.seller_ready_at is not null) as seller_ready
      from public.deliveries d
      join public.orders o          on o.id = d.order_id
      join public.order_groups g    on g.id = o.order_group_id
      join public.seller_stores ss  on ss.id = o.store_id
     where (
       v_staff
       or (d.delivery_personnel_id = v_personnel
           and d.status in ('assigned','picked_up','in_transit','delivered'))
       or (d.delivery_personnel_id is null
           and d.status = 'unassigned'
           and d.seller_ready_at is not null)
     )
     order by d.created_at desc;
end;
$$;

grant execute on function public.get_courier_deliveries() to authenticated;

-- ── 23. get_admin_deliveries ──────────────────────────────────────────────
drop function if exists public.get_admin_deliveries() cascade;

create function public.get_admin_deliveries()
returns table (
  id                    uuid,
  order_id              uuid,
  delivery_personnel_id uuid,
  status                public.delivery_status,
  assigned_at           timestamptz,
  picked_up_at          timestamptz,
  delivered_at          timestamptz,
  delivery_fee          numeric,
  created_at            timestamptz,
  order_number          text,
  order_total           numeric,
  ship_city             text,
  ship_quarter          text,
  ship_recipient        text,
  courier_name          text,
  seller_ready_at       timestamptz,
  seller_store_name     text,
  seller_phone          text,
  seller_city           text,
  seller_address        text
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_staff(auth.uid()) then raise exception 'Access denied'; end if;

  return query
    select d.id, d.order_id, d.delivery_personnel_id, d.status,
           d.assigned_at, d.picked_up_at, d.delivered_at,
           d.delivery_fee, d.created_at,
           o.order_number, o.total,
           og.shipping_city, og.shipping_quarter,
           og.shipping_recipient_name,
           p.display_name,
           d.seller_ready_at,
           ss.store_name, sp.phone,
           ss.store_city, ss.store_address
      from public.deliveries d
      join public.orders o          on o.id = d.order_id
      join public.order_groups og   on og.id = o.order_group_id
      join public.seller_stores ss  on ss.id = o.store_id
      left join public.delivery_personnel dp on dp.id = d.delivery_personnel_id
      left join public.profiles p            on p.id = dp.user_id
      left join public.profiles sp           on sp.id = ss.owner_id
     order by
       case when d.seller_ready_at is null then 0
            when d.status = 'unassigned'   then 1
            when d.status = 'assigned'     then 2
            when d.status = 'picked_up'    then 3
            when d.status = 'in_transit'   then 4
            when d.status = 'delivered'    then 5
            else 6 end,
       d.created_at desc;
end;
$$;

grant execute on function public.get_admin_deliveries() to authenticated;

-- ── 24. get_delivery_agent_earnings ───────────────────────────────────────
create or replace function public.get_delivery_agent_earnings()
returns table (
  total_earned    numeric,
  total_withdrawn numeric,
  balance         numeric,
  delivery_count  bigint
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_agent     uuid;
  v_earned    numeric := 0;
  v_withdrawn numeric := 0;
  v_count     bigint  := 0;
begin
  select dp.id into v_agent
  from public.delivery_personnel dp where dp.user_id = auth.uid();

  if v_agent is null then
    return query select 0::numeric, 0::numeric, 0::numeric, 0::bigint;
    return;
  end if;

  select coalesce(sum(amount), 0), count(*)
    into v_earned, v_count
    from public.delivery_wallet_transactions
   where delivery_personnel_id = v_agent
     and type in ('delivery_fee','bonus','adjustment')
     and amount > 0;

  select coalesce(sum(abs(amount)), 0)
    into v_withdrawn
    from public.delivery_wallet_transactions
   where delivery_personnel_id = v_agent and type = 'withdrawal';

  return query select v_earned, v_withdrawn, v_earned - v_withdrawn, v_count;
end;
$$;

grant execute on function public.get_delivery_agent_earnings() to authenticated;

-- ── 25. get_platform_revenue_stats ────────────────────────────────────────
create or replace function public.get_platform_revenue_stats()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_staff(auth.uid()) then raise exception 'Access denied'; end if;

  return jsonb_build_object(
    'total_gmv',
    coalesce((select sum(total) from public.order_groups
              where payment_status in ('held_in_escrow','released','confirmed')), 0),
    'total_payments_in',
    coalesce((select sum(total) from public.order_groups
              where payment_status in ('held_in_escrow','released','confirmed')), 0),
    'pending_payments',
    coalesce((select sum(total) from public.order_groups where payment_status = 'pending'), 0),
    'escrow_balance',
    coalesce((select sum(total) from public.order_groups where payment_status = 'held_in_escrow'), 0),
    'total_paid_out',
    coalesce((select sum(amount) from public.withdrawal_requests where status = 'paid'), 0),
    'total_seller_earnings',
    coalesce((select sum(amount) from public.seller_wallet_transactions), 0),
    'pending_withdrawals',
    coalesce((select sum(amount) from public.withdrawal_requests
              where status in ('pending','processing')), 0),
    'revenue_this_month',
    coalesce((select sum(total) from public.order_groups
              where payment_status in ('held_in_escrow','released','confirmed')
                and created_at >= date_trunc('month', now())), 0),
    'revenue_last_month',
    coalesce((select sum(total) from public.order_groups
              where payment_status in ('held_in_escrow','released','confirmed')
                and created_at >= date_trunc('month', now()) - interval '1 month'
                and created_at <  date_trunc('month', now())), 0),
    'orders_this_month',
    coalesce((select count(*) from public.order_groups
              where created_at >= date_trunc('month', now())), 0),
    'total_confirmed_orders',
    coalesce((select count(*) from public.order_groups
              where payment_status in ('held_in_escrow','released','confirmed')), 0)
  );
end;
$$;

grant execute on function public.get_platform_revenue_stats() to authenticated;

-- ── 26. get_platform_ledger_summary ───────────────────────────────────────
create or replace function public.get_platform_ledger_summary()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_staff(auth.uid()) then raise exception 'Access denied'; end if;

  return jsonb_build_object(
    'total_escrow_released',
    coalesce((select sum(amount) from public.platform_ledger where entry_type = 'escrow_released'), 0),
    'total_commission_earned',
    coalesce((select sum(amount) from public.platform_ledger where entry_type = 'commission_earned'), 0),
    'total_seller_paid',
    coalesce((select sum(amount) from public.platform_ledger where entry_type = 'seller_paid'), 0),
    'total_delivery_fees',
    coalesce((select sum(amount) from public.platform_ledger where entry_type = 'delivery_fee_received'), 0),
    'total_delivery_agents_paid',
    coalesce((select sum(amount) from public.platform_ledger where entry_type = 'delivery_agent_paid'), 0)
  );
end;
$$;

grant execute on function public.get_platform_ledger_summary() to authenticated;

-- ── 27. get_best_sellers ──────────────────────────────────────────────────
create or replace function public.get_best_sellers(
  p_limit integer default 8
)
returns table (product_id uuid, total_sold bigint)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  return query
    select oi.product_id, sum(oi.quantity)::bigint
      from public.order_items oi
      join public.orders o   on o.id = oi.order_id
      join public.products p on p.id = oi.product_id
     where o.status not in ('cancelled','disputed')
       and p.status = 'approved'
     group by oi.product_id
     order by 2 desc
     limit p_limit;
end;
$$;

grant execute on function public.get_best_sellers(integer) to authenticated, anon;

-- ── 28. get_active_product_boosts ─────────────────────────────────────────
create or replace function public.get_active_product_boosts()
returns table (product_id uuid, tier text)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  return query
    select p.id, sb.tier::text
      from public.seller_boosts sb
      join public.seller_stores ss on ss.owner_id = sb.seller_id
      join public.products p        on p.store_id = ss.id
     where sb.is_active = true
       and (sb.ends_at is null or sb.ends_at > now())
       and p.status = 'approved'
       and sb.tier = (
         select max(sb2.tier)
           from public.seller_boosts sb2
          where sb2.seller_id = sb.seller_id
            and sb2.is_active = true
            and (sb2.ends_at is null or sb2.ends_at > now())
       );
end;
$$;

grant execute on function public.get_active_product_boosts() to authenticated, anon;

-- ── 29. get_product_reviews ───────────────────────────────────────────────
create or replace function public.get_product_reviews(p_product_id uuid)
returns table (
  id uuid, reviewer_id uuid, product_id uuid,
  rating smallint, comment text, created_at timestamptz, reviewer_name text
)
language plpgsql stable security definer set search_path = public
as $$
begin
  return query
    select r.id, r.reviewer_id, r.product_id, r.rating, r.comment, r.created_at,
           coalesce(p.display_name, 'Verified buyer')
      from public.reviews r
      left join public.profiles p on p.id = r.reviewer_id
     where r.product_id = p_product_id
     order by r.created_at desc;
end;
$$;

grant execute on function public.get_product_reviews(uuid) to authenticated, anon;

-- ── 30. get_product_rating_stats ──────────────────────────────────────────
create or replace function public.get_product_rating_stats()
returns table (product_id uuid, avg_rating numeric, review_count bigint)
language plpgsql stable security definer set search_path = public
as $$
begin
  return query
    select r.product_id,
           round(avg(r.rating)::numeric, 1),
           count(*)::bigint
      from public.reviews r
      join public.products p on p.id = r.product_id
     where p.status = 'approved'
     group by r.product_id;
end;
$$;

grant execute on function public.get_product_rating_stats() to authenticated, anon;

-- ── 31. get_reviewable_items ──────────────────────────────────────────────
create or replace function public.get_reviewable_items(p_product_id uuid)
returns table (
  order_item_id uuid, order_number text,
  product_title text, quantity integer, created_at timestamptz
)
language plpgsql stable security definer set search_path = public
as $$
declare v_buyer uuid := auth.uid();
begin
  if v_buyer is null then return; end if;
  return query
    select oi.id, o.order_number, oi.product_title_snapshot, oi.quantity, oi.created_at
      from public.order_items oi
      join public.orders o       on o.id = oi.order_id
      join public.order_groups g on g.id = o.order_group_id
     where g.buyer_id    = v_buyer
       and o.status      = 'completed'
       and oi.product_id = p_product_id
       and not exists (select 1 from public.reviews r where r.order_item_id = oi.id)
     order by oi.created_at desc;
end;
$$;

grant execute on function public.get_reviewable_items(uuid) to authenticated;

-- ── 32. get_admin_orders ──────────────────────────────────────────────────
drop function if exists public.get_admin_orders() cascade;

create function public.get_admin_orders()
returns table (
  id                      uuid,
  order_number            text,
  status                  text,
  subtotal                numeric,
  total                   numeric,
  commission_rate_snapshot numeric,
  created_at              timestamptz,
  order_group_id          uuid,
  store_id                uuid,
  store_name              text,
  seller_phone            text,
  buyer_id                uuid,
  buyer_name              text,
  buyer_phone             text,
  payment_status          text,
  group_number            text,
  shipping_city           text,
  shipping_quarter        text,
  shipping_recipient_name text,
  delivery_status         text,
  items_count             bigint
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_staff(auth.uid()) then raise exception 'Access denied'; end if;

  return query
    select o.id, o.order_number, o.status::text,
           o.subtotal, o.total, o.commission_rate_snapshot,
           o.created_at, o.order_group_id,
           o.store_id, ss.store_name, sp.phone as seller_phone,
           g.buyer_id, bp.display_name as buyer_name, bp.phone as buyer_phone,
           g.payment_status::text, g.group_number,
           g.shipping_city, g.shipping_quarter, g.shipping_recipient_name,
           d.status::text as delivery_status,
           (select count(*) from public.order_items oi where oi.order_id = o.id) as items_count
      from public.orders o
      join public.order_groups g    on g.id = o.order_group_id
      join public.seller_stores ss   on ss.id = o.store_id
      left join public.profiles sp   on sp.id = ss.owner_id
      left join public.profiles bp   on bp.id = g.buyer_id
      left join public.deliveries d  on d.order_id = o.id
     order by o.created_at desc;
end;
$$;

grant execute on function public.get_admin_orders() to authenticated;

notify pgrst, 'reload schema';

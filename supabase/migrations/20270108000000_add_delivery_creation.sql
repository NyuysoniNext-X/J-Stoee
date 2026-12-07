-- Migration: Add delivery creation to confirm_order_group_payment
-- Created: 2027-01-08
-- Rollback: To undo, run the original function from 20270101000000_jstore_consolidated.sql lines 1670-1685

-- Replace the confirm_order_group_payment function to include delivery record creation
create or replace function public.confirm_order_group_payment(p_group uuid, p_provider_txn text default null)
returns void language plpgsql security definer set search_path=public as $$
declare v_actor uuid:=auth.uid(); v_grp public.order_groups%rowtype;
begin
  if v_actor is null or not public.is_staff(v_actor) then raise exception 'Access denied'; end if;
  select * into v_grp from public.order_groups where id=p_group for update;
  if not found then raise exception 'Order group not found'; end if;
  if v_grp.payment_status not in ('pending','processing') then raise exception 'Order is not awaiting payment confirmation (current: %)',v_grp.payment_status; end if;
  update public.order_groups set payment_status='held_in_escrow',updated_at=now() where id=p_group;
  update public.orders set status='confirmed',updated_at=now() where order_group_id=p_group and status='pending';
  update public.payment_verifications set status='confirmed',verified_by=v_actor,verified_at=now() where order_group_id=p_group and status='pending';
  
  -- Create delivery records for all confirmed orders in this group
  insert into public.deliveries (
    order_id,
    status,
    delivery_fee,
    pickup_address,
    is_fragile,
    seller_ready_at,
    seller_confirmed_pickup,
    courier_confirmed_pickup
  )
  select 
    o.id,
    'unassigned'::public.delivery_status,
    o.delivery_fee,
    null, -- Will be set by seller or auto-assigned
    false,
    null, -- Will be set when seller confirms
    false,
    false
  from public.orders o
  where o.order_group_id = p_group
    and o.status = 'confirmed'
    and not exists (
      select 1 from public.deliveries d where d.order_id = o.id
    );

  -- Notify sellers that they have a new order to prepare
  insert into public.notifications (user_id, title, body, link)
  select 
    ss.owner_id,
    'New order received',
    'Order ' || o.order_number || ' has been paid. Mark it ready for pickup when prepared.',
    '/seller/orders'
  from public.orders o
  join public.seller_stores ss on ss.id = o.store_id
  where o.order_group_id = p_group
    and o.status = 'confirmed';
  
  insert into public.platform_ledger(entry_type,order_group_id,amount,description) values('payment_received',p_group,v_grp.total,'Payment confirmed for '||v_grp.group_number);
  insert into public.notifications(user_id,title,body) values(v_grp.buyer_id,'Payment confirmed','Your payment of '||(v_grp.total)||' XAF has been verified. Your order is now being processed.');
end; $$;

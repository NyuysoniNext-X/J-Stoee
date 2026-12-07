-- Migration: Add delivery creation to payment confirmation flow
-- Created: 2027-01-08
-- Purpose: Automatically create delivery records when orders are confirmed
--
-- Rollback: To undo this change, restore the original confirm_order_group_payment function:
-- CREATE OR REPLACE FUNCTION public.confirm_order_group_payment(p_group uuid, p_note text default null)
-- returns void language plpgsql security definer set search_path=public as $$
-- declare v_actor uuid:=auth.uid(); v_grp public.order_groups%rowtype;
-- begin
--   if v_actor is null or not public.is_staff(v_actor) then raise exception 'Access denied'; end if;
--   select * into v_grp from public.order_groups where id=p_group for update;
--   if not found then raise exception 'Order group not found'; end if;
--   if v_grp.payment_status not in ('pending','processing') then raise exception 'Order is not awaiting payment confirmation (current: %)',v_grp.payment_status; end if;
--   update public.order_groups set payment_status='held_in_escrow',updated_at=now() where id=p_group;
--   update public.orders set status='confirmed',updated_at=now() where order_group_id=p_group and status='pending';
--   update public.payment_verifications set status='confirmed',verified_by=v_actor,verified_at=now() where order_group_id=p_group and status='pending';
--   insert into public.platform_ledger(entry_type,order_group_id,amount,description) values('payment_received',p_group,v_grp.total,'Payment confirmed for '||v_grp.group_number);
--   insert into public.notifications(user_id,title,body) values(v_grp.buyer_id,'Payment confirmed','Your payment of '||(v_grp.total)||' XAF has been verified. Your order is now being processed.');
-- end; $$;

-- Enhanced version with delivery creation
CREATE OR REPLACE FUNCTION public.confirm_order_group_payment(p_group uuid, p_note text default null)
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
  INSERT INTO public.deliveries (
    order_id,
    status,
    delivery_fee,
    pickup_address,
    is_fragile,
    seller_ready_at,
    seller_confirmed_pickup,
    courier_confirmed_pickup
  )
  SELECT 
    o.id,
    'unassigned'::public.delivery_status,
    o.delivery_fee,
    NULL, -- Will be set by seller or auto-assigned
    FALSE,
    NULL, -- Will be set when seller confirms
    FALSE,
    FALSE
  FROM public.orders o
  WHERE o.order_group_id = p_group
    AND o.status = 'confirmed'
    AND NOT EXISTS (
      SELECT 1 FROM public.deliveries d WHERE d.order_id = o.id
    );

  -- Notify sellers that they have a new order to prepare
  INSERT INTO public.notifications (user_id, title, body, link)
  SELECT 
    ss.owner_id,
    'New order received',
    'Order ' || o.order_number || ' has been paid. Mark it ready for pickup when prepared.',
    '/seller/orders'
  FROM public.orders o
  JOIN public.seller_stores ss ON ss.id = o.store_id
  WHERE o.order_group_id = p_group
    AND o.status = 'confirmed';
  
  insert into public.platform_ledger(entry_type,order_group_id,amount,description) values('payment_received',p_group,v_grp.total,'Payment confirmed for '||v_grp.group_number);
  insert into public.notifications(user_id,title,body) values(v_grp.buyer_id,'Payment confirmed','Your payment of '||(v_grp.total)||' XAF has been verified. Your order is now being processed.');
end; $$;

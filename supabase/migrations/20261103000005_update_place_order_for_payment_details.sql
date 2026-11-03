-- Update place_order to accept and store payment_phone and payment_amount for Pickup flow

create or replace function public.place_order(
  p_cart jsonb,
  p_shipping jsonb,
  p_payment_method text,
  p_transaction_ref text default null,
  p_payment_phone text default null,
  p_payment_amount numeric default null,
  p_flow text default 'manual'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_buyer uuid := auth.uid();
  v_group_id uuid;
  v_group_number text;
  v_subtotal numeric := 0;
  v_delivery_fee numeric;
  v_total numeric;
  v_item jsonb;
  v_product record;
  v_variant record;
  v_order_id uuid;
  v_line_total numeric;
  v_orders_map jsonb := '{}'::jsonb;
  v_qty integer;
begin
  if v_buyer is null then
    raise exception 'Not authenticated';
  end if;
  if p_cart is null or jsonb_typeof(p_cart) <> 'array' or jsonb_array_length(p_cart) = 0 then
    raise exception 'Cart is empty';
  end if;
  if p_payment_method is null or p_payment_method not in ('mtn_momo', 'orange_money') then
    raise exception 'Unsupported payment method: %', p_payment_method;
  end if;
  if p_flow is null or p_flow not in ('manual', 'api', 'pickup') then
    raise exception 'Unsupported payment flow: %', p_flow;
  end if;
  -- Only require transaction_ref for manual flow
  if p_flow = 'manual' and coalesce(trim(p_transaction_ref), '') = '' then
    raise exception 'Transaction reference is required for manual flow';
  end if;
  -- Require payment_phone and payment_amount for pickup flow
  if p_flow = 'pickup' then
    if coalesce(trim(p_payment_phone), '') = '' then
      raise exception 'Payment phone is required for pickup flow';
    end if;
    if p_payment_amount is null or p_payment_amount <= 0 then
      raise exception 'Payment amount is required for pickup flow';
    end if;
  end if;
  if coalesce(trim(p_shipping->>'recipient_name'), '') = ''
    or coalesce(trim(p_shipping->>'phone'), '') = ''
    or coalesce(trim(p_shipping->>'landmark'), '') = '' then
    raise exception 'Complete the recipient and delivery address';
  end if;

  for v_item in select * from jsonb_array_elements(p_cart)
  loop
    v_qty := (v_item->>'quantity')::integer;
    if v_qty is null or v_qty < 1 then
      raise exception 'Invalid quantity for product %', v_item->>'product_id';
    end if;

    select p.* into v_product
    from public.products p
    where p.id = (v_item->>'product_id')::uuid
      and p.status = 'approved';
    if not found then
      raise exception 'Product % is not available', v_item->>'product_id';
    end if;

    select pv.* into v_variant
    from public.product_variants pv
    where pv.product_id = v_product.id
    order by pv.created_at asc
    limit 1
    for update;
    if not found then
      raise exception 'Product "%" has no stock record', v_product.title;
    end if;
    if v_variant.stock_quantity < v_qty then
      raise exception 'Not enough stock for "%" (have %, want %)',
        v_product.title, v_variant.stock_quantity, v_qty;
    end if;
  end loop;

  select sum(
    coalesce(pv.price_override, p.base_price) * (cart_item->>'quantity')::integer
  )
  into v_subtotal
  from jsonb_array_elements(p_cart) cart_item
  join public.products p on p.id = (cart_item->>'product_id')::uuid
  join lateral (
    select variant.price_override
    from public.product_variants variant
    where variant.product_id = p.id
    order by variant.created_at asc
    limit 1
  ) pv on true;

  v_delivery_fee := public.checkout_delivery_fee(
    p_shipping->>'city',
    p_shipping->>'quarter',
    v_subtotal
  );
  v_total := v_subtotal + v_delivery_fee;
  v_group_number := 'JSG-' || to_char(now(), 'YYMMDDHH24MISS') || '-' ||
    upper(substr(md5(random()::text), 1, 4));

  insert into public.order_groups (
    group_number, buyer_id, shipping_recipient_name, shipping_phone,
    shipping_city, shipping_quarter, shipping_landmark, payment_method,
    payment_status, subtotal, delivery_fee_total, total,
    payment_phone, payment_amount
  ) values (
    v_group_number, v_buyer,
    trim(p_shipping->>'recipient_name'), trim(p_shipping->>'phone'),
    p_shipping->>'city', p_shipping->>'quarter', trim(p_shipping->>'landmark'),
    p_payment_method::public.payment_method, 'pending',
    v_subtotal, v_delivery_fee, v_total,
    trim(p_payment_phone), p_payment_amount
  ) returning id into v_group_id;

  for v_item in select * from jsonb_array_elements(p_cart)
  loop
    v_qty := (v_item->>'quantity')::integer;
    select p.* into v_product
    from public.products p
    where p.id = (v_item->>'product_id')::uuid;

    select pv.* into v_variant
    from public.product_variants pv
    where pv.product_id = v_product.id
    order by pv.created_at asc
    limit 1
    for update;

    v_line_total := coalesce(v_variant.price_override, v_product.base_price) * v_qty;
    v_order_id := nullif(v_orders_map->>v_product.store_id::text, '')::uuid;
    if v_order_id is null then
      insert into public.orders (
        order_number, order_group_id, store_id, status, subtotal, delivery_fee, total
      ) values (
        'JS-' || to_char(now(), 'YYMMDDHH24MISS') || '-' ||
        upper(substr(md5(random()::text), 1, 4)),
        v_group_id, v_product.store_id, 'pending', 0, 0, 0
      ) returning id into v_order_id;
      v_orders_map := jsonb_set(
        v_orders_map,
        array[v_product.store_id::text],
        to_jsonb(v_order_id::text)
      );
    end if;

    insert into public.order_items (
      order_id, product_id, variant_id, product_title_snapshot,
      unit_price, quantity, line_total
    ) values (
      v_order_id, v_product.id, v_variant.id, v_product.title,
      coalesce(v_variant.price_override, v_product.base_price), v_qty, v_line_total
    );

    update public.product_variants
    set stock_quantity = stock_quantity - v_qty
    where id = v_variant.id;
  end loop;

  update public.orders o
  set subtotal = sub.total, total = sub.total
  from (
    select oi.order_id, sum(oi.line_total) as total
    from public.order_items oi
    where oi.order_id in (
      select value::text::uuid from jsonb_each_text(v_orders_map)
    )
    group by oi.order_id
  ) sub
  where o.id = sub.order_id;

  if p_flow = 'manual' then
    insert into public.payment_verifications (
      order_group_id, buyer_id, amount, payment_method, transaction_ref, status
    ) values (
      v_group_id, v_buyer, v_total, p_payment_method,
      trim(p_transaction_ref), 'pending'
    );

    insert into public.notifications (user_id, title, body)
    values (
      v_buyer,
      'Order received — payment under review',
      'Order ' || v_group_number ||
      ' is pending payment verification. We''ll confirm within 3 hours.'
    );
  elsif p_flow = 'pickup' then
    insert into public.notifications (user_id, title, body)
    values (
      v_buyer,
      'Order received — awaiting payment link',
      'Order ' || v_group_number ||
      ' has been received. An admin will send you a Pickup payment link to ' || trim(p_payment_phone) || ' shortly.'
    );
  end if;

  return jsonb_build_object(
    'order_group_id', v_group_id,
    'group_number', v_group_number,
    'total', v_total
  );
end;
$$;

grant execute on function public.place_order(jsonb, jsonb, text, text, text, numeric, text) to authenticated;

notify pgrst, 'reload schema';

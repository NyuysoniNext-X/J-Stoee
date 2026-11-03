-- Function for admins to set Pickup payment link on an order group

create or replace function public.update_order_payment_link(
  p_group uuid,
  p_payment_link text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_group public.order_groups%rowtype;
  v_actor uuid := auth.uid();
begin
  if auth.role() <> 'service_role' and not public.is_staff(v_actor) then
    raise exception 'not allowed';
  end if;

  select * into v_group
  from public.order_groups
  where id = p_group
  for update;
  if not found then
    raise exception 'order group not found';
  end if;

  update public.order_groups
  set payment_link = trim(p_payment_link)
  where id = p_group;

  -- Notify buyer that payment link is available
  insert into public.notifications (user_id, title, body)
  values (
    v_group.buyer_id,
    'Payment link available',
    'Your payment link for order ' || v_group.group_number ||
    ' is now available. Please complete payment using the link provided by the admin.'
  );
end;
$$;

revoke all on function public.update_order_payment_link(uuid, text) from public, anon;
grant execute on function public.update_order_payment_link(uuid, text) to authenticated, service_role;

notify pgrst, 'reload schema';

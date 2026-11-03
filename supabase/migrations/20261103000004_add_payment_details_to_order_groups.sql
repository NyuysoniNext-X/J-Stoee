-- Add payment_amount and payment_phone fields to order_groups
-- These will be filled by buyers at checkout for admins to use when sending Pickup payment requests

alter table public.order_groups
add column payment_amount numeric(12,2),
add column payment_phone text;

-- Add comments for documentation
comment on column public.order_groups.payment_amount is 'Payment amount entered by buyer for Pickup payment request';
comment on column public.order_groups.payment_phone is 'Phone number buyer wants to receive Pickup payment request on';

notify pgrst, 'reload schema';

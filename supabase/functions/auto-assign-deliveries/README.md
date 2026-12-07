# Auto-Assign Deliveries Edge Function

Automatically assigns deliveries to available couriers when sellers don't confirm within 30 minutes.

## Schedule with Supabase Cron

Go to Supabase Dashboard → Database → Cron Jobs and add:

```sql
SELECT cron.schedule(
  'auto-assign-deliveries-every-5-min',
  '*/5 * * * *', -- Every 5 minutes
  $$
  SELECT
    net.http_post(
      url:='https://<project-ref>.supabase.co/functions/v1/auto-assign-deliveries',
      headers:='{"Authorization": "Bearer <service-role-key>"}'::jsonb
    );
  $$
);
```

Replace `<project-ref>` with your Supabase project reference and `<service-role-key>` with your service role key.

## Manual Trigger (for testing)

```bash
curl -X POST https://<project-ref>.supabase.co/functions/v1/auto-assign-deliveries \
  -H "Authorization: Bearer <anon-key>"
```

## What It Does

1. Finds deliveries in `unassigned` status where:
   - Seller hasn't confirmed ready (seller_ready_at is NULL) for 30+ minutes since creation
   - OR seller confirmed but no agent claimed for 30+ minutes since seller_ready_at

2. For each delayed delivery:
   - Calls `auto_assign_courier` RPC to find available agent in the target city
   - Sets pickup_address to seller store location
   - Notifies admins if no agents are available

3. Returns summary: total deliveries processed, successfully assigned, and failed assignments

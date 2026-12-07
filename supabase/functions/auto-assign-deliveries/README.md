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
      headers:='{{"Authorization": "Bearer <service-role-key>"}}'::jsonb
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

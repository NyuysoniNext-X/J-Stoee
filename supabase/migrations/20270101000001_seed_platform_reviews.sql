-- ============================================================
-- Seed: Platform Reviews
-- Creates 4 ghost users in auth.users (if they don't exist)
-- and inserts modest, realistic platform reviews.
-- Safe to run multiple times (all inserts use ON CONFLICT DO NOTHING).
-- ============================================================

do $$
declare
  u1 uuid := '00000000-0000-0000-0000-000000000101';
  u2 uuid := '00000000-0000-0000-0000-000000000102';
  u3 uuid := '00000000-0000-0000-0000-000000000103';
  u4 uuid := '00000000-0000-0000-0000-000000000104';
begin

  -- Ghost users (seed-only accounts, no real login)
  insert into auth.users (id, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data, aud, role)
  values
    (u1, 'seed.onyx@gmail.com',   '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Aïcha M."}',   'authenticated', 'authenticated'),
    (u2, 'seed.leelenasheri@gmail.com', '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Yannick K."}', 'authenticated', 'authenticated'),
    (u3, 'seed.joshuaalomboseh@gmail.com',   '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Linda T."}',   'authenticated', 'authenticated'),
    (u4, 'seed.leedevtechhub@gmail.com',    '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Paul N."}',    'authenticated', 'authenticated')
  on conflict (id) do nothing;

  -- Matching profiles (handle_new_user trigger may already do this,
  -- but we insert explicitly in case it doesn't fire for manual inserts)
  insert into public.profiles (id, display_name, created_at, updated_at)
  values
    (u1, 'Aïcha M.',   now(), now()),
    (u2, 'Yannick K.', now(), now()),
    (u3, 'Linda T.',   now(), now()),
    (u4, 'Paul N.',    now(), now())
  on conflict (id) do nothing;

  -- Platform reviews
  insert into public.platform_reviews (reviewer_id, rating, comment, is_visible, created_at)
  values
    (u1, 4, 'Delivery came on time and the product was as described. I would order again.',
     true, now() - interval '5 days'),

    (u2, 5, 'Paid with MTN MoMo and it went through without any issues. Good experience overall.',
     true, now() - interval '3 days'),

    (u3, 4, 'Setting up my store was straightforward. I made my first sale within a week.',
     true, now() - interval '2 days'),

    (u4, 3, 'Decent platform. The checkout was smooth, though I had to wait a bit for payment confirmation.',
     true, now() - interval '1 day')
  on conflict do nothing;

end $$;

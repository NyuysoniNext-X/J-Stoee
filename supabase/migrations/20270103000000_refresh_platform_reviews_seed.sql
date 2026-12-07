-- ============================================================
-- Refresh: Platform Reviews Seed
-- Clears old duplicate seeded reviews and ghost users,
-- then inserts 6 seed users with varied, realistic reviews.
-- ============================================================

do $$
declare
  u1  uuid := '00000000-0000-0000-0000-000000000101';
  u2  uuid := '00000000-0000-0000-0000-000000000102';
  u3  uuid := '00000000-0000-0000-0000-000000000103';
  u4  uuid := '00000000-0000-0000-0000-000000000104';
  u5  uuid := '00000000-0000-0000-0000-000000000105';
  u6  uuid := '00000000-0000-0000-0000-000000000106';
  u7  uuid := '00000000-0000-0000-0000-000000000107';
  u8  uuid := '00000000-0000-0000-0000-000000000108';
begin

  -- Remove all existing seeded reviews (including duplicates from all seed UUIDs)
  DELETE FROM public.platform_reviews
  WHERE reviewer_id IN (u1, u2, u3, u4, u5, u6, u7, u8);

  -- Remove old ghost profiles
  DELETE FROM public.profiles
  WHERE id IN (u1, u2, u3, u4, u5, u6, u7, u8);

  -- Remove old ghost auth users
  DELETE FROM auth.users
  WHERE id IN (u1, u2, u3, u4, u5, u6, u7, u8);

  -- Insert 6 seed users with real Gmail addresses
  INSERT INTO auth.users (id, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data, aud, role)
  VALUES
    (u1, 'leelenasheri@gmail.com',   '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Leelena S."}',  'authenticated', 'authenticated'),
    (u2, 'onyx@gmail.com',           '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Onyx"}',        'authenticated', 'authenticated'),
    (u3, 'leedevtechhub@gmail.com',  '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Lee Dev"}',     'authenticated', 'authenticated'),
    (u4, 'joshuaalomboseh@gmail.com','', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Joshua A."}',   'authenticated', 'authenticated'),
    (u5, 'onyxasheri@gmail.com',     '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Onyx A."}',     'authenticated', 'authenticated'),
    (u6, 'asherixfree@gmail.com',    '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Asheri X."}',   'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  -- Insert matching profiles
  INSERT INTO public.profiles (id, display_name, created_at, updated_at)
  VALUES
    (u1, 'Leelena S.',  now(), now()),
    (u2, 'Onyx',        now(), now()),
    (u3, 'Lee Dev',     now(), now()),
    (u4, 'Joshua A.',   now(), now()),
    (u5, 'Onyx A.',     now(), now()),
    (u6, 'Asheri X.',   now(), now())
  ON CONFLICT (id) DO NOTHING;

  -- Insert 6 varied reviews
  INSERT INTO public.platform_reviews (reviewer_id, rating, comment, reviewer_name, is_visible, created_at)
  VALUES
    (u1, 5,
     'Ordered a blender from Douala and it arrived in two days. Exactly as described and well packaged. Very impressed!',
     'Leelena S.', true, now() - interval '6 days'),

    (u2, 5,
     'Paid with Orange Money and the payment confirmed instantly. The escrow system gave me peace of mind as a first-time buyer.',
     'Onyx', true, now() - interval '5 days'),

    (u3, 4,
     'Setting up my store took less than an hour. I had my first order within three days. The seller dashboard is clean and easy to use.',
     'Lee Dev', true, now() - interval '4 days'),

    (u4, 3,
     'Good experience overall. Checkout was smooth but delivery to Yaoundé took a day longer than estimated. Would still recommend.',
     'Joshua A.', true, now() - interval '3 days'),

    (u5, 5,
     'Customer support responded within minutes when I had a question about my order. That kind of service keeps me coming back.',
     'Onyx A.', true, now() - interval '2 days'),

    (u6, 4,
     'Found a laptop bag I had been searching for everywhere. Price was fair and the seller was responsive. Happy with the purchase.',
     'Asheri X.', true, now() - interval '1 day')
  ON CONFLICT DO NOTHING;

end $$;

-- ============================================================
-- Refresh: Platform Reviews Seed
-- Clears old duplicate seeded reviews and ghost users,
-- then inserts 8 fresh ghost users with varied, realistic reviews.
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

  -- Remove all existing seeded reviews (including duplicates)
  DELETE FROM public.platform_reviews
  WHERE reviewer_id IN (u1, u2, u3, u4, u5, u6, u7, u8);

  -- Remove old ghost profiles
  DELETE FROM public.profiles
  WHERE id IN (u1, u2, u3, u4, u5, u6, u7, u8);

  -- Remove old ghost auth users
  DELETE FROM auth.users
  WHERE id IN (u1, u2, u3, u4, u5, u6, u7, u8);

  -- Insert 8 fresh ghost users
  INSERT INTO auth.users (id, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data, aud, role)
  VALUES
    (u1, 'seed.aicha.mballa@jstore.cm',    '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Aïcha M."}',    'authenticated', 'authenticated'),
    (u2, 'seed.yannick.kom@jstore.cm',     '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Yannick K."}',  'authenticated', 'authenticated'),
    (u3, 'seed.linda.tchamba@jstore.cm',   '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Linda T."}',    'authenticated', 'authenticated'),
    (u4, 'seed.paul.nkeng@jstore.cm',      '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Paul N."}',     'authenticated', 'authenticated'),
    (u5, 'seed.grace.fouda@jstore.cm',     '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Grace F."}',    'authenticated', 'authenticated'),
    (u6, 'seed.boris.essama@jstore.cm',    '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Boris E."}',    'authenticated', 'authenticated'),
    (u7, 'seed.nadia.fotso@jstore.cm',     '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Nadia F."}',    'authenticated', 'authenticated'),
    (u8, 'seed.christian.biya@jstore.cm',  '', now(), now(), now(), '{"provider":"email"}', '{"display_name":"Christian B."}','authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  -- Insert matching profiles
  INSERT INTO public.profiles (id, display_name, created_at, updated_at)
  VALUES
    (u1, 'Aïcha M.',     now(), now()),
    (u2, 'Yannick K.',   now(), now()),
    (u3, 'Linda T.',     now(), now()),
    (u4, 'Paul N.',      now(), now()),
    (u5, 'Grace F.',     now(), now()),
    (u6, 'Boris E.',     now(), now()),
    (u7, 'Nadia F.',     now(), now()),
    (u8, 'Christian B.', now(), now())
  ON CONFLICT (id) DO NOTHING;

  -- Insert 8 fresh, varied reviews
  INSERT INTO public.platform_reviews (reviewer_id, rating, comment, reviewer_name, is_visible, created_at)
  VALUES
    (u1, 5,
     'Ordered a blender from Douala and it arrived in two days. Exactly as described and well packaged. Very impressed!',
     'Aïcha M.', true, now() - interval '6 days'),

    (u2, 5,
     'Paid with Orange Money and the payment confirmed instantly. The escrow system gave me peace of mind as a first-time buyer.',
     'Yannick K.', true, now() - interval '5 days'),

    (u3, 4,
     'Setting up my store took less than an hour. I had my first order within three days. The seller dashboard is clean and easy to use.',
     'Linda T.', true, now() - interval '4 days'),

    (u4, 3,
     'Good experience overall. Checkout was smooth but delivery to Yaoundé took a day longer than estimated. Would still recommend.',
     'Paul N.', true, now() - interval '3 days'),

    (u5, 5,
     'Customer support responded within minutes when I had a question about my order. That kind of service keeps me coming back.',
     'Grace F.', true, now() - interval '2 days'),

    (u6, 4,
     'Found a laptop bag I had been searching for everywhere. Price was fair and the seller was responsive. Happy with the purchase.',
     'Boris E.', true, now() - interval '36 hours'),

    (u7, 5,
     'As a seller, the payout process is transparent and fast. I received my earnings the same week. Highly recommend to other vendors.',
     'Nadia F.', true, now() - interval '20 hours'),

    (u8, 4,
     'The search and filter options make it easy to find exactly what you need. I bought home décor items and they were spot on.',
     'Christian B.', true, now() - interval '8 hours')
  ON CONFLICT DO NOTHING;

end $$;

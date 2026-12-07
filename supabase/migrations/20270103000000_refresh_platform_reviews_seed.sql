-- ============================================================
-- Refresh: Platform Reviews Seed
-- Clears ALL existing platform_reviews rows (old duplicates + stale seed),
-- then inserts 6 fresh reviews using the real accounts already in auth.users.
-- No new users are created — IDs are looked up by email at runtime.
-- ============================================================

do $$
declare
  u1  uuid;
  u2  uuid;
  u3  uuid;
  u4  uuid;
  u5  uuid;
  u6  uuid;
  -- old fixed seed UUIDs to clean up ghost rows from previous migrations
  old1 uuid := '00000000-0000-0000-0000-000000000101';
  old2 uuid := '00000000-0000-0000-0000-000000000102';
  old3 uuid := '00000000-0000-0000-0000-000000000103';
  old4 uuid := '00000000-0000-0000-0000-000000000104';
  old5 uuid := '00000000-0000-0000-0000-000000000105';
  old6 uuid := '00000000-0000-0000-0000-000000000106';
  old7 uuid := '00000000-0000-0000-0000-000000000107';
  old8 uuid := '00000000-0000-0000-0000-000000000108';
begin

  -- 1. Wipe all existing platform_reviews (removes duplicates and stale rows)
  DELETE FROM public.platform_reviews;

  -- 2. Remove old ghost profiles and users from previous seed runs
  DELETE FROM public.profiles
  WHERE id IN (old1, old2, old3, old4, old5, old6, old7, old8);

  DELETE FROM auth.users
  WHERE id IN (old1, old2, old3, old4, old5, old6, old7, old8);

  -- 3. Look up UUIDs of the real existing accounts by email
  SELECT id INTO u1 FROM auth.users WHERE email = 'leelenasheri@gmail.com'  LIMIT 1;
  SELECT id INTO u2 FROM auth.users WHERE email = 'onyx@gmail.com'           LIMIT 1;
  SELECT id INTO u3 FROM auth.users WHERE email = 'leedevtechhub@gmail.com'  LIMIT 1;
  SELECT id INTO u4 FROM auth.users WHERE email = 'joshuaalomboseh@gmail.com' LIMIT 1;
  SELECT id INTO u5 FROM auth.users WHERE email = 'onyxasheri@gmail.com'     LIMIT 1;
  SELECT id INTO u6 FROM auth.users WHERE email = 'asherixfree@gmail.com'    LIMIT 1;

  -- 4. Insert reviews only for accounts that exist (skip nulls gracefully)
  INSERT INTO public.platform_reviews (reviewer_id, rating, comment, reviewer_name, is_visible, created_at)
  SELECT * FROM (VALUES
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
  ) AS v(reviewer_id, rating, comment, reviewer_name, is_visible, created_at)
  WHERE v.reviewer_id IS NOT NULL;

end $$;

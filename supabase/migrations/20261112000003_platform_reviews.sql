-- ============================================================
-- Platform Reviews
-- Allows any authenticated user to leave a general review of
-- the J-Store platform. Reviews go live immediately but admins
-- can hide them via the is_visible flag.
--
-- Rate-limit note: the 3-hour cooldown between submissions is
-- enforced at the application layer (useSubmitPlatformReview in
-- src/lib/queries.ts) rather than here. A per-row check cannot
-- easily reference the user's most recent submission timestamp
-- without a custom function, and the application layer already
-- runs a lightweight SELECT before every INSERT to enforce it.
-- ============================================================

create table public.platform_reviews (
  id          uuid      primary key default gen_random_uuid(),
  reviewer_id uuid      not null references auth.users(id) on delete cascade,
  rating      smallint  not null check (rating >= 1 and rating <= 5),
  comment     text      not null,
  is_visible  boolean   not null default true,
  created_at  timestamptz not null default now()
);

alter table public.platform_reviews enable row level security;

-- Anyone can read visible reviews (including anonymous visitors)
create policy "platform_reviews_select_visible"
  on public.platform_reviews for select
  using (is_visible = true);

-- Authenticated users can insert their own reviews
create policy "platform_reviews_insert_own"
  on public.platform_reviews for insert
  to authenticated
  with check (reviewer_id = auth.uid());

-- Staff (admin or super_admin) can update is_visible.
-- Uses the same is_staff() helper used throughout the codebase.
create policy "platform_reviews_staff_update"
  on public.platform_reviews for update
  to authenticated
  using (public.is_staff(auth.uid()))
  with check (public.is_staff(auth.uid()));

-- Staff can also read hidden reviews (needed for the admin moderation page)
create policy "platform_reviews_staff_select_all"
  on public.platform_reviews for select
  to authenticated
  using (public.is_staff(auth.uid()));

create index platform_reviews_created_at_idx
  on public.platform_reviews (created_at desc);

create index platform_reviews_reviewer_idx
  on public.platform_reviews (reviewer_id);

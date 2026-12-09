# Investigation: Platform Reviews End-to-End Cross-Check

## Summary (read this first)

The reviews feature is **still broken on the landing page**. The earlier fix removed the `email` column, but both queries in `src/lib/queries.ts` still select `profiles(display_name)`, and **there is no foreign-key relationship between `platform_reviews` and `profiles`** — `platform_reviews.reviewer_id` references `auth.users(id)`, not `profiles(id)`. PostgREST therefore rejects the embedded join with **HTTP 400 PGRST200** ("Could not find a relationship between 'platform_reviews' and 'profiles'"), which makes `usePlatformReviews` throw and the UI show "Could not load reviews."

This was **verified live** against the production Supabase project `fnbwgnrzijwzouqluaum`:

- `GET /rest/v1/platform_reviews?select=*,profiles(display_name)` → **400** `{"code":"PGRST200", ...}`
- `GET /rest/v1/platform_reviews?select=*&is_visible=eq.true` → **200**, 18 rows.

Additionally, even if the FK existed, **RLS blocks anonymous users from reading `profiles`** (verified: anon `GET /rest/v1/profiles` returns `[]`), so `display_name` would come back null for every visitor and all reviews would render as "Anonymous". The data itself is fine — the table has real + seeded rows — so the failure is purely the query/relationship/RLS mismatch.

There is also a secondary bug: the seed migration was run multiple times, producing **duplicate seeded reviews** (the same 4 reviews repeated ~4x with different ids/timestamps).

---

## Evidence

### 1. Current queries in `src/lib/queries.ts`

`usePlatformReviews` (lines 175–189) and `useAllPlatformReviews` (lines 192–205) both run the identical select:

```
.from("platform_reviews")
.select("*, profiles(display_name)")
```

`usePlatformReviews` adds `.eq("is_visible", true).order("created_at", { ascending: false })`; `useAllPlatformReviews` omits the visibility filter (admin page). The mutation `useSubmitPlatformReview` (lines 208–243) queries only `platform_reviews.created_at` for the 3h cooldown and inserts `{ reviewer_id, rating, comment }` — those columns all exist. No `email` column remains anywhere in these queries.

### 2. `platform_reviews` table — schema and live state

Defined in `supabase/migrations/20270101000000_jstore_consolidated.sql` lines 2055–2062:

```sql
create table if not exists public.platform_reviews (
  id          uuid primary key default gen_random_uuid(),
  reviewer_id uuid not null references auth.users(id) on delete cascade,
  rating      smallint not null check (rating >= 1 and rating <= 5),
  comment     text not null,
  is_visible  boolean not null default true,
  created_at  timestamptz not null default now()
);
```

Columns: `id, reviewer_id, rating, comment, is_visible, created_at`. No `email` column (correct). Live REST query returns exactly these columns, so the deployed DB matches. RLS: public may select `is_visible = true`; authenticated may insert their own; staff may update and read all. The table **exists and is populated** (see §7).

### 3. `profiles` table

Defined at consolidated migration lines 128–139 (+ alterations 140–148):

`id (uuid PK → auth.users), display_name (text, nullable), avatar_url, phone, city, country, preferred_language, is_suspended, created_at, updated_at` (+ `referral_code`, `referred_by`, `commission_rate`).

So: **`display_name` exists** (nullable), `avatar_url` exists, there is **no `full_name` and no `email` column**. The `handle_new_user` trigger (lines 177–195) populates `display_name` from `raw_user_meta_data->>'display_name' ?? 'full_name' ?? email-prefix`, so profiles generally do have a display name — but anon users cannot read it (RLS, §4).

### 4. FK / PostgREST relationship — the core defect

`platform_reviews.reviewer_id → auth.users(id)`. There is **no FK from `platform_reviews` to `public.profiles`**, so PostgREST has no relationship to embed. The generated client types confirm it — `src/integrations/supabase/types.ts` (platform_reviews Relationships, ~line 1927):

```json
{ foreignKeyName: "platform_reviews_reviewer_id_fkey",
  columns: ["reviewer_id"], referencedRelation: "users", referencedColumns: ["id"] }
```

Only relation: → `users` (auth schema). Live proof:

```
GET .../rest/v1/platform_reviews?select=*,profiles(display_name)
→ 400 {"code":"PGRST200","details":"Searched for a foreign key relationship
  between 'platform_reviews' and 'profiles' in the schema 'public',
  but no matches were found.","hint":"Perhaps you meant 'platform_ledger' ..."}
```

**RLS second blocker:** `profiles` select policies are only "owner" (line 152) and "staff" (line 154). Verified live: anonymous `GET /rest/v1/profiles?select=display_name` → `200 []`. So even with a `reviewer_id → profiles(id)` FK, an anon visitor would get `profiles: null` on every review → all "Anonymous". (Note: PostgREST embedding of auth.users is also not exposed to the client, so joining `users(...)` isn't an option either.)

### 5. What `PlatformReviews.tsx` renders

`src/components/shop/PlatformReviews.tsx` uses: `review.rating` (stars), `review.comment`, `review.created_at` (relative date), and `review.profiles?.display_name` (name + avatar initial, fallback "Anonymous" / "?"). All of `rating`, `comment`, `created_at` come back fine in the raw `*` select; only `profiles` is the broken piece (null join key → 400 kills the whole request).

The admin page `src/routes/_authenticated/_admin/admin.platform-reviews.tsx` additionally does:

```ts
const name = r.profiles?.display_name ?? r.profiles?.email?.split("@")[0] ?? "Unknown";
```

`profiles.email` is **never selected and doesn't exist on profiles at all** — dead fallback, harmless (evaluates undefined → "Unknown") but confirms the old `email` assumption lingered. It renders `is_visible` (badge), `rating`, `comment`, `created_at` — all present in the raw row.

### 6. Other places querying `platform_reviews`

Full sweep of `src/`:
- `src/lib/queries.ts` lines 180, 197, 218, 235 — reviewed above; **no `email` column remains**.
- `src/routes/_authenticated/_admin/admin.platform-reviews.tsx` line 54 (visibility toggle update) — columns fine; its `r.profiles?.email` read is the only email residue (dead code, see §5).
- `src/integrations/supabase/types.ts` lines 1900/1927 — generated types.

The worktree at `.worktrees/post-launch-fixes` contains an older migrations tree but no divergent query code affecting this feature.

### 7. Data state (live, read-only check)

`GET /rest/v1/platform_reviews?select=*&is_visible=eq.true` → 200 with **18 rows**: 4 real seed reviews from users `…101`–`…104` (Aïcha M., Yannick K., Linda T., Paul N.) **each duplicated ~4 times** (the seed migration `20270101000001_seed_platform_reviews.sql` was re-run; its `on conflict do nothing` has no unique constraint to conflict on, since `id` is random per run), plus **1 genuine review** from a real user `263ad575-1d1a-…` (5 stars, "Makes Shopping easier and more secured with their escrow based services"). The table is not empty — the "Could not load reviews" message comes from the 400, not from missing data. (A separate "No reviews yet" empty state would only show with 0 rows.)

### 8. Type sync

`PlatformReview` in `src/lib/queries.ts` (lines 164–172):

```ts
{ id, reviewer_id, rating, comment, is_visible, created_at,
  profiles: { display_name: string | null } | null }
```

Row columns match the live table exactly. The `profiles` member matches what the code *wants* the query to return, but since the embed 400s, it never populates. Generated `types.ts` is also in sync row-wise. The only out-of-sync reference is the admin page's `r.profiles?.email` (field does not exist in type, query, or DB — always undefined).

---

## Conclusions

| Layer | State |
|---|---|
| Query columns | ✅ no `email` anymore |
| Query `profiles(display_name)` embed | ❌ no FK exists → PostgREST 400 (PGRST200), verified live |
| `profiles` readability for anon | ❌ RLS blocks anon → names would be null even with a FK |
| UI fields | ✅ all render fields except `profiles.display_name` (null/broken) |
| Data | ✅ 18 rows present (with seed duplicates) |
| Types | ✅ in sync (admin's `profiles?.email` is dead code) |

The previous fix addressed a symptom (`email` in the select) but the embed itself is invalid, so the landing-page review section still fails for every visitor.

## Recommendations (not implemented)

1. **Decouple the review list from `profiles` — recommended.** Remove `profiles(display_name)` from both selects and instead make reviewer names available to anon readers, in one of two ways:
   - **A (simplest, DB-only):** add a nullable `reviewer_name text` column to `platform_reviews`, populate it on insert (from the profile via a trigger or in `useSubmitPlatformReview`'s insert using the fetched profile), backfill existing rows, and have both the UI and admin page read `reviewer_name` directly. No new public exposure of `profiles`.
   - **B (query-only):** create a SECURITY DEFINER view/RPC (e.g. `public_review_feed`) that joins `platform_reviews` + `profiles.display_name` and grant anon select; point both queries at it. Keeps the schema normalized.
2. If instead you add a real FK `platform_reviews.reviewer_id → profiles(id)`, you must **also** add a public-readable policy limited to `display_name` for anon (e.g. a view over profiles exposing only `id, display_name`) — otherwise all names render "Anonymous" for logged-out visitors, the majority of landing-page traffic.
3. **Fix the admin fallback:** replace `r.profiles?.email?.split("@")[0]` with whatever source of name is chosen in (1), or remove it.
4. **Deduplicate the seeded reviews** (keep one of each of the 4 seed rows; the duplicates are pure `…101`–`…104` repeats) and add a unique constraint or idempotency guard so re-running the seed can't re-insert.
5. After the query change, re-verify live: `GET /rest/v1/platform_reviews?select=<new columns>` should return 200, and the landing page should show the reviews with names.

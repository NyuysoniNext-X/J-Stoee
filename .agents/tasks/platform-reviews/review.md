# Platform Reviews — Code Review

Commit: `48326b5` feat: add platform reviews feature  
Branch: `feature/platform-reviews` → `main`

---

## 1. Migration SQL (`supabase/migrations/20261112000003_platform_reviews.sql`)

All six required columns are present (`id`, `reviewer_id`, `rating`, `comment`, `is_visible`, `created_at`) with correct types and constraints (`rating` is `smallint check (1–5)`, `comment not null`, `is_visible default true`, timestamps).

RLS policies:
- **Public select visible**: `using (is_visible = true)` — no role restriction, covers anonymous visitors. ✓
- **Authenticated insert own**: `with check (reviewer_id = auth.uid())` — prevents row stuffing. ✓
- **Staff update**: `using (is_staff(...)) with check (is_staff(...))` — matches the existing pattern used throughout the codebase (confirmed `is_staff()` defined in `20260708120000_roles_and_profiles.sql`). ✓
- **Staff select all**: a second SELECT policy for authenticated staff to read hidden rows — required for the admin moderation page. ✓

Indexes on `created_at desc` and `reviewer_id` are appropriate.

## 2. Rate-limit logic (`src/lib/queries.ts` — `useSubmitPlatformReview`)

The 3-hour window is computed as `Date.now() - 3 * 60 * 60 * 1000`, querying rows with `created_at >= threeHoursAgo`. The `.single()` call ignores its error; when no row matches, `recent` is `null` and execution proceeds to insert. When a row exists, `nextAllowed` and `remaining` are computed correctly:

- `hours = Math.floor(remaining / 3600000)` — integer hours.
- `minutes = Math.ceil((remaining % 3600000) / 60000)` — partial minutes rounded up so the user is never told "0m" with real time remaining.
- Error format: `COOLDOWN:${hours}:${minutes}` — matches what `WritePlatformReview` parses.

Intentional trade-off: network errors on the rate-limit `SELECT` let the insert proceed (best-effort, documented in the migration comment). Not a correctness defect.

## 3. `WritePlatformReview` (`src/components/shop/WritePlatformReview.tsx`)

- Guards with `if (!isAuthenticated) return null` (line 19) — no component is rendered for unauthenticated users. The landing page additionally gates with `{user ? <WritePlatformReview /> : ...}`, so both caller and callee enforce auth.
- Cooldown parsing splits the error on `:` (index 0 = "COOLDOWN", 1 = hours, 2 = minutes). Display logic handles all combinations: `h>0 && m>0`, `h>0 only`, fallback to minutes-only.
- Submit button is disabled on `isCooldown`, preventing re-submission attempts while the error is shown.
- Textarea capped at 1000 chars client-side; matches no server-side `maxlength` but the DB column is `text` (unlimited), so the client cap is the only guard — acceptable as specified.
- Star picker resets on successful submit via `setRating(0); setComment("")`.

## 4. `PlatformReviews` (`src/components/shop/PlatformReviews.tsx`)

Renders all required fields: stars (`review.rating`), comment, reviewer name/initial from `profiles.display_name` or `profiles.email`, and relative date from `review.created_at`. Query includes the foreign key join: `profiles(display_name, email)`. Loading, error, and empty states are all handled.

## 5. Landing page Reviews section (`src/routes/index.tsx`)

Section at line 284:
- Uses `t("reviews.title")` and `t("reviews.subtitle")` for heading/subheading. ✓
- Renders `<PlatformReviews />` unconditionally (all users see existing reviews). ✓
- Conditionally renders `<WritePlatformReview />` for authenticated users, or a sign-in prompt using `t("signIn")` and `t("reviews.signInPrompt")` for unauthenticated visitors. ✓
- Sign-in link uses `href="/login"` — `/login` route exists (`src/routes/login.tsx`). ✓

## 6. i18n keys (`src/lib/i18n.tsx`)

All four required keys present with both `en` and `fr` translations:
- `reviews.title` (line 798)
- `reviews.subtitle` (line 802)
- `reviews.signInPrompt` (line 806)
- `signIn` (line 810)

The `Dict` type is `Record<string, { en: string; fr: string }>` and `t()` accepts `string`, so the new bare `"signIn"` key compiles without issues. No separate `en.json`/`fr.json` files exist in this project; all keys live in `i18n.tsx`.

## 7. Admin page (`src/routes/_authenticated/_admin/admin.platform-reviews.tsx`)

Route registered as `/_authenticated/_admin/admin/platform-reviews` (admin-guarded). Uses `useAllPlatformReviews()` which selects `is_visible` in its query. Table displays: Reviewer, Rating (star display), Comment (truncated), Date, Status badge (Visible/Hidden), and Action (Hide/Show toggle).

The toggle mutation calls `supabase.update({ is_visible: !current }).eq("id", id)`, then invalidates both `platform-reviews-admin` and `platform-reviews` query caches so the landing page reflects changes immediately. ✓

Admin dashboard card linking to `/admin/platform-reviews` added to `admin.dashboard.tsx`. ✓

## 8. Product review code untouched

`git diff --name-only` shows only the 9 expected files. No existing product review files touched.

## 9. Build evidence

Commit message records: **"Build: bun run build passed (vite client + ssr, no TS errors)"**. `routeTree.gen.ts` was regenerated to include the new route, confirming TanStack Router code-gen ran successfully.

---

## Verdict

No blockers found. All requirements are implemented correctly.

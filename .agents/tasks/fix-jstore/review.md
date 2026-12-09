# Code Review — fix-jstore

**Commit:** ae56dc8  
**Message:** `fix: mobile menu overflow, reviews 400 error, remove newsletter section`  
**Build evidence:** Commit message states "Verified: npm run build -- client and SSR both completed without errors."

---

## Task 1 — Mobile hamburger menu viewport overflow

**File:** `src/components/layout/Navbar.tsx`, line 250

**Change:** Added `overscroll-contain` class and `style={{ maxHeight: "100dvh" }}` to the mobile drawer panel `<div>`.

The panel already carried `absolute left-0 top-0 bottom-0` which pins it between the top and bottom of the viewport container, and `overflow-y-auto` for internal scrolling. The `overscroll-contain` prevents scroll chaining to the page body, and `maxHeight: 100dvh` caps the element at the visual viewport height on mobile browsers where `dvh` accounts for the collapsible browser chrome. This correctly addresses overflow outside the viewport.

**Result:** ✅ Fix is correct and sufficient.

---

## Task 2 — Supabase `platform_reviews` query 400 error

**Files:** `src/lib/queries.ts` lines 181 and 198; `src/components/shop/PlatformReviews.tsx` lines 19 and 28.

**Change:** Removed `email` from the PostgREST select string `profiles(display_name, email)` → `profiles(display_name)` in both `usePlatformReviews` and `useAllPlatformReviews`. Updated the `PlatformReview` type, the `avatarInitial` helper, and the `displayName` helper to remove all references to the nonexistent `email` column.

The 400 error was caused by PostgREST rejecting a column name that does not exist in the joined table. Removing `email` from the select eliminates the bad query. The type, helper functions, and display logic are consistent with the query change.

**Result:** ✅ Fix is correct and complete.

---

## Task 3 — Remove "10% off" newsletter section from homepage

**File:** `src/routes/index.tsx`

**Change:** Deleted the entire `{/* Newsletter */}` section (24 lines) containing the `<section>` with the discount heading, newsletter intro paragraph, email input, and Subscribe button. The diff confirms no residual JSX, state, or handler was left behind.

**Result:** ✅ Section fully removed.

---

## Protected files check

`git diff HEAD~1 HEAD -- vercel.json api/ssr.js wrangler.jsonc src/server.ts` returned empty output — none of these files were touched.

**Result:** ✅ All four protected files are unmodified.

---

## Build evidence

Commit message explicitly records: *"Verified: npm run build -- client and SSR both completed without errors."* No rerun required per review instructions.

---

## Findings

No blockers found.

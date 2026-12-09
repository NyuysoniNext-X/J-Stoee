# Investigation: "What happened to the revenue section of the super-admin and admin dashboards?"

## Summary answer

**There is no live revenue section on either dashboard, and there never was one backed by real data.** The revenue/GMV/escrow/commission figures the user has seen for admin and super-admin roles are **hardcoded mock numbers** on the shared role dashboard `/dashboard` (src/routes/_authenticated/dashboard.tsx, `stats()` function), not on the admin or super-admin dashboard pages themselves. Meanwhile the database already contains purpose-built revenue RPCs (`get_platform_revenue_stats()`, `get_platform_ledger_summary()`) defined in the consolidated migration, but **no frontend code anywhere in src/ calls them** — they are dead code. Nothing in the platform-reviews work, the reviewer_name column, or the review seed touched orders, order_groups, or the platform ledger, so nothing those changes did could have "broken" a revenue query — there is no revenue query to break. The user's complaint is best explained as: the dashboards show fake/placeholder revenue numbers (or the user expects a revenue section that was never wired up).

TypeScript is clean: `npx tsc --noEmit` exits 0 with no errors, and there are no broken imports related to revenue.

---

## Evidence

### 1. Route files

- Admin dashboard: `src/routes/_authenticated/_admin/admin.dashboard.tsx` (route `/_authenticated/_admin/admin/dashboard`)
- Super-admin dashboard: `src/routes/_authenticated/_super_admin/super-admin.dashboard.tsx` (route `/_authenticated/_super_admin/super-admin/dashboard`)
- Shared role dashboard (where the revenue-looking stat cards actually live): `src/routes/_authenticated/dashboard.tsx` (route `/_authenticated/dashboard`)
- Admin layout guard: `src/routes/_authenticated/_admin.tsx`

### 2. What the "revenue" rendering actually is

- `admin.dashboard.tsx` renders only count-based stat cards (profiles, sellers, products, orders) and quick-action links. **No revenue/GMV/money figures at all.** Its queries are `count: exact, head: true` counts on `profiles`, `user_roles`, `orders`, `products`, `seller_applications`, `payment_verifications`, `withdrawal_requests`, `delivery_applications`, `deliveries`.
- `super-admin.dashboard.tsx` is the same: role counts, order/product/user counts, and the delivery-applications review table. No revenue figures.
- `dashboard.tsx` (shared role dashboard) is where money figures appear, via the `stats(role, t)` function around lines 91–120:
  - seller: `s(t("roles.revenue_30d"), formatFCFA(845_000), ...)` — **hardcoded 845,000 FCFA**
  - admin: `s(t("roles.platform_gmv"), formatFCFA(12_400_000), ...)` — **hardcoded 12.4M GMV**
  - super_admin: `s(t("roles.escrow_balance"), formatFCFA(3_120_000), ...)` and `s(t("roles.commission_30d"), formatFCFA(620_000), ...)` — **hardcoded**
  - delivery: hardcoded 18,500 FCFA earnings
- The only real, data-backed revenue figure in the app is the **seller** dashboard: `src/routes/_authenticated/_seller/seller.dashboard.tsx` line 63, `const revenue = useMemo(() => items.reduce((s, i) => s + i.line_total, 0), [items])`, where `items` come from `order_items` joined `orders!inner(store_id)` filtered by the seller's store.
- A repo-wide search for `revenue|Revenue|total_gmv|revenue_this_month|platform_ledger` across `src/**` returns only: the two translation keys in `src/lib/role-translations.ts` (lines 76, 750), the seller dashboard computation, and `dashboard.tsx` line 95. **No admin/super-admin component or query touches revenue.**

### 3. TypeScript / imports

- `npx tsc --noEmit` — exit code 0, zero diagnostics. The saved `tsc-out*.txt` / `final-tsc*.txt` files are all 0 bytes (prior clean runs).
- No broken imports: `formatFCFA` exists in `src/lib/format.ts` (line 5), all stat translation keys resolve (verified present in `role-translations.ts`), `t()` falls back to the raw key rather than throwing (`src/lib/i18n.tsx`, `t` at line 823).

### 4. Supabase queries/RPCs for revenue

Defined in `supabase/migrations/20270101000000_jstore_consolidated.sql`:

- `get_platform_revenue_stats()` (line 1953) — returns jsonb with `total_gmv`, `pending_payments`, `escrow_balance`, `total_paid_out`, `pending_withdrawals`, `revenue_this_month`, `revenue_last_month`, `orders_this_month`, `total_confirmed_orders`. Staff-only via `is_staff(auth.uid())`, granted to `authenticated` (line 1970).
- `get_platform_ledger_summary()` (line 1973) — `total_escrow_released`, `total_commission_earned`, `total_seller_paid`, `total_delivery_fees`, `total_delivery_agents_paid`. Also staff-only, granted.
- `get_seller_wallet_summary()`, `get_delivery_agent_earnings()`, `get_admin_orders()`, `get_admin_deliveries()` — related financial RPCs, also defined and granted.

**Callers in src/: zero.** `Select-String` for `get_platform_revenue_stats|get_platform_ledger` across all of `src` returns nothing, both in the worktree and in the git index. Git history (`git log --all -S 'get_platform_revenue_stats'`) shows the string only ever appeared in migrations (commits 181a090 and dd56070), never in frontend code. So the revenue RPCs exist in the schema but were never wired to any page.

### 5. Connection to platform_reviews / reviewer_name

- `supabase/migrations/20270103000000_refresh_platform_reviews_seed.sql` deletes only `platform_reviews`, plus 8 hardcoded "ghost" profile/user UUIDs (`00000000-...-0101..0108`). It does not touch `orders`, `order_items`, `order_groups`, `wallets`, or `platform_ledger`.
- `20270102000000_add_reviewer_name_to_platform_reviews.sql` adds a column to `platform_reviews` only.
- `get_product_reviews(uuid)` returns `reviewer_name` from profiles — unrelated to order revenue.
- The only overlap between the reviews work and the admin dashboard: commit dd56070 **removed the "Platform Reviews" quick-action Link card** from `admin.dashboard.tsx` (the only change that commit made to the file). That is a removal of a reviews nav card, not revenue.
- The duplicate-key error the user hit (`users_email_partial_key` on `leelenasheri@gmail.com`) came from re-running the earlier seed migration `20270101000001_seed_platform_reviews.sql`, which was superseded by the refresh migration. Again, reviews/users only — no revenue tables involved.

Conclusion: **no causal link between the reviews changes and any revenue data.**

### 6. Browser console errors

No screenshots were attached to this investigation, so specific console output can't be read. What can be stated from the code: since neither dashboard issues any revenue request, **no 400/500 can originate from a revenue endpoint on these pages**. The known 400s in recent history were: the `get_best_sellers` PGRST203 overload error (fixed by dropping the 1-param overload, commit 9deb178 / migration `20270101000002`) and a platform_reviews 400 (fixed in ae56dc8). If the user is currently seeing 400s on a dashboard, the candidate requests are the count queries on `delivery_applications`/`deliveries` (tables created by the consolidated migration — these fail if that migration was not applied) — not revenue.

### 7. Recent commits touching revenue

- None of the last 10 commits (e3d1e35..f59b892, all reviews/nav/seed work) touched any revenue code.
- The last revenue-adjacent changes: 93a2b94 "feat: secure checkout and seller withdrawals" introduced the hardcoded stat cards and `get_platform_revenue_stats` usage context; dd56070 added the (still-unused) revenue RPCs to the consolidated migration and removed the Platform Reviews card from the admin dashboard.

---

## Conclusions

1. Nothing "broke" — there was never a real revenue section on the admin or super-admin dashboards to break.
2. The money figures visible for admin/super-admin roles (`Platform GMV 12,400,000`, `Escrow balance 3,120,000`, `Commission (30d) 620,000`) are hardcoded placeholders in `dashboard.tsx`'s `stats()`.
3. The schema already ships complete, staff-guarded revenue RPCs that the frontend never calls.

## Recommendations (implement nothing now)

1. **Wire the existing RPCs in**: add a revenue stat row to `admin.dashboard.tsx` and `super-admin.dashboard.tsx` calling `supabase.rpc("get_platform_revenue_stats")` and (super-admin only) `supabase.rpc("get_platform_ledger_summary")` via `useQuery`, replacing/replicating the stat-card pattern already in those files.
2. **Replace the hardcoded /dashboard figures**: in `dashboard.tsx`, make the admin/super_admin cases fetch real numbers (same RPCs) with the hardcoded values as fallback while loading, or drop the money cards for roles that have dedicated dashboards.
3. **Verify the consolidated migration is applied** on the live Supabase project (the user's duplicate-key error shows migrations were being run piecemeal in the SQL editor). If `get_platform_revenue_stats` is missing on the server, the RPC call would 404/PGRST202.
4. If the user actually meant the **seller** dashboard revenue, check the `order_items` select with `orders!inner(store_id)` — RLS there is store-scoped, and revenue shows 0 for any store with no paid orders (payment_status filter is not applied; `line_total` sums regardless of order status, so cancelled orders currently count toward "Revenue (all-time)" — consider filtering `orders.status not in ('cancelled')` or the group's payment_status).

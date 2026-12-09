# Admin/super-admin dashboard revenue wired to platform RPCs

The dashboard's revenue cards, previously rendered from hardcoded numbers (GMV 12,400,000 FCFA, escrow 3,120,000, commission 620,000), now fetch real figures from Supabase. Two hooks were added in `src/lib/queries.ts`, `usePlatformRevenueStats()` and `usePlatformLedgerSummary()`, calling the staff-only RPCs `get_platform_revenue_stats` and `get_platform_ledger_summary` defined in the consolidated migration. The `Functions` map in `src/integrations/supabase/types.ts` gained both signatures (jsonb return, no args), and `dashboard.tsx` threads the hook data into the existing stat cards with a pulse skeleton while loading and an em dash on error or missing data. The commit message records `npx tsc -b --noEmit` and `npm run build` passing on this commit; I did not re-run them per instructions. The commit touches exactly the three permitted files.

**Verdict**: APPROVED

Watch for: the super-admin commission card is labeled "commission (30 days)" but now shows the all-time lifetime commission from the ledger, because the RPC exposes no 30-day commission figure — a label/value mismatch, not a data bug.

## High-level view

The gating is client-side avoidance, server-side enforcement. The hooks accept an `enabled` flag and the dashboard passes `isStaff` (admin or super_admin primary role), so non-staff users never fire a doomed "Access denied" request; the security-definer RPCs remain the real boundary for anyone calling them directly.

Typing was done by hand against the migration rather than regenerated: the two stat types list exactly the keys the RPCs' `jsonb_build_object` calls produce, and the generated `Functions` map gained matching no-arg jsonb signatures, with a cast bridging the generic `Json` return to the hand-written shape.

Error handling degrades per card: skeleton while loading, em dash on error or missing data, formatted amount otherwise — but nothing beyond the em dash, no retry and no surfaced error, which is acceptable for an admin summary card.

The remaining non-revenue stat cards (pending approvals "6", new users "142", active sellers "184") and the seller/delivery/customer stat cards are still hardcoded mock values. That predates this change and the task scoped only revenue values, but reviewers should know the dashboards are still partly fabricated data.

## Issue summary

<details>
<summary>Issues (4)</summary>

1. **Commission card label/value mismatch** — the super-admin card labeled "commission (30 days)" (`roles.commission_30d`) is fed `total_commission_earned`, an all-time figure; either relabel the card or have the ledger RPC expose a 30-day commission sum. Confirmed.
2. **Silent RPC failure** — a failing revenue RPC shows only an em dash with no log, toast, or query-client error handler; add error reporting so dashboard blanks are diagnosable. Likely.
3. **Hand-typed RPC payload drift** — the stat types are hand-written casts, so key renames in the RPCs won't be caught by `tsc`; re-verify the payload shape whenever the RPCs are edited. Likely.
4. **Remaining mock stat cards** — pending approvals, new users, active sellers, all delta captions, and the seller/delivery/customer stat sets are still hardcoded; claim in a follow-up task. Confirmed (pre-existing, out of this task's scope).

</details>

<details>
<summary>Details</summary>

### RPC wiring and role gating

The two hooks wrap `supabase.rpc` calls with react-query, keyed separately and cached for 30 seconds. The dashboard enables them only when the primary role is admin or super_admin, because both migration functions open with `if not public.is_staff(auth.uid()) then raise exception 'Access denied'`. The hooks throw on RPC error and react-query captures it, which is what the dashboard's `isError` branch consumes for the em dash. The `enabled` parameter defaults to `true`, so a future caller that forgets to gate it will fire a rejected request for non-staff users — harmless today since the server enforces, but an easy footgun. Likely.

### Typing fidelity against the migration

`PlatformRevenueStats` mirrors the nine keys built by `get_platform_revenue_stats` (total_gmv, pending_payments, escrow_balance, total_paid_out, pending_withdrawals, revenue_this_month, revenue_last_month, orders_this_month, total_confirmed_orders) and `PlatformLedgerSummary` mirrors the five ledger keys; field-for-field these match the migration. The cast through `unknown` means TypeScript will not catch it if the migration's key names ever drift from the hand-written types — a regeneration of `types.ts` would catch the signature side, but not the payload shape. Worth re-checking if the RPCs are ever edited.

### Commission card shows lifetime total under a 30-day label

The super-admin commission card's label key is `roles.commission_30d` and its caption is "5% of GMV", but the value is now `ledger.total_commission_earned`, which the migration computes as the unbounded sum over all `platform_ledger` commission entries. For a young platform the two are close; as history accrues the card will read as a monthly figure while being lifetime. The revenue stats RPC does carry `revenue_this_month`, but no per-month commission figure exists in either RPC, so fixing this cleanly means either extending `get_platform_ledger_summary` with a date-bounded sum or changing the label. Confirmed — the mismatch is between the i18n label and the data source chosen.

### Error and loading states

The `money` helper centralizes the three states per card: `isLoading` renders a fixed-size pulse skeleton, error or missing amount renders an em dash, otherwise `formatFCFA`. No retry is configured and no error is surfaced anywhere beyond the em dash, so a persistently failing RPC is invisible to logs and to anyone wondering why the figure is blank. For an internal admin summary card that is tolerable, but a `console.error` or query-client error handler would make outages diagnosable.

### Mock values partially remaining

The admin's pending-approvals ("6") and new-users ("142") cards, the super-admin's active-sellers ("184") card, their delta captions ("+8%", "+23%"), and the entire seller/delivery/customer stat sets are still literal strings. The GMV delta caption "up 8%" also no longer derives from anything real, though `revenue_this_month` / `revenue_last_month` are fetched and could drive it later. These are pre-existing mock values outside the task's revenue scope, flagged so a follow-up task can claim them. Confirmed.

### Scope and build verification

The commit changes only `src/lib/queries.ts`, `src/routes/_authenticated/dashboard.tsx`, and `src/integrations/supabase/types.ts` — exactly the permitted set; `vercel.json`, `api/ssr.js`, `wrangler.jsonc`, `src/server.ts`, and migrations are untouched in the commit. The working tree does carry uncommitted edits to `.gitignore`, the platform-reviews seed migration, and `vite.config.ts`, but those belong to the separate reviews-carousel task, not this change. The commit message records passing `npx tsc -b --noEmit` and `npm run build` on the commit; per the review brief I did not re-run the suites and take the recorded results as the verification of record.

</details>

<details>
<summary>Files changed</summary>

- `src/lib/queries.ts` — added `PlatformRevenueStats` / `PlatformLedgerSummary` types and the two staff-gated hooks over the platform RPCs.
- `src/routes/_authenticated/dashboard.tsx` — replaced hardcoded revenue values with hook data; skeleton while loading, em dash on error/missing; layout untouched.
- `src/integrations/supabase/types.ts` — added both RPC signatures (no args, jsonb return) to the generated Functions map.

Full diff: `git show 573ea5f`.

</details>

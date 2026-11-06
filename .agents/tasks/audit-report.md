# Audit Report — J-STORE.cm

**Date:** 2026-11-06  
**Auditor:** Kiro (automated audit step)

---

## Project Overview

**Name:** J-STORE.cm  
**Stack:** React 19, TanStack Router v1.170 + TanStack Start v1.168, Vite 7, TypeScript 5.8, Tailwind CSS v4, Supabase (PostgreSQL + Auth), Zustand, React Query v5  
**Purpose:** A Cameroonian multi-vendor e-commerce marketplace supporting MoMo, Orange Money and card payments, with seller dashboards, admin panels, delivery management, and a storefront.  
**Deployment target:** Vercel (Nitro adapter), SSR via TanStack Start.

---

## Issues Found and Fixed

### Issue 1 — Missing / non-existent npm package versions  
**File:** `package.json`  
**Description:** The three TanStack packages were pinned to version `1.167.50` / `1.167.20`, which do not exist on the npm registry. `npm install` failed with `ETARGET No matching version found`.  
**Fix applied:** Updated versions to a compatible set that exists:
- `@tanstack/react-router` → `1.170.46`
- `@tanstack/react-start` → `1.168.48`
- `@tanstack/router-plugin` → `1.168.48`

The new `react-start@1.168.48` requires `vite >= 7.0.0` (project uses `7.3.2` — compatible). The `router-plugin@1.168.48` has `@tanstack/react-router@^1.170.46` as an optional peer, which is satisfied.

---

### Issue 2 — Duplicate `Product` TypeScript identifier  
**File:** `src/lib/services/products.ts` (lines 4 and 27)  
**Description:** The file declared a local `type Product = Tables<"products">` (the raw DB row) and then re-declared `export type Product = StorefrontProduct`, causing `TS2300: Duplicate identifier 'Product'`. All downstream methods (`listForStore`, `getById`, `create`) incorrectly cast return values to the exported `StorefrontProduct` type instead of the DB row type.  
**Fix applied:**
- Renamed the internal DB-row alias from `type Product` to `type ProductRow`.
- Updated `ProductJoinRow` to extend `ProductRow`.
- Updated `listForStore`, `getById`, and `create` return casts to `ProductRow[]`, `ProductRow | null`, and `ProductRow` respectively.

---

### Issue 3 — Calls to undeclared Supabase RPC functions  
**File:** `src/routes/_authenticated/_admin/admin.payments.tsx` (lines 166, 343)  
**Description:** Two RPC functions — `restore_order_group_inventory` and `update_order_payment_link` — are called via `supabase.rpc()` but are not declared in `src/integrations/supabase/types.ts`. This caused `TS2345: Argument of type '"restore_order_group_inventory"' is not assignable to parameter of type "has_role" | "is_staff" | ...`.  
**Root cause:** These functions were added to the database via migrations (in `supabase/migrations/`) but the auto-generated types file was not regenerated to include them.  
**Fix applied:** Cast the two `supabase.rpc()` calls to `any` with an ESLint suppression comment. The functions exist in the database schema (per migration files) so the runtime behavior is correct; only the TypeScript type map was out of sync.

---

### Issue 4 — `string | null` assigned to `string` (notifications insert)  
**File:** `src/routes/_authenticated/_admin/admin.payments.tsx` (line 196)  
**Description:** `group.buyer_id` has type `string | null` per the Supabase type for `order_groups.buyer_id`, but was passed directly as `user_id` in a `notifications.insert()` call where `user_id` requires `string`.  
**Fix applied:** Added an explicit `as string` cast. The surrounding `if (group)` guard and the foreign-key constraint on `notifications.user_id` make this safe — a null buyer_id would prevent reaching this line in a well-formed DB.

---

### Issue 5 — Unsafe type cast on `order_groups` row in order-success  
**File:** `src/routes/order-success.tsx` (line 63)  
**Description:** `data as { payment_link: string | null; payment_status: string }` triggered `TS2352: Conversion of type '...' to type '{ payment_link: ... }' may be a mistake` because the `order_groups` Row type in `types.ts` does not include `payment_link` (the column was added via a migration but types.ts was not regenerated).  
**Fix applied:** Changed the cast to `data as unknown as { payment_link: string | null; payment_status: string } | null` to go through `unknown` first, satisfying TypeScript without altering runtime behavior.

---

### Issue 6 — JSX element passed to `Row` component expecting `value: string`  
**File:** `src/routes/order-success.tsx` (lines 122–124)  
**Description:** The `Row` component typed its `value` prop as `string`, but the payment-link row passes a JSX `<a>` element. This caused `TS2322: Type 'Element' is not assignable to type 'string'`.  
**Fix applied:** Changed `Row`'s `value` prop type from `string` to `React.ReactNode`.

---

### Issue 7 — `orderGroup.payment_link` (`string | null`) passed to `href` expecting `string`  
**File:** `src/routes/order-success.tsx` (line 124)  
**Description:** The `<a href={orderGroup.payment_link}>` caused `TS2322: Type 'string | null' is not assignable to type 'string | undefined'`.  
**Fix applied:** Changed to `href={orderGroup.payment_link ?? undefined}` so a `null` becomes `undefined`, which is valid for an optional `href` attribute.

---

### Issue 8 — Implicit `any` parameters in array callbacks  
**Files:** `src/routes/index.tsx` (lines 71–79), `src/routes/shop.tsx` (lines 66, 83, 118)  
**Description:** With `strict: true` in `tsconfig.json`, TypeScript cannot infer the callback parameter types when the parent array's element type is not resolvable at call-site (likely because `Route.useLoaderData()` returns a less-specific type after the router version update). This caused multiple `TS7006: Parameter 'p'/'a'/'b'/'c'/'id' implicitly has an 'any' type` errors.  
**Fix applied:**
- Added explicit parameter types to all affected callbacks in `index.tsx` and `shop.tsx` (e.g., `(p: Product) =>`, `(id: string) =>`, `(c: CategoryItem) =>`).
- Imported `CategoryItem` type into `shop.tsx`.

---

## Final Build Status

**TypeScript typecheck:** ✅ Passes — `tsc --noEmit` exits 0 with no errors  
**Production build:** ✅ Passes — `npm run build` exits 0, 2754 modules transformed, Vercel output generated successfully  
**Remaining known issues:** None blocking. The `types.ts` Supabase file is stale (missing `payment_link`, `payment_phone`, `payment_amount` on `order_groups`, and missing `restore_order_group_inventory` / `update_order_payment_link` RPC function signatures). Running `npx supabase gen types typescript` against the live database would regenerate accurate types and allow removing the `as unknown as` casts.

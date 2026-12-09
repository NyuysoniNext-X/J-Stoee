# J-Store UI Wiring Audit

**Scope:** every route under `src/routes/`, every component under `src/components/`, cross-referenced against `src/lib/queries.ts`, `src/lib/services/*`, and `supabase/migrations/*` (consolidated migration + 4 follow-ups). Read-only; nothing was modified.

## Summary answer

The storefront core (home, shop, product detail, cart, checkout, orders list, admin/seller/partner/delivery dashboards, platform reviews) **is** genuinely wired to Supabase — real queries, real `place_order` RPC, real boost/best-seller RPCs. However the wiring is **not complete**. One feature is outright broken (order tracking runs on mock data, so every real order 404s when tracked), one whole layer of product data (ratings, review counts, old prices, multi-image galleries) is silently zeroed by the mapping layer, two fully-implemented components (WriteReview, NotificationBell) are never rendered anywhere, the role dashboard stat cards are hardcoded fake numbers, and the wishlist/coupon/delivery-zone features bypass their own database tables. Roughly: **1 broken flow, ~12 not-wired features, ~10 polish items.**

---

## 1. BROKEN (errors or dead ends for real users)

### B-1. Order tracking is 100% mock — every real order shows "Order not found"
- **Files:** `src/routes/orders.track.$id.tsx`, `src/lib/mock-orders.ts`
- **What is wrong:** The route's loader does `ORDERS.find((o) => o.id === params.id)` over `mock-orders.ts` — 4 hardcoded fake orders with ids like `JS-X7K2P9`, riders ("Patrice"), ETAs and items that never came from Supabase. Meanwhile `src/routes/_authenticated/orders.index.tsx` (which *is* real) links each order group to `/orders/track/$id` passing `g.orders[0].id` — a real UUID. No mock id ever matches, so **clicking "track" on any real order renders the notFound screen**. The mock statuses (`placed`, `packed`, `shipping`) don't even exist in the DB `order_status` enum (`pending/confirmed/processing/shipped/out_for_delivery/...`).
- **What it should do:** Load `order_groups` + nested `orders(order_items(...))` by group number or order id for the current buyer, map DB statuses to the progress steps (pending→placed, processing→packed, shipped/out_for_delivery→shipping, delivered/completed→delivered, cancelled→cancelled), and pull rider info from `deliveries` (the `get_courier_deliveries` / delivery tables already exist). Also the "Call rider" button has no handler and the "4.95 rating / N deliveries" under the rider card is hardcoded — rider data should come from `delivery_personnel`.

### B-2. Root route has no pending component for network loaders
- **File:** `src/routes/__root.tsx` (only `notFoundComponent` + `errorComponent` defined)
- **What is wrong:** `/` (home) and `/shop` loaders do 2–3 awaited network calls (`fetchProducts`, `fetchBestSellerIds`, `fetchActiveBoosts`, `fetchCategories`) with no `pendingComponent`, so navigation blocks with no spinner while Supabase responds. On a slow connection the first paint of the home page hangs.
- **What it should do:** Add a `pendingComponent` (the Skeleton component already exists at `src/components/ui/skeleton.tsx`) to `__root` or to the home/shop routes.

### B-3. Dead mock module still ships fake data definitions
- **File:** `src/lib/mock-data.ts` (374 lines)
- **What is wrong:** Exports `PRODUCTS` (fake products), `CATEGORIES`, `REVIEWS`, `getReviews` — imported by nothing (only referenced in comments in `format.ts`/`types.ts`). Anyone re-wiring UI later can accidentally re-import mocks. `src/lib/mock-orders.ts` is in the same boat once B-1 is fixed.
- **What it should do:** Delete both files (and the stale comments referencing them).

---

## 2. NOT WIRED (UI exists, data is fake or missing)

### N-1. Product ratings and review counts are always 0
- **Files:** `src/lib/services/products.ts` (`mapToStorefront` hardcodes `rating: 0, reviews: 0`), rendered in `src/components/shop/ProductCard.tsx` and `src/routes/product.$id.tsx`
- **What is wrong:** Every product card and detail page shows "0.0 (0)" regardless of real reviews. The DB already ships `get_product_rating_stats()` (returns `avg_rating`/`review_count` per product) and it is **never called from anywhere**. The shop's "Top rated" sort (`sort === "rating"` in `shop.tsx`) is therefore a no-op — all ratings are 0.
- **What it should do:** Join `get_product_rating_stats()` (or embed `reviews(product_id)` aggregate) into `PUBLIC_SELECT`/`mapToStorefront` and populate `rating`/`reviews` for approved products.

### N-2. Product review authors always read "Verified buyer"
- **Files:** `src/lib/queries.ts` (`useReviews` — `author: "Verified buyer"`), `src/routes/product.$id.tsx`
- **What is wrong:** `useReviews` selects `*` from `reviews` but hardcodes the author; the RPC `get_product_reviews(p_product_id)` — which returns `reviewer_name` from `profiles` — exists in the migration and is unused.
- **What it should do:** Use `get_product_reviews` (or join `profiles(display_name)` via `reviewer_id`) and display the real name.

### N-3. WriteReview component is fully implemented but never rendered
- **File:** `src/components/shop/WriteReview.tsx` (complete: reviewable-items RPC, star rating, insert into `reviews`)
- **What is wrong:** Grep confirms it is imported by nothing. `product.$id.tsx` renders a read-only reviews list but no way to write one, so buyers can never leave a review despite the whole `get_reviewable_items` + RLS + UI pipeline existing.
- **What it should do:** Render `<WriteReview productId={product.id} />` on the product page (e.g. above the reviews list, after the related-products section or in a "Reviews" area).

### N-4. NotificationBell is fully implemented but never rendered
- **File:** `src/components/layout/NotificationBell.tsx` (complete: polls `notifications`, marks read, links to orders)
- **What is wrong:** Imported by nothing — `Navbar.tsx` imports `Bell` from lucide-react but never the component. The backend inserts notifications (`place_order` inserts one per order), but users have no UI to see them.
- **What it should do:** Render `<NotificationBell />` in the Navbar icon row (desktop and mobile drawer).

### N-5. Role dashboard stat cards are hardcoded fake numbers
- **File:** `src/routes/_authenticated/dashboard.tsx` (lines ~118–165)
- **What is wrong:** seller: `formatFCFA(845_000)`, "38" orders, "24" products; admin: "6" pending approvals, "142" new users; super_admin: "184" active sellers; delivery: "7" deliveries, `formatFCFA(18_500)` earnings, "4.8" rating; customer: "5" orders, "12" wishlist, "320" loyalty points. Only the admin/super_admin GMV, escrow and commission cards use the real `usePlatformRevenueStats`/`usePlatformLedgerSummary` hooks.
- **What it should do:** Count the user's orders (`order_groups` where `buyer_id`), wishlist length from the wishlist store/table, seller orders via `get_seller_wallet_summary`/order_items query (the same query `seller.dashboard.tsx` already runs), pending counts via the same `count` queries `admin.dashboard.tsx` already runs, delivery stats via `get_delivery_agent_earnings`/`get_courier_deliveries`. Loyalty points don't exist in the schema — either drop the card or build the feature.

### N-6. The revenue section never landed on the admin / super-admin dashboards
- **Files:** `src/routes/_authenticated/_admin/admin.dashboard.tsx`, `src/routes/_authenticated/_super_admin/super-admin.dashboard.tsx`, `src/lib/queries.ts`
- **What is wrong:** `usePlatformRevenueStats` and `usePlatformLedgerSummary` (GMV, escrow balance, payouts, pending payments, revenue this/last month, orders this month, ledger commission/escrow-released/delivery fees) are consumed **only** by the generic `/dashboard` stat cards. Neither the admin nor super-admin dashboard renders a revenue/finance section, even though both RPCs are staff-only and were built for exactly those pages. This is the regression behind the "what happened to the revenue section" question.
- **What it should do:** Add a revenue card row + (optional) monthly comparison on both dashboards using the existing hooks — no new backend work needed.

### N-7. Wishlist is local-only; the `wishlists` table is unused
- **Files:** `src/lib/store.ts` (`useWishlist` — a persisted zustand store of ids), `src/routes/wishlist.tsx`
- **What is wrong:** The DB has a `wishlists` table with full RLS (`unique(user_id, product_id)`), and `place_order`-style server persistence never happens. A user's wishlist evaporates on logout/new device. `useWishlist.has` is also never called (dead helper).
- **What it should do:** Sync toggles to `wishlists` (insert/delete by product id) for authenticated users and hydrate on login; keep the local store only as an offline fallback for anonymous users.

### N-8. Coupon input in the cart does nothing
- **File:** `src/routes/cart.tsx` (coupon `<input>` + "Apply" `<Button>` with no onClick)
- **What is wrong:** The `coupons` table exists in the schema, but the Apply button has no handler and no state; entering a code does nothing.
- **What it should do:** Either wire it (validate code against `coupons`, pass `coupon_id`/`discount_amount` through checkout) or remove the input until coupons are built.

### N-9. Delivery fees are hardcoded in three inconsistent places; the `delivery_zones` table is unused
- **Files:** `src/routes/checkout.tsx` (inline `DELIVERY_ZONES`: Douala 1000/1500, Yaoundé 1500/2000, Buea 1500), `src/lib/delivery-zones.ts` (different: Douala Express 2500/Standard 1500/Pickup 0, Yaoundé 2500/2000/0, plus Bafoussam/Buea/Garoua/Bamenda), `src/routes/cart.tsx` + `src/components/shop/CartSheet.tsx` (flat 2500 above 50 000 free threshold)
- **What is wrong:** The migration defines a `delivery_zones` table (with RLS) that nothing reads. Meanwhile the checkout, the cart summary and the shared lib disagree on the same fee, and the fee the buyer sees in the cart (2500) is not the fee charged at checkout (1000–2000) and neither comes from the DB. `place_order` stores whatever the client sends as `delivery_fee`.
- **What it should do:** Seed/read `delivery_zones` from Supabase, expose it via one hook, and use it in cart, CartSheet and checkout. The free-delivery threshold (50 000) is also hardcoded in three files — move it to `platform_settings`.

### N-10. Product gallery ignores real additional images
- **Files:** `src/lib/services/products.ts` (`mapToStorefront` uses only `images[0]`), `src/routes/product.$id.tsx` (`views` builds 4 fake crops of the single image)
- **What is wrong:** `product_images` supports any number of images with positions, but the detail page fabricates 4 "views" by re-cropping/zooming one photo. `oldPrice` is likewise never mapped even though `products.original_price` exists — so "-X%" badges and strikethrough prices can never appear (`discount` is always 0), and `badge` is never set so "new/hot/sale" badges never render.
- **What it should do:** Map `original_price → oldPrice`, derive `badge` (e.g. flash deal / featured) server-side or from flags, and render the real `product_images` list in the gallery.

### N-11. Shop filter sidebar is a stub on mobile and the max-price filter is invisible
- **File:** `src/routes/shop.tsx`
- **What is wrong:** `const [maxPrice, setMaxPrice] = useState(100_000)` is applied (`p.price <= maxPrice`) but no UI ever sets it — a hidden filter. The "Filters" mobile button opens a sheet containing only the category list. The `SlidersHorizontal` icon promises price/other filters that don't exist. No pagination — `fetchProducts()` loads *all* approved products every time (also on every ProductCard-adjacent page via `useProducts`).
- **What it should do:** Either surface a real price slider (state already exists) or remove the dead filter; add server-side pagination/range to `listPublic`.

### N-12. Order-success fabricates an order id
- **File:** `src/routes/order-success.tsx` (`validateSearch` falls back to `"JS-" + Math.random()...`)
- **What is wrong:** If someone lands on `/order-success` without `?orderId=`, it invents an order reference that doesn't exist and then queries `order_groups` for it (which silently errors into `orderGroup === undefined`).
- **What it should do:** Redirect to `/orders` when the param is missing.

---

## 3. POLISH (minor gaps)

- **P-1.** `src/routes/help.tsx` — contact details are placeholders: `+237 6XX XXX XXX`, `jstorecare@gmail.cm` (invalid TLD). Replace with real support contacts or pull from `platform_settings`.
- **P-2.** `src/routes/_authenticated/dashboard.tsx` — the unused-import hack `const _badge = Badge;` and nav items that all point at `/super-admin/dashboard` for finance/settings/audit; admin "Users" nav points at `/admin/dashboard` instead of `/admin/users` (page exists and is wired).
- **P-3.** `src/lib/queries.ts` — `useActiveBoosts` is defined but never consumed (routes call the plain `fetchActiveBoosts`); `fetchProducts`/`fetchProduct`/`useReviews` swallow errors and return `[]`/`null`, so a Supabase outage renders empty grids with no error state (only `orders.index`, `wishlist`, `PlatformReviews` have proper loading/error UI). The shop/home product grids have no skeletons.
- **P-4.** `src/routes/index.tsx` — `SCROLL_CATEGORIES` duplicates the category list with `key: "category.phones"` mapped to slug `electronics` and `category.food` mapped to `home`; two tiles navigate to the same wrong categories. Use `useCategories()` output instead.
- **P-5.** `src/components/shop/ProductCard.tsx` quick-view uses `BOOST_TIER_LABELS[boostTier]` untranslated while the main card translates via `t(...)` — inconsistent labels in the two badge renderings.
- **P-6.** `src/routes/_authenticated/dashboard.tsx` customer nav "Wishlist" labeled with Package icon, and the seller nav has two entries both linking `/seller/dashboard` (analytics + earnings) — merge or point earnings at `/seller/wallet`.
- **P-7.** Cart allows adding more units than `product.stock` (client-side no check; `place_order` will reject the whole order at the end). Cap the quantity stepper at available stock.
- **P-8.** `src/components/layout/Navbar.tsx` mobile drawer "Track order" links to `/orders`, which for anonymous users just bounces to login — acceptable, but a "sign in to track" hint would be better.
- **P-9.** `src/routes/checkout.tsx` — `copyNumber`/`selectedMomo` (PLATFORM_MOMO numbers) are computed but never rendered since the manual-MoMo redesign; dead code, and the platform MoMo numbers users must pay to are not displayed anywhere anymore (the "send manually" section only collects the buyer's phone/amount). Confirm the payment instructions still reach the buyer (they appear to come via the payment-link flow instead).
- **P-10.** `orders.index.tsx` "Check payment status" assumes the `payments/status` edge function exists; verify it is deployed (it is also the sole mechanism in `payment-return.tsx`). If it isn't deployed, both pages will always show the generic failure toast.

---

## What checked out clean (verified, not assumed)

- `place_order` RPC call in `checkout.tsx` matches the 8-param migration signature (`p_cart, p_shipping, p_payment_method, p_transaction_ref, p_flow, p_days, p_payment_phone, p_payment_amount`) — wired correctly, including stock validation and order-group creation.
- `get_best_sellers`, `get_active_product_boosts`, `get_platform_revenue_stats`, `get_platform_ledger_summary`, `get_courier_deliveries`, `get_delivery_agent_earnings`, `get_seller_wallet_summary`, `get_reviewable_items`, `get_product_reviews` all exist in the migrations; all called with correct signatures (except the two never called — see N-1/N-2).
- `orders.index.tsx` embed `orders(id, status, order_items(quantity))` is valid against `order_groups → orders → order_items`.
- `platform_reviews` queries (visible/admin/submit with 3h cooldown) match the table + `reviewer_name` column from migration `20270102000000`.
- All admin pages (users, products, payments, withdrawals, deliveries, delivery-payouts, seller-applications, seller-boosts, platform-reviews, orders), seller pages (products/orders/wallet), partner and delivery dashboards run real Supabase queries with loading states; `super-admin.policies` and the legal routes read/write the `policies` table.
- All Navbar/dropdown/dashboard links resolve to existing routes (verified against the route tree file list); `/delivery/company` is an intentional redirect to `/delivery/apply`.

## Recommended fix order

1. **B-1** order tracking (user-facing dead end) — replace mock loader with real queries, map real statuses.
2. **N-3 + N-4** render WriteReview and NotificationBell (zero new backend work).
3. **N-1 + N-2 + N-10** wire rating stats, reviewer names, oldPrice/images through `mapToStorefront`.
4. **N-6** revenue sections on admin/super-admin dashboards using existing hooks.
5. **N-9** delivery zones from DB (one source of truth), then **N-8** coupons or remove the input.
6. **N-5** dashboard stat cards → real counts (reuse existing queries).
7. **N-7** wishlist sync, then the polish list, then delete the mock files (B-3).

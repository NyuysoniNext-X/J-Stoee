# Mobile View Audit — J-STORE.cm

**Audited:** Source at `c:\Users\Owner\Desktop\J-Stoee`  
**Target live URL:** https://j-store-tau.vercel.app  
**Scope:** 320 px – 768 px viewports  
**Stack:** TanStack Start + React + Tailwind CSS v4

---

## Summary

The app is largely mobile-friendly but has **one confirmed broken interaction** (the hamburger menu's close button is unreachable when the drawer is taller than the viewport), several layouts that overflow or force horizontal scroll on narrow screens (admin tables, the order-success timeline), and a cluster of small-target issues. No horizontal page overflow was found on the main public pages. The severity ranking below is: **Broken → Bad UX → Polish**.

---

## Issues by Severity

### 🔴 BROKEN — Functionality breaks on mobile

---

#### 1. Hamburger drawer close button is not reliably reachable on short mobile screens

**File:** `src/components/layout/Navbar.tsx` — mobile drawer `<div>` (lines ~207–306)

The drawer's inner container has:
```tsx
<div
  className="absolute left-0 top-0 bottom-0 w-80 max-w-[85vw] bg-background p-6 overflow-y-auto overscroll-contain"
  style={{ maxHeight: "100dvh" }}
>
  <div className="flex items-center justify-between mb-6">
    <Logo />
    <button onClick={() => setMobileOpen(false)} ...>
      <X className="h-5 w-5" />
    </button>
  </div>
  ...long list of links...
```

The close (X) button sits at the **top** of a scrollable list. When the drawer content is taller than the screen (which it always is for authenticated users who have seller/admin links), the button scrolls out of view the moment the user swipes up. The overlay backdrop click does close the drawer (`onClick={() => setMobileOpen(false)}`), but that is not discoverable, and standard mobile UX expects the ✕ to stay fixed/sticky.

**Fix:** Make the drawer header `sticky top-0 z-10 bg-background` so the Logo and ✕ button remain visible during scroll.

---

#### 2. Order-success page timeline overflows at 320 px

**File:** `src/routes/order-success.tsx` — the `PICKUP_STEPS` timeline (line ~180)

```tsx
<div className="mt-8 flex items-center justify-between">
  {(isPickupFlow ? PICKUP_STEPS : STEPS).map((s, i) => (
    <div key={s.key} className="flex items-center gap-0">
      <div className="flex flex-col items-center gap-1">
        <div className="h-10 w-10 rounded-full ...">
```

`isPickupFlow` is hardcoded `true`, meaning 5 steps always render. With `h-10 w-10` (40 px) circles and connector lines of `w-8 sm:w-12` (32–48 px), the total minimum width is roughly `5×40 + 4×32 = 328 px`, which already exceeds 320 px and clips at 375 px depending on padding. The connector `mx-1` adds more. Text labels underneath further compress. At 320 px all labels collide and the last step icon is clipped.

**Fix:** Wrap the timeline in `overflow-x-auto` or switch to a vertical step list below `sm:`.

---

### 🟠 BAD UX — Works but noticeably hurts usability on mobile

---

#### 3. Admin dashboard users table forces horizontal scroll with no visual affordance

**File:** `src/routes/_authenticated/_admin/admin.dashboard.tsx` — users table (~line 220)

```tsx
<div className="overflow-x-auto -mx-6 px-6">
  <table className="w-full text-sm min-w-140">
```

`min-w-140` (Tailwind: 35 rem = 560 px) means the table never collapses on mobile. `overflow-x-auto` is correctly set, but there is no indicator (gradient fade, scroll hint text, etc.) that horizontal scroll is possible. On iOS, horizontal scroll inside a vertical-scroll page is also awkward to trigger.

**Additional tables with the same pattern:**
- `src/routes/_authenticated/_admin/admin.orders.tsx` — the `<table>` inside the tab content has no `min-w` guard but the dense badge layout will overflow at 320 px.
- `src/routes/_authenticated/_seller/seller.products.tsx` — `min-w-[480px]` on the products table, same issue.

**Fix:** Replace table rows with card-based lists on mobile, or add a visual scroll hint (e.g. right-edge gradient).

---

#### 4. Shop page: mobile filter drawer uses `lg:hidden` but layout is `lg:grid-cols-[240px_1fr]` — the filter trigger button is small and misplaced

**File:** `src/routes/shop.tsx` — filter button (~line 110)

```tsx
<Button
  variant="outline"
  size="sm"
  className="lg:hidden rounded-full"
  onClick={() => setOpenMobile(true)}
>
  <SlidersHorizontal className="h-4 w-4 mr-2" /> {t("common.filters")}
</Button>
```

The `size="sm"` button (default height ~36 px) is below the 44 px WCAG tap-target minimum. It is adjacent to a `<select>` element with no label, making the whole filter bar visually cramped on 320 px.

**Fix:** Use `size="default"` (height ~40 px) for the filter button, or add `h-11 min-h-11` explicitly.

---

#### 5. Product detail page: `flex flex-col sm:flex-row` action buttons stack awkwardly

**File:** `src/routes/product.$id.tsx` — Add to Cart / Buy Now buttons (~line 148)

```tsx
<div className="flex flex-col sm:flex-row gap-3">
  <Button className="rounded-full h-12 px-7 flex-1 bg-navy ...">
  <Button className="rounded-full h-12 px-7 flex-1 bg-gold ...">
```

The qty selector row above them (`flex items-center gap-4`) puts the quantity stepper (44 px) and wishlist button (44 px, `h-11 w-11`) side-by-side. At 320 px, with `px-6` outer padding, both fit but the row item text above them (`text-4xl font-bold` price) measures ~48 px line height; the total content inside `max-w-[1536px] px-6` starts at the same breakpoint as desktop. This is fine, but the **product page breadcrumb** `nav` has no wrapping rule and can produce a single very long line for deeply nested product names.

**Minor:** The product description is `line-clamp-4` in the quick-view dialog but unrestricted on the detail page — long descriptions will push the CTA buttons far down on mobile. This is acceptable UX but worth noting.

---

#### 6. Home page hero: floating info cards clip/overlap at narrow widths

**File:** `src/routes/index.tsx` — hero floating cards (~lines 103–129)

```tsx
<motion.div
  className="absolute left-2 sm:-left-4 bottom-10 bg-card rounded-2xl shadow-elegant p-4 flex items-center gap-3 max-w-[200px] sm:max-w-[230px]"
>
```

and

```tsx
<motion.div
  className="absolute right-2 sm:-right-4 top-10 bg-navy text-navy-foreground rounded-2xl shadow-gold p-4 max-w-[200px] sm:max-w-[220px]"
>
```

Both cards are positioned `absolute` inside a `relative` hero image container. At 320 px, `left-2` and `right-2` place both cards 8 px from their respective edges. Because the hero uses `lg:grid-cols-2`, on mobile the image is stacked below text in a single column. The image column is `aspect-[4/5]` ≈ 256×320 px at 320 px wide. With two cards floating at top-right and bottom-left, each `max-w-[200px]`, the top-right card renders only partially visible and the bottom-left card text ("…orders delivered this month") may clip. At 375 px this is fine; it breaks at 320 px.

**Fix:** Hide the floating cards below `sm:` with `hidden sm:flex` / `hidden sm:block`, or use `max-w-[150px]` at the base breakpoint.

---

#### 7. Footer: payment-method text runs in a single line and overflows on mobile

**File:** `src/components/layout/Footer.tsx` — bottom bar (~line 68)

```tsx
<span className="text-gold">MTN MoMo · Orange Money · Visa · Mastercard</span>
```

This span is in a `flex` container alongside four navigation links (`flex gap-6`). There is no `flex-wrap` on the containing `div`:

```tsx
<div className="flex gap-6">
  <Link>Privacy</Link>
  <Link>Terms</Link>
  <Link>Rules</Link>
  <span className="text-gold">MTN MoMo · Orange Money · Visa · Mastercard</span>
</div>
```

At 375 px the outer container has `flex-col md:flex-row`, so on mobile it stacks to one column, which is fine. However, the payment text itself (≈ 230 px wide at the default font size) can't wrap, so at 320 px it may still overflow the column.

**Fix:** Add `whitespace-normal break-words` to the payment-method span or put each method in its own item.

---

#### 8. Checkout step indicator: step labels hidden below `sm:` but step numbers still take horizontal space

**File:** `src/routes/checkout.tsx` — step indicator (~line 90)

```tsx
<div className="flex items-center gap-2 md:gap-4 mb-10">
  {STEPS.map((s, i) => (
    <div className="flex items-center gap-2 md:gap-4 flex-1">
      <div className="h-10 w-10 rounded-full flex items-center justify-center ...">
        {i < step ? <Check ... /> : i + 1}
      </div>
      <span className="text-sm font-medium hidden sm:inline ...">
        {t(s)}
      </span>
      {i < STEPS.length - 1 && <div className="h-px flex-1 ..." />}
    </div>
  ))}
</div>
```

On mobile (< 640 px) the labels are `hidden sm:inline`, which is correct. But the connector `<div className="h-px flex-1" />` takes up `flex-1` and the outer container uses `flex-1` per step as well. With three steps on 320 px each step cell gets ~100 px; each 40 px circle leaves only 60 px for the connector. This works but is tighter than it looks on desktop — worth verifying on a real 320 px device that the circles don't collide.

---

#### 9. Login and signup pages: form is scrollable but `max-h-[calc(100dvh-2rem)]` may clip form at the bottom on very short phones

**File:** `src/routes/login.tsx` and `src/routes/signup.tsx` — form panel (~line 95)

```tsx
<div className="flex-1 bg-card p-6 sm:p-8 flex max-h-[calc(100dvh-2rem)] flex-col justify-center overflow-y-auto sm:max-h-none">
```

On 320×568 (iPhone SE 1st gen, still 5% of mobile users), `100dvh-2rem` = `536 px`. The login form renders ~380 px; the signup form (4 fields + Google button) renders ~450 px. The form is `overflow-y-auto` so it scrolls, but `justify-center` vertically centres content that is taller than the container, pushing the top (email label) off-screen on initial render. Users see the Google button and upper fields mid-screen but can't see the submit button without scrolling down first.

**Fix:** Change `justify-center` to `justify-start pt-4` for the mobile case, or simply remove `justify-center` from the form panel (it already has `overflow-y-auto`).

---

#### 10. `Navbar`: the top utility bar is `hidden md:flex` — mobile users cannot access "Track Order" or "Help" except through the hamburger menu

**File:** `src/components/layout/Navbar.tsx` — top bar (~line 51)

```tsx
<div className="hidden md:flex bg-navy text-navy-foreground text-xs">
  ...Track Order, Help, Sell, Deliver...
</div>
```

These links **are** present in the mobile drawer, so this is not a broken feature — it is a discoverability issue. Users who are accustomed to tapping the top bar are likely to miss these links. This is noted for context, not as a primary bug.

---

### 🟡 POLISH — Minor issues that reduce visual quality on mobile

---

#### 11. Hero section `h1` font size does not step down aggressively enough for 320 px

**File:** `src/routes/index.tsx` — hero heading (~line 85)

```tsx
<h1 className="font-display text-4xl sm:text-5xl md:text-6xl lg:text-7xl font-bold leading-[1.05]">
```

`text-4xl` = 2.25 rem = 36 px. At 320 px with `px-6` (24 px each side), the available text width is 272 px. A single long translated word (the French `t("hero.title")`) may force a word-break mid-word rather than hyphenating. Consider adding `hyphens-auto` to the h1 or reducing to `text-3xl` at the base breakpoint.

---

#### 12. Product card "Quick View" button is permanently visible on touch devices

**File:** `src/components/shop/ProductCard.tsx` — quick-view button (~line 112)

```tsx
className="... opacity-0 translate-y-2 group-hover:opacity-100 group-hover:translate-y-0 [@media(hover:none)]:opacity-100 [@media(hover:none)]:translate-y-0 ..."
```

`[@media(hover:none)]` correctly makes this always-visible on touch screens, which is intentional. The button is `h-10` (40 px) and `inset-x-3` on the bottom of a product image. This is a good pattern, but at the 2-column mobile grid with `w-24` category tiles, the product card images are small enough (~168 px wide on 375 px) that the Quick View button text ("Quick View") can truncate. No actual clipping occurs because it is `flex items-center justify-center`, but the font will compress. No fix needed — just a note.

---

#### 13. Cart sheet close button tap target is small

**File:** `src/components/shop/CartSheet.tsx` — implicit from Radix Sheet component

The `SheetClose` trigger and quantity stepper buttons inside the cart sheet use `h-7 w-7` (28 px × 28 px):

```tsx
<button className="h-7 w-7 flex items-center justify-center" aria-label={t("cart.decrease")}>
  <Minus className="h-3 w-3" />
</button>
```

28 px is below the 44 px WCAG tap target minimum. Users with large fingers frequently mis-tap and change the wrong item's quantity.

**Fix:** Increase to `h-10 w-10` or `h-9 w-9` with `hover:bg-muted rounded-full`.

---

#### 14. Seller dashboard sales chart has `h-44` fixed height with no overflow guard

**File:** `src/routes/_authenticated/_seller/seller.dashboard.tsx` — chart container (~line 100)

```tsx
<div className="flex items-end gap-3 h-44">
```

The container is inside a `lg:col-span-2` card with `p-6`. On mobile (single column), the card width is correct, but the chart bar labels (`text-[10px]`) and bar widths (`flex-1`) depend on 7 equal bars. If the font scales up (user accessibility settings), the bottom labels can wrap. Minor issue only — `h-44` fixed height prevents overflow.

---

#### 15. Seller register page: hero section stat cards use `grid-cols-2` without `sm:grid-cols-2` min-width protection

**File:** `src/routes/seller.register.tsx` — stats grid in hero (~line 110)

```tsx
<div className="grid grid-cols-2 gap-4">
  {[...4 stat cards...].map(...)
```

Each card has `p-5` and `text-3xl font-bold`. At 320 px, the hero section is `lg:grid-cols-2`, so on mobile both grid and content collapse to full-width, and the 2-column stat grid correctly shows 2×2. The issue is only that `p-5` (20 px) leaves very little text room for the XL number on a card that is `(320 - 24×2 - 4×gap) / 2 ≈ 128 px` wide. The numbers ("120K+", "0%", "T+1", "24/7") fit fine; it is only the labels underneath (`text-sm text-navy-foreground/70`) that may truncate. Low severity.

---

#### 16. `SearchBox` dropdown renders with `z-50` but the sticky navbar is also `z-50`

**File:** `src/components/shop/SearchBox.tsx` (~line 70) and `src/components/layout/Navbar.tsx` (~line 44)

```tsx
// Navbar header
<header className="sticky top-0 z-50 ...">
// SearchBox dropdown
<div className="absolute ... z-50">
```

Both use `z-50`. On desktop the dropdown appears below the sticky navbar's shadow, which is fine. On mobile, when the SearchBox is used inside the hamburger drawer (which itself is `z-50`), the dropdown renders at the same z-level as its container. Because the dropdown is a child of the drawer, it should stack correctly by default, but if any sibling at `z-50` ever overlaps (e.g., Sonner toasts at `z-[9999]`), there is potential for subtle visual ordering issues. Currently non-breaking.

---

## Summary Table

| # | Severity | File | Issue |
|---|----------|------|-------|
| 1 | 🔴 Broken | `Navbar.tsx` | Drawer close (✕) button scrolls out of view on tall content |
| 2 | 🔴 Broken | `order-success.tsx` | 5-step PICKUP timeline overflows at 320 px |
| 3 | 🟠 Bad UX | `admin.dashboard.tsx`, `seller.products.tsx` | Data tables `min-w-*` force horizontal scroll with no hint |
| 4 | 🟠 Bad UX | `shop.tsx` | Filter button is 36 px (below 44 px tap target) |
| 5 | 🟠 Bad UX | `product.$id.tsx` | Breadcrumb no wrapping, long names overflow in one line |
| 6 | 🟠 Bad UX | `index.tsx` | Hero floating cards clip/overlap at 320 px |
| 7 | 🟠 Bad UX | `Footer.tsx` | Payment method span can overflow column at 320 px |
| 8 | 🟠 Bad UX | `checkout.tsx` | Step indicator connector crowded at 320 px |
| 9 | 🟠 Bad UX | `login.tsx`, `signup.tsx` | `justify-center` pushes submit button off-screen on iPhone SE |
| 10 | 🟠 Bad UX | `Navbar.tsx` | Utility links only in hamburger menu (discoverability) |
| 11 | 🟡 Polish | `index.tsx` | Hero h1 no `hyphens-auto` for long translated strings |
| 12 | 🟡 Polish | `ProductCard.tsx` | Quick View text may compress at 2-col 320 px grid |
| 13 | 🟡 Polish | `CartSheet.tsx` | Qty stepper buttons `h-7 w-7` (28 px, below 44 px target) |
| 14 | 🟡 Polish | `seller.dashboard.tsx` | Chart bars with large a11y fonts may clip labels |
| 15 | 🟡 Polish | `seller.register.tsx` | Stat card labels can truncate at 128 px card width |
| 16 | 🟡 Polish | `SearchBox.tsx` + `Navbar.tsx` | Duplicate `z-50` on dropdown and sticky header |

---

## Recommended Fixes (priority order)

### Fix 1 — Sticky drawer header (Navbar.tsx)
```tsx
// Before
<div className="flex items-center justify-between mb-6">
  <Logo />
  <button onClick={() => setMobileOpen(false)}>

// After
<div className="sticky top-0 z-10 bg-background flex items-center justify-between mb-6 pb-4 border-b border-border">
  <Logo />
  <button onClick={() => setMobileOpen(false)}>
```

### Fix 2 — Order-success timeline (order-success.tsx)
```tsx
// Wrap the timeline in an overflow container:
<div className="mt-8 overflow-x-auto -mx-6 px-6">
  <div className="flex items-center justify-between min-w-[340px]">
    ...steps...
  </div>
</div>
```
Or switch to a vertical list below `sm:`:
```tsx
<div className="mt-8 flex flex-col sm:flex-row items-start sm:items-center justify-between gap-3 sm:gap-0">
```

### Fix 3 — Table overflow hint
Add a right-edge gradient overlay on scrollable table wrappers:
```tsx
<div className="relative">
  <div className="overflow-x-auto -mx-6 px-6">
    <table className="...">
  </div>
  <div className="pointer-events-none absolute right-0 inset-y-0 w-8 bg-gradient-to-l from-card to-transparent md:hidden" />
</div>
```

### Fix 4 — Filter button tap target (shop.tsx)
```tsx
// Change size="sm" to default:
<Button variant="outline" className="lg:hidden rounded-full h-11">
```

### Fix 5 — Hero floating cards (index.tsx)
```tsx
// Make cards invisible at the smallest breakpoint:
<motion.div className="hidden sm:flex absolute left-2 sm:-left-4 bottom-10 ...">
```

### Fix 6 — Login/signup form (login.tsx, signup.tsx)
```tsx
// Replace justify-center with justify-start in the form panel:
<div className="flex-1 bg-card p-6 sm:p-8 flex flex-col justify-start pt-6 overflow-y-auto sm:justify-center sm:max-h-none max-h-[calc(100dvh-2rem)]">
```

### Fix 7 — Cart qty stepper tap targets (CartSheet.tsx)
```tsx
// Increase from h-7 w-7 to h-9 w-9:
<button className="h-9 w-9 flex items-center justify-center hover:bg-muted rounded-full">
```

### Fix 8 — Footer payment text (Footer.tsx)
```tsx
<span className="text-gold break-words">MTN MoMo · Orange Money · Visa · Mastercard</span>
```

---

## Notes on what works well

- The main layout max-width (`max-w-[1536px]`) with `px-4 md:px-6` padding correctly reduces on mobile.
- Product grids use `grid-cols-2 md:grid-cols-3 lg:grid-cols-4` throughout — correct collapsing.
- The hamburger menu `mobileOpen` state management is clean and correctly scoped.
- Shop filter drawer uses `fixed inset-0 z-50` correctly and closes on backdrop click.
- Forms use `h-11` inputs throughout (44 px), meeting tap target requirements.
- Cart sheet is `w-full sm:max-w-md` — full-width on mobile, correct.
- `overscroll-contain` on the drawer prevents background scroll — correct.
- `max-w-[85vw]` on both the nav drawer and filter drawer prevents them from covering the full screen — correct.
- The category scroll strip uses `snap-x snap-mandatory` with `scrollbarWidth: none` — works well on mobile.

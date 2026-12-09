# Mobile Navigation Drawer Investigation Report

## Summary

The mobile drawer **cannot scroll** because `maxHeight: "100dvh"` conflicts with `absolute left-0 top-0 bottom-0` on the same element. The `top-0 bottom-0` combination already stretches the panel to the full viewport height using the CSS box model (height is determined by top/bottom constraints), so the panel is exactly as tall as the viewport. Adding `maxHeight: 100dvh` does not shorten or lengthen it — but it does **not cause overflow-y-auto to activate**, because the element's layout height already equals `100dvh` and there is no defined explicit `height` property. The inner content (19 nav links + SearchBox + Logo/close header) easily exceeds a typical mobile screen height (~667px on iPhone SE, ~896px on iPhone XR), so items below the fold are unreachable.

The root cause is that the drawer panel has no explicit `height` set — it fills the viewport through positional constraints (`top-0 bottom-0`) but that height is not the same as a `height: 100dvh` declaration for the purpose of triggering overflow clipping. On some mobile browsers, the scroll container does not activate because the element has no declared height against which to measure overflow. The fix is to replace `maxHeight: "100dvh"` with `height: 100dvh` (or `h-screen`/`h-dvh` via Tailwind) so the scroll container has an explicit, constrained height.

---

## Evidence

### 1. Drawer container CSS — exact lines and classes

**File:** `src/components/layout/Navbar.tsx`, **line 250**

```tsx
<div
  className="absolute left-0 top-0 bottom-0 w-80 max-w-[85vw] bg-background p-6 overflow-y-auto overscroll-contain"
  style={{ maxHeight: "100dvh" }}
>
```

| Property | Value | Source |
|---|---|---|
| `position` | `absolute` | `absolute` Tailwind class |
| `left` / `top` / `bottom` | `0 / 0 / 0` | `left-0 top-0 bottom-0` |
| `width` | `320px`, capped at `85vw` | `w-80 max-w-[85vw]` |
| `height` | **none declared** — derived from `top:0; bottom:0` | positional stretch |
| `max-height` | `100dvh` | inline `style={{ maxHeight: "100dvh" }}` |
| `overflow-y` | `auto` | `overflow-y-auto` |
| `overscroll-behavior` | `contain` | `overscroll-contain` |
| `z-index` | inherited from parent — see below | — |

### 2. Stacking context and z-index

**Line 248** — the outer backdrop wrapper:

```tsx
<div className="fixed inset-0 z-50 md:hidden">
```

This fixed element establishes a stacking context at `z-index: 50`. The drawer panel (`absolute` child) sits inside it and inherits that context. The backdrop (`absolute inset-0 bg-black/50`, line 249) is a sibling at the same level; the drawer panel is rendered after it in DOM order, so it paints on top of the backdrop correctly.

The header itself is `sticky top-0 z-50` (line 50), creating a competing `z-50` context. Because the mobile overlay is rendered **inside** `<header>`, both are at the same stacking level but the overlay is a descendant and will paint over the sticky header's own content. This is functionally fine but means the drawer is positioned relative to the `<header>` element's containing block, not the viewport — see issue below.

### 3. Close button location

The close (✕) button is **inside the scrollable div**, at lines 253–255:

```tsx
<div className="flex items-center justify-between mb-6">
  <Logo />
  <button onClick={() => setMobileOpen(false)} aria-label={t("nav.close")}>
    <X className="h-5 w-5" />
  </button>
</div>
```

This means if the drawer does not scroll properly, the close button is always visible (it is at the top of the content, which is always visible). This is acceptable UX. However, it also scrolls away if the user somehow does scroll down, since it is not sticky within the drawer.

### 4. Scrollable container analysis — why scrolling fails

The inner content structure is a **single flat scrollable div** (line 250) with all items inside it. There is no nested scroll container — the whole panel is meant to be one scrolling region.

The problem: `overflow-y: auto` on a CSS box triggers scroll only when the **content height exceeds the box's computed height**. For an `absolute` element with `top: 0; bottom: 0`, the computed height equals the offset parent's height. Here the offset parent is the `<header>` (which is `sticky`, not `fixed`), not the viewport. The `<header>` element is `h-16` (64px) for the main bar, plus optional bars — it is **not** full-screen height. So `top-0 bottom-0` relative to the `<header>` gives the drawer a height of only the header element's own height (~64px), not the full viewport.

The `maxHeight: 100dvh` inline style sets a ceiling but does not set a floor or a defined height, so `overflow-y: auto` has no defined height boundary to trigger against.

**Result:** The panel may visually appear full-height (because `fixed inset-0` on the parent clips it) but its scroll container does not have the right constraints, causing overflow content to be hidden or the scroll not to activate on certain mobile browsers (especially Safari/iOS WebKit).

### 5. What commit ae56dc8 changed — did it accidentally break scrolling?

**Before ae56dc8** (previous state):

```tsx
<div className="absolute left-0 top-0 bottom-0 w-80 max-w-[85vw] bg-background p-6 overflow-y-auto">
```

**After ae56dc8** (current state):

```tsx
<div className="absolute left-0 top-0 bottom-0 w-80 max-w-[85vw] bg-background p-6 overflow-y-auto overscroll-contain" style={{ maxHeight: "100dvh" }}>
```

The commit added `overscroll-contain` and `maxHeight: "100dvh"`. The intent was to prevent scroll chaining to the page behind the drawer (a reasonable goal). However:

- `overscroll-contain` only affects what happens at scroll boundaries — it does not enable scrolling if scrolling was already broken.
- `maxHeight: 100dvh` does nothing useful here because the element's height is already controlled by `top-0 bottom-0` relative to a non-viewport parent. It does not cause new breakage, but it did not fix the underlying issue either.

The underlying structural bug (drawer is `absolute` inside a `<header>` rather than `fixed` on the viewport) existed before this commit. The commit neither introduced nor fixed it.

### 6. Nav items list and height estimate

The mobile drawer renders the following items (always visible — not role-conditional):

| Section | Items |
|---|---|
| Header | Logo + Close button |
| Search | SearchBox |
| Shop | "Shop All" + one Link per category (dynamic, from `useCategories()`) |
| Account (unauthenticated) | Sign In |
| Account (authenticated) | Profile, My Orders (+ role-conditional: Seller Dashboard, My Wallet, Delivery Dashboard, Admin, Seller Applications, Product Approvals, Payments, Withdrawals, Seller Boosts) |
| Utility | Become a Seller, Become a Rider, Delivery Company, Track Order, Help |
| Settings | Language toggle + Theme toggle |

Minimum items (unauthenticated, no categories loaded): **~8 visible rows** at ~40px each = ~320px.  
With categories (typical: 8–12 categories): **~20+ rows** = **~800–1000px** of content.  
On a 667px-tall screen (iPhone SE) with the searchbox (~48px) and header row (~60px), the bottom items are unreachable.

There are **up to 23 navigation links** rendered (19 `<Link>` elements + 4 `<button>` elements in the drawer, per grep count). Even on a tall phone (896px), a fully populated drawer with all role items exceeds the screen height.

---

## Root Cause

The drawer panel is `position: absolute` inside a `<header>` element. `top-0 bottom-0` stretches it relative to the header (not the viewport), giving it a computed height of ~64px rather than 100vh. The `overflow-y: auto` has nothing to scroll within that tiny box — the content overflows invisibly. The outer `fixed inset-0` wrapper clips the visual overflow, making the content appear full-screen but non-scrollable.

---

## Recommended Fix

Change the drawer panel from `absolute` to `fixed`, and give it an explicit height. This makes it independent of the `<header>` as a containing block:

**Replace line 250:**

```tsx
// BEFORE
<div
  className="absolute left-0 top-0 bottom-0 w-80 max-w-[85vw] bg-background p-6 overflow-y-auto overscroll-contain"
  style={{ maxHeight: "100dvh" }}
>

// AFTER
<div className="fixed left-0 top-0 h-dvh w-80 max-w-[85vw] bg-background p-6 overflow-y-auto overscroll-contain">
```

Changes:
- `absolute` → `fixed`: positions relative to viewport, not `<header>`
- `top-0 bottom-0` → `top-0 h-dvh`: explicit height using the `dvh` unit (falls back to `vh` without it; `h-dvh` is a Tailwind v3.4+ utility — if not available, use `style={{ height: "100dvh" }}`)
- Remove `maxHeight: "100dvh"` inline style: redundant and confusing when `h-dvh` is set

The outer backdrop wrapper (`fixed inset-0 z-50 md:hidden`) already handles z-index correctly and needs no change. The close button position inside the scrollable area is acceptable as-is since it stays at the top.

**Also consider:** Making the close button `sticky top-0` within the drawer so it remains accessible after the user scrolls down through a long list.

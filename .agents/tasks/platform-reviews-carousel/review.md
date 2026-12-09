# Reviews grid replaced with an auto-playing, infinitely looping carousel

The static three-column review grid on the landing page is now a carousel built entirely from React state and Tailwind classes, with no new dependencies. A `usePerView` hook watches the 640px and 1024px media queries to switch between 1, 2, and 3 visible cards, matching the old grid's `sm:grid-cols-2 lg:grid-cols-3` layout. Sliding is done with a `translateX` transform on a flex track, advanced every 4 seconds by an interval that pauses while the mouse is over the section, with left/right chevron arrows layered on top. The infinite loop is the clone-and-jump technique: `perView` cards are duplicated at each end of the track, the carousel slides one slot onto the clones past either end, then repositions instantly to the equivalent real card with the transition disabled. Card markup, the section heading, and the surrounding page wrapper are untouched, and `package.json` and `package-lock.json` are unchanged across both commits.

Watch for: a one-frame flash of the wrong cards on desktop when the review data is already cached (confirmed, see details), autoplay that keeps running for reduced-motion users and keyboard users (likely), and no touch/swipe handling, so on phones the carousel can only be driven by the arrows (confirmed). None of these block shipping.

**Verdict**: APPROVED

## High-level view

The carousel is a single self-contained component: a media-query hook decides how many cards fit, a numeric `pos` state tracks the leftmost visible card, and a percentage `translateX` moves the track. Because the track's width equals the viewport and each card is a fraction of it, `translateX(-pos × 100/perView %)` lands exactly one card per step, which is what makes the 1/2/3 breakpoints share one transform formula.

The infinite loop is bounded carefully. Real positions run from `perView` to `count`, so the viewport always shows full cards and never blank space, and wrapping past either end lands on head/tail clones that mirror the real cards at the opposite end. A delayed no-transition jump back into the real range makes the loop appear seamless.

Hover pauses autoplay via a single `paused` flag on the wrapper. This covers the mouse case cleanly, but keyboard focus on the arrows and `prefers-reduced-motion` users get no equivalent pause, and there is no touch interaction at all.

Testing was not possible: the project has no test runner or test script, and the constraints forbade adding dependencies or touching other files. The coder's recorded build results (vite build, exit 0) are the only automated verification.

<details>
<summary>Issues (5)</summary>

1. **Cached-load first-paint flash** (confirmed) — On desktop, `usePerView` starts at 1 and only corrects in a post-paint effect, so with cached review data the first frame translates three cards off-screen before the clamp jumps back. Use `useLayoutEffect` in `usePerView`, or compute the initial value from a `matchMedia` call during render.
2. **Autoplay ignores reduced motion** (confirmed) — `motion-reduce:transition-none` removes the slide animation but the 4-second advance keeps hard-jumping cards. Check `prefers-reduced-motion` and stop autoplay for those users.
3. **No pause on keyboard focus** (confirmed) — the `paused` flag is driven only by `mouseenter`/`mouseleave`, so the carousel keeps moving while a keyboard user is on the arrows. Add focus handlers mirroring the hover ones.
4. **No touch/swipe support** (confirmed) — mobile users can only use the arrows; a swipe would be the natural gesture. Consider a simple touchstart/touchend delta if touch usage matters.
5. **Backgrounded-tab wrap snap** (possible) — the wrap jump fires on a 520ms timer even when the CSS transition is suspended in a background tab, which can produce a visible snap on return. Listen for `transitionend` instead of timing the jump.
</details>

<details>
<summary>Details</summary>

### Breakpoints and the shared transform

`usePerView` mirrors the card width classes (`w-full sm:w-1/2 lg:w-1/3`) with `matchMedia` at 640px and 1024px, so the visible count and the CSS widths can never disagree. The transform math rests on a layout subtlety worth naming: the track is a block-level child of the `overflow-hidden` viewport, so its own width equals the viewport, and `translateX` percentages resolve against that width. One step of `pos` therefore equals exactly one card at every breakpoint.

### Clone-based infinite loop

The track layout is `[last perView clones][real cards][first perView clones]`:

```
[clone N-2][clone N-1] | [0][1]...[N-1] | [clone 0][clone 1]
                        ^ real positions perView..count
```

Sliding next from `count` lands on tail clones, sliding prev from `perView` lands on head clones; 520ms later (transition is 500ms) a `setSmooth(false)` jump re-enters the real range at the visually identical position. The position range is clamped to `perView..count`, so partial cards never appear at the end on 2- and 3-card views — this was the bug the follow-up commit fixed, and the clamp, autoplay guard, and arrow guards all share the same bound. A `lastAction` ref distinguishes wrap-initiated slides from clamp-induced jumps, so the wrap effect never reacts to its own repositioning.

### Timing and render-order edge cases

The wrap uses a fixed 520ms timeout against a 500ms CSS transition. In a backgrounded tab, where CSS transitions can be suspended but timers keep firing, the jump happens while the slide hasn't visually completed, so returning to the tab can show a hard snap instead of a seamless wrap (possible — depends on how the browser throttles transitions in background tabs). A `transitionend` listener would be exact.

The first-paint flash (confirmed) happens because `usePerView` initializes at 1 and its correction effect runs after paint. On a desktop with react-query cache warm (navigating back to the landing page), the first rendered frame uses `perView=1` and `pos=1`, which translates a full viewport — three cards — to the left, briefly showing the wrong cards before the clamp effect jumps to `pos=perView` without animation. First visit is unaffected because the spinner renders while data loads. Moving the correction to `useLayoutEffect`, or reading `matchMedia` synchronously during initial render, removes it.

### Interaction gaps: reduced motion, keyboard, touch

`motion-reduce:transition-none` (added in the follow-up commit) stops the animation, but nothing checks `prefers-reduced-motion` for autoplay, so those users still get an abrupt card swap every 4 seconds (confirmed — no reduced-motion check anywhere in the autoplay path). Keyboard users get no pause either (confirmed): focusing an arrow button doesn't set `paused`, so the carousel can advance while they're mid-interaction. And there's no touch handling (confirmed), so on phones — the 1-card view — the only controls are the two 36px arrow buttons, which sit at the vertical center of the card, overlapping card content with a `bg-background/90` disc. A swipe gesture would suit the 1-card mobile view better.

### Scope, dependencies, and preserved design

Both commits touch only `src/components/shop/PlatformReviews.tsx`; the section heading and wrapper live in `src/routes/index.tsx`, which is unchanged. `package.json` and `package-lock.json` are byte-identical across the change range, and the only new imports are React hooks and the already-used `lucide-react` chevron icons. One deliberate visual delta: the old grid's 20px gutters are reproduced by `px-2.5` on each card, but that leaves a 10px inset at the viewport edges, slightly narrowing the content band versus the old grid. Uncommitted edits to `.gitignore` and `vite.config.ts` exist in the working tree but are outside these commits, so they're out of scope.

### Test coverage

Not tested: there is no test runner in the project (no vitest/jest, no test script), and the constraints ruled out adding one, so nothing about the carousel is covered by automated tests. The recorded builds (vite build exit 0 in both commits) verify compilation only. The wrap math, clamp behavior across breakpoint changes, and hover-pause are exactly the kind of state-machine logic a component test would catch regressions in, so the first suite that gets added should start here.
</details>

<details>
<summary>Files changed</summary>

- `src/components/shop/PlatformReviews.tsx` — grid replaced by an auto-playing, clone-based infinite carousel with responsive per-view counts, hover pause, and arrow navigation (both commits touch only this file).

Full diff: `git diff e3d1e35 HEAD -- src/components/shop/PlatformReviews.tsx`
</details>

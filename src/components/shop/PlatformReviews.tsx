import { useEffect, useRef, useState } from "react";
import { Star, Loader2, ChevronLeft, ChevronRight } from "lucide-react";
import { usePlatformReviews } from "@/lib/queries";
import { cn } from "@/lib/utils";

function relativeDate(iso: string): string {
  const diff = Date.now() - new Date(iso).getTime();
  const mins = Math.floor(diff / 60000);
  if (mins < 1) return "just now";
  if (mins < 60) return `${mins}m ago`;
  const hours = Math.floor(mins / 60);
  if (hours < 24) return `${hours}h ago`;
  const days = Math.floor(hours / 24);
  if (days < 30) return `${days}d ago`;
  const months = Math.floor(days / 30);
  if (months < 12) return `${months}mo ago`;
  return `${Math.floor(months / 12)}y ago`;
}

function avatarInitial(review: { reviewer_name: string | null }): string {
  const name = review.reviewer_name;
  if (name) return name.charAt(0).toUpperCase();
  return "?";
}

function displayName(review: { reviewer_name: string | null }): string {
  return review.reviewer_name ?? "Anonymous";
}

type Review = {
  id: string;
  rating: number;
  comment: string;
  reviewer_name: string | null;
  created_at: string;
};

/** Number of visible cards: 1 on mobile, 2 at sm (640px), 3 at lg. */
function usePerView(): number {
  const [perView, setPerView] = useState(1);

  useEffect(() => {
    const sm = window.matchMedia("(min-width: 640px)");
    const lg = window.matchMedia("(min-width: 1024px)");
    const update = () => setPerView(lg.matches ? 3 : sm.matches ? 2 : 1);
    update();
    sm.addEventListener("change", update);
    lg.addEventListener("change", update);
    return () => {
      sm.removeEventListener("change", update);
      lg.removeEventListener("change", update);
    };
  }, []);

  return perView;
}

function ReviewCard({ review }: { review: Review }) {
  return (
    <div className="bg-card border border-border rounded-2xl p-5 shadow-elegant flex flex-col gap-3 h-full">
      {/* Stars */}
      <div className="flex gap-0.5">
        {Array.from({ length: 5 }).map((_, i) => (
          <Star
            key={i}
            className={cn(
              "h-4 w-4",
              i < review.rating ? "fill-gold text-gold" : "fill-muted text-muted-foreground",
            )}
          />
        ))}
      </div>

      {/* Comment */}
      <p className="text-sm leading-relaxed flex-1">"{review.comment}"</p>

      {/* Footer */}
      <div className="flex items-center gap-2 mt-auto pt-1 border-t border-border">
        <div className="h-8 w-8 rounded-full bg-gradient-to-br from-gold/80 to-gold flex items-center justify-center text-gold-foreground text-xs font-bold shrink-0">
          {avatarInitial(review)}
        </div>
        <div className="min-w-0">
          <p className="text-sm font-semibold truncate">{displayName(review)}</p>
          <p className="text-xs text-muted-foreground">{relativeDate(review.created_at)}</p>
        </div>
      </div>
    </div>
  );
}

/**
 * Seamless infinite carousel.
 *
 * The track holds [last `perView` clones][real cards][first `perView` clones].
 * `pos` is the index of the leftmost visible item; the valid range for real
 * cards is `perView..count` (the last full position shows the final `perView`
 * real cards), so the viewport is never pushed into blank space. Sliding one
 * slot past the end (or before the start) lands on the clones, and after the
 * transition finishes we jump back to the equivalent real position with the
 * transition disabled, so the loop is visually seamless.
 */
export function PlatformReviews() {
  const { data: reviews, isLoading, isError } = usePlatformReviews();
  const [pos, setPos] = useState(1);
  const [smooth, setSmooth] = useState(true);
  const [paused, setPaused] = useState(false);
  const perView = usePerView();
  const jumpTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  // Which navigation produced the current pos, so the wrap effect only
  // reacts to slides we initiated and never to a load-time clamp.
  const lastAction = useRef<"next" | "prev" | null>(null);

  const count = reviews?.length ?? 0;
  const looping = count > perView;

  /** Reposition instantly (no slide animation). */
  const jumpTo = (next: number) => {
    setSmooth(false);
    setPos(next);
    requestAnimationFrame(() => requestAnimationFrame(() => setSmooth(true)));
  };

  // Keep pos valid: 0 when everything fits, inside [perView, count] otherwise.
  useEffect(() => {
    if (!looping) {
      if (pos !== 0) jumpTo(0);
      return;
    }
    if (pos < perView || pos > count) jumpTo(perView);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [perView, count, looping]);

  // Wrap: after sliding onto the clones, jump to the matching real position.
  useEffect(() => {
    if (!looping) return;
    if (pos === count + 1 && lastAction.current === "next") {
      jumpTimer.current = setTimeout(() => jumpTo(perView), 520);
    } else if (pos === perView - 1 && lastAction.current === "prev") {
      jumpTimer.current = setTimeout(() => jumpTo(count), 520);
    }
    return () => {
      if (jumpTimer.current) clearTimeout(jumpTimer.current);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [pos, perView, count, looping]);

  // Auto-play: advance one card every 4 seconds, paused on hover.
  useEffect(() => {
    if (paused || !looping) return;
    const id = setInterval(() => {
      lastAction.current = "next";
      setPos((p) => (p >= count + 1 ? p : p + 1));
    }, 4000);
    return () => clearInterval(id);
  }, [paused, count, looping]);

  const goPrev = () => {
    if (!looping || pos <= perView - 1) return;
    lastAction.current = "prev";
    setPos((p) => p - 1);
  };
  const goNext = () => {
    if (!looping || pos >= count + 1) return;
    lastAction.current = "next";
    setPos((p) => p + 1);
  };

  if (isLoading) {
    return (
      <div className="flex justify-center py-12">
        <Loader2 className="h-6 w-6 animate-spin text-gold" />
      </div>
    );
  }

  if (isError) {
    return (
      <p className="text-center text-muted-foreground py-8">
        Could not load reviews. Please try again later.
      </p>
    );
  }

  if (!reviews || reviews.length === 0) {
    return (
      <p className="text-center text-muted-foreground py-8">
        No reviews yet — be the first to share your experience!
      </p>
    );
  }

  const items = looping
    ? [
        ...reviews.slice(count - perView).map((r) => ({ review: r, key: `head-${r.id}` })),
        ...reviews.map((r) => ({ review: r, key: r.id })),
        ...reviews.slice(0, perView).map((r) => ({ review: r, key: `tail-${r.id}` })),
      ]
    : reviews.map((r) => ({ review: r, key: r.id }));

  return (
    <div
      className="relative"
      onMouseEnter={() => setPaused(true)}
      onMouseLeave={() => setPaused(false)}
    >
      {/* Viewport */}
      <div className="overflow-hidden">
        {/* Track */}
        <div
          className={cn(
            "flex",
            smooth
              ? "transition-transform duration-500 ease-out motion-reduce:transition-none"
              : "transition-none",
          )}
          style={{ transform: `translateX(-${(pos * 100) / perView}%)` }}
        >
          {items.map(({ review, key }) => (
            <div
              key={key}
              className="w-full sm:w-1/2 lg:w-1/3 shrink-0 px-2.5"
            >
              <ReviewCard review={review} />
            </div>
          ))}
        </div>
      </div>

      {/* Arrows */}
      <button
        type="button"
        aria-label="Previous reviews"
        onClick={goPrev}
        className="absolute left-2 top-1/2 -translate-y-1/2 z-10 h-9 w-9 rounded-full bg-background/90 border border-border shadow-elegant flex items-center justify-center text-foreground hover:bg-background transition-colors"
      >
        <ChevronLeft className="h-5 w-5" />
      </button>
      <button
        type="button"
        aria-label="Next reviews"
        onClick={goNext}
        className="absolute right-2 top-1/2 -translate-y-1/2 z-10 h-9 w-9 rounded-full bg-background/90 border border-border shadow-elegant flex items-center justify-center text-foreground hover:bg-background transition-colors"
      >
        <ChevronRight className="h-5 w-5" />
      </button>
    </div>
  );
}

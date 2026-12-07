import { useEffect, useState } from "react";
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

/** Number of visible cards: 1 on mobile, 2 on md, 3 on lg. */
function usePerView(): number {
  const [perView, setPerView] = useState(1);

  useEffect(() => {
    const md = window.matchMedia("(min-width: 768px)");
    const lg = window.matchMedia("(min-width: 1024px)");
    const update = () => setPerView(lg.matches ? 3 : md.matches ? 2 : 1);
    update();
    md.addEventListener("change", update);
    lg.addEventListener("change", update);
    return () => {
      md.removeEventListener("change", update);
      lg.removeEventListener("change", update);
    };
  }, []);

  return perView;
}

export function PlatformReviews() {
  const { data: reviews, isLoading, isError } = usePlatformReviews();
  const [index, setIndex] = useState(0);
  const [paused, setPaused] = useState(false);
  const perView = usePerView();

  const count = reviews?.length ?? 0;

  // Auto-play: advance one card every 4 seconds, paused on hover.
  useEffect(() => {
    if (paused || count <= perView) return;
    const id = setInterval(
      () => setIndex((i) => (i + 1) % count),
      4000,
    );
    return () => clearInterval(id);
  }, [paused, count, perView]);

  // Keep the index valid when the viewport changes.
  useEffect(() => {
    if (count > 0 && index >= count) setIndex(0);
  }, [count, index]);

  const goPrev = () => setIndex((i) => (i - 1 + count) % count);
  const goNext = () => setIndex((i) => (i + 1) % count);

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
          className="flex transition-transform duration-500 ease-out"
          style={{ transform: `translateX(-${(index * 100) / perView}%)` }}
        >
          {reviews.map((review) => (
            <div
              key={review.id}
              className="w-full md:w-1/2 lg:w-1/3 shrink-0 px-2.5"
            >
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

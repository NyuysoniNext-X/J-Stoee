import { Star, Loader2 } from "lucide-react";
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

function avatarInitial(review: {
  profiles: { display_name: string | null; email: string | null } | null;
}): string {
  const name = review.profiles?.display_name;
  if (name) return name.charAt(0).toUpperCase();
  const email = review.profiles?.email;
  if (email) return email.charAt(0).toUpperCase();
  return "?";
}

function displayName(review: {
  profiles: { display_name: string | null; email: string | null } | null;
}): string {
  return review.profiles?.display_name ?? review.profiles?.email?.split("@")[0] ?? "Anonymous";
}

export function PlatformReviews() {
  const { data: reviews, isLoading, isError } = usePlatformReviews();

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
    <div className="grid sm:grid-cols-2 lg:grid-cols-3 gap-5">
      {reviews.map((review) => (
        <div
          key={review.id}
          className="bg-card border border-border rounded-2xl p-5 shadow-elegant flex flex-col gap-3"
        >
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
      ))}
    </div>
  );
}

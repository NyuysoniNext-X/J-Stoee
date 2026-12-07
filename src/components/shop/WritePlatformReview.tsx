import { useState } from "react";
import { Star } from "lucide-react";
import { toast } from "sonner";
import { cn } from "@/lib/utils";
import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import { useAuth } from "@/lib/auth";
import { useSubmitPlatformReview } from "@/lib/queries";

export function WritePlatformReview() {
  const { isAuthenticated } = useAuth();
  const [rating, setRating] = useState(0);
  const [hovered, setHovered] = useState(0);
  const [comment, setComment] = useState("");

  const { mutate, isPending, error } = useSubmitPlatformReview();

  if (!isAuthenticated) return null;

  const errorMsg = error instanceof Error ? error.message : null;
  const isCooldown = errorMsg?.startsWith("COOLDOWN:") ?? false;
  const cooldownText = (() => {
    if (!isCooldown || !errorMsg) return null;
    const parts = errorMsg.split(":");
    const h = parseInt(parts[1] ?? "0", 10);
    const m = parseInt(parts[2] ?? "0", 10);
    if (h > 0 && m > 0) return `You can review again in ${h}h ${m}m`;
    if (h > 0) return `You can review again in ${h}h`;
    return `You can review again in ${m}m`;
  })();

  function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (rating === 0 || !comment.trim()) return;
    mutate(
      { rating, comment: comment.trim() },
      {
        onSuccess: () => {
          toast.success("Review submitted — thank you!");
          setRating(0);
          setComment("");
        },
      },
    );
  }

  const displayRating = hovered || rating;

  return (
    <div className="mt-10 max-w-xl mx-auto bg-card border border-border rounded-2xl p-6 shadow-elegant">
      <h3 className="font-display text-xl font-bold mb-1">Leave a review</h3>
      <p className="text-sm text-muted-foreground mb-5">
        Share your experience with the J-Store community.
      </p>

      <form onSubmit={handleSubmit} className="space-y-4">
        {/* Star picker */}
        <div className="flex items-center gap-1">
          {Array.from({ length: 5 }).map((_, i) => (
            <button
              key={i}
              type="button"
              onClick={() => setRating(i + 1)}
              onMouseEnter={() => setHovered(i + 1)}
              onMouseLeave={() => setHovered(0)}
              aria-label={`Rate ${i + 1} star${i > 0 ? "s" : ""}`}
            >
              <Star
                className={cn(
                  "h-7 w-7 transition-colors",
                  i < displayRating ? "fill-gold text-gold" : "fill-muted text-muted-foreground",
                )}
              />
            </button>
          ))}
        </div>

        {/* Comment */}
        <div>
          <Textarea
            value={comment}
            onChange={(e) => setComment(e.target.value.slice(0, 1000))}
            placeholder="Tell us about your experience…"
            required
            rows={4}
            className="resize-none"
          />
          <p className="text-xs text-muted-foreground text-right mt-1">
            {comment.length}/1000
          </p>
        </div>

        {/* Cooldown notice */}
        {isCooldown && cooldownText && (
          <p className="text-sm text-amber-600 font-medium">{cooldownText}</p>
        )}

        {/* Non-cooldown server error */}
        {errorMsg && !isCooldown && (
          <p className="text-sm text-destructive">{errorMsg}</p>
        )}

        <Button
          type="submit"
          disabled={isPending || isCooldown || rating === 0 || !comment.trim()}
          className="w-full rounded-full bg-gold text-gold-foreground hover:bg-gold-600 hover:text-gold-foreground"
        >
          {isPending ? "Submitting…" : "Submit review"}
        </Button>
      </form>
    </div>
  );
}

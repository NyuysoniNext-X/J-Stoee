import { useState } from "react";
import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import { Star, Loader2, CheckCircle2 } from "lucide-react";
import { toast } from "sonner";
import { supabase } from "@/integrations/supabase/client";
import { useAuth } from "@/lib/auth";
import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import { useI18n } from "@/lib/i18n";
import { cn } from "@/lib/utils";

interface ReviewableItem {
  order_item_id: string;
  order_number: string;
  product_title: string;
  quantity: number;
}

export function WriteReview({ productId }: { productId: string }) {
  const { t } = useI18n();
  const { user, isAuthenticated } = useAuth();
  const qc = useQueryClient();
  const [rating, setRating] = useState(0);
  const [hoverRating, setHoverRating] = useState(0);
  const [comment, setComment] = useState("");
  const [selectedItem, setSelectedItem] = useState<string | null>(null);

  // Fetch the buyer's completed, unreviewed order items for this product
  const { data: reviewableItems = [], isLoading } = useQuery({
    queryKey: ["reviewable-items", productId, user?.id],
    queryFn: async () => {
      const { data, error } = await (supabase as any).rpc("get_reviewable_items", {
        p_product_id: productId,
      });
      if (error) throw error;
      return (data ?? []) as ReviewableItem[];
    },
    enabled: isAuthenticated && !!user,
  });

  const submitReview = useMutation({
    mutationFn: async () => {
      if (!user) throw new Error("Please sign in to review");
      if (!selectedItem) throw new Error("Please select an order to review");
      if (rating < 1 || rating > 5) throw new Error("Please select a rating");

      const { error } = await supabase.from("reviews").insert({
        order_item_id: selectedItem,
        reviewer_id: user.id,
        product_id: productId,
        rating,
        comment: comment.trim() || null,
      } as never);

      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Review submitted! Thank you for your feedback.");
      setRating(0);
      setComment("");
      setSelectedItem(null);
      qc.invalidateQueries({ queryKey: ["reviews", productId] });
      qc.invalidateQueries({ queryKey: ["reviewable-items", productId, user?.id] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  // Not logged in — show nothing
  if (!isAuthenticated) return null;

  // Still loading
  if (isLoading) {
    return (
      <div className="flex items-center gap-2 text-sm text-muted-foreground py-4">
        <Loader2 className="h-4 w-4 animate-spin" /> Checking your purchase history…
      </div>
    );
  }

  // No completed orders for this product — can't review yet
  if (reviewableItems.length === 0) return null;

  return (
    <div className="rounded-2xl border border-gold/30 bg-gold/5 p-6 space-y-4">
      <div className="flex items-center gap-2">
        <CheckCircle2 className="h-5 w-5 text-gold" />
        <h3 className="font-display font-semibold text-lg">Write a Review</h3>
      </div>
      <p className="text-sm text-muted-foreground">
        You purchased this product and your order is complete. Share your experience!
      </p>

      {/* Select which order to review */}
      {reviewableItems.length > 1 && (
        <div className="space-y-2">
          <label className="text-xs font-semibold uppercase tracking-wider text-muted-foreground">
            Select order
          </label>
          <div className="flex flex-wrap gap-2">
            {reviewableItems.map((item) => (
              <button
                key={item.order_item_id}
                onClick={() => setSelectedItem(item.order_item_id)}
                className={cn(
                  "rounded-full px-3 py-1.5 text-xs font-medium border transition-colors",
                  selectedItem === item.order_item_id
                    ? "bg-gold text-gold-foreground border-gold"
                    : "border-border hover:border-gold/40"
                )}
              >
                #{item.order_number} · {item.quantity}×
              </button>
            ))}
          </div>
        </div>
      )}

      {/* Auto-select if only one item */}
      {reviewableItems.length === 1 && !selectedItem && (
        <p className="text-xs text-muted-foreground">
          Order #{reviewableItems[0].order_number}
        </p>
      )}

      {/* Star rating selector */}
      <div className="space-y-1.5">
        <label className="text-xs font-semibold uppercase tracking-wider text-muted-foreground">
          Your rating
        </label>
        <div className="flex gap-1">
          {[1, 2, 3, 4, 5].map((star) => (
            <button
              key={star}
              onMouseEnter={() => setHoverRating(star)}
              onMouseLeave={() => setHoverRating(0)}
              onClick={() => setRating(star)}
              className="p-1 hover:scale-110 transition-transform"
              aria-label={`Rate ${star} stars`}
            >
              <Star
                className={cn(
                  "h-7 w-7 transition-colors",
                  (hoverRating || rating) >= star
                    ? "fill-gold text-gold"
                    : "text-muted-foreground/30"
                )}
              />
            </button>
          ))}
        </div>
      </div>

      {/* Comment */}
      <div className="space-y-1.5">
        <label className="text-xs font-semibold uppercase tracking-wider text-muted-foreground">
          Your review (optional)
        </label>
        <Textarea
          value={comment}
          onChange={(e) => setComment(e.target.value)}
          placeholder="Share details about the product quality, delivery, and your experience…"
          className="min-h-24 resize-none"
          maxLength={1000}
        />
        <p className="text-[10px] text-muted-foreground text-right">{comment.length}/1000</p>
      </div>

      {/* Submit */}
      <Button
        className="rounded-full bg-gold text-gold-foreground hover:bg-gold/90"
        disabled={
          submitReview.isPending ||
          rating < 1 ||
          (reviewableItems.length > 1 && !selectedItem)
        }
        onClick={() => {
          // Auto-select if only one item
          if (reviewableItems.length === 1 && !selectedItem) {
            setSelectedItem(reviewableItems[0].order_item_id);
          }
          submitReview.mutate();
        }}
      >
        {submitReview.isPending ? (
          <Loader2 className="h-4 w-4 mr-1.5 animate-spin" />
        ) : (
          <Star className="h-4 w-4 mr-1.5 fill-current" />
        )}
        Submit Review
      </Button>
    </div>
  );
}

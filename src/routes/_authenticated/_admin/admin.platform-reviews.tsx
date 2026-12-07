import { createFileRoute } from "@tanstack/react-router";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { Loader2, Eye, EyeOff, MessageSquare } from "lucide-react";
import { toast } from "sonner";
import { supabase } from "@/integrations/supabase/client";
import { useAllPlatformReviews } from "@/lib/queries";
import { Button } from "@/components/ui/button";
import { Badge } from "@/components/ui/badge";
import { Star } from "lucide-react";
import { cn } from "@/lib/utils";

export const Route = createFileRoute("/_authenticated/_admin/admin/platform-reviews")({
  component: AdminPlatformReviews,
  head: () => ({ meta: [{ title: "Platform reviews — J-STORE.cm" }] }),
});

function StarDisplay({ value }: { value: number }) {
  return (
    <div className="flex gap-0.5">
      {Array.from({ length: 5 }).map((_, i) => (
        <Star
          key={i}
          className={cn(
            "h-3.5 w-3.5",
            i < value ? "fill-gold text-gold" : "fill-muted text-muted-foreground",
          )}
        />
      ))}
    </div>
  );
}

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

function AdminPlatformReviews() {
  const { data: reviews = [], isLoading, isError } = useAllPlatformReviews();
  const qc = useQueryClient();

  const toggle = useMutation({
    mutationFn: async ({ id, current }: { id: string; current: boolean }) => {
      const { error } = await supabase
        .from("platform_reviews")
        .update({ is_visible: !current })
        .eq("id", id);
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("Review visibility updated");
      qc.invalidateQueries({ queryKey: ["platform-reviews-admin"] });
      qc.invalidateQueries({ queryKey: ["platform-reviews"] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  return (
    <div className="mx-auto max-w-384 px-6 py-10">
      <div className="mb-8 flex items-center gap-3">
        <div className="h-12 w-12 rounded-2xl bg-navy text-navy-foreground flex items-center justify-center">
          <MessageSquare className="h-6 w-6" />
        </div>
        <div>
          <p className="text-xs uppercase tracking-[0.2em] text-gold font-semibold">Admin</p>
          <h1 className="font-display text-3xl md:text-4xl font-bold">Platform Reviews</h1>
        </div>
      </div>

      {isLoading && (
        <div className="flex justify-center py-20">
          <Loader2 className="h-8 w-8 animate-spin text-gold" />
        </div>
      )}

      {isError && (
        <p className="text-center text-muted-foreground py-10">Failed to load reviews.</p>
      )}

      {!isLoading && !isError && reviews.length === 0 && (
        <p className="text-center text-muted-foreground py-10">No platform reviews yet.</p>
      )}

      {!isLoading && !isError && reviews.length > 0 && (
        <div className="bg-card border border-border rounded-3xl overflow-hidden">
          <div className="overflow-x-auto">
            <table className="w-full text-sm min-w-180">
              <thead className="text-xs text-muted-foreground border-b border-border bg-secondary/40">
                <tr>
                  <th className="text-left font-medium px-5 py-3">Reviewer</th>
                  <th className="text-left font-medium px-5 py-3">Rating</th>
                  <th className="text-left font-medium px-5 py-3">Comment</th>
                  <th className="text-left font-medium px-5 py-3">Date</th>
                  <th className="text-left font-medium px-5 py-3">Status</th>
                  <th className="text-right font-medium px-5 py-3">Action</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-border">
                {reviews.map((r) => {
                  const name =
                    r.profiles?.display_name ??
                    r.profiles?.email?.split("@")[0] ??
                    "Unknown";
                  return (
                    <tr key={r.id} className="hover:bg-secondary/20 transition-colors">
                      <td className="px-5 py-4">
                        <p className="font-medium max-w-32 truncate">{name}</p>
                      </td>
                      <td className="px-5 py-4">
                        <StarDisplay value={r.rating} />
                      </td>
                      <td className="px-5 py-4 max-w-72">
                        <p className="truncate text-muted-foreground">{r.comment}</p>
                      </td>
                      <td className="px-5 py-4 whitespace-nowrap text-muted-foreground">
                        {relativeDate(r.created_at)}
                      </td>
                      <td className="px-5 py-4">
                        {r.is_visible ? (
                          <Badge className="bg-emerald-500/10 text-emerald-600 border-emerald-500/30 border text-xs">
                            Visible
                          </Badge>
                        ) : (
                          <Badge className="bg-red-500/10 text-red-600 border-red-500/30 border text-xs">
                            Hidden
                          </Badge>
                        )}
                      </td>
                      <td className="px-5 py-4 text-right whitespace-nowrap">
                        <Button
                          size="sm"
                          variant="ghost"
                          className="text-xs"
                          disabled={toggle.isPending}
                          onClick={() => toggle.mutate({ id: r.id, current: r.is_visible })}
                        >
                          {r.is_visible ? (
                            <>
                              <EyeOff className="h-3.5 w-3.5 mr-1" /> Hide
                            </>
                          ) : (
                            <>
                              <Eye className="h-3.5 w-3.5 mr-1" /> Show
                            </>
                          )}
                        </Button>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}
    </div>
  );
}

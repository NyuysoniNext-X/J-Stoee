import { useQuery, useMutation, useQueryClient, type UseQueryResult } from "@tanstack/react-query";
import { Backpack, Gift, Home, Shirt, ShoppingBag, Smartphone, Sparkles } from "lucide-react";
import type { LucideIcon } from "lucide-react";
import { productsService } from "@/lib/services";
import { supabase } from "@/integrations/supabase/client";
import { BOOST_TIER_ORDER, type SellerBoostTier } from "@/lib/types";
import type { StorefrontProduct as Product } from "@/lib/services/products";

export type Review = {
  id: string;
  productId: string;
  author: string;
  rating: number;
  comment: string;
  date: string;
};

const FALLBACK_CATEGORIES = [
  { slug: "fashion", name: "Fashion", icon: Shirt },
  { slug: "electronics", name: "Electronics", icon: Smartphone },
  { slug: "school", name: "School", icon: Backpack },
  { slug: "home", name: "Home & Living", icon: Home },
  { slug: "beauty", name: "Beauty", icon: Sparkles },
  { slug: "sports", name: "Sports", icon: ShoppingBag },
  { slug: "accessories", name: "Accessories", icon: Gift },
] as const satisfies ReadonlyArray<{ slug: string; name: string; icon: LucideIcon }>;

// ── Plain async fetchers (for router loaders — loaders can't call hooks) ─────

/** Fetch single product by ID — only returns it if approved. */
export async function fetchProduct(id: string): Promise<Product | null> {
  try {
    return await productsService.getPublicById(id);
  } catch (err) {
    console.error("Failed to fetch product:", err);
    return null;
  }
}

/** Fetch all approved products (title/base_price/status schema, via productsService). */
export async function fetchProducts(): Promise<Product[]> {
  try {
    return await productsService.listPublic();
  } catch (err) {
    console.error("Failed to fetch products:", err);
    return [];
  }
}

/** Top-selling product ids (last 90 days), computed server-side from real orders. */
export async function fetchBestSellerIds(limit = 8): Promise<string[]> {
  try {
    const { data, error } = await supabase.rpc("get_best_sellers", { p_limit: limit });
    if (error) throw error;
    return (data ?? []).map((r) => r.product_id);
  } catch (err) {
    console.error("Failed to fetch best sellers:", err);
    return [];
  }
}

/** Fetch categories. Falls back to the platform-defined defaults if the table is empty. */
export async function fetchCategories(): Promise<CategoryItem[]> {
  try {
    const { data, error } = await supabase.from("categories").select("slug, name");
    if (!error && data && data.length > 0) {
      return data.map((c: { slug: string; name: string }) => ({
        slug: c.slug,
        name: c.name,
        icon: ICON_MAP.get(c.slug) ?? FALLBACK_CATEGORIES[0].icon,
      }));
    }
  } catch {
    // fall through
  }

  return [...FALLBACK_CATEGORIES].map((c) => ({
    slug: c.slug,
    name: c.name,
    icon: c.icon,
  }));
}

// ── React Query hooks ─────────────────────────────────────────────────────

export function useProducts(opts?: { category?: string }): UseQueryResult<Product[]> {
  return useQuery({
    queryKey: ["products", opts?.category],
    queryFn: async () => {
      const list = await fetchProducts();
      if (opts?.category) {
        return list.filter((p) => p.category.toLowerCase() === opts.category);
      }
      return list;
    },
    staleTime: 30_000,
  });
}

export type CategoryItem = { slug: string; name: string; icon: LucideIcon };

const ICON_MAP = new Map<string, LucideIcon>(FALLBACK_CATEGORIES.map((c) => [c.slug, c.icon]));

export function useCategories(): UseQueryResult<CategoryItem[]> {
  return useQuery({
    queryKey: ["categories"],
    queryFn: fetchCategories,
    staleTime: 60_000,
  });
}

export function useReviews(productId: string): UseQueryResult<Review[]> {
  return useQuery({
    queryKey: ["reviews", productId],
    queryFn: async () => {
      try {
        const { data, error } = await supabase
          .from("reviews")
          .select("*")
          .eq("product_id", productId);
        if (!error && data && data.length > 0) {
          return data.map((review) => ({
            id: review.id,
            productId: review.product_id,
            author: "Verified buyer",
            rating: review.rating,
            comment: review.comment ?? "",
            date: review.created_at,
          }));
        }
      } catch {
        // fall through
      }
      return [];
    },
    staleTime: 30_000,
  });
}

// ── Seller boost helpers ──────────────────────────────────────────────────

export type ActiveBoost = {
  product_id: string;
  tier: SellerBoostTier;
};

/**
 * Active boosts per approved product (best tier of the owning store). Goes
 * through a database function because buyers can't read seller_boosts directly.
 */
export async function fetchActiveBoosts(): Promise<ActiveBoost[]> {
  try {
    const { data, error } = await supabase.rpc("get_active_product_boosts");
    if (error) throw error;
    return (data ?? []) as ActiveBoost[];
  } catch (err) {
    console.error("Failed to fetch boosts:", err);
    return [];
  }
}

// ── Platform reviews ──────────────────────────────────────────────────────

export type PlatformReview = {
  id: string;
  reviewer_id: string;
  rating: number;
  comment: string;
  is_visible: boolean;
  created_at: string;
  reviewer_name: string | null;
};

/** Visible platform reviews for the landing page (anon-readable). */
export function usePlatformReviews() {
  return useQuery<PlatformReview[]>({
    queryKey: ["platform-reviews"],
    queryFn: async () => {
      const { data, error } = await (supabase as any)
        .from("platform_reviews")
        .select("id, reviewer_id, rating, comment, is_visible, created_at, reviewer_name")
        .eq("is_visible", true)
        .order("created_at", { ascending: false });
      if (error) throw error;
      return (data ?? []) as PlatformReview[];
    },
    staleTime: 60_000,
  });
}

/** All platform reviews (visible + hidden) for the admin moderation page. */
export function useAllPlatformReviews() {
  return useQuery<PlatformReview[]>({
    queryKey: ["platform-reviews-admin"],
    queryFn: async () => {
      const { data, error } = await (supabase as any)
        .from("platform_reviews")
        .select("id, reviewer_id, rating, comment, is_visible, created_at, reviewer_name")
        .order("created_at", { ascending: false });
      if (error) throw error;
      return (data ?? []) as PlatformReview[];
    },
    staleTime: 30_000,
  });
}

/** Submit a platform review. Enforces 3-hour cooldown at the app layer. */
export function useSubmitPlatformReview() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async ({ rating, comment }: { rating: number; comment: string }) => {
      const { data: { user } } = await supabase.auth.getUser();
      if (!user) throw new Error("Please sign in to leave a review");

      // 3-hour cooldown check
      const cutoff = new Date(Date.now() - 3 * 60 * 60 * 1000).toISOString();
      const { data: recent } = await (supabase as any)
        .from("platform_reviews")
        .select("created_at")
        .eq("reviewer_id", user.id)
        .gt("created_at", cutoff)
        .order("created_at", { ascending: false })
        .limit(1);

      if (recent && recent.length > 0) {
        const lastMs = new Date(recent[0].created_at).getTime();
        const nextMs = lastMs + 3 * 60 * 60 * 1000;
        const remainMs = nextMs - Date.now();
        const h = Math.floor(remainMs / 3600000);
        const m = Math.ceil((remainMs % 3600000) / 60000);
        throw new Error(`COOLDOWN:${h}:${m}`);
      }

      // Fetch the reviewer's display name for a denormalized reviewer_name copy
      const { data: profile } = await supabase
        .from("profiles")
        .select("display_name")
        .eq("id", user.id)
        .single();
      const reviewerName = profile?.display_name ?? null;

      const { error } = await (supabase as any)
        .from("platform_reviews")
        .insert({ reviewer_id: user.id, rating, comment, reviewer_name: reviewerName });
      if (error) throw error;
    },
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ["platform-reviews"] });
    },
  });
}

// ── Platform revenue & ledger (admin / super-admin) ──────────────────────

export type PlatformRevenueStats = {
  total_gmv: number;
  pending_payments: number;
  escrow_balance: number;
  total_paid_out: number;
  pending_withdrawals: number;
  revenue_this_month: number;
  revenue_last_month: number;
  orders_this_month: number;
  total_confirmed_orders: number;
};

export type PlatformLedgerSummary = {
  total_escrow_released: number;
  total_commission_earned: number;
  total_seller_paid: number;
  total_delivery_fees: number;
  total_delivery_agents_paid: number;
};

/**
 * Platform-level revenue statistics (GMV, escrow, payouts). The RPC is
 * staff-only, so pass `enabled: false` for non-admin roles to avoid a
 * guaranteed "Access denied" error on every dashboard load.
 */
export function usePlatformRevenueStats(
  enabled = true,
): UseQueryResult<PlatformRevenueStats> {
  return useQuery({
    queryKey: ["platform-revenue-stats"],
    queryFn: async () => {
      const { data, error } = await supabase.rpc("get_platform_revenue_stats");
      if (error) throw error;
      return data as unknown as PlatformRevenueStats;
    },
    enabled,
    staleTime: 30_000,
  });
}

/**
 * Platform ledger summary (commission earned, escrow released, seller
 * payouts). Staff-only RPC — same `enabled` caveat as above.
 */
export function usePlatformLedgerSummary(
  enabled = true,
): UseQueryResult<PlatformLedgerSummary> {
  return useQuery({
    queryKey: ["platform-ledger-summary"],
    queryFn: async () => {
      const { data, error } = await supabase.rpc("get_platform_ledger_summary");
      if (error) throw error;
      return data as unknown as PlatformLedgerSummary;
    },
    enabled,
    staleTime: 30_000,
  });
}

export function useActiveBoosts(): UseQueryResult<ActiveBoost[]> {
  return useQuery({
    queryKey: ["active-boosts"],
    queryFn: fetchActiveBoosts,
    staleTime: 60_000,
  });
}

/** Map of product_id → boost tier for quick lookup. */
export function buildBoostMap(boosts: ActiveBoost[]): Map<string, SellerBoostTier> {
  const m = new Map<string, SellerBoostTier>();
  for (const b of boosts) {
    const existing = m.get(b.product_id);
    if (!existing || BOOST_TIER_ORDER[b.tier] < BOOST_TIER_ORDER[existing]) {
      m.set(b.product_id, b.tier);
    }
  }
  return m;
}

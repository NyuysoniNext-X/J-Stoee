import { createFileRoute, Link } from "@tanstack/react-router";
import { useQuery } from "@tanstack/react-query";
import {
  ShoppingBag,
  Loader2,
  ChevronRight,
  Package,
  User,
  Store,
  MapPin,
  Clock,
  RefreshCw,
} from "lucide-react";
import { supabase } from "@/integrations/supabase/client";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { formatXAF } from "@/lib/format";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";

export const Route = createFileRoute("/_authenticated/_admin/admin/orders")({
  component: AdminOrdersPage,
  head: () => ({ meta: [{ title: "Orders — J-STORE.cm" }] }),
});

// ── Types ─────────────────────────────────────────────────────────────────────

interface AdminOrderRow {
  id: string;
  order_number: string;
  status: string;
  subtotal: number;
  total: number;
  commission_rate_snapshot: number;
  created_at: string;
  order_group_id: string;
  store_id: string;
  store_name: string;
  seller_phone: string | null;
  buyer_id: string;
  buyer_name: string | null;
  buyer_phone: string | null;
  payment_status: string;
  group_number: string;
  shipping_city: string | null;
  shipping_quarter: string | null;
  shipping_recipient_name: string | null;
  delivery_status: string | null;
  items_count: number;
}

const ORDER_STATUS_COLORS: Record<string, string> = {
  pending: "bg-amber-500/15 text-amber-700 border-amber-500/30",
  confirmed: "bg-blue-500/15 text-blue-700 border-blue-500/30",
  processing: "bg-indigo-500/15 text-indigo-700 border-indigo-500/30",
  shipped: "bg-purple-500/15 text-purple-700 border-purple-500/30",
  out_for_delivery: "bg-cyan-500/15 text-cyan-700 border-cyan-500/30",
  delivered: "bg-emerald-500/15 text-emerald-700 border-emerald-500/30",
  completed: "bg-emerald-500/15 text-emerald-700 border-emerald-500/30",
  cancelled: "bg-destructive/15 text-destructive border-destructive/30",
  disputed: "bg-red-500/15 text-red-700 border-red-500/30",
};

const PAYMENT_STATUS_COLORS: Record<string, string> = {
  pending: "bg-amber-500/15 text-amber-700 border-amber-500/30",
  held_in_escrow: "bg-blue-500/15 text-blue-700 border-blue-500/30",
  confirmed: "bg-emerald-500/15 text-emerald-700 border-emerald-500/30",
  released: "bg-emerald-500/15 text-emerald-700 border-emerald-500/30",
  failed: "bg-destructive/15 text-destructive border-destructive/30",
};

// ── Component ─────────────────────────────────────────────────────────────────

function AdminOrdersPage() {
  const { data: orders = [], isLoading, refetch } = useQuery({
    queryKey: ["admin-orders"],
    queryFn: async () => {
      const { data, error } = await (supabase as any).rpc("get_admin_orders");
      if (error) throw error;
      return (data ?? []) as AdminOrderRow[];
    },
  });

  const pending = orders.filter((o) => o.status === "pending");
  const processing = orders.filter((o) =>
    ["confirmed", "processing"].includes(o.status)
  );
  const inTransit = orders.filter((o) =>
    ["shipped", "out_for_delivery"].includes(o.status)
  );
  const completed = orders.filter((o) =>
    ["delivered", "completed"].includes(o.status)
  );
  const cancelled = orders.filter((o) => o.status === "cancelled");

  return (
    <div className="mx-auto max-w-[1536px] px-6 py-10">
      {/* Header */}
      <div className="flex items-center justify-between gap-4 mb-8">
        <div className="flex items-center gap-3">
          <div className="h-12 w-12 rounded-2xl bg-navy text-navy-foreground flex items-center justify-center">
            <ShoppingBag className="h-6 w-6" />
          </div>
          <div>
            <p className="text-xs uppercase tracking-[0.2em] text-gold font-semibold">Admin</p>
            <h1 className="font-display text-3xl md:text-4xl font-bold">Orders</h1>
            <p className="text-sm text-muted-foreground mt-0.5">
              View and manage all platform orders
            </p>
          </div>
        </div>
        <Button
          variant="outline"
          size="sm"
          className="rounded-full"
          onClick={() => refetch()}
        >
          <RefreshCw className="h-4 w-4 mr-1" /> Refresh
        </Button>
      </div>

      {/* Stats */}
      <div className="grid grid-cols-2 md:grid-cols-5 gap-4 mb-8">
        {[
          { label: "Pending", value: pending.length, color: "text-amber-600" },
          { label: "Processing", value: processing.length, color: "text-blue-600" },
          { label: "In Transit", value: inTransit.length, color: "text-purple-600" },
          { label: "Completed", value: completed.length, color: "text-emerald-600" },
          { label: "Cancelled", value: cancelled.length, color: "text-destructive" },
        ].map((s) => (
          <div key={s.label} className="bg-card border border-border rounded-2xl p-4">
            <p className={`font-display text-2xl font-bold ${s.color}`}>{s.value}</p>
            <p className="text-xs text-muted-foreground mt-1">{s.label}</p>
          </div>
        ))}
      </div>

      <Tabs defaultValue="all" className="space-y-4">
        <TabsList className="h-auto flex-wrap justify-start">
          <TabsTrigger value="all">All Orders ({orders.length})</TabsTrigger>
          <TabsTrigger value="pending">
            Pending
            {pending.length > 0 && (
              <span className="ml-1.5 bg-amber-500 text-white text-xs rounded-full px-1.5 py-0.5">
                {pending.length}
              </span>
            )}
          </TabsTrigger>
          <TabsTrigger value="processing">Processing</TabsTrigger>
          <TabsTrigger value="transit">In Transit</TabsTrigger>
          <TabsTrigger value="completed">Completed</TabsTrigger>
        </TabsList>

        {["all", "pending", "processing", "transit", "completed"].map((tab) => {
          const filtered =
            tab === "all"
              ? orders
              : tab === "pending"
                ? pending
                : tab === "processing"
                  ? processing
                  : tab === "transit"
                    ? inTransit
                    : completed;

          return (
            <TabsContent key={tab} value={tab}>
              {isLoading ? (
                <div className="flex justify-center py-16">
                  <Loader2 className="h-6 w-6 animate-spin text-gold" />
                </div>
              ) : filtered.length === 0 ? (
                <div className="text-center py-16 border border-dashed border-border rounded-2xl">
                  <Package className="mx-auto h-8 w-8 text-muted-foreground mb-2" />
                  <p className="font-semibold">No orders</p>
                  <p className="text-sm text-muted-foreground mt-1">
                    {tab === "all" ? "No orders placed yet" : `No ${tab} orders`}
                  </p>
                </div>
              ) : (
                <div className="space-y-3">
                  {filtered.map((order) => (
                    <OrderCard key={order.id} order={order} />
                  ))}
                </div>
              )}
            </TabsContent>
          );
        })}
      </Tabs>
    </div>
  );
}

// ── Order card sub-component ───────────────────────────────────────────────

function OrderCard({ order }: { order: AdminOrderRow }) {
  return (
    <div className="bg-card border border-border rounded-2xl p-5">
      <div className="flex flex-col sm:flex-row sm:items-start gap-4">
        <div className="flex-1 min-w-0">
          {/* Order number and status badges */}
          <div className="flex flex-wrap items-center gap-2 mb-2">
            <Badge
              variant="outline"
              className={`text-xs ${ORDER_STATUS_COLORS[order.status] ?? ""}`}
            >
              {order.status.replace(/_/g, " ")}
            </Badge>
            <Badge
              variant="outline"
              className={`text-xs ${PAYMENT_STATUS_COLORS[order.payment_status] ?? ""}`}
            >
              {order.payment_status.replace(/_/g, " ")}
            </Badge>
            {order.delivery_status && (
              <Badge variant="outline" className="text-xs bg-muted/50">
                <Package className="h-3 w-3 mr-1" />
                {order.delivery_status.replace(/_/g, " ")}
              </Badge>
            )}
            <span className="text-xs font-mono text-muted-foreground">
              #{order.order_number}
            </span>
          </div>

          {/* Buyer info */}
          <div className="flex items-center gap-1 text-sm font-medium mb-1">
            <User className="h-3.5 w-3.5 text-gold shrink-0" />
            {order.buyer_name ?? "Buyer"}
            {order.buyer_phone && (
              <span className="text-muted-foreground font-normal ml-1">
                · {order.buyer_phone}
              </span>
            )}
          </div>

          {/* Seller info */}
          <div className="flex items-center gap-1 text-sm text-muted-foreground mb-1">
            <Store className="h-3.5 w-3.5 shrink-0" />
            {order.store_name}
            {order.seller_phone && (
              <span className="ml-1">· {order.seller_phone}</span>
            )}
          </div>

          {/* Shipping destination */}
          {order.shipping_city && (
            <div className="flex items-center gap-1 text-sm text-muted-foreground mb-1">
              <MapPin className="h-3.5 w-3.5 shrink-0" />
              {order.shipping_recipient_name ?? "Recipient"} · {order.shipping_city}
              {order.shipping_quarter && `, ${order.shipping_quarter}`}
            </div>
          )}

          {/* Order totals and date */}
          <div className="flex flex-wrap items-center gap-x-4 gap-y-1 text-xs text-muted-foreground mt-2">
            <span>
              <strong>Items:</strong> {order.items_count}
            </span>
            <span>
              <strong>Subtotal:</strong> {formatXAF(order.subtotal)}
            </span>
            <span>
              <strong>Total:</strong> {formatXAF(order.total)}
            </span>
            <span className="flex items-center gap-1">
              <Clock className="h-3 w-3" />
              {new Date(order.created_at).toLocaleDateString("en-GB", {
                day: "numeric",
                month: "short",
                year: "numeric",
              })}
            </span>
          </div>
        </div>

        {/* Actions */}
        <div className="flex flex-col gap-2 shrink-0 items-end">
          <Link
            to="/orders/track/$id"
            params={{ id: order.id }}
            className="flex items-center gap-1 text-xs text-gold font-semibold hover:underline"
          >
            View Details <ChevronRight className="h-3.5 w-3.5" />
          </Link>
        </div>
      </div>
    </div>
  );
}

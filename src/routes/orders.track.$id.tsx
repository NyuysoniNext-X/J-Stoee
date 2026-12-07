import { createFileRoute, Link, notFound, type ErrorComponentProps } from "@tanstack/react-router";
import { Package, Truck, MapPin, Check, ChevronLeft, X, Star } from "lucide-react";
import { formatXAF } from "@/lib/format";
import { useI18n } from "@/lib/i18n";
import { supabase } from "@/integrations/supabase/client";
import type { Tables } from "@/integrations/supabase/types";

type OrderData = {
  id: string;
  order_number: string;
  status: Tables<"orders">["status"];
  total: number;
  delivery_fee: number;
  created_at: string;
  order_groups: {
    group_number: string;
    shipping_recipient_name: string;
    shipping_phone: string;
    shipping_city: string | null;
    shipping_quarter: string | null;
    shipping_landmark: string | null;
    payment_status: string;
  };
  order_items: {
    product_title_snapshot: string;
    quantity: number;
    unit_price_snapshot: number;
    line_total: number;
  }[];
  deliveries: {
    status: string;
    delivery_personnel_id: string | null;
    estimated_delivery_time: string | null;
    actual_delivery_time: string | null;
    seller_ready_at: string | null;
    picked_up_at: string | null;
  }[];
};

export const Route = createFileRoute("/orders/track/$id")({
  component: TrackOrderPage,
  loader: async ({ params }) => {
    const { data: order, error } = await supabase
      .from("orders")
      .select(`
        id,
        order_number,
        status,
        total,
        delivery_fee,
        created_at,
        order_groups!inner(
          group_number,
          shipping_recipient_name,
          shipping_phone,
          shipping_city,
          shipping_quarter,
          shipping_landmark,
          payment_status
        ),
        order_items(
          product_title_snapshot,
          quantity,
          unit_price_snapshot,
          line_total
        ),
        deliveries(
          status,
          delivery_personnel_id,
          estimated_delivery_time,
          actual_delivery_time,
          seller_ready_at,
          picked_up_at
        )
      `)
      .eq("id", params.id)
      .single();

    if (error || !order) throw notFound();
    return { order: order as unknown as OrderData };
  },
  head: ({ params }) => ({ meta: [{ title: `Track order — J-STORE.cm` }] }),
  notFoundComponent: OrderNotFound,
  errorComponent: OrderError,
});

function OrderNotFound() {
  const { t } = useI18n();
  return (
    <div className="mx-auto max-w-md py-20 px-6 text-center">
      <h1 className="font-display text-2xl font-bold">{t("order.notFound")}</h1>
      <p className="text-sm text-muted-foreground mt-2">{t("order.referenceMissing")}</p>
      <Link to="/orders" className="inline-block mt-6 text-gold font-medium">
        {t("order.backToOrders")}
      </Link>
    </div>
  );
}

function OrderError({ error }: ErrorComponentProps) {
  const { t } = useI18n();
  return (
    <div className="mx-auto max-w-md py-20 px-6 text-center">
      <h1 className="font-display text-2xl font-bold">{t("common.somethingWrong")}</h1>
      <p className="text-sm text-muted-foreground mt-2">
        {error instanceof Error ? error.message : String(error)}
      </p>
    </div>
  );
}

// Map database order status to UI flow steps
type FlowStep = "confirmed" | "processing" | "shipped" | "delivered";

const FLOW: { status: FlowStep; icon: typeof Check; key: string }[] = [
  { status: "confirmed", icon: Check, key: "order.placedStatus" },
  { status: "processing", icon: Package, key: "order.packedBySeller" },
  { status: "shipped", icon: Truck, key: "order.outForDelivery" },
  { status: "delivered", icon: MapPin, key: "order.delivered" },
];

function mapStatusToFlow(status: Tables<"orders">["status"]): FlowStep {
  if (status === "pending" || status === "confirmed") return "confirmed";
  if (status === "processing") return "processing";
  if (status === "shipped" || status === "out_for_delivery") return "shipped";
  if (status === "delivered" || status === "completed") return "delivered";
  return "confirmed"; // fallback
}

function progressIndex(status: Tables<"orders">["status"]): number {
  if (status === "cancelled" || status === "disputed" || status === "refunded") return -1;
  const flowStatus = mapStatusToFlow(status);
  return FLOW.findIndex((s) => s.status === flowStatus);
}

const STATUS_TONE: Record<Tables<"orders">["status"], string> = {
  pending: "bg-secondary text-foreground",
  confirmed: "bg-secondary text-foreground",
  processing: "bg-secondary text-foreground",
  shipped: "bg-gold/15 text-gold border border-gold/30",
  out_for_delivery: "bg-gold/15 text-gold border border-gold/30",
  delivered: "bg-gold-500/15 text-gold-700 border border-gold-500/30",
  completed: "bg-gold-500/15 text-gold-700 border border-gold-500/30",
  cancelled: "bg-destructive/10 text-destructive border border-destructive/30",
  disputed: "bg-destructive/10 text-destructive border border-destructive/30",
  refunded: "bg-secondary text-foreground",
};

function TrackOrderPage() {
  const { t } = useI18n();
  const { order } = Route.useLoaderData();
  const current = progressIndex(order.status);
  const statusTone = STATUS_TONE[order.status as keyof typeof STATUS_TONE];
  
  const delivery = order.deliveries?.[0];
  const itemsCount = order.order_items.reduce((sum: number, item: { quantity: number }) => sum + item.quantity, 0);
  const address = [
    order.order_groups.shipping_landmark,
    order.order_groups.shipping_quarter,
    order.order_groups.shipping_city,
  ]
    .filter((p): p is string => !!p && p.trim().length > 0)
    .join(", ");
  
  const orderDate = new Date(order.created_at).toLocaleDateString();
  const isCancelled = order.status === "cancelled" || order.status === "disputed";
  
  // Status display logic
  let statusText = order.status.replaceAll("_", " ");
  if (order.status === "pending" && order.order_groups.payment_status === "pending") {
    statusText = "Awaiting payment";
  }

  return (
    <div className="mx-auto max-w-3xl px-6 py-10">
      <Link
        to="/orders"
        className="inline-flex items-center gap-1 text-sm text-muted-foreground hover:text-foreground mb-4"
      >
        <ChevronLeft className="h-4 w-4" /> {t("order.allOrders")}
      </Link>

      <div className="flex items-start justify-between flex-wrap gap-3">
        <div>
          <h1 className="font-display text-3xl md:text-4xl font-bold">Order #{order.order_groups.group_number}</h1>
          <p className="text-muted-foreground mt-1">
            {orderDate} · {address || "Address unavailable"}
          </p>
        </div>
        <span
          className={`text-xs uppercase tracking-wider font-semibold px-3 py-1.5 rounded-full ${statusTone}`}
        >
          {statusText}
        </span>
      </div>

      {isCancelled ? (
        <div className="mt-10 bg-card border border-destructive/30 rounded-3xl p-8 flex items-center gap-4">
          <div className="h-12 w-12 rounded-full bg-destructive/10 text-destructive flex items-center justify-center">
            <X className="h-6 w-6" />
          </div>
          <div>
            <p className="font-semibold">{t("order.cancelled")}</p>
            <p className="text-sm text-muted-foreground">{t("order.refundToWallet")}</p>
          </div>
        </div>
      ) : (
        <div className="mt-10 bg-card border border-border rounded-3xl p-8">
          <div className="space-y-8">
            {FLOW.map((s, i) => {
              const done = i <= current;
              const active = i === current;
              const Icon = s.icon;
              return (
                <div key={s.status} className="flex gap-4">
                  <div className="flex flex-col items-center">
                    <div
                      className={`h-11 w-11 rounded-full flex items-center justify-center ${done ? "bg-gold text-gold-foreground" : "bg-muted text-muted-foreground"} ${active ? "ring-4 ring-gold/30" : ""}`}
                    >
                      <Icon className="h-5 w-5" />
                    </div>
                    {i < FLOW.length - 1 && (
                      <div
                        className={`w-px flex-1 ${i < current ? "bg-gold" : "bg-border"} my-2`}
                      />
                    )}
                  </div>
                  <div className="pb-8">
                    <p className={`font-medium ${done ? "" : "text-muted-foreground"}`}>
                      {t(s.key)}
                    </p>
                    {active && delivery?.estimated_delivery_time && (
                      <p className="text-xs text-gold mt-1 font-medium">
                        {t("order.expected", { eta: new Date(delivery.estimated_delivery_time).toLocaleString() })}
                      </p>
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      )}

      {delivery?.delivery_personnel_id && (order.status === "shipped" || order.status === "out_for_delivery") && (
        <div className="mt-6 p-6 bg-gradient-navy text-navy-foreground rounded-3xl flex items-center gap-4">
          <div className="h-12 w-12 rounded-full bg-gold flex items-center justify-center text-gold-foreground font-bold">
            D
          </div>
          <div className="flex-1">
            <p className="font-semibold">Delivery courier assigned</p>
            <p className="text-xs text-navy-foreground/70">
              Tracking your order
            </p>
          </div>
        </div>
      )}
      
      {!delivery && order.status !== "cancelled" && order.status !== "disputed" && (
        <div className="mt-6 p-4 rounded-xl bg-amber-500/10 border border-amber-500/30 text-sm text-amber-700 dark:text-amber-400">
          <p className="font-semibold">
            {order.order_groups.payment_status === "pending" ? "Awaiting payment confirmation" : "Looking for a courier"}
          </p>
          <p className="mt-1 text-xs">
            {order.order_groups.payment_status === "pending" 
              ? "Your order will be processed once payment is confirmed." 
              : "We're assigning a delivery courier to your order."}
          </p>
        </div>
      )}

      {/* Items */}
      <div className="mt-8 bg-card border border-border rounded-3xl p-6">
        <h2 className="font-display font-semibold mb-4">
          {t("order.items", { count: itemsCount })}
        </h2>
        <ul className="divide-y divide-border">
          {order.order_items.map((item: { product_title_snapshot: string; quantity: number; line_total: number }, idx: number) => (
            <li key={idx} className="py-3 flex items-center justify-between gap-4 text-sm">
              <div className="min-w-0">
                <p className="font-medium truncate">{item.product_title_snapshot}</p>
                <p className="text-xs text-muted-foreground">
                  {t("checkout.quantity", { qty: item.quantity })}
                </p>
              </div>
              <p className="font-semibold shrink-0">{formatXAF(item.line_total)}</p>
            </li>
          ))}
        </ul>
        <div className="mt-4 pt-4 border-t border-border flex items-center justify-between">
          <span className="text-sm text-muted-foreground">{t("cart.total")}</span>
          <span className="font-display text-lg font-bold">{formatXAF(order.total)}</span>
        </div>
      </div>
    </div>
  );
}

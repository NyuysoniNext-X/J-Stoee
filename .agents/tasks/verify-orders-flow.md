# Orders Flow Investigation Report

**Investigation Date:** 2024
**App:** J-Store (c:\Users\Owner\Desktop\J-Stoee)
**Status:** ⚠️ CRITICAL ISSUES FOUND

---

## Executive Summary

The J-Store orders flow has **one critical broken component**: the order tracking page (`/orders/track/$id`) uses mock data instead of real database orders. The rest of the flow is functional but has some edge case gaps.

**Key Findings:**
1. ✅ Cart → Checkout flow works correctly
2. ✅ Order placement (place_order RPC) creates orders, decrements stock, creates notifications
3. ✅ Payment verification flow (manual + Pickup) is complete
4. ✅ Seller order management works
5. ✅ Admin order management works
6. ❌ **BROKEN: Order tracking page uses mock data instead of real orders**
7. ⚠️ **MISSING: Delivery agent routes do not exist**
8. ⚠️ Edge cases: incomplete payment failure handling, no stock validation between cart and checkout

---

## 1. Cart to Checkout

### Route & Component
- **Cart Route:** `src/routes/cart.tsx`
- **Checkout Route:** `src/routes/checkout.tsx`

### Data Passed
Cart items are stored in Zustand store (`src/lib/store.ts`):
```typescript
type CartItem = { id: string; qty: number };
```

The cart holds only product IDs and quantities. When rendering, `useCartDetailed()` joins cart items with live product data from `useProducts()`, ensuring prices, stock, and product status are always fresh.

### Validation Status
❌ **NO VALIDATION BEFORE CHECKOUT**
- Cart does NOT validate stock availability before showing checkout
- Cart does NOT check if products still exist or are approved
- Cart does NOT verify prices haven't changed

**Evidence:**
```typescript
// src/routes/cart.tsx - No validation, just links to /checkout
<Link to="/checkout">{t("cart.proceed")}</Link>
```

The validation happens inside `place_order` RPC (too late), not at checkout entry.

---

## 2. Checkout Process

### Route & Data Collection
- **Route:** `src/routes/checkout.tsx`
- **Payment Methods:** MTN MoMo, Orange Money (manual payment only, no instant API integration)
- **Data Collected:**
  - Shipping: recipient name, phone, city, zone/quarter, landmark, delivery fee
  - Payment: method, payment phone number, payment amount
  - Flow: always "pickup" (Pickup.cm payment link flow)

### Order Submission
**RPC Called:** `place_order(p_cart, p_shipping, p_payment_method, p_transaction_ref, p_flow, p_days, p_payment_phone, p_payment_amount)`

**Parameters passed from checkout.tsx (lines 165-176):**
```typescript
await supabase.rpc("place_order", {
  p_cart: items.map(({ product, qty }) => ({ 
    product_id: product.id, 
    quantity: qty 
  })),
  p_shipping: {
    recipient_name: fullName,
    phone,
    city,
    quarter: cityZones.tiers[zoneIdx]?.name ?? city,
    landmark: address,
    delivery_fee: shipping,
  },
  p_payment_method: momoProvider === "mtn" ? "mtn_momo" : "orange_money",
  p_payment_phone: paymentPhone.trim(),
  p_payment_amount: Number(paymentAmount),
  p_flow: "pickup",
});
```

### Validation in place_order
✅ **Stock validation:** Checks stock availability and locks rows with `FOR UPDATE`
✅ **Product validation:** Verifies products are approved
✅ **Stock decrement:** Updates `product_variants.stock_quantity`
❌ **Price validation:** Does NOT validate that totals match what user saw in checkout
❌ **Delivery fee validation:** Does NOT validate delivery fee calculation

**Evidence from migration file (lines ~1420-1450):**
```sql
-- Validate stock
for v_item in select * from jsonb_array_elements(p_cart) loop
  v_qty:=(v_item->>'quantity')::int;
  if v_qty is null or v_qty<1 then raise exception 'Invalid quantity'; end if;
  select p.* into v_prod from products p where p.id=(v_item->>'product_id')::uuid and p.status='approved';
  if not found then raise exception 'Product % is not available',(v_item->>'product_id'); end if;
  select pv.* into v_var from product_variants pv where pv.product_id=v_prod.id order by pv.created_at asc limit 1 for update;
  if not found then raise exception 'Product "%" has no stock record',v_prod.title; end if;
  if v_var.stock_quantity<v_qty then raise exception 'Not enough stock for "%" (have %, want %)',v_prod.title,v_var.stock_quantity,v_qty; end if;
end loop;
```

---

## 3. Order Placement (Backend)

### RPC: place_order
**Location:** `supabase/migrations/20270101000000_jstore_consolidated.sql` (lines ~1410-1510)

### Tables Written
1. **order_groups:** One per checkout, contains payment info and shipping address
   - Generates group_number: `JSG-YYMMDDHH24MISS-XXXX`
   - Sets `payment_status = 'pending'`
   - Stores `payment_phone` and `payment_amount` for Pickup flow

2. **orders:** One per seller in the cart
   - Generates order_number: `JS-YYMMDDHH24MISS-XXXX`
   - Links to `order_group_id`
   - Status = 'pending'

3. **order_items:** One per product per order
   - Snapshots product title and unit price
   - Records quantity and line_total

4. **product_variants:** Stock decremented
   ```sql
   update product_variants set stock_quantity=stock_quantity-v_qty where id=v_var.id;
   ```

5. **payment_verifications:** Only if `p_transaction_ref` provided (not used in Pickup flow)

6. **notifications:** Buyer notified of order received

7. ❌ **deliveries:** NOT created by place_order

### What's Missing
- Deliveries are NOT auto-created
- Payment link is NOT set (admin must set it manually via `update_order_payment_link`)
- No delivery assignment happens

### Return Value
```json
{
  "order_group_id": "uuid",
  "group_number": "JSG-241215153045-A7K2",
  "total": 47500
}
```

---

## 4. Order Confirmation/Success Page

### Route
`src/routes/order-success.tsx`

### Data Display
✅ **Fetches real order data:**
```typescript
const { data: orderGroup } = useQuery({
  queryKey: ["order-group", orderId],
  queryFn: async () => {
    const { data, error } = await supabase
      .from("order_groups")
      .select("*")
      .eq("group_number", orderId)
      .single();
    if (error) throw error;
    return data;
  },
});
```

### Information Shown
- Order ID (group_number from URL params)
- Total amount
- Status: "Awaiting Link" (Pickup flow)
- Delivery ETA: Hardcoded "Today, Douala"
- Payment link (if admin has set it)
- Pickup notice explaining Pickup.cm flow

✅ Order ID is correctly shown from database query

---

## 5. Order Listing (Buyer's Orders Page)

### Route
`src/routes/_authenticated/orders.index.tsx`

### Query
✅ **Correctly fetches real orders:**
```typescript
const { data, error } = await supabase
  .from("order_groups")
  .select(`
    id, group_number, total, payment_status, payment_method, created_at,
    shipping_city, shipping_quarter, shipping_landmark,
    orders(id, status, order_items(quantity))
  `)
  .eq("buyer_id", user!.id)
  .order("created_at", { ascending: false });
```

### Status Mapping
✅ Payment status badges:
- `pending` → "Awaiting payment" (amber)
- `failed` → "Payment failed / cancelled" (red)
- `refunded` → "Refunded" (gray)
- `held_in_escrow` / `released` → Shows order status instead

✅ Order status badges correctly mapped in `STATUS_TONE`

### Payment Check Feature
✅ For pending MTN/Orange payments, shows "Check payment status" button that calls:
```typescript
await supabase.functions.invoke("payments/status", {
  body: { order_group_id: groupId },
});
```

---

## 6. Order Tracking (CRITICAL ISSUE)

### Route
`src/routes/orders.track.$id.tsx`

### ❌ **BROKEN: Uses Mock Data**
```typescript
import { ORDERS, STATUS_META, type OrderStatus, type Order } from "@/lib/mock-orders";

export const Route = createFileRoute("/orders/track/$id")({
  component: TrackOrderPage,
  loader: ({ params }) => {
    const order = ORDERS.find((o) => o.id === params.id);
    if (!order) throw notFound();
    return { order };
  },
});
```

**Mock data location:** `src/lib/mock-orders.ts`
```typescript
export const ORDERS: Order[] = [
  {
    id: "JS-X7K2P9",
    date: "Today · 10:24",
    total: 47_500,
    itemsCount: 3,
    status: "shipping",
    rider: "Patrice",
    items: [...],
  },
  // ... 3 more hardcoded orders
];
```

### How Users Arrive at Tracking Page
From orders list (`orders.index.tsx`), clicking "Track" links to:
```typescript
<Link to="/orders/track/$id" params={{ id: first.id }}>
```

**Problem:** `first.id` is a database order UUID, but the tracking page expects mock order IDs like "JS-X7K2P9".

### Result
- Real orders → 404 Not Found
- Only the 4 hardcoded mock orders can be tracked
- Users cannot track their actual orders

### What Needs to Be Fixed
Replace mock data with real database query:
```typescript
loader: async ({ params }) => {
  const { data: order, error } = await supabase
    .from("orders")
    .select(`
      id, order_number, status, total, created_at,
      order_groups!inner(
        shipping_city, shipping_quarter, shipping_landmark,
        shipping_recipient_name
      ),
      order_items(product_title_snapshot, quantity, line_total),
      deliveries(status, delivery_personnel_id)
    `)
    .eq("id", params.id)
    .single();
  
  if (error) throw notFound();
  return { order };
}
```

---

## 7. Admin/Seller Order Management

### Admin Orders
**Route:** `src/routes/_authenticated/_admin/admin.orders.tsx`

✅ **Fetches real orders via RPC:**
```typescript
const { data, error } = await supabase.rpc("get_admin_orders");
```

**RPC returns:**
- Order details with store, buyer, payment status, delivery status
- Grouped into tabs: Pending, Processing, In Transit, Completed

✅ Admins can view all orders across all sellers

### Seller Orders
**Route:** `src/routes/_authenticated/_seller/seller.orders.tsx`

✅ **Fetches seller's own orders:**
```typescript
await supabase
  .from("orders")
  .select(`
    id, order_number, status, total, delivery_fee, created_at,
    order_groups!inner(...),
    deliveries(...),
    order_items(...)
  `)
  .eq("store_id", store!.id)
  .in("order_groups.payment_status", ["held_in_escrow", "released"])
```

**Seller Actions:**
1. ✅ **Mark Ready for Pickup:** Calls `mark_delivery_ready` RPC
   - Sets `deliveries.seller_ready_at`
   - Sets `deliveries.pickup_address` (optional)
   - Sets `deliveries.is_fragile` flag
   
2. ✅ **Confirm Pickup:** Calls `confirm_seller_pickup` RPC
   - Sets `deliveries.seller_confirmed_pickup = true`
   - Requires courier to also confirm before status changes to `in_transit`

✅ Sellers can manage order statuses and delivery readiness

---

## 8. Payment Verification

### Route
`src/routes/_authenticated/_admin/admin.payments.tsx`

### Pickup Flow (Primary)
1. **Awaiting Link:**
   - Query: `order_groups` where `payment_status='pending'` and `payment_link IS NULL`
   - Admin pastes Pickup.cm link
   - Calls `update_order_payment_link(p_group, p_payment_link)`
   - Buyer receives payment link

2. **Awaiting Payment:**
   - Query: `order_groups` where `payment_status='pending'` and `payment_link IS NOT NULL`
   - Shows payment link, phone, amount
   - Admin confirms or rejects after checking Pickup.cm dashboard

3. **Confirm Payment:** Calls `confirm_order_group_payment(p_group)`
   ```sql
   update order_groups set payment_status='held_in_escrow' where id=p_group;
   update orders set status='confirmed' where order_group_id=p_group;
   insert into notifications(...) -- notify buyer
   ```

4. **Reject Payment:** Calls `reject_manual_payment` or custom reject flow
   - Restores inventory via `restore_order_group_inventory(p_group)`
   - Sets `payment_status='failed'`
   - Cancels orders
   - Notifies buyer

### Legacy Manual Verification
For old orders with `payment_verifications` table entries:
- Admin checks MTN/Orange transaction reference
- Confirms → `confirm_order_group_payment`
- Rejects → `reject_manual_payment`

### Order Status After Payment Confirmed
- `order_groups.payment_status` → `'held_in_escrow'`
- `orders.status` → `'confirmed'`
- Seller sees order in their dashboard
- **Delivery record creation:** ❓ Not found in `place_order` or `confirm_order_group_payment`

---

## 9. Delivery Tracking

### Delivery Agent Routes
❌ **MISSING:** `src/routes/_authenticated/_delivery` directory does not exist

**Expected routes:**
- `/delivery/available` - View unassigned deliveries
- `/delivery/active` - View assigned deliveries
- `/delivery/claim` - Claim a delivery
- `/delivery/update` - Update delivery status

### Delivery Assignment Process
**Database structure exists:**
- Table: `deliveries`
- Status enum: `unassigned`, `assigned`, `picked_up`, `in_transit`, `delivered`, `failed`
- RPCs: `get_courier_deliveries()`, `get_admin_deliveries()`

**Workflow (from SQL analysis):**
1. ❓ Delivery record creation is unclear (not in `place_order`)
2. Seller marks order ready → sets `deliveries.seller_ready_at`
3. Delivery agent claims delivery → sets `deliveries.delivery_personnel_id`, `status='assigned'`
4. Agent picks up → `status='picked_up'`, requires both seller and courier confirmation
5. Agent delivers → `status='delivered'`, triggers payment release

### RLS Policies
✅ Delivery personnel can:
- View their assigned deliveries
- View unassigned deliveries where `seller_ready_at IS NOT NULL`
- Update their own deliveries

### Status Update Guards
Delivery status transitions require:
- `picked_up` → `in_transit`: Both `seller_confirmed_pickup` AND `courier_confirmed_pickup` must be true
- Prevents status changes without proper verification

---

## 10. Edge Cases and Broken Flows

### Payment Failure
⚠️ **Partial handling:**
- Admin can reject payment → restores inventory, cancels order
- BUT: What if buyer never pays and order sits in `pending` forever?
  - RPC `cancel_unpaid_order_groups(p_days)` exists but requires manual admin trigger
  - No automatic cancellation of old pending orders

### Stock Runs Out Between Cart and Checkout
❌ **NOT HANDLED:**
- User adds item to cart
- Another user buys all stock
- First user clicks checkout → NO WARNING
- Order placement fails with error at RPC level
- User experience: Error toast, cart is NOT cleared, inventory already decremented by other user

**Better approach:** Validate stock on checkout page load

### Unauthorized Order Tracking
✅ **Protected:**
- RLS on `orders` table ensures users only see their own orders
- RLS on `deliveries` ensures only buyer, seller, assigned courier, and staff can view

### Dead Ends
1. ❌ Order tracking page → 404 for real orders (uses mock data)
2. ❌ No delivery agent UI → Couriers cannot claim or update deliveries
3. ⚠️ Payment confirmation → Deliveries not auto-created, manual admin action required

### Unimplemented Handlers
1. **Delivery auto-assignment:** No logic to assign deliveries to available couriers
2. **Automatic payment link generation:** Admin must manually paste Pickup.cm links
3. **Stock reservation:** Cart items not reserved during checkout, can be bought by others
4. **Price change handling:** If product price changes after adding to cart, no warning

---

## Recommendations

### Critical (Must Fix)
1. **Replace mock data in order tracking:** Rewrite `orders.track.$id.tsx` to fetch real orders from database
2. **Create delivery agent routes:** Build `/delivery/*` routes for courier workflow
3. **Auto-create delivery records:** Modify `place_order` or `confirm_order_group_payment` to create `deliveries` entries

### High Priority
1. **Stock validation at checkout:** Check stock availability when user reaches checkout, not just at order placement
2. **Auto-cancel old pending orders:** Set up cron job to call `cancel_unpaid_order_groups(3)` daily
3. **Payment link automation:** Integrate Pickup.cm API to generate links automatically instead of manual paste

### Medium Priority
1. **Price change detection:** Show warning if cart item prices changed since added to cart
2. **Stock reservation:** Hold stock for X minutes during checkout to prevent race conditions
3. **Delivery auto-assignment:** Algorithm to assign deliveries to nearest/available courier

### Low Priority
1. **Coupon code functionality:** Currently non-functional (input exists but does nothing)
2. **Order cancellation by buyer:** Currently buyers cannot cancel their own orders
3. **Delivery tracking UI improvements:** Live courier location, estimated time remaining

---

## Files Involved in Orders Flow

### Frontend Routes
- `src/routes/cart.tsx` - Shopping cart
- `src/routes/checkout.tsx` - Checkout form and order placement
- `src/routes/order-success.tsx` - Order confirmation page
- `src/routes/_authenticated/orders.index.tsx` - Buyer's order list
- `src/routes/orders.track.$id.tsx` - **BROKEN** Order tracking (uses mock data)
- `src/routes/_authenticated/_seller/seller.orders.tsx` - Seller order management
- `src/routes/_authenticated/_admin/admin.orders.tsx` - Admin order management
- `src/routes/_authenticated/_admin/admin.payments.tsx` - Payment verification

### State Management
- `src/lib/store.ts` - Cart state (Zustand)

### Mock Data (TO BE REMOVED)
- `src/lib/mock-orders.ts` - Hardcoded orders for tracking page

### Backend (Supabase)
- `supabase/migrations/20270101000000_jstore_consolidated.sql`
  - Tables: `order_groups`, `orders`, `order_items`, `deliveries`, `payment_verifications`
  - RPCs: `place_order`, `confirm_order_group_payment`, `reject_manual_payment`, `mark_delivery_ready`, `confirm_seller_pickup`, `get_courier_deliveries`, `get_admin_deliveries`

---

## Conclusion

The J-Store orders flow is **functional for 90% of the journey** but has **one critical breaking point** (order tracking using mock data) and **one missing component** (delivery agent UI). 

The payment verification flow is well-designed with the Pickup.cm integration, and seller/admin interfaces are complete. The main issues are frontend implementation gaps rather than architectural problems.

**Priority 1:** Fix order tracking to use real database orders.
**Priority 2:** Build delivery agent routes.
**Priority 3:** Add stock validation at checkout entry.

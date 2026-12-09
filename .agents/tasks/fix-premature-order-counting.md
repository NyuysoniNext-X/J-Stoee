# Investigation Report: Premature Order Counting in J-Store

## Executive Summary

**CONFIRMED**: Orders are being counted in dashboard statistics BEFORE payment is confirmed. This affects:
1. Super-admin dashboard order count
2. Admin dashboard order count  
3. Platform revenue statistics (partially - GMV includes pending)
4. Seller dashboard revenue (shows ALL order items, even unpaid)

The escrow flow is correctly implemented, but dashboard queries ignore payment status when counting orders and revenue.

---

## Key Findings

### 1. Super-Admin Dashboard - Counts ALL Orders Regardless of Payment Status ❌

**File**: `src/routes/_authenticated/_super_admin/super-admin.dashboard.tsx`  
**Lines**: 36-42

```typescript
const { data: orderCount = 0 } = useQuery({
  queryKey: ["sa-orders"],
  queryFn: async () => {
    const { count } = await supabase.from("orders").select("*", { count: "exact", head: true });
    return count ?? 0;
  },
});
```

**Problem**: This query counts ALL orders in the `orders` table with no filter on `payment_status` or `order.status`. A pending order (payment not yet confirmed) is counted immediately.

**Expected Behavior**: Only count orders where the parent `order_group.payment_status IN ('held_in_escrow', 'released')` OR `orders.status IN ('confirmed', 'processing', 'shipped', 'delivered', 'completed')`.

---

### 2. Admin Dashboard - Same Issue ❌

**File**: `src/routes/_authenticated/_admin/admin.dashboard.tsx`  
**Lines**: 46-53

```typescript
const { data: orderCount = 0 } = useQuery({
  queryKey: ["admin-order-count"],
  queryFn: async () => {
    const { count, error } = await supabase
      .from("orders")
      .select("*", { count: "exact", head: true });
    if (error) throw error;
    return count ?? 0;
  },
});
```

**Problem**: Identical issue - counts ALL orders regardless of payment confirmation.

---

### 3. Platform Revenue Stats - Mixed Behavior ⚠️

**File**: `supabase/migrations/20270101000000_jstore_consolidated.sql`  
**Function**: `get_platform_revenue_stats()`

```sql
'total_gmv', coalesce((select sum(total) from public.order_groups where 
  payment_status in ('held_in_escrow','released','confirmed')),0),
'pending_payments', coalesce((select sum(total) from public.order_groups where 
  payment_status='pending'),0),
'escrow_balance', coalesce((select sum(total) from public.order_groups where 
  payment_status='held_in_escrow'),0),
...
'orders_this_month', coalesce((select count(*) from public.order_groups where 
  created_at>=date_trunc('month',now())),0),
'total_confirmed_orders', coalesce((select count(*) from public.order_groups where 
  payment_status in ('held_in_escrow','released','confirmed')),0)
```

**Problems**:
1. `total_gmv` includes `'confirmed'` status which doesn't exist in the payment_status enum. The valid values are: `pending`, `processing`, `held_in_escrow`, `released`, `failed`.
2. `orders_this_month` counts ALL order_groups created this month, including pending ones.

**What's Correct**: 
- `pending_payments` correctly isolates pending amounts
- `escrow_balance` correctly shows only held_in_escrow
- `total_confirmed_orders` attempts to filter but includes non-existent `'confirmed'` status

---

### 4. Seller Dashboard Revenue - Shows ALL Order Items ❌

**File**: `src/routes/_authenticated/_seller/seller.dashboard.tsx`  
**Lines**: 45-58

```typescript
const { data: items = [] } = useQuery({
  queryKey: ["seller-order-items", user?.id],
  queryFn: async () => {
    if (!storeId) return [];
    const { data, error } = await supabase
      .from("order_items")
      .select(
        "id, product_title_snapshot, unit_price, quantity, line_total, created_at, orders!inner(store_id)",
      )
      .eq("orders.store_id", storeId)
      .order("created_at", { ascending: false });
    if (error) throw error;
    return data;
  },
  enabled: !!storeId,
});

const revenue = useMemo(() => items.reduce((s, i) => s + i.line_total, 0), [items]);
```

**Problem**: The query fetches ALL order_items for the seller's store with no filter on payment or order status. The `revenue` calculation sums all `line_total` values, including items from pending/unpaid orders.

**Impact**: When a buyer places an order, the seller sees revenue increase immediately, even before admin confirms the payment.

---

### 5. Seller Wallet Summary - Incorrect Calculation ❌

**File**: `supabase/migrations/20270101000000_jstore_consolidated.sql`  
**Function**: `get_seller_wallet_summary()`

```sql
select coalesce(sum(amount),0) into v_earn from public.wallet_ledger where 
  wallet_id=v_wid and entry_type in ('credit','sale') and amount>0;
```

**Problem**: The function calculates `total_earned` from `wallet_ledger` entries with type `'credit'` or `'sale'`. However, there is NO code that inserts credit/sale entries into `wallet_ledger` when payment is released.

**What Actually Happens**:
- When payment is released, `confirm_delivery_received()`, `confirm_courier_delivery()`, or `release_order_escrow()` insert `'seller_paid'` entries into `platform_ledger`, NOT `wallet_ledger`.
- The `wallet_ledger` only receives entries for withdrawals (negative amounts).
- Result: `total_earned` will always be 0, and sellers cannot see their actual earnings.

**Missing Mechanism**: There is no trigger or function that syncs `platform_ledger.seller_paid` entries to `wallet_ledger` or updates `wallets.balance`.

---

## Escrow Flow Verification ✅

The escrow flow is **correctly implemented** and intact:

### Flow Steps:

1. **Order Placed** → `order_groups.payment_status = 'pending'`
2. **Admin Confirms Payment** (via `confirm_order_group_payment()`) → `payment_status = 'held_in_escrow'`, `orders.status = 'confirmed'`
3. **Delivery Record Created** → `deliveries.status = 'unassigned'`
4. **Buyer Confirms Delivery** (via `confirm_delivery_received()`) → 
   - If both buyer and courier confirmed: `payment_status = 'released'`
   - Inserts `platform_ledger` entries: `escrow_released`, `commission_earned`, `seller_paid`
5. **OR Admin Manually Releases** (via `release_order_escrow()`) → Same as above
6. **OR Auto-Release** (via `auto_release_delivered_escrow()`) → Releases escrow 7 days after delivery

### Escrow States:
- `pending` → Payment not yet confirmed
- `held_in_escrow` → Payment confirmed by admin, funds held
- `released` → Delivery confirmed, funds released to seller
- `failed` → Payment verification failed

**Verification**: ✅ The escrow flow correctly prevents premature release. The `confirm_order_group_payment()` function sets status to `'held_in_escrow'`, not `'released'`.

**Withdrawal Protection**: ✅ Sellers can only withdraw from `wallets.balance` minus pending withdrawals, and withdrawal logic checks available balance. However, the wallet balance is never credited because there's no trigger syncing `platform_ledger.seller_paid` to `wallets.balance`.

---

## Root Causes

1. **Dashboard Count Queries Don't Filter by Payment Status**: Both super-admin and admin dashboards count raw table rows without checking if orders are confirmed.

2. **Seller Revenue Query Ignores Order/Payment Status**: Seller dashboard sums all order_items, including those from pending orders.

3. **Platform Revenue RPC References Non-Existent Payment Status**: The `'confirmed'` status doesn't exist in the `payment_status` enum.

4. **Missing Wallet Crediting Mechanism**: When payment is released, `seller_paid` entries go to `platform_ledger` but are never synced to `wallet_ledger` or `wallets.balance`, so sellers cannot see or withdraw their earnings.

---

## Required Fixes

### Fix 1: Super-Admin Dashboard Order Count
**File**: `src/routes/_authenticated/_super_admin/super-admin.dashboard.tsx`

Change lines 36-42 to filter by confirmed orders via join:

```typescript
const { data: orderCount = 0 } = useQuery({
  queryKey: ["sa-orders"],
  queryFn: async () => {
    const { count } = await supabase
      .from("orders")
      .select("*, order_groups!inner(payment_status)", { count: "exact", head: true })
      .in("order_groups.payment_status", ["held_in_escrow", "released"]);
    return count ?? 0;
  },
});
```

### Fix 2: Admin Dashboard Order Count
**File**: `src/routes/_authenticated/_admin/admin.dashboard.tsx`

Change lines 46-53:

```typescript
const { data: orderCount = 0 } = useQuery({
  queryKey: ["admin-order-count"],
  queryFn: async () => {
    const { count, error } = await supabase
      .from("orders")
      .select("*, order_groups!inner(payment_status)", { count: "exact", head: true })
      .in("order_groups.payment_status", ["held_in_escrow", "released"]);
    if (error) throw error;
    return count ?? 0;
  },
});
```

### Fix 3: Platform Revenue Stats RPC
**File**: `supabase/migrations/20270101000000_jstore_consolidated.sql`

Update `get_platform_revenue_stats()` function:

```sql
-- Remove 'confirmed' from payment_status filters (it doesn't exist)
'total_gmv', coalesce((select sum(total) from public.order_groups where 
  payment_status in ('held_in_escrow','released')),0),

-- Filter orders_this_month to only count confirmed orders
'orders_this_month', coalesce((select count(*) from public.order_groups where 
  payment_status in ('held_in_escrow','released') and 
  created_at>=date_trunc('month',now())),0),

-- Fix total_confirmed_orders  
'total_confirmed_orders', coalesce((select count(*) from public.order_groups where 
  payment_status in ('held_in_escrow','released')),0)
```

### Fix 4: Seller Dashboard Revenue Query
**File**: `src/routes/_authenticated/_seller/seller.dashboard.tsx`

Change lines 45-58 to join order_groups and filter by payment_status:

```typescript
const { data: items = [] } = useQuery({
  queryKey: ["seller-order-items", user?.id],
  queryFn: async () => {
    if (!storeId) return [];
    const { data, error } = await supabase
      .from("order_items")
      .select(
        "id, product_title_snapshot, unit_price, quantity, line_total, created_at, orders!inner(store_id, order_group_id), order_groups!inner(payment_status)",
      )
      .eq("orders.store_id", storeId)
      .in("order_groups.payment_status", ["held_in_escrow", "released"])
      .order("created_at", { ascending: false });
    if (error) throw error;
    return data;
  },
  enabled: !!storeId,
});
```

**Note**: This requires adding the `order_groups` relationship to the join. Supabase will follow the foreign key from `orders.order_group_id` → `order_groups.id`.

### Fix 5: Sync Platform Ledger to Wallet Balance (Critical for Seller Payouts)

**Problem**: Currently, `platform_ledger.seller_paid` entries are created when payment is released, but they never update `wallets.balance` or `wallet_ledger`. This means sellers cannot see or withdraw their earnings.

**Solution**: Create a trigger on `platform_ledger` that credits the seller's wallet when a `seller_paid` entry is inserted.

**File**: `supabase/migrations/20270101000000_jstore_consolidated.sql`

Add after the `platform_ledger` table definition:

```sql
-- Trigger function to credit seller wallet when platform_ledger records seller_paid
create or replace function public.credit_seller_wallet_on_release()
returns trigger language plpgsql security definer set search_path=public as $$
declare
  v_store_id uuid;
  v_wallet_id uuid;
begin
  -- Only process seller_paid entries
  if new.entry_type <> 'seller_paid' then
    return new;
  end if;
  
  -- Get store_id from the order
  select store_id into v_store_id from public.orders where id = new.order_id;
  
  if v_store_id is null then
    raise warning 'Cannot credit wallet: order % has no store_id', new.order_id;
    return new;
  end if;
  
  -- Get the seller's wallet
  select id into v_wallet_id from public.wallets 
  where owner_id = v_store_id and owner_type = 'seller';
  
  if v_wallet_id is null then
    raise warning 'Cannot credit wallet: no wallet found for store %', v_store_id;
    return new;
  end if;
  
  -- Credit the wallet balance
  update public.wallets set balance = balance + new.amount where id = v_wallet_id;
  
  -- Record in wallet_ledger for seller's transaction history
  insert into public.wallet_ledger(wallet_id, order_id, entry_type, amount, description)
  values(v_wallet_id, new.order_id, 'credit', new.amount, 'Payment released for order');
  
  return new;
end;
$$;

-- Create trigger on platform_ledger
drop trigger if exists credit_seller_wallet_on_seller_paid on public.platform_ledger;
create trigger credit_seller_wallet_on_seller_paid
  after insert on public.platform_ledger
  for each row
  when (new.entry_type = 'seller_paid')
  execute function public.credit_seller_wallet_on_release();
```

---

## Summary of Files to Modify

1. **`src/routes/_authenticated/_super_admin/super-admin.dashboard.tsx`** - Line 36-42: Filter order count by payment_status
2. **`src/routes/_authenticated/_admin/admin.dashboard.tsx`** - Line 46-53: Filter order count by payment_status
3. **`src/routes/_authenticated/_seller/seller.dashboard.tsx`** - Line 45-58: Filter order_items by payment_status via join
4. **`supabase/migrations/20270101000000_jstore_consolidated.sql`**:
   - Update `get_platform_revenue_stats()` function: Remove 'confirmed' from payment_status filters, filter orders_this_month
   - Add `credit_seller_wallet_on_release()` trigger function and trigger on `platform_ledger`

---

## Testing Checklist

After applying fixes:

1. ✅ Place a new order → Super-admin & admin dashboards should NOT increment order count
2. ✅ Admin confirms payment → Order count should increment (payment now held_in_escrow)
3. ✅ Seller dashboard should NOT show revenue for pending orders
4. ✅ Seller dashboard should show revenue only after payment confirmation
5. ✅ Platform revenue stats should NOT include pending orders in GMV or monthly counts
6. ✅ When buyer/courier confirm delivery → `wallets.balance` should increment by seller_paid amount
7. ✅ Seller should see `total_earned` matching actual paid orders in `get_seller_wallet_summary()`
8. ✅ Seller should be able to withdraw up to `available_balance` (balance - pending_withdrawals)

---

## Escrow Flow Verification ✅ PASSED

The escrow workflow is correctly implemented:

- ✅ `confirm_order_group_payment()` sets `payment_status = 'held_in_escrow'` (not released)
- ✅ Delivery confirmation (`confirm_delivery_received()`, `confirm_courier_delivery()`) requires both buyer and courier confirmation to release
- ✅ Manual admin release via `release_order_escrow()` works correctly
- ✅ Auto-release after 7 days via `auto_release_delivered_escrow()` is implemented
- ✅ Sellers cannot withdraw until payment is released (checked in `request_seller_withdrawal()`)

**No escrow fixes needed** - the problem is purely in the dashboard queries counting orders prematurely.

---

## Conclusion

The core escrow mechanism is sound. The issue is that **dashboard queries and revenue calculations ignore payment confirmation status**, causing premature counting. Additionally, **the seller wallet balance is never credited** when payments are released, making the wallet system non-functional.

All five fixes above must be applied to ensure:
1. Dashboards only count confirmed orders (payment in escrow or released)
2. Seller revenue only includes confirmed orders
3. Platform stats accurately reflect confirmed transactions
4. Seller wallets are credited when payments are released
5. Sellers can see and withdraw their actual earnings

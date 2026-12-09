# Seller Confirmation → Delivery Assignment Workflow Investigation

**Investigation Date:** January 2025  
**Status:** ⚠️ **CRITICAL GAPS IDENTIFIED**

---

## Executive Summary

The seller confirmation → delivery assignment workflow is **PARTIALLY IMPLEMENTED** with **CRITICAL MISSING COMPONENTS**:

✅ **What Works:**
- Seller can mark orders ready for pickup (with fragile flag and pickup address)
- Delivery agents can see and claim ready deliveries
- RLS policies correctly restrict delivery visibility

❌ **What's Missing:**
1. **Deliveries are NEVER created** — no trigger, no RPC, no logic to create `deliveries` records
2. **No auto-assignment after 30 minutes** — no cron job, edge function, or scheduled task exists
3. **Sellers cannot notify delivery agents** because deliveries don't exist

---

## Detailed Findings

### 1. Order Placement and Delivery Record Creation

#### Question: When `place_order` RPC runs, does it create a `deliveries` record?

**Answer: NO** ❌

**Evidence:**
- File: `supabase/migrations/20270101000000_jstore_consolidated.sql`, lines 1715-1777
- The `place_order()` function:
  - Creates `order_groups` record (line 1748)
  - Creates `orders` records per store (line 1755-1757)
  - Creates `order_items` records (line 1760-1761)
  - Records `payment_verifications` if transaction ref provided (line 1769-1771)
  - **Does NOT create `deliveries` records**

**Expected Behavior:**
```sql
-- Should be added after payment_verifications insert
INSERT INTO public.deliveries (order_id, status, delivery_fee)
SELECT o.id, 'unassigned'::delivery_status, o.delivery_fee
FROM public.orders o
WHERE o.order_group_id = v_gid;
```

#### Question: Does it notify the seller(s)?

**Answer: YES (via generic notification)**

The function notifies the buyer (line 1772-1773), but sellers are not explicitly notified when an order is placed.

#### Question: What is the initial `deliveries.status`?

**Answer: N/A — Deliveries are never created** ❌

---

### 2. Payment Confirmation and Delivery Creation

#### Question: When admin confirms payment, are deliveries created?

**Answer: NO** ❌

**Evidence:**
- File: `supabase/migrations/20270101000000_jstore_consolidated.sql`, lines 1669-1683
- The `confirm_order_group_payment()` function:
  - Updates `order_groups.payment_status` to `'held_in_escrow'` (line 1677)
  - Updates `orders.status` to `'confirmed'` (line 1678)
  - Updates `payment_verifications` to `'confirmed'` (line 1679)
  - Creates platform ledger entry (line 1680)
  - Notifies buyer (line 1681)
  - **Does NOT create `deliveries` records**

**Root Cause:**
There is NO trigger on `orders` table or `order_groups` table to auto-create deliveries when payment is confirmed.

**Expected Fix:**
Add a trigger or modify `confirm_order_group_payment` to create deliveries:

```sql
-- After line 1679 in confirm_order_group_payment
INSERT INTO public.deliveries (
  order_id, 
  status, 
  delivery_fee, 
  pickup_address
)
SELECT 
  o.id,
  'unassigned'::delivery_status,
  o.delivery_fee,
  COALESCE(ss.store_address, ss.store_city)
FROM public.orders o
JOIN public.seller_stores ss ON ss.id = o.store_id
WHERE o.order_group_id = p_group
  AND o.status = 'confirmed'
  AND NOT EXISTS (
    SELECT 1 FROM public.deliveries d WHERE d.order_id = o.id
  );
```

---

### 3. Seller Confirmation Flow

#### Route: `src/routes/_authenticated/_seller/seller.orders.tsx`

**What Works:**
- Sellers see orders where `payment_status IN ('held_in_escrow', 'released')` (line 112)
- Sellers can mark delivery ready via dialog (lines 143-166)
- RPC called: `mark_delivery_ready` with:
  - `p_delivery_id` (UUID)
  - `p_pickup_address` (text, optional)
  - `p_is_fragile` (boolean, default false)

**RPC Implementation:**
- File: `supabase/migrations/20270101000000_jstore_consolidated.sql`, lines 1440-1468
- Function: `mark_delivery_ready(p_delivery_id, p_pickup_address, p_is_fragile)`
- **What it does:**
  - Sets `deliveries.seller_ready_at = now()` (line 1456)
  - Updates `deliveries.pickup_address` (line 1456)
  - Updates `deliveries.is_fragile` (line 1456)
  - Notifies delivery agent if already assigned (lines 1457-1461)
  - Notifies buyer (lines 1462-1465)

**Problem:**
If the delivery record doesn't exist (which is the current case), the RPC fails with "Delivery not found" (line 1450).

---

### 4. Delivery Agent Claiming

#### Route: `src/routes/_authenticated/delivery.dashboard.tsx`

**What Works:**
- Delivery agents fetch deliveries via `get_courier_deliveries()` RPC (line 92)
- RPC returns deliveries where:
  - Agent is assigned: `delivery_personnel_id = v_pers` AND `status IN ('assigned','picked_up','in_transit','delivered')`
  - OR available to claim: `delivery_personnel_id IS NULL` AND `status = 'unassigned'` AND `seller_ready_at IS NOT NULL`
- Agents can claim deliveries by updating `delivery_personnel_id` and `status = 'assigned'` (lines 128-137)

**RLS Policy:**
- File: `supabase/migrations/20270101000000_jstore_consolidated.sql`, line 905
- Policy: `"Delivery personnel can claim unassigned deliveries"`
- Condition: `status='unassigned' AND seller_ready_at IS NOT NULL AND EXISTS(approved delivery_personnel)`

**This is CORRECT** ✅ — delivery agents can only see deliveries after seller marks them ready.

**Problem:**
Since deliveries are never created, agents see an empty list.

---

### 5. Auto-Assignment After 30 Minutes

#### Question: Is there a cron job, edge function, or trigger that auto-assigns deliveries after 30 minutes?

**Answer: NO** ❌

**What Exists:**
1. **`auto_assign_courier(p_order_id, p_city)`** (lines 1586-1602)
   - Finds the least-busy approved delivery agent in the city
   - Falls back to any approved agent if none in that city
   - Updates `deliveries.delivery_personnel_id`, `status='assigned'`, `assigned_at=now()`
   - Notifies the agent
   - **But this is NEVER called automatically**

2. **No cron job or pg_cron extension:**
   - Searched for `pg_cron`, `schedule`, `30 minutes` — no results
   - No Supabase Edge Functions except `supabase/functions/payments/index.ts` (which does not handle delivery assignment)

3. **No database trigger:**
   - No trigger on `deliveries` table that checks `created_at` or `seller_ready_at` timestamps

**What's Needed:**

**Option A: Supabase Edge Function (Recommended)**
Create `supabase/functions/auto-assign-deliveries/index.ts`:
```typescript
Deno.serve(async (req) => {
  const supabaseClient = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  );

  // Find deliveries unassigned for 30+ minutes
  const { data: deliveries } = await supabaseClient
    .from('deliveries')
    .select('id, order_id, orders(order_groups(shipping_city)), seller_stores(store_city)')
    .eq('status', 'unassigned')
    .is('seller_ready_at', null)
    .lt('created_at', new Date(Date.now() - 30 * 60 * 1000).toISOString());

  for (const delivery of deliveries || []) {
    const city = delivery.orders?.order_groups?.shipping_city || delivery.seller_stores?.store_city;
    await supabaseClient.rpc('auto_assign_courier', {
      p_order_id: delivery.order_id,
      p_city: city
    });
  }

  return new Response(JSON.stringify({ assigned: deliveries?.length || 0 }), {
    headers: { 'Content-Type': 'application/json' }
  });
});
```

**Option B: Postgres function + external scheduler**
If Supabase Cron is available:
```sql
CREATE OR REPLACE FUNCTION public.auto_assign_delayed_deliveries()
RETURNS INTEGER LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_del RECORD;
  v_city TEXT;
  v_count INTEGER := 0;
BEGIN
  FOR v_del IN
    SELECT d.id, d.order_id, g.shipping_city, ss.store_city
    FROM public.deliveries d
    JOIN public.orders o ON o.id = d.order_id
    JOIN public.order_groups g ON g.id = o.order_group_id
    JOIN public.seller_stores ss ON ss.id = o.store_id
    WHERE d.status = 'unassigned'
      AND d.seller_ready_at IS NULL
      AND d.created_at < NOW() - INTERVAL '30 minutes'
  LOOP
    v_city := COALESCE(v_del.shipping_city, v_del.store_city);
    PERFORM public.auto_assign_courier(v_del.order_id, v_city);
    
    -- Use seller store location as pickup address
    UPDATE public.deliveries d
    SET pickup_address = COALESCE(d.pickup_address, ss.store_address, ss.store_city)
    FROM public.orders o
    JOIN public.seller_stores ss ON ss.id = o.store_id
    WHERE d.order_id = v_del.order_id;
    
    v_count := v_count + 1;
  END LOOP;
  
  RETURN v_count;
END;
$$;
```

Then schedule it with Supabase Cron:
```sql
SELECT cron.schedule(
  'auto-assign-delayed-deliveries',
  '*/5 * * * *', -- Every 5 minutes
  $$SELECT public.auto_assign_delayed_deliveries()$$
);
```

---

### 6. Delivery Record Schema

**Table:** `deliveries` (lines 876-927)

**Columns (relevant to workflow):**
- `id` (uuid, PK)
- `order_id` (uuid, FK to orders, UNIQUE)
- `delivery_personnel_id` (uuid, FK to delivery_personnel, nullable)
- `status` (delivery_status enum: `'unassigned'`, `'assigned'`, `'picked_up'`, `'in_transit'`, `'delivered'`, `'failed'`)
- `seller_ready_at` (timestamptz, nullable) ✅
- `pickup_address` (text, nullable) ✅
- `is_fragile` (boolean, default false) ✅
- `seller_confirmed_pickup` (boolean, default false) ✅
- `courier_confirmed_pickup` (boolean, default false) ✅
- `assigned_at` (timestamptz, nullable)
- `picked_up_at` (timestamptz, nullable)
- `delivered_at` (timestamptz, nullable)
- `delivery_fee` (numeric, default 0)
- `created_at` (timestamptz, default now())
- `updated_at` (timestamptz, default now())

**Schema is CORRECT** ✅ — all required fields exist.

---

### 7. Store Location

**Table:** `seller_stores` (lines 268-295)

**Columns:**
- `store_city` (text, nullable) ✅ — Added via ALTER TABLE (line 288)
- `store_address` (text, nullable) ✅ — Added via ALTER TABLE (line 289)

**Fallback Strategy:**
When seller doesn't specify `pickup_address`, use `COALESCE(ss.store_address, ss.store_city)`.

---

### 8. Edge Cases

#### Case 1: Payment is never confirmed

**Current Behavior:**
- Orders remain `status='pending'`
- After 30 minutes, `cancel_unpaid_order_groups()` RPC (lines 1654-1665) cancels the order and restores inventory
- No delivery is created (which is correct, since payment wasn't confirmed)

**Status:** ✅ Correct

#### Case 2: No free delivery agents exist

**Current Behavior:**
- `auto_assign_courier()` returns `NULL` (line 1595) if no approved agents found
- Delivery remains `status='unassigned'`
- No notification is sent

**Missing:** Admin notification that auto-assignment failed

**Recommended Fix:**
```sql
-- In auto_assign_courier, before RETURN NULL:
IF v_courier IS NULL THEN
  INSERT INTO public.notifications (user_id, title, body)
  SELECT ur.user_id, 'Auto-assignment failed', 'Delivery for order ' || p_order_id || ' could not be assigned — no available agents.'
  FROM public.user_roles ur
  WHERE ur.role IN ('admin', 'super_admin');
  RETURN NULL;
END IF;
```

#### Case 3: Seller marks ready, but no agent claims it after 30 more minutes

**Current Behavior:**
- Delivery remains `status='unassigned'` with `seller_ready_at` set
- No auto-assignment logic exists for this scenario

**Missing:** A second-level auto-assignment that triggers 30 minutes after `seller_ready_at` is set (not just 30 minutes after `created_at`).

**Recommended Logic:**
Modify `auto_assign_delayed_deliveries()` to also check:
```sql
OR (d.seller_ready_at IS NOT NULL 
    AND d.seller_ready_at < NOW() - INTERVAL '30 minutes'
    AND d.status = 'unassigned'
    AND d.delivery_personnel_id IS NULL)
```

---

## Complete Workflow Diagram

```
┌─────────────────────────────────────────────────────────────────────────┐
│ 1. BUYER PLACES ORDER                                                   │
│    place_order() RPC                                                    │
│    ├─ Creates order_groups                                              │
│    ├─ Creates orders (one per seller/store)                            │
│    ├─ Creates order_items                                               │
│    ├─ Records payment_verifications (if transaction_ref provided)      │
│    └─ ❌ MISSING: Create deliveries records                             │
└─────────────────────────────────────────────────────────────────────────┘
                                  ↓
┌─────────────────────────────────────────────────────────────────────────┐
│ 2. ADMIN CONFIRMS PAYMENT                                               │
│    confirm_order_group_payment() RPC                                    │
│    ├─ Updates order_groups.payment_status → 'held_in_escrow'           │
│    ├─ Updates orders.status → 'confirmed'                              │
│    ├─ Updates payment_verifications.status → 'confirmed'               │
│    ├─ Creates platform_ledger entry                                     │
│    ├─ Notifies buyer                                                    │
│    └─ ❌ MISSING: Create deliveries records                             │
└─────────────────────────────────────────────────────────────────────────┘
                                  ↓
┌─────────────────────────────────────────────────────────────────────────┐
│ 3. SELLER VIEWS ORDER (seller.orders.tsx)                              │
│    Query: orders WHERE payment_status IN ('held_in_escrow','released') │
│    ├─ ❌ No delivery record exists yet                                  │
│    └─ "Ready for Pickup" button is shown but RPC will fail             │
└─────────────────────────────────────────────────────────────────────────┘
                                  ↓
┌─────────────────────────────────────────────────────────────────────────┐
│ 4. SELLER MARKS READY FOR PICKUP                                       │
│    mark_delivery_ready() RPC                                            │
│    ├─ ❌ FAILS: "Delivery not found"                                    │
│    └─ Should set:                                                       │
│       • deliveries.seller_ready_at = NOW()                             │
│       • deliveries.pickup_address = seller input or store address      │
│       • deliveries.is_fragile = seller input                           │
└─────────────────────────────────────────────────────────────────────────┘
                                  ↓
┌─────────────────────────────────────────────────────────────────────────┐
│ 5. DELIVERY AGENTS VIEW AVAILABLE DELIVERIES                           │
│    get_courier_deliveries() RPC                                         │
│    Returns deliveries WHERE:                                            │
│    • status = 'unassigned'                                              │
│    • seller_ready_at IS NOT NULL  ← Requires seller confirmation       │
│    • delivery_personnel_id IS NULL                                      │
│    ├─ ✅ RLS policy is correct                                          │
│    └─ ❌ No deliveries exist, so list is empty                          │
└─────────────────────────────────────────────────────────────────────────┘
                                  ↓
┌─────────────────────────────────────────────────────────────────────────┐
│ 6A. DELIVERY AGENT CLAIMS DELIVERY (delivery.dashboard.tsx)            │
│    UPDATE deliveries SET:                                               │
│    • delivery_personnel_id = agent.id                                   │
│    • status = 'assigned'                                                │
│    • assigned_at = NOW()                                                │
└─────────────────────────────────────────────────────────────────────────┘
                              OR
┌─────────────────────────────────────────────────────────────────────────┐
│ 6B. AUTO-ASSIGNMENT AFTER 30 MINUTES (IF SELLER DOESN'T CONFIRM)       │
│    ❌ MISSING: No cron job, edge function, or scheduled task exists     │
│    Should:                                                              │
│    • Find deliveries WHERE created_at < NOW() - INTERVAL '30 min'      │
│    •   AND status = 'unassigned'                                        │
│    •   AND seller_ready_at IS NULL                                      │
│    • Call auto_assign_courier(order_id, city)                          │
│    • Use store_address or store_city as pickup_address                 │
└─────────────────────────────────────────────────────────────────────────┘
                                  ↓
┌─────────────────────────────────────────────────────────────────────────┐
│ 7. DELIVERY AGENT PICKS UP                                             │
│    Status transitions: assigned → picked_up → in_transit → delivered   │
│    ✅ Working (status guards in place)                                  │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Summary of Gaps

| # | Component | Status | Impact |
|---|-----------|--------|--------|
| 1 | Delivery record creation | ❌ **MISSING** | **CRITICAL** — entire workflow blocked |
| 2 | Seller confirmation flow | ⚠️ **BROKEN** | Sellers see button but RPC fails |
| 3 | Delivery agent claiming | ⚠️ **NO DATA** | Works but no deliveries to claim |
| 4 | Auto-assignment after 30 min | ❌ **MISSING** | **CRITICAL** — required feature not implemented |
| 5 | Store location fallback | ✅ Working | Schema supports it |
| 6 | RLS policies | ✅ Correct | Agents only see seller-ready deliveries |
| 7 | Fragile flag | ✅ Working | Schema and UI support it |
| 8 | Pickup address | ✅ Working | Schema and UI support it |

---

## Recommendations

### Priority 1: CREATE DELIVERIES (CRITICAL)

**Add delivery creation to `confirm_order_group_payment()`:**

```sql
-- After line 1679 in confirm_order_group_payment()
INSERT INTO public.deliveries (
  order_id,
  status,
  delivery_fee,
  pickup_address,
  is_fragile,
  seller_ready_at,
  seller_confirmed_pickup,
  courier_confirmed_pickup
)
SELECT 
  o.id,
  'unassigned'::public.delivery_status,
  o.delivery_fee,
  NULL, -- Will be set by seller or auto-assigned
  FALSE,
  NULL, -- Will be set when seller confirms
  FALSE,
  FALSE
FROM public.orders o
WHERE o.order_group_id = p_group
  AND o.status = 'confirmed'
  AND NOT EXISTS (
    SELECT 1 FROM public.deliveries d WHERE d.order_id = o.id
  );

-- Notify sellers that they have a new order to prepare
INSERT INTO public.notifications (user_id, title, body)
SELECT 
  ss.owner_id,
  'New order received',
  'Order ' || o.order_number || ' has been paid. Mark it ready for pickup when prepared.'
FROM public.orders o
JOIN public.seller_stores ss ON ss.id = o.store_id
WHERE o.order_group_id = p_group
  AND o.status = 'confirmed';
```

### Priority 2: IMPLEMENT AUTO-ASSIGNMENT (CRITICAL)

**Option A: Supabase Edge Function (Recommended)**

Create `supabase/functions/auto-assign-deliveries/index.ts` as described above, then schedule it via Supabase Dashboard → Database → Cron Jobs.

**Option B: PostgreSQL Function + External Cron**

Implement `auto_assign_delayed_deliveries()` as described above, then trigger it every 5 minutes via Supabase Cron or external scheduler.

### Priority 3: HANDLE EDGE CASES

1. **Notify admins when auto-assignment fails** (no available agents)
2. **Auto-assign deliveries that remain unclaimed 30 min after `seller_ready_at`** (second-level fallback)
3. **Set store location as pickup address fallback** in auto-assignment logic

---

## Files Involved

### Database Schema & RPCs
- `supabase/migrations/20270101000000_jstore_consolidated.sql`
  - Lines 876-927: `deliveries` table definition
  - Lines 1440-1468: `mark_delivery_ready()` RPC
  - Lines 1469-1483: `confirm_seller_pickup()` RPC
  - Lines 1484-1498: `confirm_courier_pickup()` RPC
  - Lines 1586-1602: `auto_assign_courier()` RPC
  - Lines 1669-1683: `confirm_order_group_payment()` RPC ⚠️ Missing delivery creation
  - Lines 1715-1777: `place_order()` RPC ⚠️ Missing delivery creation
  - Lines 1826-1861: `get_courier_deliveries()` RPC
  - Lines 268-295: `seller_stores` table (has `store_city`, `store_address`)

### Frontend Routes
- `src/routes/_authenticated/_seller/seller.orders.tsx`
  - Lines 112-130: Query for seller orders
  - Lines 143-166: Mark delivery ready mutation
  - Lines 71-88: Pickup dialog with fragile flag and address input

- `src/routes/_authenticated/delivery.dashboard.tsx`
  - Lines 92-120: Fetch deliveries via `get_courier_deliveries()`
  - Lines 128-137: Claim delivery mutation
  - Lines 213-271: Available pickups UI

- `src/routes/_authenticated/_admin/admin.payments.tsx`
  - Lines 118-134: Confirm payment mutation (calls `confirm_order_group_payment`)

---

## Verification Commands

Once fixes are implemented:

1. **Test delivery creation:**
   ```sql
   -- After confirming payment for an order group
   SELECT * FROM deliveries WHERE order_id IN (
     SELECT id FROM orders WHERE order_group_id = '<group_id>'
   );
   -- Should return one row per order with status='unassigned'
   ```

2. **Test seller confirmation:**
   ```sql
   -- After seller marks ready
   SELECT seller_ready_at, pickup_address, is_fragile 
   FROM deliveries 
   WHERE order_id = '<order_id>';
   -- seller_ready_at should be set, pickup_address should be populated
   ```

3. **Test agent visibility:**
   ```sql
   -- As delivery agent
   SELECT * FROM get_courier_deliveries();
   -- Should show deliveries WHERE seller_ready_at IS NOT NULL AND status='unassigned'
   ```

4. **Test auto-assignment:**
   ```bash
   # Trigger edge function manually or wait 30 minutes
   curl -X POST https://<project>.supabase.co/functions/v1/auto-assign-deliveries \
     -H "Authorization: Bearer <anon_key>"
   # Check deliveries table: should see status='assigned', delivery_personnel_id populated
   ```

---

## Conclusion

The seller confirmation → delivery assignment workflow has a solid **schema** and **UI** foundation, but is **completely non-functional** due to two critical missing pieces:

1. **Delivery records are never created** when payment is confirmed
2. **No auto-assignment logic exists** for delayed seller confirmations

Both must be implemented before the workflow can function. The existing `mark_delivery_ready()` RPC, delivery agent claiming UI, and RLS policies are correct and will work once deliveries exist.

**Estimated Implementation Time:**
- Priority 1 (Delivery creation): 30 minutes
- Priority 2 (Auto-assignment): 1-2 hours
- Priority 3 (Edge cases): 1 hour
- **Total: 3-4 hours**

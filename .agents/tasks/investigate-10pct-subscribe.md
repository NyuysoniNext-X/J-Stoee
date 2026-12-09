# Investigation Report: "10% off your first order" Email Subscribe Feature

## Summary

The "10% off your first order" email subscribe feature **is a UI-only marketing capture with no backend implementation**. When a user submits their email, nothing happens — there is no server function, no email service integration, no database recording, and no discount logic. The form uses `e.preventDefault()` to block submission but takes no further action.

**Key Finding:** This feature is entirely non-functional. It's a placeholder promotional section that collects no data and provides no discount.

---

## Detailed Evidence

### 1. Subscribe Form/Component Definition

**Location:** `c:\Users\Owner\Desktop\J-Stoee\src\routes\index.tsx`

**Lines 324-346** (Newsletter section):

```tsx
{/* Newsletter */}
<section className="mx-auto max-w-4xl px-6 py-16">
  <div className="rounded-3xl border border-border bg-card p-10 text-center">
    <h3 className="font-display text-3xl font-bold">{t("home.discountTitle")}</h3>
    <p className="text-muted-foreground mt-2">{t("home.newsletterIntro")}</p>
    <form
      onSubmit={(e) => e.preventDefault()}
      className="mt-6 flex flex-col sm:flex-row gap-3 max-w-md mx-auto"
    >
      <input
        type="email"
        required
        placeholder="your@email.com"
        className="flex-1 h-12 rounded-full px-5 bg-secondary border border-transparent focus:outline-none focus:border-gold"
      />
      <Button
        type="submit"
        className="rounded-full h-12 px-7 bg-navy text-navy-foreground hover:bg-gold hover:text-gold-foreground"
      >
        {t("home.subscribe")}
      </Button>
    </form>
  </div>
</section>
```

**Component:** Home page (`/` route)  
**Function:** `Home()` in `src/routes/index.tsx`

The form renders:
- A heading: "Get 10% off your first order" (from `t("home.discountTitle")`)
- A description: "Subscribe for early access to new drops and marketplace updates." (from `t("home.newsletterIntro")`)
- An email input field
- A "Subscribe" button

**Translation keys** (from `src/lib/i18n.tsx`, lines 100-108):
```tsx
"home.discountTitle": {
  en: "Get 10% off your first order",
  fr: "Obtenez 10 % de réduction sur votre première commande",
},
"home.newsletterIntro": {
  en: "Subscribe for early access to new drops and marketplace updates.",
  fr: "Abonnez-vous pour découvrir les nouveautés en avant-première et recevoir les actualités.",
},
"home.subscribe": { en: "Subscribe", fr: "S'abonner" },
```

---

### 2. What Happens on Submit?

**Line 329:** `onSubmit={(e) => e.preventDefault()}`

The form handler **only prevents the default form submission**. No function is called, no data is captured, no API request is made. The email value is never read from the input field.

**Result:** When a user enters their email and clicks "Subscribe", the page does nothing. The form does not reset, no success message appears, and the email is not stored anywhere.

---

### 3. Discount/Coupon Application Logic

The app has a **coupon system** defined in the database, but it is **not connected to the newsletter feature**.

#### Coupon System Evidence

**Database table:** `public.coupons`  
**Location:** `c:\Users\Owner\Desktop\J-Stoee\supabase\migrations\20270101000000_jstore_consolidated.sql`, lines 625-646

```sql
create table if not exists public.coupons (
  id             uuid primary key default gen_random_uuid(),
  code           text not null unique,
  store_id       uuid references public.seller_stores(id) on delete cascade,
  description    text,
  discount_type  text not null check(discount_type in ('percentage','fixed')),
  discount_value numeric(12,2) not null check(discount_value>0),
  min_order_amount numeric(12,2) not null default 0,
  max_uses       integer,
  uses_count     integer not null default 0,
  valid_from     timestamptz not null default now(),
  valid_until    timestamptz,
  is_active      boolean not null default true,
  created_by     uuid not null references auth.users(id),
  created_at     timestamptz not null default now()
);
```

The `order_groups` table has a `coupon_id` foreign key (line 703), indicating coupons can be linked to orders.

#### Cart Coupon Input

**Location:** `c:\Users\Owner\Desktop\J-Stoee\src\routes\cart.tsx`, lines 134-143

```tsx
<div className="pt-2">
  <div className="flex gap-2">
    <input
      placeholder={t("cart.couponCode")}
      className="flex-1 h-10 rounded-full px-4 bg-secondary border border-transparent focus:outline-none focus:border-gold text-sm"
    />
    <Button variant="outline" className="rounded-full">
      {t("common.apply")}
    </Button>
  </div>
</div>
```

**Status:** The coupon input field exists in the cart UI, but clicking "Apply" does nothing — there is **no event handler or state management** for coupon validation or application.

#### Checkout Process

**Location:** `c:\Users\Owner\Desktop\J-Stoee\src\routes\checkout.tsx`

The `place_order` function (lines 102-130) calls the Supabase RPC `place_order`:

```tsx
const { data, error } = await supabase.rpc("place_order", {
  p_cart: items.map(({ product, qty }) => ({ product_id: product.id, quantity: qty })),
  p_shipping: { /* shipping details */ },
  p_payment_method: momoProvider === "mtn" ? "mtn_momo" : "orange_money",
  p_payment_phone: paymentPhone.trim(),
  p_payment_amount: Number(paymentAmount),
  p_flow: "pickup",
});
```

**Missing:** No `p_coupon_code` or `p_coupon_id` parameter is passed to `place_order`.

#### Database Function: `place_order`

**Location:** `c:\Users\Owner\Desktop\J-Stoee\supabase\migrations\20270101000000_jstore_consolidated.sql`, lines 1714-1783

```sql
create or replace function public.place_order(
  p_cart jsonb,
  p_shipping jsonb,
  p_payment_method text,
  p_transaction_ref text default null,
  p_flow text default 'instant',
  p_days integer default null,
  p_payment_phone text default null,
  p_payment_amount numeric default null
)
returns jsonb language plpgsql security definer set search_path=public as $$
-- ... function body ...
$$;
```

**Missing:** No coupon validation, no discount calculation. The function inserts orders with line totals calculated from product prices only. The `order_groups.coupon_id` column is never set.

**Conclusion:** Coupons exist in the schema but are **not implemented in the order placement flow**. No code validates coupon codes, applies discounts, or records coupon usage.

---

### 4. Email Service Integration

**Search performed:** Scanned all source files for `mailchimp`, `resend`, `sendgrid`, `mailgun`, `ses`, `smtp`, and related patterns.

**Result:** No email service integration found. No dependencies in `package.json` for email sending or list management libraries.

**Supabase Edge Functions:** Only one function exists: `supabase/functions/payments/index.ts`. It handles mobile money payment processing (MTN MoMo, Orange Money) — no email functionality.

**Database:** No `newsletter_subscribers`, `email_list`, or `subscribers` table in the migration file.

---

### 5. Environment Variables

**Files checked:**
- `c:\Users\Owner\Desktop\J-Stoee\.env`
- `c:\Users\Owner\Desktop\J-Stoee\.env.local`

**Contents:**
```
SUPABASE_PROJECT_ID="fnbwgnrzijwzouqluaum"
SUPABASE_PUBLISHABLE_KEY="sb_publishable_O1i762G1lGQXtrFIz5P4lw_6C3uF2fJ"
SUPABASE_URL="https://fnbwgnrzijwzouqluaum.supabase.co"

VITE_SUPABASE_PROJECT_ID="fnbwgnrzijwzouqluaum"
VITE_SUPABASE_PUBLISHABLE_KEY="sb_publishable_O1i762G1lGQXtrFIz5P4lw_6C3uF2fJ"
VITE_SUPABASE_URL="https://fnbwgnrzijwzouqluaum.supabase.co"
```

Plus a Vercel OIDC token in `.env.local`.

**Missing:** No email service API keys (e.g., `RESEND_API_KEY`, `MAILCHIMP_API_KEY`, `SENDGRID_API_KEY`).

---

## Conclusions

1. **Subscribe form:** Renders on the home page but takes no action when submitted.
2. **Email capture:** No backend function, no database table, no API integration.
3. **Discount application:** The coupon system exists in the database schema but is not wired up. The cart has a coupon input field, but it's non-functional. The checkout never passes a coupon to the order function.
4. **Email service:** No integration with Mailchimp, Resend, SendGrid, or any other email service.
5. **Environment variables:** Only Supabase credentials are configured. No email service keys.

---

## Recommendations

### If the goal is a working newsletter + discount feature:

#### 1. Add a newsletter subscribers table

```sql
create table public.newsletter_subscribers (
  id uuid primary key default gen_random_uuid(),
  email text not null unique,
  subscribed_at timestamptz not null default now(),
  discount_code text,
  discount_sent boolean not null default false
);
```

#### 2. Implement the subscribe handler

Create a server function (e.g., `supabase.rpc("subscribe_newsletter", { p_email })`) that:
- Inserts the email into `newsletter_subscribers`
- Generates or retrieves a "FIRST10" coupon code
- Returns the coupon code to the user (or sends it via email)

#### 3. Wire up coupon application in checkout

Modify:
- **Cart UI:** Capture the coupon input value in state
- **Checkout:** Pass coupon code to `place_order`
- **`place_order` function:** Add coupon validation logic:
  - Look up the coupon by code
  - Check it's active, within date range, under usage limit
  - Apply discount (percentage or fixed amount)
  - Set `order_groups.coupon_id` and `discount_amount`
  - Increment `coupons.uses_count`

#### 4. Integrate an email service

Options:
- **Resend** (simple, modern, good free tier)
- **SendGrid** (enterprise-grade)
- **Mailchimp** (if you also want campaign management)

Send a welcome email with the discount code immediately after subscription.

#### 5. Add user feedback

After successful subscription:
- Show a success toast ("Check your email for 10% off!")
- Clear the email input
- Optionally redirect to `/shop` with the coupon pre-applied

---

### If the feature should be removed:

Delete the newsletter section from `src/routes/index.tsx` (lines 324-346) and remove the translation keys to avoid misleading users.

---

## Related Code Locations

| File | Lines | Purpose |
|------|-------|---------|
| `src/routes/index.tsx` | 324-346 | Newsletter form UI |
| `src/lib/i18n.tsx` | 100-108 | Newsletter copy translations |
| `src/routes/cart.tsx` | 134-143 | Coupon input field (non-functional) |
| `src/routes/checkout.tsx` | 102-130 | Order placement (no coupon param) |
| `supabase/migrations/20270101000000_jstore_consolidated.sql` | 625-646 | Coupons table schema |
| `supabase/migrations/20270101000000_jstore_consolidated.sql` | 1714-1783 | `place_order` function (no coupon logic) |

---

**Investigation completed:** 2024-12-07  
**Investigator:** Kiro AI  
**Status:** Feature is non-functional (UI placeholder only)

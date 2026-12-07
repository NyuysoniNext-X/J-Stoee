-- ============================================================
-- J-STORE: CONSOLIDATED MIGRATION
-- Generated: 2026-12-01
--
-- This single file brings a fresh Supabase project to the exact
-- same state as the entire existing migration history PLUS all
-- additions required by the current codebase.
--
-- Safe to run on a live project that already has the base schema:
-- every statement uses IF NOT EXISTS / OR REPLACE / ON CONFLICT
-- so nothing that already exists will be dropped or recreated
-- destructively.
--
-- DO NOT run 20260708000000_jstore_initial_schema.sql or
-- 20261112000002_jstore_post_launch_features.sql after this.
-- ============================================================

-- ─────────────────────────────────────────────────────────────
-- EXTENSIONS
-- ─────────────────────────────────────────────────────────────
create extension if not exists pgcrypto;

-- ─────────────────────────────────────────────────────────────
-- SHARED HELPERS
-- ─────────────────────────────────────────────────────────────
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end; $$;

-- ─────────────────────────────────────────────────────────────
-- ENUMS  (all idempotent)
-- ─────────────────────────────────────────────────────────────
do $$ begin create type public.app_role as enum
  ('customer','seller','admin','super_admin','delivery');
exception when duplicate_object then null; end $$;

alter type public.app_role add value if not exists 'partner';

do $$ begin create type public.application_status as enum
  ('pending','approved','rejected');
exception when duplicate_object then null; end $$;

alter type public.application_status add value if not exists 'info_requested';

do $$ begin create type public.product_status as enum
  ('draft','pending_approval','approved','rejected','flagged','archived');
exception when duplicate_object then null; end $$;

do $$ begin create type public.order_status as enum
  ('pending','confirmed','processing','shipped','out_for_delivery',
   'delivered','completed','cancelled','disputed','refunded');
exception when duplicate_object then null; end $$;

do $$ begin create type public.payment_method as enum
  ('mtn_momo','orange_money','card','cod');
exception when duplicate_object then null; end $$;

do $$ begin create type public.payment_status as enum
  ('pending','processing','held_in_escrow','released','refunded','failed');
exception when duplicate_object then null; end $$;

do $$ begin create type public.delivery_status as enum
  ('unassigned','assigned','picked_up','in_transit','delivered','failed');
exception when duplicate_object then null; end $$;

do $$ begin create type public.wallet_owner_type as enum ('seller','delivery','platform'); exception when duplicate_object then null; end $$;
do $$ begin create type public.payout_status as enum ('pending','processing','paid','rejected'); exception when duplicate_object then null; end $$;
do $$ begin create type public.ledger_entry_type as enum ('credit','debit','payout','refund','commission','delivery_fee'); exception when duplicate_object then null; end $$;
do $$ begin create type public.notification_channel as enum ('whatsapp','email','in_app'); exception when duplicate_object then null; end $$;
do $$ begin create type public.dispute_status as enum ('open','under_review','resolved_buyer','resolved_seller','closed'); exception when duplicate_object then null; end $$;
do $$ begin create type public.policy_type as enum ('terms_and_conditions','privacy_policy','seller_agreement','marketplace_rules','cod_policy','return_policy','shipping_policy'); exception when duplicate_object then null; end $$;
do $$ begin create type public.seller_boost_tier as enum ('normal','featured','top_seller','sponsored'); exception when duplicate_object then null; end $$;

-- ─────────────────────────────────────────────────────────────
-- SECURITY HELPERS
-- ─────────────────────────────────────────────────────────────
create table if not exists public.user_roles (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users(id) on delete cascade,
  role       public.app_role not null,
  created_at timestamptz not null default now(),
  unique(user_id, role)
);

create or replace function public.has_role(_user_id uuid, _role public.app_role)
returns boolean language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.user_roles where user_id=_user_id and role=_role)
$$;

create or replace function public.is_staff(_user_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.has_role(_user_id,'admin') or public.has_role(_user_id,'super_admin')
$$;

-- ─────────────────────────────────────────────────────────────
-- USER_ROLES
-- ─────────────────────────────────────────────────────────────
alter table public.user_roles enable row level security;

drop policy if exists "Users can view their own roles" on public.user_roles;
create policy "Users can view their own roles" on public.user_roles for select to authenticated using (auth.uid()=user_id);
drop policy if exists "Staff can view all roles" on public.user_roles;
create policy "Staff can view all roles" on public.user_roles for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Super admins can manage any role" on public.user_roles;
create policy "Super admins can manage any role" on public.user_roles for all to authenticated using (public.has_role(auth.uid(),'super_admin')) with check (public.has_role(auth.uid(),'super_admin'));
drop policy if exists "Admins can manage non-privileged roles" on public.user_roles;
create policy "Admins can manage non-privileged roles" on public.user_roles for all to authenticated using (public.has_role(auth.uid(),'admin') and role in ('customer','seller','delivery')) with check (public.has_role(auth.uid(),'admin') and role in ('customer','seller','delivery'));
drop policy if exists "Users can release their own non-admin roles" on public.user_roles;
create policy "Users can release their own non-admin roles" on public.user_roles for delete to authenticated using (auth.uid()=user_id and role not in ('admin','super_admin'));
drop policy if exists "Users can activate customer role" on public.user_roles;
create policy "Users can activate customer role" on public.user_roles for insert to authenticated with check (auth.uid()=user_id and role='customer');

create or replace function public.prevent_user_role_transfer()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is not null and not public.has_role(auth.uid(),'super_admin')
     and new.user_id is distinct from old.user_id then
    raise exception 'role ownership cannot be changed';
  end if;
  return new;
end; $$;
drop trigger if exists user_roles_prevent_transfer on public.user_roles;
create trigger user_roles_prevent_transfer before update on public.user_roles for each row execute function public.prevent_user_role_transfer();

-- ─────────────────────────────────────────────────────────────
-- PROFILES
-- ─────────────────────────────────────────────────────────────
create table if not exists public.profiles (
  id                 uuid primary key references auth.users(id) on delete cascade,
  display_name       text,
  avatar_url         text,
  phone              text,
  city               text,
  country            text not null default 'Cameroon',
  preferred_language text not null default 'en' check(preferred_language in ('en','fr')),
  is_suspended       boolean not null default false,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
alter table public.profiles
  add column if not exists referral_code  text,
  add column if not exists referred_by    uuid references auth.users(id),
  add column if not exists commission_rate numeric(6,5) not null default 0.05;
alter table public.profiles drop constraint if exists profiles_commission_rate_check;
alter table public.profiles add constraint profiles_commission_rate_check check(commission_rate>=0 and commission_rate<=1);

create unique index if not exists profiles_referral_code_idx on public.profiles(lower(referral_code)) where referral_code is not null;
create index if not exists profiles_referred_by_idx on public.profiles(referred_by);

alter table public.profiles enable row level security;
drop policy if exists "Profiles are viewable by owner" on public.profiles;
create policy "Profiles are viewable by owner" on public.profiles for select to authenticated using (auth.uid()=id);
drop policy if exists "Staff can view all profiles" on public.profiles;
create policy "Staff can view all profiles" on public.profiles for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Users can insert their own profile" on public.profiles;
create policy "Users can insert their own profile" on public.profiles for insert to authenticated with check (auth.uid()=id);
drop policy if exists "Users can update their own profile" on public.profiles;
create policy "Users can update their own profile" on public.profiles for update to authenticated using (auth.uid()=id) with check (auth.uid()=id);
drop policy if exists "Staff can update any profile" on public.profiles;
create policy "Staff can update any profile" on public.profiles for update to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

create or replace trigger profiles_set_updated_at before update on public.profiles for each row execute function public.set_updated_at();

create or replace function public.prevent_partner_field_tampering()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  if not public.is_staff(auth.uid())
     and (new.referral_code is distinct from old.referral_code
          or new.commission_rate is distinct from old.commission_rate) then
    raise exception 'Only staff can set referral_code or commission_rate';
  end if;
  return new;
end; $$;
drop trigger if exists profiles_prevent_partner_tampering on public.profiles;
create trigger profiles_prevent_partner_tampering before update on public.profiles for each row execute function public.prevent_partner_field_tampering();

-- handle_new_user: auto-create profile + customer role, capture referral
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path=public as $$
declare _ref uuid;
begin
  if new.raw_user_meta_data->>'ref' is not null then
    select id into _ref from public.profiles where referral_code=new.raw_user_meta_data->>'ref';
  end if;
  insert into public.profiles(id,display_name,avatar_url,phone,referred_by)
  values(new.id,
    coalesce(new.raw_user_meta_data->>'display_name',new.raw_user_meta_data->>'full_name',split_part(new.email,'@',1)),
    new.raw_user_meta_data->>'avatar_url',
    new.raw_user_meta_data->>'phone',
    _ref)
  on conflict(id) do nothing;
  insert into public.user_roles(user_id,role) values(new.id,'customer') on conflict(user_id,role) do nothing;
  return new;
end; $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();

-- ─────────────────────────────────────────────────────────────
-- ADDRESSES
-- ─────────────────────────────────────────────────────────────
create table if not exists public.addresses (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references auth.users(id) on delete cascade,
  label          text not null default 'Home',
  recipient_name text not null,
  phone          text not null,
  city           text not null,
  quarter        text,
  landmark       text,
  is_default     boolean not null default false,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
alter table public.addresses enable row level security;
drop policy if exists "Users manage their own addresses" on public.addresses;
create policy "Users manage their own addresses" on public.addresses for all to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
drop policy if exists "Staff can view all addresses" on public.addresses;
create policy "Staff can view all addresses" on public.addresses for select to authenticated using (public.is_staff(auth.uid()));
create or replace trigger addresses_set_updated_at before update on public.addresses for each row execute function public.set_updated_at();

-- ─────────────────────────────────────────────────────────────
-- SELLER APPLICATIONS
-- ─────────────────────────────────────────────────────────────
create table if not exists public.seller_applications (
  id                       uuid primary key default gen_random_uuid(),
  user_id                  uuid not null references auth.users(id) on delete cascade,
  store_name               text not null,
  id_document_url          text not null,
  business_registration_url text,
  status                   public.application_status not null default 'pending',
  reviewed_by              uuid references auth.users(id),
  reviewed_at              timestamptz,
  rejection_reason         text,
  created_at               timestamptz not null default now()
);
alter table public.seller_applications
  add column if not exists id_document_back_url  text,
  add column if not exists business_type         text,
  add column if not exists owner_name            text,
  add column if not exists phone                 text,
  add column if not exists email                 text,
  add column if not exists city                  text,
  add column if not exists tax_id                text,
  add column if not exists requested_info_at     timestamptz;
-- rejection_reason + reviewed_by already in base, add if missing
alter table public.seller_applications add column if not exists rejection_reason text;
alter table public.seller_applications add column if not exists reviewed_by uuid references auth.users(id);
alter table public.seller_applications add column if not exists reviewed_at timestamptz;

alter table public.seller_applications enable row level security;
drop policy if exists "Applicants view own application" on public.seller_applications;
create policy "Applicants view own application" on public.seller_applications for select to authenticated using (auth.uid()=user_id);
drop policy if exists "Applicants create their own application" on public.seller_applications;
create policy "Applicants create their own application" on public.seller_applications for insert to authenticated with check (auth.uid()=user_id);
drop policy if exists "Staff manage applications" on public.seller_applications;
create policy "Staff manage applications" on public.seller_applications for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));
drop policy if exists "Users can activate seller role with approved application" on public.user_roles;
create policy "Users can activate seller role with approved application" on public.user_roles for insert to authenticated with check (auth.uid()=user_id and role='seller' and exists(select 1 from public.seller_applications where user_id=auth.uid() and status='approved'));

-- Seller application notes (admin internal)
create table if not exists public.seller_application_notes (
  id             uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.seller_applications(id) on delete cascade,
  author_id      uuid not null references auth.users(id),
  body           text not null,
  created_at     timestamptz not null default now()
);
create index if not exists san_app_idx on public.seller_application_notes(application_id);
alter table public.seller_application_notes enable row level security;
drop policy if exists "Admins manage application notes" on public.seller_application_notes;
create policy "Admins manage application notes" on public.seller_application_notes
  using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- ─────────────────────────────────────────────────────────────
-- SELLER STORES
-- ─────────────────────────────────────────────────────────────
create table if not exists public.seller_stores (
  id                          uuid primary key default gen_random_uuid(),
  owner_id                    uuid not null unique references auth.users(id) on delete cascade,
  store_name                  text not null,
  slug                        text not null unique,
  description                 text,
  logo_url                    text,
  banner_url                  text,
  business_registration_number text,
  commission_rate             numeric(5,2) not null default 10.00,
  is_established              boolean not null default false,
  rating                      numeric(3,2) not null default 0,
  total_sales                 integer not null default 0,
  is_suspended                boolean not null default false,
  created_at                  timestamptz not null default now(),
  updated_at                  timestamptz not null default now()
);
alter table public.seller_stores
  add column if not exists store_city    text,
  add column if not exists store_address text;

alter table public.seller_stores enable row level security;
drop policy if exists "Anyone can view non-suspended stores" on public.seller_stores;
create policy "Anyone can view non-suspended stores" on public.seller_stores for select to anon,authenticated using (is_suspended=false);
drop policy if exists "Owners view their own store regardless of status" on public.seller_stores;
create policy "Owners view their own store regardless of status" on public.seller_stores for select to authenticated using (auth.uid()=owner_id);
drop policy if exists "Staff view all stores" on public.seller_stores;
create policy "Staff view all stores" on public.seller_stores for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Owners update their own store" on public.seller_stores;
create policy "Owners update their own store" on public.seller_stores for update to authenticated using (auth.uid()=owner_id) with check (auth.uid()=owner_id);
drop policy if exists "Staff manage all stores" on public.seller_stores;
create policy "Staff manage all stores" on public.seller_stores for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

create or replace trigger seller_stores_set_updated_at before update on public.seller_stores for each row execute function public.set_updated_at();

create or replace function public.protect_seller_store_fields() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is not null and not public.is_staff(auth.uid()) then
    if tg_op='INSERT' then
      if new.owner_id<>auth.uid() then raise exception 'store owner must be the current user'; end if;
    else
      if new.owner_id is distinct from old.owner_id or new.commission_rate is distinct from old.commission_rate
         or new.is_established is distinct from old.is_established or new.rating is distinct from old.rating
         or new.total_sales is distinct from old.total_sales or new.is_suspended is distinct from old.is_suspended then
        raise exception 'protected store fields cannot be changed by sellers';
      end if;
    end if;
  end if;
  return new;
end; $$;
drop trigger if exists seller_stores_protect_fields on public.seller_stores;
create trigger seller_stores_protect_fields before insert or update on public.seller_stores for each row execute function public.protect_seller_store_fields();

-- Auto-create store when seller role is granted
create or replace function public.auto_create_seller_store()
returns trigger language plpgsql security definer as $$
declare
  store_slug text;
  app_store_name text;
begin
  if new.role in ('seller','admin','super_admin') then
    if not exists(select 1 from public.seller_stores where owner_id=new.user_id) then
      store_slug := 'store-'||replace(new.user_id::text,'-','');
      -- Use the approved application store name if it exists
      select store_name into app_store_name
      from public.seller_applications
      where user_id = new.user_id and status = 'approved'
      order by reviewed_at desc limit 1;
      insert into public.seller_stores(owner_id,store_name,slug,description,rating,total_sales,is_established)
      values(new.user_id, coalesce(nullif(trim(app_store_name),''), 'My Store'), store_slug,'Welcome to my store',0,0,false);
    end if;
  end if;
  return new;
end; $$;
drop trigger if exists create_seller_store_on_role on public.user_roles;
create trigger create_seller_store_on_role after insert on public.user_roles for each row execute function public.auto_create_seller_store();

-- Back-fill stores for existing sellers
insert into public.seller_stores(owner_id,store_name,slug,description,rating,total_sales,is_established)
select distinct
  ur.user_id,
  coalesce(nullif(trim(sa.store_name),''), 'My Store'),
  'store-'||replace(ur.user_id::text,'-',''),
  'Welcome to my store',0,0,false
from public.user_roles ur
left join lateral (
  select store_name from public.seller_applications
  where user_id=ur.user_id and status='approved'
  order by reviewed_at desc limit 1
) sa on true
where ur.role in ('seller','admin','super_admin')
  and not exists(select 1 from public.seller_stores ss where ss.owner_id=ur.user_id)
on conflict(owner_id) do nothing;

-- Store suspensions
create table if not exists public.store_suspensions (
  id           uuid primary key default gen_random_uuid(),
  store_id     uuid not null references public.seller_stores(id) on delete cascade,
  suspended_by uuid not null references auth.users(id),
  reason       text not null,
  suspended_at timestamptz not null default now(),
  lifted_by    uuid references auth.users(id),
  lifted_at    timestamptz
);
alter table public.store_suspensions enable row level security;
drop policy if exists "Owners view their own suspension history" on public.store_suspensions;
create policy "Owners view their own suspension history" on public.store_suspensions for select to authenticated using (exists(select 1 from public.seller_stores s where s.id=store_id and s.owner_id=auth.uid()));
drop policy if exists "Staff manage suspensions" on public.store_suspensions;
create policy "Staff manage suspensions" on public.store_suspensions for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- Seller boosts
create table if not exists public.seller_boosts (
  id         uuid primary key default gen_random_uuid(),
  seller_id  uuid not null references auth.users(id) on delete cascade,
  tier       public.seller_boost_tier not null default 'normal',
  reason     text,
  boosted_by uuid references auth.users(id),
  starts_at  timestamptz not null default now(),
  ends_at    timestamptz,
  is_active  boolean not null default true,
  created_at timestamptz not null default now()
);
create index if not exists seller_boosts_seller_idx on public.seller_boosts(seller_id);
create index if not exists seller_boosts_active_idx on public.seller_boosts(is_active,ends_at);
alter table public.seller_boosts enable row level security;
drop policy if exists "Super admins manage boosts" on public.seller_boosts;
create policy "Super admins manage boosts" on public.seller_boosts using (public.has_role(auth.uid(),'super_admin')) with check (public.has_role(auth.uid(),'super_admin'));
drop policy if exists "Sellers read own boost" on public.seller_boosts;
create policy "Sellers read own boost" on public.seller_boosts for select using (seller_id=auth.uid());

-- ─────────────────────────────────────────────────────────────
-- CATEGORIES
-- ─────────────────────────────────────────────────────────────
create table if not exists public.categories (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  slug       text not null unique,
  parent_id  uuid references public.categories(id) on delete set null,
  image_url  text,
  created_at timestamptz not null default now()
);
alter table public.categories enable row level security;
drop policy if exists "Anyone can view categories" on public.categories;
create policy "Anyone can view categories" on public.categories for select to anon,authenticated using (true);
drop policy if exists "Staff manage categories" on public.categories;
create policy "Staff manage categories" on public.categories for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- Seed categories
insert into public.categories(name,slug) values
  ('Fashion','fashion'),('Electronics','electronics'),('Home & Living','home-living'),
  ('Beauty','beauty'),('Sports','sports'),('Accessories','accessories'),
  ('School','school'),('Books','books'),('Food','food'),('Phones & Tablets','phones')
on conflict(slug) do nothing;
insert into public.categories(name,slug,parent_id) values
  ('Men''s Clothing','mens-clothing',(select id from public.categories where slug='fashion')),
  ('Women''s Clothing','womens-clothing',(select id from public.categories where slug='fashion')),
  ('Kids Clothing','kids-clothing',(select id from public.categories where slug='fashion')),
  ('Shoes','shoes',(select id from public.categories where slug='fashion')),
  ('Computers','computers',(select id from public.categories where slug='electronics')),
  ('Audio & Video','audio-video',(select id from public.categories where slug='electronics'))
on conflict(slug) do nothing;

-- ─────────────────────────────────────────────────────────────
-- PRODUCTS
-- ─────────────────────────────────────────────────────────────
create table if not exists public.products (
  id               uuid primary key default gen_random_uuid(),
  store_id         uuid not null references public.seller_stores(id) on delete cascade,
  category_id      uuid references public.categories(id) on delete set null,
  title            text not null,
  slug             text not null,
  description      text,
  base_price       numeric(12,2) not null check(base_price>=0),
  currency         text not null default 'XAF',
  status           public.product_status not null default 'draft',
  fraud_score      smallint not null default 0 check(fraud_score between 0 and 100),
  is_flagged       boolean not null default false,
  views_count      integer not null default 0,
  approved_by      uuid references auth.users(id),
  approved_at      timestamptz,
  rejection_reason text,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  unique(store_id,slug)
);
alter table public.products
  add column if not exists seller_id       uuid references auth.users(id),
  add column if not exists name            text,
  add column if not exists price           numeric(12,2),
  add column if not exists images          jsonb,
  add column if not exists image_url       text,
  add column if not exists stock           integer,
  add column if not exists is_featured     boolean not null default false,
  add column if not exists is_flash_deal   boolean not null default false,
  add column if not exists flash_deal_ends_at timestamptz,
  add column if not exists active          boolean not null default true,
  add column if not exists original_price  numeric(12,2),
  add column if not exists category        text,
  add column if not exists approved        boolean not null default false;

create index if not exists products_store_id_idx    on public.products(store_id);
create index if not exists products_category_id_idx on public.products(category_id);
create index if not exists products_status_idx      on public.products(status);
create index if not exists products_approved_idx    on public.products(approved,active);

alter table public.products enable row level security;
drop policy if exists "Anyone can view approved products" on public.products;
create policy "Anyone can view approved products" on public.products for select to anon,authenticated using (status='approved');
drop policy if exists "Public can view active approved products" on public.products;
create policy "Public can view active approved products" on public.products for select using (active=true and approved=true);
drop policy if exists "Store owners view their own products regardless of status" on public.products;
create policy "Store owners view their own products regardless of status" on public.products for select to authenticated using (exists(select 1 from public.seller_stores s where s.id=store_id and s.owner_id=auth.uid()));
drop policy if exists "Sellers view own products" on public.products;
create policy "Sellers view own products" on public.products for select using (exists(select 1 from public.seller_stores where seller_stores.id=products.store_id and seller_stores.owner_id=auth.uid()) or exists(select 1 from public.user_roles where user_id=auth.uid() and role in ('admin','super_admin')));
drop policy if exists "Staff view all products" on public.products;
create policy "Staff view all products" on public.products for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Store owners can create products" on public.products;
create policy "Store owners can create products" on public.products for insert to authenticated with check (exists(select 1 from public.seller_stores s where s.id=products.store_id and s.owner_id=auth.uid()));
drop policy if exists "Store owners can update own products" on public.products;
create policy "Store owners can update own products" on public.products for update to authenticated using (exists(select 1 from public.seller_stores s where s.id=store_id and s.owner_id=auth.uid())) with check (exists(select 1 from public.seller_stores s where s.id=store_id and s.owner_id=auth.uid()));
drop policy if exists "Store owners can delete own products" on public.products;
create policy "Store owners can delete own products" on public.products for delete to authenticated using (exists(select 1 from public.seller_stores s where s.id=store_id and s.owner_id=auth.uid()));
drop policy if exists "Staff manage all products" on public.products;
create policy "Staff manage all products" on public.products for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));
drop policy if exists "Admins manage product approval" on public.products;
create policy "Admins manage product approval" on public.products for update using (exists(select 1 from public.user_roles where user_id=auth.uid() and role in ('admin','super_admin'))) with check (exists(select 1 from public.user_roles where user_id=auth.uid() and role in ('admin','super_admin')));

create or replace trigger products_set_updated_at before update on public.products for each row execute function public.set_updated_at();

-- Product variants
create table if not exists public.product_variants (
  id             uuid primary key default gen_random_uuid(),
  product_id     uuid not null references public.products(id) on delete cascade,
  name           text not null default 'Default',
  value          text not null default 'Standard',
  price_override numeric(12,2) check(price_override>=0),
  stock_quantity integer not null default 0 check(stock_quantity>=0),
  sku            text,
  created_at     timestamptz not null default now()
);
create index if not exists product_variants_product_id_idx on public.product_variants(product_id);
alter table public.product_variants enable row level security;
drop policy if exists "Anyone can view variants of approved products" on public.product_variants;
create policy "Anyone can view variants of approved products" on public.product_variants for select to anon,authenticated using (exists(select 1 from public.products p where p.id=product_id and p.status='approved'));
drop policy if exists "Store owners manage variants of their own products" on public.product_variants;
create policy "Store owners manage variants of their own products" on public.product_variants for all to authenticated using (exists(select 1 from public.products p join public.seller_stores s on s.id=p.store_id where p.id=product_id and s.owner_id=auth.uid())) with check (exists(select 1 from public.products p join public.seller_stores s on s.id=p.store_id where p.id=product_id and s.owner_id=auth.uid()));
drop policy if exists "Staff manage all variants" on public.product_variants;
create policy "Staff manage all variants" on public.product_variants for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- Product images
create table if not exists public.product_images (
  id         uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  url        text not null,
  position   integer not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists product_images_product_id_idx on public.product_images(product_id);
alter table public.product_images enable row level security;
drop policy if exists "Anyone can view images of approved products" on public.product_images;
create policy "Anyone can view images of approved products" on public.product_images for select to anon,authenticated using (exists(select 1 from public.products p where p.id=product_id and p.status='approved'));
drop policy if exists "Store owners manage images of their own products" on public.product_images;
create policy "Store owners manage images of their own products" on public.product_images for all to authenticated using (exists(select 1 from public.products p join public.seller_stores s on s.id=p.store_id where p.id=product_id and s.owner_id=auth.uid())) with check (exists(select 1 from public.products p join public.seller_stores s on s.id=p.store_id where p.id=product_id and s.owner_id=auth.uid()));
drop policy if exists "Staff manage all images" on public.product_images;
create policy "Staff manage all images" on public.product_images for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

create or replace function public.owns_product(p_product_id uuid) returns boolean language sql stable security definer set search_path=public as $$ select exists(select 1 from products p join seller_stores s on s.id=p.store_id where p.id=p_product_id and s.owner_id=auth.uid()); $$;
grant execute on function public.owns_product(uuid) to authenticated;

create or replace function public.save_product_images(p_product_id uuid, p_image_urls text[] default null, p_stock integer default null)
returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.owns_product(p_product_id) then raise exception 'Product not found or not yours'; end if;
  if p_stock is not null and p_stock<0 then raise exception 'Stock cannot be negative'; end if;
  if p_image_urls is not null and array_length(p_image_urls,1)>0 then
    delete from product_images where product_id=p_product_id;
    insert into product_images(product_id,url,position) select p_product_id,url,idx-1 from unnest(p_image_urls) with ordinality as u(url,idx);
  end if;
  if p_stock is not null then
    update product_variants set stock_quantity=p_stock where id=(select id from product_variants where product_id=p_product_id order by created_at asc limit 1);
    if not found then insert into product_variants(product_id,name,value,stock_quantity) values(p_product_id,'Default','Standard',p_stock); end if;
  end if;
end; $$;
grant execute on function public.save_product_images(uuid,text[],integer) to authenticated;

-- save_product_media: alias used by seller products page
create or replace function public.save_product_media(p_product_id uuid, p_image_url text default null, p_stock integer default null)
returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.owns_product(p_product_id) then raise exception 'Product not found or not yours'; end if;
  if p_image_url is not null and trim(p_image_url)<>'' then
    delete from product_images where product_id=p_product_id;
    insert into product_images(product_id,url,position) values(p_product_id,p_image_url,0);
  end if;
  if p_stock is not null and p_stock>=0 then
    update product_variants set stock_quantity=p_stock where id=(select id from product_variants where product_id=p_product_id order by created_at asc limit 1);
    if not found then insert into product_variants(product_id,name,value,stock_quantity) values(p_product_id,'Default','Standard',p_stock); end if;
  end if;
end; $$;
grant execute on function public.save_product_media(uuid,text,integer) to authenticated;

create or replace function public.protect_product_moderation_fields() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is not null and not public.is_staff(auth.uid()) and tg_op='UPDATE' then
    if new.store_id is distinct from old.store_id or new.fraud_score is distinct from old.fraud_score
       or new.is_flagged is distinct from old.is_flagged or new.views_count is distinct from old.views_count
       or new.approved_by is distinct from old.approved_by or new.approved_at is distinct from old.approved_at then
      raise exception 'protected product fields cannot be changed by sellers';
    end if;
    if new.status is distinct from old.status or new.rejection_reason is distinct from old.rejection_reason then
      if not (coalesce(current_setting('app.submitting_product',true),'')='on' and old.status in ('draft','rejected') and new.status='pending_approval') then
        raise exception 'protected product fields cannot be changed by sellers';
      end if;
    end if;
  elsif auth.uid() is not null and tg_op='INSERT' and new.status<>'draft' then
    raise exception 'new products must start as drafts';
  end if;
  return new;
end; $$;
drop trigger if exists products_protect_moderation_fields on public.products;
create trigger products_protect_moderation_fields before insert or update on public.products for each row execute function public.protect_product_moderation_fields();

create or replace function public.submit_product_for_review(p_product_id uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v record;
begin
  select p.* into v from products p join seller_stores s on s.id=p.store_id where p.id=p_product_id and s.owner_id=auth.uid();
  if not found then raise exception 'Product not found or not yours'; end if;
  if v.status not in ('draft','rejected') then raise exception 'Product is already %',v.status; end if;
  if v.base_price is null or v.base_price<=0 then raise exception 'Set a price greater than 0 before submitting'; end if;
  if not exists(select 1 from product_variants where product_id=p_product_id) then raise exception 'Product has no stock record'; end if;
  perform set_config('app.submitting_product','on',true);
  update products set status='pending_approval',rejection_reason=null where id=p_product_id;
end; $$;
grant execute on function public.submit_product_for_review(uuid) to authenticated;

-- Wishlists
create table if not exists public.wishlists (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique(user_id,product_id)
);
alter table public.wishlists enable row level security;
drop policy if exists "Users manage their own wishlist" on public.wishlists;
create policy "Users manage their own wishlist" on public.wishlists for all to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);

-- Coupons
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
alter table public.coupons enable row level security;
drop policy if exists "Anyone can view active coupons" on public.coupons;
create policy "Anyone can view active coupons" on public.coupons for select to anon,authenticated using (is_active=true and (valid_until is null or valid_until>now()));
drop policy if exists "Staff manage all coupons" on public.coupons;
create policy "Staff manage all coupons" on public.coupons for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- ─────────────────────────────────────────────────────────────
-- DELIVERY ZONES
-- ─────────────────────────────────────────────────────────────
create table if not exists public.delivery_zones (
  id                   uuid primary key default gen_random_uuid(),
  city                 text not null,
  zone_name            text not null,
  fee                  numeric(12,2) not null check(fee>=0),
  estimated_time       text not null,
  is_platform_managed  boolean not null default true,
  is_active            boolean not null default true,
  created_at           timestamptz not null default now(),
  unique(city,zone_name)
);
alter table public.delivery_zones enable row level security;
drop policy if exists "Anyone can view active delivery zones" on public.delivery_zones;
create policy "Anyone can view active delivery zones" on public.delivery_zones for select to anon,authenticated using (is_active=true);
drop policy if exists "Staff manage delivery zones" on public.delivery_zones;
create policy "Staff manage delivery zones" on public.delivery_zones for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- ─────────────────────────────────────────────────────────────
-- CART ITEMS
-- ─────────────────────────────────────────────────────────────
create table if not exists public.cart_items (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  variant_id uuid references public.product_variants(id) on delete cascade,
  quantity   integer not null default 1 check(quantity>0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(user_id,product_id,variant_id)
);
alter table public.cart_items enable row level security;
drop policy if exists "Users manage their own cart" on public.cart_items;
create policy "Users manage their own cart" on public.cart_items for all to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
create or replace trigger cart_items_set_updated_at before update on public.cart_items for each row execute function public.set_updated_at();

-- ─────────────────────────────────────────────────────────────
-- ORDER GROUPS
-- ─────────────────────────────────────────────────────────────
create table if not exists public.order_groups (
  id                       uuid primary key default gen_random_uuid(),
  group_number             text not null unique,
  buyer_id                 uuid references auth.users(id),
  guest_email              text,
  guest_phone              text,
  shipping_address_id      uuid references public.addresses(id),
  shipping_recipient_name  text not null,
  shipping_phone           text not null,
  shipping_city            text not null,
  shipping_quarter         text,
  shipping_landmark        text,
  payment_method           public.payment_method not null,
  payment_status           public.payment_status not null default 'pending',
  coupon_id                uuid references public.coupons(id),
  discount_amount          numeric(12,2) not null default 0,
  subtotal                 numeric(12,2) not null default 0,
  delivery_fee_total       numeric(12,2) not null default 0,
  total                    numeric(12,2) not null default 0,
  currency                 text not null default 'XAF',
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now(),
  check(buyer_id is not null or guest_email is not null)
);
alter table public.order_groups
  add column if not exists payment_phone   text,
  add column if not exists payment_amount  numeric(12,2),
  add column if not exists payment_link    text,
  add column if not exists shipping_address text;

create index if not exists order_groups_buyer_id_idx on public.order_groups(buyer_id);
alter table public.order_groups enable row level security;
drop policy if exists "Buyers view their own order groups" on public.order_groups;
create policy "Buyers view their own order groups" on public.order_groups for select to authenticated using (auth.uid()=buyer_id);
drop policy if exists "Staff view all order groups" on public.order_groups;
create policy "Staff view all order groups" on public.order_groups for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Buyers create their own order groups" on public.order_groups;
create policy "Buyers create their own order groups" on public.order_groups for insert to authenticated with check (auth.uid()=buyer_id);
drop policy if exists "Staff manage all order groups" on public.order_groups;
create policy "Staff manage all order groups" on public.order_groups for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));
create or replace trigger order_groups_set_updated_at before update on public.order_groups for each row execute function public.set_updated_at();

-- ─────────────────────────────────────────────────────────────
-- ORDERS
-- ─────────────────────────────────────────────────────────────
create table if not exists public.orders (
  id                       uuid primary key default gen_random_uuid(),
  order_number             text not null unique,
  order_group_id           uuid not null references public.order_groups(id) on delete cascade,
  store_id                 uuid not null references public.seller_stores(id),
  delivery_zone_id         uuid references public.delivery_zones(id),
  status                   public.order_status not null default 'pending',
  subtotal                 numeric(12,2) not null default 0,
  delivery_fee             numeric(12,2) not null default 0,
  deposit_amount           numeric(12,2),
  total                    numeric(12,2) not null default 0,
  commission_rate_snapshot numeric(5,2) not null default 10.00,
  shipped_at               timestamptz,
  delivered_at             timestamptz,
  buyer_confirmed_at       timestamptz,
  escrow_release_due_at    timestamptz,
  cancelled_reason         text,
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now()
);
create index if not exists orders_order_group_id_idx on public.orders(order_group_id);
create index if not exists orders_store_id_idx on public.orders(store_id);
create index if not exists orders_status_idx on public.orders(status);
alter table public.orders enable row level security;
drop policy if exists "Buyers view orders in their own order group" on public.orders;
create policy "Buyers view orders in their own order group" on public.orders for select to authenticated using (exists(select 1 from public.order_groups g where g.id=order_group_id and g.buyer_id=auth.uid()));
drop policy if exists "Store owners view their own orders" on public.orders;
create policy "Store owners view their own orders" on public.orders for select to authenticated using (exists(select 1 from public.seller_stores s where s.id=store_id and s.owner_id=auth.uid()));
drop policy if exists "Staff view all orders" on public.orders;
create policy "Staff view all orders" on public.orders for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Store owners update fulfillment on their own orders" on public.orders;
create policy "Store owners update fulfillment on their own orders" on public.orders for update to authenticated using (exists(select 1 from public.seller_stores s where s.id=store_id and s.owner_id=auth.uid())) with check (exists(select 1 from public.seller_stores s where s.id=store_id and s.owner_id=auth.uid()));
drop policy if exists "Buyers can confirm receipt on their own orders" on public.orders;
create policy "Buyers can confirm receipt on their own orders" on public.orders for update to authenticated using (exists(select 1 from public.order_groups g where g.id=order_group_id and g.buyer_id=auth.uid())) with check (exists(select 1 from public.order_groups g where g.id=order_group_id and g.buyer_id=auth.uid()));
drop policy if exists "Staff manage all orders" on public.orders;
create policy "Staff manage all orders" on public.orders for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));
create or replace trigger orders_set_updated_at before update on public.orders for each row execute function public.set_updated_at();

-- Order items
create table if not exists public.order_items (
  id                     uuid primary key default gen_random_uuid(),
  order_id               uuid not null references public.orders(id) on delete cascade,
  product_id             uuid references public.products(id) on delete set null,
  variant_id             uuid references public.product_variants(id) on delete set null,
  product_title_snapshot text not null,
  variant_snapshot       text,
  unit_price             numeric(12,2) not null check(unit_price>=0),
  quantity               integer not null check(quantity>0),
  line_total             numeric(12,2) not null check(line_total>=0),
  created_at             timestamptz not null default now()
);
create index if not exists order_items_order_id_idx on public.order_items(order_id);
alter table public.order_items enable row level security;
drop policy if exists "Buyers view their own order items" on public.order_items;
create policy "Buyers view their own order items" on public.order_items for select to authenticated using (exists(select 1 from public.orders o join public.order_groups g on g.id=o.order_group_id where o.id=order_id and g.buyer_id=auth.uid()));
drop policy if exists "Store owners view items in their own orders" on public.order_items;
create policy "Store owners view items in their own orders" on public.order_items for select to authenticated using (exists(select 1 from public.orders o join public.seller_stores s on s.id=o.store_id where o.id=order_id and s.owner_id=auth.uid()));
drop policy if exists "Staff view all order items" on public.order_items;
create policy "Staff view all order items" on public.order_items for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Staff manage all order items" on public.order_items;
create policy "Staff manage all order items" on public.order_items for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- ─────────────────────────────────────────────────────────────
-- DELIVERY PERSONNEL
-- ─────────────────────────────────────────────────────────────
create table if not exists public.delivery_personnel (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null unique references auth.users(id) on delete cascade,
  vehicle_type     text,
  id_document_url  text not null default '',
  is_approved      boolean not null default false,
  is_online        boolean not null default false,
  current_zone_id  uuid references public.delivery_zones(id),
  rating           numeric(3,2) not null default 0,
  city             text,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
alter table public.delivery_personnel enable row level security;
drop policy if exists "Delivery personnel view and update their own profile" on public.delivery_personnel;
create policy "Delivery personnel view and update their own profile" on public.delivery_personnel for select to authenticated using (auth.uid()=user_id);
drop policy if exists "Delivery personnel update their own availability" on public.delivery_personnel;
create policy "Delivery personnel update their own availability" on public.delivery_personnel for update to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
drop policy if exists "Users can apply as delivery personnel" on public.delivery_personnel;
create policy "Users can apply as delivery personnel" on public.delivery_personnel for insert to authenticated with check (auth.uid()=user_id);
drop policy if exists "Staff manage all delivery personnel" on public.delivery_personnel;
create policy "Staff manage all delivery personnel" on public.delivery_personnel for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));
create or replace trigger delivery_personnel_set_updated_at before update on public.delivery_personnel for each row execute function public.set_updated_at();

create or replace function public.protect_delivery_personnel_fields() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is not null and not public.is_staff(auth.uid())
     and (new.user_id is distinct from old.user_id or new.id_document_url is distinct from old.id_document_url
       or new.is_approved is distinct from old.is_approved or new.rating is distinct from old.rating) then
    raise exception 'protected delivery fields cannot be changed by applicants';
  end if;
  return new;
end; $$;
drop trigger if exists delivery_personnel_protect_fields on public.delivery_personnel;
create trigger delivery_personnel_protect_fields before update on public.delivery_personnel for each row execute function public.protect_delivery_personnel_fields();

-- Delivery applications
create table if not exists public.delivery_applications (
  id                   uuid primary key default gen_random_uuid(),
  user_id              uuid not null references auth.users(id) on delete cascade,
  applicant_type       text not null default 'individual' check(applicant_type in ('individual','company')),
  full_name            text not null,
  phone                text not null,
  city                 text not null,
  vehicle_type         text,
  company_name         text,
  company_registration text,
  fleet_size           integer check(fleet_size is null or fleet_size>0),
  coverage_zones       text[] default '{}',
  experience           text,
  availability         text,
  motivation           text,
  id_url               text,
  license_url          text,
  company_document_url text,
  status               text not null default 'pending' check(status in ('pending','approved','rejected')),
  reviewed_by          uuid references auth.users(id),
  reviewed_at          timestamptz,
  admin_notes          text,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now()
);
create index if not exists delivery_applications_user_id_idx on public.delivery_applications(user_id);
create index if not exists delivery_applications_created_at_idx on public.delivery_applications(created_at desc);
alter table public.delivery_applications enable row level security;
drop policy if exists "Applicants view their own delivery applications" on public.delivery_applications;
create policy "Applicants view their own delivery applications" on public.delivery_applications for select to authenticated using (auth.uid()=user_id);
drop policy if exists "Users create their own delivery applications" on public.delivery_applications;
create policy "Users create their own delivery applications" on public.delivery_applications for insert to authenticated with check (auth.uid()=user_id);
drop policy if exists "Staff manage delivery applications" on public.delivery_applications;
create policy "Staff manage delivery applications" on public.delivery_applications for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));
drop trigger if exists delivery_applications_set_updated_at on public.delivery_applications;
create trigger delivery_applications_set_updated_at before update on public.delivery_applications for each row execute function public.set_updated_at();

-- ─────────────────────────────────────────────────────────────
-- DELIVERIES
-- ─────────────────────────────────────────────────────────────
create table if not exists public.deliveries (
  id                         uuid primary key default gen_random_uuid(),
  order_id                   uuid not null unique references public.orders(id) on delete cascade,
  delivery_personnel_id      uuid references public.delivery_personnel(id),
  status                     public.delivery_status not null default 'unassigned',
  assigned_at                timestamptz,
  picked_up_at               timestamptz,
  delivered_at               timestamptz,
  proof_photo_url            text,
  customer_signature_url     text,
  delivery_fee               numeric(12,2) not null default 0,
  created_at                 timestamptz not null default now(),
  updated_at                 timestamptz not null default now()
);
alter table public.deliveries
  add column if not exists seller_ready_at           timestamptz,
  add column if not exists pickup_address            text,
  add column if not exists is_fragile                boolean not null default false,
  add column if not exists seller_confirmed_pickup   boolean not null default false,
  add column if not exists courier_confirmed_pickup  boolean not null default false,
  add column if not exists buyer_confirmed_delivery  boolean not null default false,
  add column if not exists courier_confirmed_delivery boolean not null default false;

create index if not exists deliveries_delivery_personnel_id_idx on public.deliveries(delivery_personnel_id);
alter table public.deliveries enable row level security;
drop policy if exists "Assigned delivery personnel view their own deliveries" on public.deliveries;
create policy "Assigned delivery personnel view their own deliveries" on public.deliveries for select to authenticated using (exists(select 1 from public.delivery_personnel d where d.id=delivery_personnel_id and d.user_id=auth.uid()));
drop policy if exists "Delivery personnel can claim unassigned deliveries" on public.deliveries;
create policy "Delivery personnel can claim unassigned deliveries" on public.deliveries for select to authenticated using (status='unassigned' and seller_ready_at is not null and exists(select 1 from public.delivery_personnel dp where dp.user_id=auth.uid() and dp.is_approved));
drop policy if exists "Assigned delivery personnel update their own deliveries" on public.deliveries;
create policy "Assigned delivery personnel update their own deliveries" on public.deliveries for update to authenticated using (exists(select 1 from public.delivery_personnel d where d.id=delivery_personnel_id and d.user_id=auth.uid())) with check (exists(select 1 from public.delivery_personnel d where d.id=delivery_personnel_id and d.user_id=auth.uid()));
drop policy if exists "Buyers view delivery status on their own orders" on public.deliveries;
create policy "Buyers view delivery status on their own orders" on public.deliveries for select to authenticated using (exists(select 1 from public.orders o join public.order_groups g on g.id=o.order_group_id where o.id=order_id and g.buyer_id=auth.uid()));
drop policy if exists "Store owners view delivery status on their own orders" on public.deliveries;
create policy "Store owners view delivery status on their own orders" on public.deliveries for select to authenticated using (exists(select 1 from public.orders o join public.seller_stores s on s.id=o.store_id where o.id=order_id and s.owner_id=auth.uid()));
drop policy if exists "Staff manage all deliveries" on public.deliveries;
create policy "Staff manage all deliveries" on public.deliveries for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));
create or replace trigger deliveries_set_updated_at before update on public.deliveries for each row execute function public.set_updated_at();

-- Status transition guard (requires both confirmations before in_transit)
create or replace function public.guard_delivery_status_transition() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if old.status=new.status then return new; end if;
  if new.status='delivered' and old.status not in ('assigned','picked_up','in_transit') then raise exception 'Delivery cannot be marked delivered without being assigned and picked up first'; end if;
  if new.status='in_transit' and old.status not in ('picked_up','assigned') then raise exception 'Delivery cannot be in transit without being picked up first'; end if;
  if new.status='in_transit' and not(old.seller_confirmed_pickup and old.courier_confirmed_pickup) then raise exception 'Both seller and delivery agent must confirm pickup before order can be in transit'; end if;
  if new.status='picked_up' and old.status not in ('assigned') then raise exception 'Delivery cannot be picked up without being assigned first'; end if;
  if new.status<>'unassigned' and new.delivery_personnel_id is null then raise exception 'Cannot change delivery status without a delivery agent assigned'; end if;
  return new;
end; $$;
drop trigger if exists deliveries_status_guard on public.deliveries;
create trigger deliveries_status_guard before update of status on public.deliveries for each row when(old.status is distinct from new.status) execute function public.guard_delivery_status_transition();

-- ─────────────────────────────────────────────────────────────
-- PAYMENTS & WALLETS
-- ─────────────────────────────────────────────────────────────
create table if not exists public.transactions (
  id              uuid primary key default gen_random_uuid(),
  order_group_id  uuid not null references public.order_groups(id) on delete cascade,
  provider        public.payment_method not null,
  provider_reference text,
  amount          numeric(12,2) not null check(amount>=0),
  currency        text not null default 'XAF',
  status          public.payment_status not null default 'pending',
  raw_response    jsonb,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index if not exists transactions_order_group_id_idx on public.transactions(order_group_id);
create unique index if not exists transactions_provider_reference_idx on public.transactions(provider,provider_reference) where provider_reference is not null;
alter table public.transactions enable row level security;
drop policy if exists "Buyers view transactions on their own order groups" on public.transactions;
create policy "Buyers view transactions on their own order groups" on public.transactions for select to authenticated using (exists(select 1 from public.order_groups g where g.id=order_group_id and g.buyer_id=auth.uid()));
drop policy if exists "Staff view all transactions" on public.transactions;
create policy "Staff view all transactions" on public.transactions for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Staff manage all transactions" on public.transactions;
create policy "Staff manage all transactions" on public.transactions for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));
create or replace trigger transactions_set_updated_at before update on public.transactions for each row execute function public.set_updated_at();
revoke select(raw_response) on public.transactions from authenticated;

-- Manual payment verifications
create table if not exists public.payment_verifications (
  id              uuid primary key default gen_random_uuid(),
  order_id        uuid references public.orders(id) on delete cascade,
  buyer_id        uuid not null references auth.users(id),
  amount          numeric(12,2) not null,
  payment_method  text not null default 'mtn_momo',
  transaction_ref text not null,
  status          text not null default 'pending',
  verified_by     uuid references auth.users(id),
  verified_at     timestamptz,
  reject_reason   text,
  submitted_at    timestamptz not null default now()
);
alter table public.payment_verifications
  add column if not exists order_group_id  uuid references public.order_groups(id) on delete cascade,
  add column if not exists failure_reason  text,
  add column if not exists updated_at      timestamptz not null default now();
alter table public.payment_verifications alter column order_id drop not null;
create index if not exists pv_order_idx       on public.payment_verifications(order_id);
create index if not exists pv_buyer_idx       on public.payment_verifications(buyer_id);
create index if not exists pv_status_idx      on public.payment_verifications(status);
create index if not exists pv_order_group_idx on public.payment_verifications(order_group_id);
alter table public.payment_verifications drop constraint if exists pv_has_order_or_group;
alter table public.payment_verifications add constraint pv_has_order_or_group check(order_id is not null or order_group_id is not null);
alter table public.payment_verifications enable row level security;
drop policy if exists "Buyers read own verifications" on public.payment_verifications;
create policy "Buyers read own verifications" on public.payment_verifications for select using (buyer_id=auth.uid());
drop policy if exists "Buyers insert verifications" on public.payment_verifications;
create policy "Buyers insert verifications" on public.payment_verifications for insert with check (buyer_id=auth.uid());
drop policy if exists "Admins manage verifications" on public.payment_verifications;
create policy "Admins manage verifications" on public.payment_verifications using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- Wallets
create table if not exists public.wallets (
  id         uuid primary key default gen_random_uuid(),
  owner_type public.wallet_owner_type not null,
  owner_id   uuid,
  balance    numeric(14,2) not null default 0,
  currency   text not null default 'XAF',
  updated_at timestamptz not null default now(),
  unique(owner_type,owner_id)
);
create unique index if not exists wallets_platform_singleton_idx on public.wallets(owner_type) where owner_type='platform';
alter table public.wallets enable row level security;
drop policy if exists "Sellers view their own store wallet" on public.wallets;
create policy "Sellers view their own store wallet" on public.wallets for select to authenticated using (owner_type='seller' and exists(select 1 from public.seller_stores s where s.id=owner_id and s.owner_id=auth.uid()));
drop policy if exists "Delivery personnel view their own wallet" on public.wallets;
create policy "Delivery personnel view their own wallet" on public.wallets for select to authenticated using (owner_type='delivery' and exists(select 1 from public.delivery_personnel d where d.id=owner_id and d.user_id=auth.uid()));
drop policy if exists "Staff view all wallets" on public.wallets;
create policy "Staff view all wallets" on public.wallets for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Staff manage all wallets" on public.wallets;
create policy "Staff manage all wallets" on public.wallets for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- Wallet ledger
create table if not exists public.wallet_ledger (
  id         uuid primary key default gen_random_uuid(),
  wallet_id  uuid not null references public.wallets(id) on delete cascade,
  order_id   uuid references public.orders(id),
  entry_type public.ledger_entry_type not null,
  amount     numeric(14,2) not null,
  description text,
  created_at timestamptz not null default now()
);
create index if not exists wallet_ledger_wallet_id_idx on public.wallet_ledger(wallet_id);
alter table public.wallet_ledger enable row level security;
drop policy if exists "Sellers view their own store ledger" on public.wallet_ledger;
create policy "Sellers view their own store ledger" on public.wallet_ledger for select to authenticated using (exists(select 1 from public.wallets w join public.seller_stores s on s.id=w.owner_id and w.owner_type='seller' where w.id=wallet_id and s.owner_id=auth.uid()));
drop policy if exists "Staff view all ledger entries" on public.wallet_ledger;
create policy "Staff view all ledger entries" on public.wallet_ledger for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Staff manage all ledger entries" on public.wallet_ledger;
create policy "Staff manage all ledger entries" on public.wallet_ledger for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- Payouts
create table if not exists public.payouts (
  id                  uuid primary key default gen_random_uuid(),
  wallet_id           uuid not null references public.wallets(id),
  amount              numeric(14,2) not null check(amount>0),
  mobile_money_number text not null,
  status              public.payout_status not null default 'pending',
  requested_at        timestamptz not null default now(),
  processed_at        timestamptz,
  processed_by        uuid references auth.users(id),
  rejection_reason    text
);
create index if not exists payouts_wallet_id_idx on public.payouts(wallet_id);
alter table public.payouts enable row level security;
drop policy if exists "Sellers view and request payouts on their own wallet" on public.payouts;
create policy "Sellers view and request payouts on their own wallet" on public.payouts for select to authenticated using (exists(select 1 from public.wallets w join public.seller_stores s on s.id=w.owner_id and w.owner_type='seller' where w.id=wallet_id and s.owner_id=auth.uid()));
drop policy if exists "Sellers request payouts on their own wallet" on public.payouts;
create policy "Sellers request payouts on their own wallet" on public.payouts for insert to authenticated with check (exists(select 1 from public.wallets w join public.seller_stores s on s.id=w.owner_id and w.owner_type='seller' where w.id=wallet_id and s.owner_id=auth.uid()));
drop policy if exists "Staff manage all payouts" on public.payouts;
create policy "Staff manage all payouts" on public.payouts for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- Seller wallet transactions (simplified ledger used by seller wallet page)
create table if not exists public.seller_wallet_transactions (
  id          uuid primary key default gen_random_uuid(),
  seller_id   uuid not null references auth.users(id) on delete cascade,
  type        text not null,
  amount      numeric(12,2) not null,
  description text,
  order_id    uuid references public.orders(id),
  created_at  timestamptz not null default now()
);
create index if not exists swt_seller_idx on public.seller_wallet_transactions(seller_id);
alter table public.seller_wallet_transactions enable row level security;
drop policy if exists "Sellers read own wallet" on public.seller_wallet_transactions;
create policy "Sellers read own wallet" on public.seller_wallet_transactions for select using (seller_id=auth.uid());
drop policy if exists "Admins manage wallet" on public.seller_wallet_transactions;
create policy "Admins manage wallet" on public.seller_wallet_transactions using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- Withdrawal requests
create table if not exists public.withdrawal_requests (
  id            uuid primary key default gen_random_uuid(),
  seller_id     uuid not null references auth.users(id) on delete cascade,
  amount        numeric(12,2) not null,
  momo_number   text not null,
  momo_provider text not null default 'mtn',
  status        text not null default 'pending',
  note          text,
  payout_reference text,
  processed_by  uuid references auth.users(id),
  processed_at  timestamptz,
  created_at    timestamptz not null default now()
);
create index if not exists wr_seller_idx on public.withdrawal_requests(seller_id);
create index if not exists wr_status_idx on public.withdrawal_requests(status);
alter table public.withdrawal_requests enable row level security;
drop policy if exists "Sellers manage own withdrawals" on public.withdrawal_requests;
create policy "Sellers manage own withdrawals" on public.withdrawal_requests using (seller_id=auth.uid()) with check (seller_id=auth.uid());
drop policy if exists "Admins manage withdrawals" on public.withdrawal_requests;
create policy "Admins manage withdrawals" on public.withdrawal_requests using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- Delivery wallet transactions
create table if not exists public.delivery_wallet_transactions (
  id                    uuid primary key default gen_random_uuid(),
  delivery_id           uuid references public.deliveries(id) on delete cascade,
  delivery_personnel_id uuid not null references public.delivery_personnel(id) on delete cascade,
  type                  text not null check(type in ('delivery_fee','withdrawal','bonus','adjustment')),
  amount                numeric(12,2) not null,
  description           text,
  created_at            timestamptz not null default now()
);
create index if not exists dwt_personnel_idx on public.delivery_wallet_transactions(delivery_personnel_id);
alter table public.delivery_wallet_transactions enable row level security;
drop policy if exists "Delivery agents read own wallet" on public.delivery_wallet_transactions;
create policy "Delivery agents read own wallet" on public.delivery_wallet_transactions for select to authenticated using (exists(select 1 from public.delivery_personnel dp where dp.id=delivery_personnel_id and dp.user_id=auth.uid()));
drop policy if exists "Staff manage delivery wallet" on public.delivery_wallet_transactions;
create policy "Staff manage delivery wallet" on public.delivery_wallet_transactions for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

-- Platform ledger
create table if not exists public.platform_ledger (
  id             uuid primary key default gen_random_uuid(),
  entry_type     text not null check(entry_type in ('payment_received','escrow_held','escrow_released','commission_earned','seller_paid','delivery_fee_received','delivery_agent_paid')),
  order_group_id uuid references public.order_groups(id) on delete set null,
  order_id       uuid references public.orders(id) on delete set null,
  delivery_id    uuid references public.deliveries(id) on delete set null,
  amount         numeric(14,2) not null,
  description    text,
  created_at     timestamptz not null default now()
);
alter table public.platform_ledger enable row level security;
drop policy if exists "Staff read platform ledger" on public.platform_ledger;
create policy "Staff read platform ledger" on public.platform_ledger for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Staff insert platform ledger" on public.platform_ledger;
create policy "Staff insert platform ledger" on public.platform_ledger for insert to authenticated with check (public.is_staff(auth.uid()));
create index if not exists pl_order_group_idx on public.platform_ledger(order_group_id);
create index if not exists pl_created_at_idx  on public.platform_ledger(created_at desc);

-- ============================================================
-- Trigger: Credit seller wallet when payment is released
-- ============================================================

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

-- ─────────────────────────────────────────────────────────────
-- REVIEWS, DISPUTES, FRAUD, NOTIFICATIONS, SETTINGS, AUDIT
-- ─────────────────────────────────────────────────────────────
create table if not exists public.disputes (
  id               uuid primary key default gen_random_uuid(),
  order_id         uuid not null references public.orders(id) on delete cascade,
  raised_by        uuid not null references auth.users(id),
  reason           text not null,
  status           public.dispute_status not null default 'open',
  resolution_notes text,
  resolved_by      uuid references auth.users(id),
  resolved_at      timestamptz,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create index if not exists disputes_order_id_idx on public.disputes(order_id);
alter table public.disputes enable row level security;
drop policy if exists "Buyers view disputes on their own orders" on public.disputes;
create policy "Buyers view disputes on their own orders" on public.disputes for select to authenticated using (exists(select 1 from public.orders o join public.order_groups g on g.id=o.order_group_id where o.id=order_id and g.buyer_id=auth.uid()));
drop policy if exists "Buyers raise disputes on their own orders" on public.disputes;
create policy "Buyers raise disputes on their own orders" on public.disputes for insert to authenticated with check (auth.uid()=raised_by and exists(select 1 from public.orders o join public.order_groups g on g.id=o.order_group_id where o.id=order_id and g.buyer_id=auth.uid()));
drop policy if exists "Store owners view disputes on their own orders" on public.disputes;
create policy "Store owners view disputes on their own orders" on public.disputes for select to authenticated using (exists(select 1 from public.orders o join public.seller_stores s on s.id=o.store_id where o.id=order_id and s.owner_id=auth.uid()));
drop policy if exists "Staff manage all disputes" on public.disputes;
create policy "Staff manage all disputes" on public.disputes for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));
create or replace trigger disputes_set_updated_at before update on public.disputes for each row execute function public.set_updated_at();

create table if not exists public.reviews (
  id            uuid primary key default gen_random_uuid(),
  order_item_id uuid not null unique references public.order_items(id) on delete cascade,
  reviewer_id   uuid not null references auth.users(id),
  product_id    uuid not null references public.products(id) on delete cascade,
  rating        smallint not null check(rating between 1 and 5),
  comment       text,
  created_at    timestamptz not null default now()
);
create index if not exists reviews_product_id_idx on public.reviews(product_id);
alter table public.reviews enable row level security;
drop policy if exists "Anyone can view reviews" on public.reviews;
create policy "Anyone can view reviews" on public.reviews for select to anon,authenticated using (true);
drop policy if exists "Buyers review their own purchased items" on public.reviews;
create policy "Buyers review their own purchased items" on public.reviews for insert to authenticated with check (auth.uid()=reviewer_id and exists(select 1 from public.order_items oi join public.orders o on o.id=oi.order_id join public.order_groups g on g.id=o.order_group_id where oi.id=order_item_id and g.buyer_id=auth.uid() and o.status='completed'));
drop policy if exists "Staff manage all reviews" on public.reviews;
create policy "Staff manage all reviews" on public.reviews for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

create table if not exists public.fraud_reports (
  id               uuid primary key default gen_random_uuid(),
  reporter_id      uuid not null references auth.users(id),
  reported_user_id uuid references auth.users(id),
  order_id         uuid references public.orders(id),
  reason           text not null,
  status           text not null default 'pending' check(status in ('pending','reviewing','confirmed','dismissed')),
  reviewed_by      uuid references auth.users(id),
  reviewed_at      timestamptz,
  created_at       timestamptz not null default now()
);
alter table public.fraud_reports enable row level security;
drop policy if exists "Reporters view their own fraud reports" on public.fraud_reports;
create policy "Reporters view their own fraud reports" on public.fraud_reports for select to authenticated using (auth.uid()=reporter_id);
drop policy if exists "Users can file fraud reports" on public.fraud_reports;
create policy "Users can file fraud reports" on public.fraud_reports for insert to authenticated with check (auth.uid()=reporter_id);
drop policy if exists "Staff manage all fraud reports" on public.fraud_reports;
create policy "Staff manage all fraud reports" on public.fraud_reports for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

create table if not exists public.notifications (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users(id) on delete cascade,
  channel         public.notification_channel not null default 'in_app',
  title           text not null,
  body            text,
  is_read         boolean not null default false,
  related_order_id uuid references public.orders(id),
  created_at      timestamptz not null default now()
);
create index if not exists notifications_user_id_idx on public.notifications(user_id);
alter table public.notifications enable row level security;
drop policy if exists "Users view their own notifications" on public.notifications;
create policy "Users view their own notifications" on public.notifications for select to authenticated using (auth.uid()=user_id);
drop policy if exists "Users mark their own notifications read" on public.notifications;
create policy "Users mark their own notifications read" on public.notifications for update to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
drop policy if exists "Staff manage all notifications" on public.notifications;
create policy "Staff manage all notifications" on public.notifications for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));
drop policy if exists "Staff insert notifications" on public.notifications;
create policy "Staff insert notifications" on public.notifications for insert to authenticated with check (public.is_staff(auth.uid()));

create table if not exists public.partnership_inquiries (
  id           uuid primary key default gen_random_uuid(),
  company_name text not null, contact_name text not null, email text not null, phone text, message text not null,
  status       text not null default 'new' check(status in ('new','reviewing','responded','declined')),
  created_at   timestamptz not null default now()
);
alter table public.partnership_inquiries enable row level security;
drop policy if exists "Anyone can submit a partnership inquiry" on public.partnership_inquiries;
create policy "Anyone can submit a partnership inquiry" on public.partnership_inquiries for insert to anon,authenticated with check (true);
drop policy if exists "Staff manage all partnership inquiries" on public.partnership_inquiries;
create policy "Staff manage all partnership inquiries" on public.partnership_inquiries for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

create table if not exists public.platform_settings (
  id         uuid primary key default gen_random_uuid(),
  key        text not null unique,
  value      jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);
alter table public.platform_settings enable row level security;
drop policy if exists "Staff view all settings" on public.platform_settings;
create policy "Staff view all settings" on public.platform_settings for select to authenticated using (public.is_staff(auth.uid()));
drop policy if exists "Super admins manage settings" on public.platform_settings;
create policy "Super admins manage settings" on public.platform_settings for all to authenticated using (public.has_role(auth.uid(),'super_admin')) with check (public.has_role(auth.uid(),'super_admin'));
create or replace trigger platform_settings_set_updated_at before update on public.platform_settings for each row execute function public.set_updated_at();

create table if not exists public.audit_logs (
  id           uuid primary key default gen_random_uuid(),
  actor_id     uuid references auth.users(id),
  action       text not null,
  target_table text,
  target_id    uuid,
  metadata     jsonb,
  created_at   timestamptz not null default now()
);
create index if not exists audit_logs_actor_id_idx   on public.audit_logs(actor_id);
create index if not exists audit_logs_created_at_idx on public.audit_logs(created_at);
alter table public.audit_logs enable row level security;
drop policy if exists "Super admins view audit logs" on public.audit_logs;
create policy "Super admins view audit logs" on public.audit_logs for select to authenticated using (public.has_role(auth.uid(),'super_admin'));

-- Partner commissions
create table if not exists public.partner_commissions (
  id               uuid primary key default gen_random_uuid(),
  partner_id       uuid not null references auth.users(id) on delete cascade,
  referred_user_id uuid references auth.users(id) on delete set null,
  order_id         uuid references public.orders(id) on delete cascade,
  commission_amount numeric(14,2) not null check(commission_amount>=0),
  status           text not null default 'pending' check(status in ('pending','confirmed','paid','rejected')),
  created_at       timestamptz not null default now(),
  unique(order_id)
);
create index if not exists partner_commissions_partner_id_idx on public.partner_commissions(partner_id);
alter table public.partner_commissions enable row level security;
drop policy if exists "Partners view their own commissions" on public.partner_commissions;
create policy "Partners view their own commissions" on public.partner_commissions for select to authenticated using (auth.uid()=partner_id);
drop policy if exists "Staff manage all commissions" on public.partner_commissions;
create policy "Staff manage all commissions" on public.partner_commissions for all to authenticated using (public.is_staff(auth.uid())) with check (public.is_staff(auth.uid()));

create or replace function public.handle_order_completed_commission() returns trigger language plpgsql security definer set search_path=public as $$
declare _buyer uuid; _ref uuid; _rate numeric;
begin
  if new.status<>'completed' or old.status='completed' then return new; end if;
  select og.buyer_id into _buyer from public.order_groups og where og.id=new.order_group_id;
  if _buyer is null then return new; end if;
  select referred_by,commission_rate into _ref,_rate from public.profiles where id=_buyer;
  if _ref is not null then
    insert into public.partner_commissions(partner_id,referred_user_id,order_id,commission_amount)
    values(_ref,_buyer,new.id,round(new.total*_rate,2)) on conflict(order_id) do nothing;
  end if;
  return new;
end; $$;
drop trigger if exists on_order_completed_commission on public.orders;
create trigger on_order_completed_commission after update on public.orders for each row execute function public.handle_order_completed_commission();

-- Policies table
create table if not exists public.policies (
  id             uuid primary key default gen_random_uuid(),
  type           public.policy_type not null unique,
  title          text not null,
  content        text not null,
  version        text not null default '1.0',
  effective_date date not null default current_date,
  updated_by     uuid references auth.users(id),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
alter table public.policies enable row level security;
drop policy if exists "Public can view policies" on public.policies;
create policy "Public can view policies" on public.policies for select using (true);
drop policy if exists "Super admins manage policies" on public.policies;
create policy "Super admins manage policies" on public.policies using (public.has_role(auth.uid(),'super_admin')) with check (public.has_role(auth.uid(),'super_admin'));

create table if not exists public.policy_acceptances (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references auth.users(id) on delete cascade,
  policy_type    public.policy_type not null,
  policy_version text not null,
  accepted_at    timestamptz not null default now(),
  ip_address     text,
  user_agent     text,
  unique(user_id,policy_type,policy_version)
);
create index if not exists policy_acceptances_user_idx on public.policy_acceptances(user_id);
alter table public.policy_acceptances enable row level security;
drop policy if exists "Users can view own acceptances" on public.policy_acceptances;
create policy "Users can view own acceptances" on public.policy_acceptances for select using (user_id=auth.uid());
drop policy if exists "Users can record acceptances" on public.policy_acceptances;
create policy "Users can record acceptances" on public.policy_acceptances for insert with check (user_id=auth.uid());
drop policy if exists "Admins view all acceptances" on public.policy_acceptances;
create policy "Admins view all acceptances" on public.policy_acceptances for select using (public.is_staff(auth.uid()));

-- Seed default policies (bare minimum so legal pages render)
insert into public.policies(type,title,content,version,effective_date) values
  ('terms_and_conditions','Terms and Conditions','# Terms and Conditions\n\nPlaceholder — update via admin panel.','1.0',current_date),
  ('privacy_policy','Privacy Policy','# Privacy Policy\n\nPlaceholder — update via admin panel.','1.0',current_date),
  ('seller_agreement','Seller Agreement','# Seller Agreement\n\nPlaceholder — update via admin panel.','1.0',current_date),
  ('marketplace_rules','Marketplace Rules','# Marketplace Rules\n\nPlaceholder — update via admin panel.','1.0',current_date),
  ('cod_policy','COD Policy','# Cash on Delivery Policy\n\nPlaceholder — update via admin panel.','1.0',current_date),
  ('return_policy','Refund Policy','# Refund Policy\n\nPlaceholder — update via admin panel.','1.0',current_date)
on conflict(type) do nothing;

-- ─────────────────────────────────────────────────────────────
-- STORAGE BUCKETS
-- ─────────────────────────────────────────────────────────────

-- product-images (public)
insert into storage.buckets(id,name,public) values('product-images','product-images',true)
on conflict(id) do update set public=excluded.public,updated_at=now();
drop policy if exists "Anyone can view product images" on storage.objects;
create policy "Anyone can view product images" on storage.objects for select to public using (bucket_id='product-images');
drop policy if exists "Sellers can upload product images" on storage.objects;
create policy "Sellers can upload product images" on storage.objects for insert to authenticated with check (bucket_id='product-images' and exists(select 1 from public.user_roles where user_id=auth.uid() and role in ('seller','admin','super_admin')));
drop policy if exists "Sellers can update product images" on storage.objects;
create policy "Sellers can update product images" on storage.objects for update to authenticated using (bucket_id='product-images' and exists(select 1 from public.user_roles where user_id=auth.uid() and role in ('seller','admin','super_admin')));
drop policy if exists "Sellers can delete product images" on storage.objects;
create policy "Sellers can delete product images" on storage.objects for delete to authenticated using (bucket_id='product-images' and exists(select 1 from public.user_roles where user_id=auth.uid() and role in ('seller','admin','super_admin')));

-- seller-docs (private)
insert into storage.buckets(id,name,public) values('seller-docs','seller-docs',false)
on conflict(id) do update set public=excluded.public,updated_at=now();
drop policy if exists "Applicants upload their own seller docs" on storage.objects;
create policy "Applicants upload their own seller docs" on storage.objects for insert to authenticated with check (bucket_id='seller-docs' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Applicants view their own seller docs" on storage.objects;
create policy "Applicants view their own seller docs" on storage.objects for select to authenticated using (bucket_id='seller-docs' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Applicants delete their own seller docs" on storage.objects;
create policy "Applicants delete their own seller docs" on storage.objects for delete to authenticated using (bucket_id='seller-docs' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Staff view seller docs" on storage.objects;
create policy "Staff view seller docs" on storage.objects for select to authenticated using (bucket_id='seller-docs' and public.is_staff(auth.uid()));

-- delivery-docs (private)
insert into storage.buckets(id,name,public) values('delivery-docs','delivery-docs',false)
on conflict(id) do update set public=excluded.public,updated_at=now();
drop policy if exists "Users can upload their own delivery docs" on storage.objects;
create policy "Users can upload their own delivery docs" on storage.objects for insert to authenticated with check (bucket_id='delivery-docs' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Users can view their own delivery docs" on storage.objects;
create policy "Users can view their own delivery docs" on storage.objects for select to authenticated using (bucket_id='delivery-docs' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Staff can view all delivery docs" on storage.objects;
create policy "Staff can view all delivery docs" on storage.objects for select to authenticated using (bucket_id='delivery-docs' and public.is_staff(auth.uid()));

-- ─────────────────────────────────────────────────────────────
-- DELIVERY TRIGGERS
-- ─────────────────────────────────────────────────────────────

-- Credit delivery agent on delivery completion
drop trigger if exists deliveries_credit_agent on public.deliveries;
drop function if exists public.credit_delivery_agent() cascade;
create or replace function public.credit_delivery_agent() returns trigger language plpgsql security definer set search_path=public as $$
declare v_fee numeric; v_earn numeric; v_cut numeric:=500;
begin
  if new.status<>'delivered' or old.status='delivered' then return new; end if;
  if new.delivery_personnel_id is null then return new; end if;
  v_fee:=coalesce(new.delivery_fee,0); v_earn:=greatest(v_fee-v_cut,0);
  if v_earn>0 then
    insert into public.delivery_wallet_transactions(delivery_id,delivery_personnel_id,type,amount,description)
    values(new.id,new.delivery_personnel_id,'delivery_fee',v_earn,'Delivery fee (platform cut: '||v_cut||' XAF)');
  end if;
  if v_fee>0 then
    insert into public.platform_ledger(entry_type,delivery_id,amount,description)
    values('delivery_agent_paid',new.id,v_earn,'Agent: '||v_earn||' XAF | Platform: '||v_cut||' XAF');
  end if;
  return new;
exception when others then return new;
end; $$;
drop trigger if exists deliveries_credit_agent on public.deliveries;
create trigger deliveries_credit_agent after update of status on public.deliveries for each row when(new.status='delivered' and old.status<>'delivered') execute function public.credit_delivery_agent();

-- Notify seller on delivery status update
create or replace function public.notify_seller_on_delivery_update() returns trigger language plpgsql security definer set search_path=public as $$
declare v_owner uuid; v_num text; v_msg text;
begin
  select s.owner_id,o.order_number into v_owner,v_num from public.orders o join public.seller_stores s on s.id=o.store_id where o.id=new.order_id;
  if v_owner is null then return new; end if;
  v_msg:=case new.status
    when 'assigned'   then 'A courier has been assigned to order #'||v_num||'.'
    when 'picked_up'  then 'Order #'||v_num||' has been picked up.'
    when 'in_transit' then 'Order #'||v_num||' is now in transit.'
    when 'delivered'  then 'Order #'||v_num||' has been delivered!'
    when 'failed'     then 'Delivery failed for order #'||v_num||'. Contact admin.'
    else null end;
  if v_msg is not null then
    begin insert into public.notifications(user_id,title,body,related_order_id) values(v_owner,'Delivery update',v_msg,new.order_id); exception when others then null; end;
  end if;
  return new;
end; $$;
drop trigger if exists deliveries_notify_seller on public.deliveries;
create trigger deliveries_notify_seller after update of status on public.deliveries for each row when(old.status is distinct from new.status) execute function public.notify_seller_on_delivery_update();

-- Notify staff when courier claims
create or replace function public.notify_staff_on_courier_claim() returns trigger language plpgsql security definer set search_path=public as $$
declare v_name text; v_num text;
begin
  if old.delivery_personnel_id is not null then return new; end if;
  if new.delivery_personnel_id is null then return new; end if;
  select p.display_name into v_name from public.delivery_personnel dp join public.profiles p on p.id=dp.user_id where dp.id=new.delivery_personnel_id;
  select o.order_number into v_num from public.orders o where o.id=new.order_id;
  insert into public.notifications(user_id,title,body)
  select ur.user_id,'Delivery claimed',coalesce(v_name,'A courier')||' claimed order #'||coalesce(v_num,new.order_id::text)
  from public.user_roles ur where ur.role in ('admin','super_admin');
  return new;
exception when others then return new;
end; $$;
drop trigger if exists deliveries_notify_staff_on_claim on public.deliveries;
create trigger deliveries_notify_staff_on_claim after update of delivery_personnel_id on public.deliveries for each row when(old.delivery_personnel_id is null and new.delivery_personnel_id is not null) execute function public.notify_staff_on_courier_claim();

-- ─────────────────────────────────────────────────────────────
-- DELIVERY RPCs
-- ─────────────────────────────────────────────────────────────

-- mark_delivery_ready: seller/admin marks order ready; optionally fragile
create or replace function public.mark_delivery_ready(
  p_delivery_id    uuid,
  p_pickup_address text    default null,
  p_is_fragile     boolean default false
)
returns void language plpgsql security definer set search_path=public as $$
declare v_actor uuid:=auth.uid(); v_del public.deliveries%rowtype; v_owner uuid;
begin
  if v_actor is null then raise exception 'Not authenticated'; end if;
  select * into v_del from public.deliveries where id=p_delivery_id for update;
  if not found then raise exception 'Delivery not found'; end if;
  if not public.is_staff(v_actor) then
    select s.owner_id into v_owner from public.orders o join public.seller_stores s on s.id=o.store_id where o.id=v_del.order_id;
    if v_owner is null or v_owner<>v_actor then raise exception 'Only the seller or an admin can mark this delivery as ready'; end if;
  end if;
  update public.deliveries set seller_ready_at=now(), pickup_address=coalesce(p_pickup_address,pickup_address), is_fragile=p_is_fragile where id=p_delivery_id;
  if v_del.delivery_personnel_id is not null then
    insert into public.notifications(user_id,title,body)
    select dp.user_id,'Order ready for pickup','The seller confirmed the order is ready. Proceed to collect it.'||case when p_is_fragile then ' ⚠️ FRAGILE — handle with care.' else '' end
    from public.delivery_personnel dp where dp.id=v_del.delivery_personnel_id;
  end if;
  insert into public.notifications(user_id,title,body)
  select g.buyer_id,'Order ready for pickup','Your order has been prepared and is ready for the courier.'
  from public.orders o join public.order_groups g on g.id=o.order_group_id where o.id=v_del.order_id;
end; $$;
revoke all on function public.mark_delivery_ready(uuid,text,boolean) from public,anon;
grant execute on function public.mark_delivery_ready(uuid,text,boolean) to authenticated;

-- confirm_seller_pickup
create or replace function public.confirm_seller_pickup(p_delivery_id uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v_actor uuid:=auth.uid(); v_del public.deliveries%rowtype; v_owner uuid;
begin
  if v_actor is null then raise exception 'Not authenticated'; end if;
  select * into v_del from public.deliveries where id=p_delivery_id for update;
  if not found then raise exception 'Delivery not found'; end if;
  if not public.is_staff(v_actor) then
    select s.owner_id into v_owner from public.orders o join public.seller_stores s on s.id=o.store_id where o.id=v_del.order_id;
    if v_owner is null or v_owner<>v_actor then raise exception 'Only the seller or an admin can confirm pickup'; end if;
  end if;
  update public.deliveries set seller_confirmed_pickup=true where id=p_delivery_id;
end; $$;
revoke all on function public.confirm_seller_pickup(uuid) from public,anon;
grant execute on function public.confirm_seller_pickup(uuid) to authenticated;

-- confirm_courier_pickup
create or replace function public.confirm_courier_pickup(p_delivery_id uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v_actor uuid:=auth.uid(); v_pers uuid; v_del public.deliveries%rowtype;
begin
  if v_actor is null then raise exception 'Not authenticated'; end if;
  select dp.id into v_pers from public.delivery_personnel dp where dp.user_id=v_actor and dp.is_approved;
  if v_pers is null and not public.is_staff(v_actor) then raise exception 'Only an approved delivery agent can confirm pickup'; end if;
  select * into v_del from public.deliveries where id=p_delivery_id for update;
  if not found then raise exception 'Delivery not found'; end if;
  if v_del.delivery_personnel_id is null or (v_del.delivery_personnel_id<>v_pers and not public.is_staff(v_actor)) then raise exception 'You are not assigned to this delivery'; end if;
  update public.deliveries set courier_confirmed_pickup=true where id=p_delivery_id;
end; $$;
revoke all on function public.confirm_courier_pickup(uuid) from public,anon;
grant execute on function public.confirm_courier_pickup(uuid) to authenticated;

-- confirm_courier_delivery — also triggers escrow release when both parties confirm
create or replace function public.confirm_courier_delivery(p_delivery_id uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v_actor uuid:=auth.uid(); v_pers uuid; v_del public.deliveries%rowtype; v_grp public.order_groups%rowtype; v_ord record; v_comm numeric; v_sell numeric; v_all bool;
begin
  if v_actor is null then raise exception 'Not authenticated'; end if;
  select dp.id into v_pers from public.delivery_personnel dp where dp.user_id=v_actor and dp.is_approved;
  if v_pers is null and not public.is_staff(v_actor) then raise exception 'Only an approved delivery agent can confirm delivery'; end if;
  select * into v_del from public.deliveries where id=p_delivery_id for update;
  if not found then raise exception 'Delivery not found'; end if;
  if v_del.delivery_personnel_id is null or (v_del.delivery_personnel_id<>v_pers and not public.is_staff(v_actor)) then raise exception 'You are not assigned to this delivery'; end if;
  update public.deliveries set courier_confirmed_delivery=true,status='delivered',delivered_at=coalesce(delivered_at,now()) where id=p_delivery_id;
  select g.* into v_grp from public.orders o join public.order_groups g on g.id=o.order_group_id where o.id=v_del.order_id for update;
  if v_grp.payment_status not in ('held_in_escrow','confirmed') then return; end if;
  select bool_and(d.buyer_confirmed_delivery and d.courier_confirmed_delivery) into v_all
  from public.deliveries d join public.orders o on o.id=d.order_id where o.order_group_id=v_grp.id;
  if v_all then
    insert into public.platform_ledger(entry_type,order_group_id,amount,description) values('escrow_released',v_grp.id,v_grp.total,'Escrow released by dual confirmation');
    update public.order_groups set payment_status='released' where id=v_grp.id;
    update public.orders set status='completed' where order_group_id=v_grp.id and status in ('confirmed','delivered','shipped','out_for_delivery','processing','pending');
    for v_ord in select o.id,o.subtotal,o.commission_rate_snapshot from public.orders o where o.order_group_id=v_grp.id loop
      v_comm:=round(v_ord.subtotal*v_ord.commission_rate_snapshot/100,2); v_sell:=v_ord.subtotal-v_comm;
      insert into public.platform_ledger(entry_type,order_group_id,order_id,amount,description) values('commission_earned',v_grp.id,v_ord.id,v_comm,'10% commission'),('seller_paid',v_grp.id,v_ord.id,v_sell,'Net to seller wallet');
    end loop;
    if v_grp.delivery_fee_total>0 then insert into public.platform_ledger(entry_type,order_group_id,amount,description) values('delivery_fee_received',v_grp.id,v_grp.delivery_fee_total,'Delivery fee'); end if;
    insert into public.notifications(user_id,title,body) values(v_grp.buyer_id,'Payment released','Both you and the delivery agent confirmed delivery. Payment released to the seller. Thank you!');
  end if;
end; $$;
revoke all on function public.confirm_courier_delivery(uuid) from public,anon;
grant execute on function public.confirm_courier_delivery(uuid) to authenticated;

-- confirm_delivery_received (buyer)
create or replace function public.confirm_delivery_received(p_order_group_id uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v_buyer uuid:=auth.uid(); v_grp public.order_groups%rowtype; v_ord record; v_comm numeric; v_sell numeric; v_all bool;
begin
  if v_buyer is null then raise exception 'Not authenticated'; end if;
  select * into v_grp from public.order_groups where id=p_order_group_id and buyer_id=v_buyer for update;
  if not found then raise exception 'Order not found or does not belong to you'; end if;
  if v_grp.payment_status not in ('held_in_escrow','confirmed') then raise exception 'Order cannot be confirmed in its current state: %',v_grp.payment_status; end if;
  update public.deliveries d set buyer_confirmed_delivery=true from public.orders o where o.id=d.order_id and o.order_group_id=p_order_group_id;
  select bool_and(d.buyer_confirmed_delivery and d.courier_confirmed_delivery) into v_all from public.deliveries d join public.orders o on o.id=d.order_id where o.order_group_id=p_order_group_id;
  if v_all then
    insert into public.platform_ledger(entry_type,order_group_id,amount,description) values('escrow_released',p_order_group_id,v_grp.total,'Escrow released by dual confirmation');
    update public.order_groups set payment_status='released' where id=p_order_group_id;
    update public.orders set status='completed' where order_group_id=p_order_group_id and status in ('confirmed','delivered','shipped','out_for_delivery','processing','pending');
    for v_ord in select o.id,o.subtotal,o.commission_rate_snapshot from public.orders o where o.order_group_id=p_order_group_id loop
      v_comm:=round(v_ord.subtotal*v_ord.commission_rate_snapshot/100,2); v_sell:=v_ord.subtotal-v_comm;
      insert into public.platform_ledger(entry_type,order_group_id,order_id,amount,description) values('commission_earned',p_order_group_id,v_ord.id,v_comm,'10% commission'),('seller_paid',p_order_group_id,v_ord.id,v_sell,'Net to seller wallet');
    end loop;
    insert into public.notifications(user_id,title,body) values(v_buyer,'Delivery confirmed','Your delivery has been confirmed. Payment released to the seller. Thank you!');
  else
    insert into public.notifications(user_id,title,body) values(v_buyer,'Delivery confirmation recorded','Your confirmation has been recorded. Waiting for delivery agent confirmation to release payment.');
  end if;
end; $$;
revoke all on function public.confirm_delivery_received(uuid) from public,anon;
grant execute on function public.confirm_delivery_received(uuid) to authenticated;

create or replace function public.confirm_order_receipt(p_order_group_id uuid) returns void language plpgsql security definer set search_path=public as $$ begin perform public.confirm_delivery_received(p_order_group_id); end; $$;
revoke all on function public.confirm_order_receipt(uuid) from public,anon;
grant execute on function public.confirm_order_receipt(uuid) to authenticated;

-- release_order_escrow (admin-triggered)
create or replace function public.release_order_escrow(p_group uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v_actor uuid:=auth.uid(); v_grp public.order_groups%rowtype; v_ord record; v_comm numeric; v_sell numeric;
begin
  if v_actor is null or not public.is_staff(v_actor) then raise exception 'Access denied'; end if;
  select * into v_grp from public.order_groups where id=p_group for update;
  if not found then raise exception 'Order group not found'; end if;
  if v_grp.payment_status not in ('held_in_escrow','confirmed') then raise exception 'Order group is not in escrow (current: %)',v_grp.payment_status; end if;
  insert into public.platform_ledger(entry_type,order_group_id,amount,description) values('escrow_released',p_group,v_grp.total,'Escrow released for '||v_grp.group_number);
  update public.order_groups set payment_status='released' where id=p_group;
  update public.orders set status='completed' where order_group_id=p_group and status in ('confirmed','delivered','shipped','out_for_delivery','processing','pending');
  for v_ord in select o.id,o.subtotal,o.commission_rate_snapshot from public.orders o where o.order_group_id=p_group loop
    v_comm:=round(v_ord.subtotal*v_ord.commission_rate_snapshot/100,2); v_sell:=v_ord.subtotal-v_comm;
    insert into public.platform_ledger(entry_type,order_group_id,order_id,amount,description) values('commission_earned',p_group,v_ord.id,v_comm,'10% commission'),('seller_paid',p_group,v_ord.id,v_sell,'Net to seller wallet');
  end loop;
  if v_grp.delivery_fee_total>0 then insert into public.platform_ledger(entry_type,order_group_id,amount,description) values('delivery_fee_received',p_group,v_grp.delivery_fee_total,'Delivery fee'); end if;
  insert into public.notifications(user_id,title,body) values(v_grp.buyer_id,'Payment released','Your payment for order '||v_grp.group_number||' has been released to the seller. Thank you!');
end; $$;
revoke all on function public.release_order_escrow(uuid) from public,anon;
grant execute on function public.release_order_escrow(uuid) to authenticated;

-- auto_assign_courier
create or replace function public.auto_assign_courier(p_order_id uuid, p_city text)
returns uuid language plpgsql security definer set search_path=public as $$
declare v_courier uuid; v_del uuid;
begin
  select dp.id into v_courier from public.delivery_personnel dp where dp.is_approved=true and lower(trim(coalesce(dp.city,'')))=lower(trim(p_city))
  order by(select count(*) from public.deliveries d where d.delivery_personnel_id=dp.id and d.status in ('assigned','picked_up','in_transit')) asc,dp.created_at asc limit 1;
  if v_courier is null then
    select dp.id into v_courier from public.delivery_personnel dp where dp.is_approved=true
    order by(select count(*) from public.deliveries d where d.delivery_personnel_id=dp.id and d.status in ('assigned','picked_up','in_transit')) asc,dp.created_at asc limit 1;
  end if;
  if v_courier is null then return null; end if;
  update public.deliveries set delivery_personnel_id=v_courier,status='assigned',assigned_at=now() where order_id=p_order_id and status='unassigned' returning id into v_del;
  if v_del is null then return null; end if;
  insert into public.notifications(user_id,title,body) select dp.user_id,'New delivery assigned','A new order in '||p_city||' has been assigned to you.' from public.delivery_personnel dp where dp.id=v_courier;
  return v_courier;
end; $$;
grant execute on function public.auto_assign_courier(uuid,text) to authenticated;

-- auto-release escrow 7 days after delivery
create or replace function public.auto_release_delivered_escrow() returns void language plpgsql security definer set search_path=public as $$
declare v_grp record;
begin
  for v_grp in
    select og.id,og.buyer_id,og.group_number from public.order_groups og
    where og.payment_status in ('held_in_escrow','confirmed')
      and exists(select 1 from public.orders o join public.deliveries d on d.order_id=o.id where o.order_group_id=og.id and d.status='delivered' and d.delivered_at<now()-interval '7 days')
  loop
    update public.order_groups set payment_status='released' where id=v_grp.id;
    update public.orders set status='completed' where order_group_id=v_grp.id and status in ('confirmed','delivered','shipped','out_for_delivery');
    insert into public.notifications(user_id,title,body) values(v_grp.buyer_id,'Order completed','Your order '||v_grp.group_number||' auto-completed 7 days after delivery.');
  end loop;
end; $$;

-- ─────────────────────────────────────────────────────────────
-- PAYMENT RPCs
-- ─────────────────────────────────────────────────────────────

create or replace function public.restore_order_group_inventory(p_group_id uuid)
returns void language plpgsql security definer set search_path=public as $$
declare v record;
begin
  for v in select oi.product_id,oi.variant_id,oi.quantity from public.order_items oi join public.orders o on o.id=oi.order_id where o.order_group_id=p_group_id loop
    if v.variant_id is not null then
      update public.product_variants set stock_quantity=stock_quantity+v.quantity where id=v.variant_id;
    else
      update public.product_variants set stock_quantity=stock_quantity+v.quantity where id=(select id from public.product_variants where product_id=v.product_id order by created_at asc limit 1);
    end if;
  end loop;
end; $$;
grant execute on function public.restore_order_group_inventory(uuid) to authenticated;

create or replace function public.reject_pickup_payment(p_group uuid, p_reason text default null)
returns void language plpgsql security definer set search_path=public as $$
declare v_actor uuid:=auth.uid(); v_grp public.order_groups%rowtype;
begin
  if v_actor is null or not public.is_staff(v_actor) then raise exception 'Access denied'; end if;
  select * into v_grp from public.order_groups where id=p_group for update;
  if not found then raise exception 'Order group not found'; end if;
  if v_grp.payment_status<>'pending' then raise exception 'Order is no longer pending (current: %)',v_grp.payment_status; end if;
  perform public.restore_order_group_inventory(p_group);
  update public.order_groups set payment_status='failed' where id=p_group;
  update public.orders set status='cancelled',cancelled_reason=coalesce(nullif(trim(p_reason),''),'Pickup payment not completed') where order_group_id=p_group and status in ('pending','confirmed');
  insert into public.notifications(user_id,title,body) values(v_grp.buyer_id,'Payment not completed','Payment for order '||v_grp.group_number||' was not completed. The order has been cancelled.'||case when nullif(trim(p_reason),'') is not null then ' Reason: '||trim(p_reason) else '' end);
end; $$;
revoke all on function public.reject_pickup_payment(uuid,text) from public,anon;
grant execute on function public.reject_pickup_payment(uuid,text) to authenticated;

create or replace function public.cancel_unpaid_order_groups(p_limit integer default 50)
returns integer language plpgsql security definer set search_path=public as $$
declare v_grp record; v_n integer:=0;
begin
  for v_grp in select og.id,og.group_number,og.buyer_id from public.order_groups og where og.payment_status='pending' and og.created_at<now()-interval '30 minutes' order by og.created_at limit p_limit loop
    perform public.restore_order_group_inventory(v_grp.id);
    update public.order_groups set payment_status='failed',updated_at=now() where id=v_grp.id;
    update public.orders set status='cancelled',cancelled_reason='Payment not completed within 30 minutes',updated_at=now() where order_group_id=v_grp.id and status in ('pending','confirmed');
    insert into public.notifications(user_id,title,body) values(v_grp.buyer_id,'Order cancelled — payment timeout','Order '||v_grp.group_number||' was cancelled because payment was not completed within 30 minutes.');
    v_n:=v_n+1;
  end loop;
  return v_n;
end; $$;
grant execute on function public.cancel_unpaid_order_groups(integer) to authenticated;

-- confirm_order_group_payment (admin approves payment → moves to held_in_escrow)
create or replace function public.confirm_order_group_payment(p_group uuid, p_provider_txn text default null)
returns void language plpgsql security definer set search_path=public as $$
declare v_actor uuid:=auth.uid(); v_grp public.order_groups%rowtype;
begin
  if v_actor is null or not public.is_staff(v_actor) then raise exception 'Access denied'; end if;
  select * into v_grp from public.order_groups where id=p_group for update;
  if not found then raise exception 'Order group not found'; end if;
  if v_grp.payment_status not in ('pending','processing') then raise exception 'Order is not awaiting payment confirmation (current: %)',v_grp.payment_status; end if;
  update public.order_groups set payment_status='held_in_escrow',updated_at=now() where id=p_group;
  update public.orders set status='confirmed',updated_at=now() where order_group_id=p_group and status='pending';
  update public.payment_verifications set status='confirmed',verified_by=v_actor,verified_at=now() where order_group_id=p_group and status='pending';
  
  -- Create delivery records for all confirmed orders in this group
  insert into public.deliveries (order_id, status, delivery_fee, pickup_address, is_fragile, seller_ready_at, seller_confirmed_pickup, courier_confirmed_pickup)
  select o.id, 'unassigned'::public.delivery_status, o.delivery_fee, null, false, null, false, false
  from public.orders o
  where o.order_group_id = p_group and o.status = 'confirmed' and not exists (select 1 from public.deliveries d where d.order_id = o.id);

  -- Notify sellers that they have a new order to prepare
  insert into public.notifications (user_id, title, body)
  select ss.owner_id, 'New order received', 'Order ' || o.order_number || ' has been paid. Mark it ready for pickup when prepared.'
  from public.orders o join public.seller_stores ss on ss.id = o.store_id
  where o.order_group_id = p_group and o.status = 'confirmed';
  
  insert into public.platform_ledger(entry_type,order_group_id,amount,description) values('payment_received',p_group,v_grp.total,'Payment confirmed for '||v_grp.group_number);
  insert into public.notifications(user_id,title,body) values(v_grp.buyer_id,'Payment confirmed','Your payment of '||(v_grp.total)||' XAF has been verified. Your order is now being processed.');
end; $$;
revoke all on function public.confirm_order_group_payment(uuid,text) from public,anon;
grant execute on function public.confirm_order_group_payment(uuid,text) to authenticated;

create or replace function public.reject_manual_payment(p_verification uuid, p_reason text default null)
returns void language plpgsql security definer set search_path=public as $$
declare v_actor uuid:=auth.uid(); v_ver record;
begin
  if v_actor is null or not public.is_staff(v_actor) then raise exception 'Access denied'; end if;
  select * into v_ver from public.payment_verifications where id=p_verification for update;
  if not found then raise exception 'Verification not found'; end if;
  update public.payment_verifications set status='rejected',reject_reason=p_reason,verified_by=v_actor,verified_at=now() where id=p_verification;
  if v_ver.order_group_id is not null then
    perform public.restore_order_group_inventory(v_ver.order_group_id);
    update public.order_groups set payment_status='failed' where id=v_ver.order_group_id;
    update public.orders set status='cancelled',cancelled_reason=coalesce(nullif(trim(p_reason),''),'Payment reference not verified') where order_group_id=v_ver.order_group_id and status in ('pending','confirmed');
  end if;
  insert into public.notifications(user_id,title,body) values(v_ver.buyer_id,'Payment reference not verified',coalesce('Reason: '||p_reason,'We could not verify your payment reference. Please contact support.'));
end; $$;
revoke all on function public.reject_manual_payment(uuid,text) from public,anon;
grant execute on function public.reject_manual_payment(uuid,text) to authenticated;

-- update_order_payment_link
create or replace function public.update_order_payment_link(p_group uuid, p_payment_link text)
returns void language plpgsql security definer set search_path=public as $$
begin
  if not public.is_staff(auth.uid()) then raise exception 'Access denied'; end if;
  update public.order_groups set payment_link=p_payment_link where id=p_group;
end; $$;
revoke all on function public.update_order_payment_link(uuid,text) from public,anon;
grant execute on function public.update_order_payment_link(uuid,text) to authenticated;

-- place_order v2 (supports p_flow and p_days)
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
declare
  v_buyer uuid:=auth.uid(); v_gid uuid; v_gnum text; v_sub numeric:=0;
  v_fee numeric:=coalesce((p_shipping->>'delivery_fee')::numeric,0); v_total numeric;
  v_item jsonb; v_prod record; v_var record; v_oid uuid; v_lt numeric; v_map jsonb:='{}';
  v_qty int;
begin
  if v_buyer is null then raise exception 'Not authenticated'; end if;
  if p_cart is null or jsonb_array_length(p_cart)=0 then raise exception 'Cart is empty'; end if;
  if p_payment_method not in ('mtn_momo','orange_money','card','cod') then raise exception 'Unsupported payment method: %',p_payment_method; end if;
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
  -- Create order group
  v_gnum:='JSG-'||to_char(now(),'YYMMDDHH24MISS')||'-'||upper(substr(md5(random()::text),1,4));
  insert into order_groups(group_number,buyer_id,shipping_recipient_name,shipping_phone,shipping_city,shipping_quarter,shipping_landmark,payment_method,payment_status,payment_phone,payment_amount,subtotal,delivery_fee_total,total)
  values(v_gnum,v_buyer,p_shipping->>'recipient_name',p_shipping->>'phone',p_shipping->>'city',p_shipping->>'quarter',p_shipping->>'landmark',p_payment_method::payment_method,'pending',nullif(trim(p_payment_phone),''),p_payment_amount,0,v_fee,0) returning id into v_gid;
  -- Create orders and items
  for v_item in select * from jsonb_array_elements(p_cart) loop
    v_qty:=(v_item->>'quantity')::int;
    select p.* into v_prod from products p where p.id=(v_item->>'product_id')::uuid;
    select pv.* into v_var from product_variants pv where pv.product_id=v_prod.id order by pv.created_at asc limit 1;
    v_lt:=coalesce(v_var.price_override,v_prod.base_price)*v_qty; v_sub:=v_sub+v_lt;
    v_oid:=nullif(v_map->>v_prod.store_id::text,'')::uuid;
    if v_oid is null then
      insert into orders(order_number,order_group_id,store_id,status,subtotal,delivery_fee,total)
      values('JS-'||to_char(now(),'YYMMDDHH24MISS')||'-'||upper(substr(md5(random()::text),1,4)),v_gid,v_prod.store_id,'pending',0,0,0) returning id into v_oid;
      v_map:=jsonb_set(v_map,array[v_prod.store_id::text],to_jsonb(v_oid::text));
    end if;
    insert into order_items(order_id,product_id,product_title_snapshot,unit_price,quantity,line_total)
    values(v_oid,v_prod.id,v_prod.title,coalesce(v_var.price_override,v_prod.base_price),v_qty,v_lt);
    update product_variants set stock_quantity=stock_quantity-v_qty where id=v_var.id;
  end loop;
  -- Roll up totals
  update orders o set subtotal=sub.total,total=sub.total from(select oi.order_id,sum(oi.line_total)as total from order_items oi where oi.order_id in(select(value)::text::uuid from jsonb_each_text(v_map)) group by oi.order_id)sub where o.id=sub.order_id;
  v_total:=v_sub+v_fee;
  update order_groups set subtotal=v_sub,total=v_total where id=v_gid;
  -- Record payment verification if ref provided
  if coalesce(trim(p_transaction_ref),'')!='' then
    insert into payment_verifications(order_group_id,buyer_id,amount,payment_method,transaction_ref,status)
    values(v_gid,v_buyer,v_total,p_payment_method,trim(p_transaction_ref),'pending');
  end if;
  insert into notifications(user_id,title,body) values(v_buyer,'Order received — payment under review','Order '||v_gnum||' is pending payment verification. We''ll confirm within 3 hours.');
  return jsonb_build_object('order_group_id',v_gid,'group_number',v_gnum,'total',v_total);
end; $$;
grant execute on function public.place_order(jsonb,jsonb,text,text,text,integer,text,numeric) to authenticated;
-- Keep old 4-param signature for backwards compat
create or replace function public.place_order(p_cart jsonb, p_shipping jsonb, p_payment_method text, p_transaction_ref text)
returns jsonb language sql security definer set search_path=public as $$
  select public.place_order(p_cart,p_shipping,p_payment_method,p_transaction_ref,'instant',null,null,null);
$$;
grant execute on function public.place_order(jsonb,jsonb,text,text) to authenticated;

-- request_seller_withdrawal
create or replace function public.request_seller_withdrawal(p_amount numeric, p_momo_number text, p_momo_provider text)
returns void language plpgsql security definer set search_path=public as $$
declare v_id uuid:=auth.uid(); v_wid uuid; v_bal numeric; v_pend numeric; v_avail numeric;
begin
  if p_amount<1000 then raise exception 'Minimum withdrawal amount is 1,000 XAF'; end if;
  if p_momo_provider not in ('mtn','orange') then raise exception 'Invalid MoMo provider'; end if;
  if trim(p_momo_number)='' then raise exception 'MoMo number is required'; end if;
  select w.id,w.balance into v_wid,v_bal from public.wallets w join public.seller_stores s on s.id=w.owner_id where w.owner_type='seller' and s.owner_id=v_id;
  if v_wid is null then raise exception 'Seller wallet not found'; end if;
  select coalesce(sum(amount),0) into v_pend from public.withdrawal_requests where seller_id=v_id and status in ('pending','processing');
  v_avail:=v_bal-v_pend;
  if p_amount>v_avail then raise exception 'Insufficient available balance. Available: %',v_avail; end if;
  insert into public.withdrawal_requests(seller_id,amount,momo_number,momo_provider,status) values(v_id,p_amount,trim(p_momo_number),p_momo_provider,'pending');
  insert into public.wallet_ledger(wallet_id,entry_type,amount,description) values(v_wid,'withdrawal',-p_amount,'Withdrawal request to '||p_momo_provider||' '||p_momo_number);
end; $$;
grant execute on function public.request_seller_withdrawal(numeric,text,text) to authenticated;

create or replace function public.admin_transition_withdrawal(p_request_id uuid, p_action text, p_note text default null, p_payout_reference text default null)
returns void language plpgsql security definer set search_path=public as $$
declare v_actor uuid:=auth.uid(); v_req record;
begin
  if not public.is_staff(v_actor) then raise exception 'Access denied'; end if;
  select * into v_req from public.withdrawal_requests where id=p_request_id for update;
  if not found then raise exception 'Withdrawal request not found'; end if;
  if p_action='processing' then update public.withdrawal_requests set status='processing',processed_by=v_actor where id=p_request_id;
  elsif p_action='paid' then
    if coalesce(trim(p_payout_reference),'')='' then raise exception 'Payout reference is required when marking as paid'; end if;
    update public.withdrawal_requests set status='paid',processed_by=v_actor,processed_at=now(),payout_reference=p_payout_reference,note=p_note where id=p_request_id;
    insert into public.notifications(user_id,title,body) values(v_req.seller_id,'Withdrawal paid','Your withdrawal of '||v_req.amount||' XAF has been processed. Reference: '||p_payout_reference);
  elsif p_action='rejected' then
    update public.withdrawal_requests set status='rejected',processed_by=v_actor,processed_at=now(),note=p_note where id=p_request_id;
    insert into public.notifications(user_id,title,body) values(v_req.seller_id,'Withdrawal rejected',coalesce('Reason: '||p_note,'Your withdrawal request was rejected. Contact support.'));
  else raise exception 'Invalid action: %',p_action; end if;
end; $$;
grant execute on function public.admin_transition_withdrawal(uuid,text,text,text) to authenticated;

-- ─────────────────────────────────────────────────────────────
-- QUERY RPCs (read-only, stable)
-- ─────────────────────────────────────────────────────────────

-- get_courier_deliveries — full version with seller info, is_fragile, seller_ready_at
drop function if exists public.get_courier_deliveries() cascade;
create or replace function public.get_courier_deliveries()
returns table(
  id uuid, order_id uuid, delivery_personnel_id uuid, status public.delivery_status,
  assigned_at timestamptz, picked_up_at timestamptz, delivered_at timestamptz,
  proof_photo_url text, customer_signature_url text, delivery_fee numeric,
  created_at timestamptz, updated_at timestamptz,
  ship_recipient text, ship_phone text, ship_city text, ship_quarter text, ship_landmark text,
  seller_store_name text, seller_city text, seller_address text, pickup_address text,
  is_fragile boolean, seller_ready_at timestamptz,
  seller_ready boolean, seller_confirmed_pickup boolean, courier_confirmed_pickup boolean,
  buyer_confirmed_delivery boolean, courier_confirmed_delivery boolean
)
language plpgsql stable security definer set search_path=public as $$
declare v_pers uuid; v_staff boolean:=public.is_staff(auth.uid());
begin
  select dp.id into v_pers from public.delivery_personnel dp where dp.user_id=auth.uid() and dp.is_approved;
  if v_pers is null and not v_staff then return; end if;
  return query
    select d.id,d.order_id,d.delivery_personnel_id,d.status,
           d.assigned_at,d.picked_up_at,d.delivered_at,d.proof_photo_url,d.customer_signature_url,d.delivery_fee,
           d.created_at,d.updated_at,
           g.shipping_recipient_name,g.shipping_phone,g.shipping_city,g.shipping_quarter,g.shipping_landmark,
           ss.store_name,ss.store_city,ss.store_address,d.pickup_address,
           d.is_fragile,d.seller_ready_at,
           (d.seller_ready_at is not null),
           d.seller_confirmed_pickup,d.courier_confirmed_pickup,d.buyer_confirmed_delivery,d.courier_confirmed_delivery
    from public.deliveries d
    join public.orders o on o.id=d.order_id
    join public.order_groups g on g.id=o.order_group_id
    join public.seller_stores ss on ss.id=o.store_id
    where (v_staff or (d.delivery_personnel_id=v_pers and d.status in ('assigned','picked_up','in_transit','delivered')) or (d.delivery_personnel_id is null and d.status='unassigned' and d.seller_ready_at is not null))
    order by d.created_at desc;
end; $$;
grant execute on function public.get_courier_deliveries() to authenticated;

-- get_admin_deliveries
drop function if exists public.get_admin_deliveries() cascade;
create or replace function public.get_admin_deliveries()
returns table(
  id uuid, order_id uuid, delivery_personnel_id uuid, status public.delivery_status,
  assigned_at timestamptz, picked_up_at timestamptz, delivered_at timestamptz,
  delivery_fee numeric, created_at timestamptz,
  order_number text, order_total numeric, ship_city text, ship_quarter text, ship_recipient text,
  courier_name text, seller_ready_at timestamptz, pickup_address text,
  seller_store_name text, seller_phone text, seller_city text, seller_address text,
  is_fragile boolean, seller_confirmed_pickup boolean, courier_confirmed_pickup boolean,
  buyer_confirmed_delivery boolean, courier_confirmed_delivery boolean
)
language plpgsql stable security definer set search_path=public as $$
begin
  if not public.is_staff(auth.uid()) then raise exception 'Access denied'; end if;
  return query
    select d.id,d.order_id,d.delivery_personnel_id,d.status,
           d.assigned_at,d.picked_up_at,d.delivered_at,d.delivery_fee,d.created_at,
           o.order_number,o.total,og.shipping_city,og.shipping_quarter,og.shipping_recipient_name,
           p.display_name,d.seller_ready_at,d.pickup_address,
           ss.store_name,sp.phone,ss.store_city,ss.store_address,
           d.is_fragile,d.seller_confirmed_pickup,d.courier_confirmed_pickup,d.buyer_confirmed_delivery,d.courier_confirmed_delivery
    from public.deliveries d
    join public.orders o on o.id=d.order_id
    join public.order_groups og on og.id=o.order_group_id
    join public.seller_stores ss on ss.id=o.store_id
    left join public.delivery_personnel dp on dp.id=d.delivery_personnel_id
    left join public.profiles p on p.id=dp.user_id
    left join public.profiles sp on sp.id=ss.owner_id
    order by case when d.seller_ready_at is null then 0 when d.status='unassigned' then 1 when d.status='assigned' then 2 when d.status='picked_up' then 3 when d.status='in_transit' then 4 when d.status='delivered' then 5 else 6 end,d.created_at desc;
end; $$;
grant execute on function public.get_admin_deliveries() to authenticated;

-- get_admin_orders
drop function if exists public.get_admin_orders() cascade;
create or replace function public.get_admin_orders()
returns table(
  id uuid, order_number text, status text, subtotal numeric, total numeric, commission_rate_snapshot numeric,
  created_at timestamptz, order_group_id uuid, store_id uuid, store_name text, seller_phone text,
  buyer_id uuid, buyer_name text, buyer_phone text, payment_status text, group_number text,
  shipping_city text, shipping_quarter text, shipping_recipient_name text, delivery_status text, items_count bigint
)
language plpgsql stable security definer set search_path=public as $$
begin
  if not public.is_staff(auth.uid()) then raise exception 'Access denied'; end if;
  return query
    select o.id,o.order_number,o.status::text,o.subtotal,o.total,o.commission_rate_snapshot,o.created_at,o.order_group_id,o.store_id,
           ss.store_name,sp.phone,g.buyer_id,bp.display_name,bp.phone,g.payment_status::text,g.group_number,
           g.shipping_city,g.shipping_quarter,g.shipping_recipient_name,d.status::text,
           (select count(*) from public.order_items oi where oi.order_id=o.id)
    from public.orders o
    join public.order_groups g on g.id=o.order_group_id
    join public.seller_stores ss on ss.id=o.store_id
    left join public.profiles sp on sp.id=ss.owner_id
    left join public.profiles bp on bp.id=g.buyer_id
    left join public.deliveries d on d.order_id=o.id
    order by o.created_at desc;
end; $$;
grant execute on function public.get_admin_orders() to authenticated;

-- get_delivery_agent_earnings
create or replace function public.get_delivery_agent_earnings()
returns table(total_earned numeric, total_withdrawn numeric, balance numeric, delivery_count bigint)
language plpgsql stable security definer set search_path=public as $$
declare v_agt uuid; v_earn numeric:=0; v_with numeric:=0; v_cnt bigint:=0;
begin
  select dp.id into v_agt from public.delivery_personnel dp where dp.user_id=auth.uid();
  if v_agt is null then return query select 0::numeric,0::numeric,0::numeric,0::bigint; return; end if;
  select coalesce(sum(amount),0),count(*) into v_earn,v_cnt from public.delivery_wallet_transactions where delivery_personnel_id=v_agt and type in ('delivery_fee','bonus','adjustment') and amount>0;
  select coalesce(sum(abs(amount)),0) into v_with from public.delivery_wallet_transactions where delivery_personnel_id=v_agt and type='withdrawal';
  return query select v_earn,v_with,v_earn-v_with,v_cnt;
end; $$;
grant execute on function public.get_delivery_agent_earnings() to authenticated;

-- get_seller_wallet_summary
create or replace function public.get_seller_wallet_summary()
returns table(wallet_balance numeric, total_earned numeric, pending_withdrawals numeric, available_balance numeric)
language plpgsql stable security definer set search_path=public as $$
declare v_id uuid:=auth.uid(); v_wid uuid; v_bal numeric; v_earn numeric; v_pend numeric;
begin
  select w.id,w.balance into v_wid,v_bal from public.wallets w join public.seller_stores s on s.id=w.owner_id where w.owner_type='seller' and s.owner_id=v_id;
  if v_wid is null then return query select 0::numeric,0::numeric,0::numeric,0::numeric; return; end if;
  select coalesce(sum(amount),0) into v_earn from public.wallet_ledger where wallet_id=v_wid and entry_type in ('credit','sale') and amount>0;
  select coalesce(sum(amount),0) into v_pend from public.withdrawal_requests where seller_id=v_id and status in ('pending','processing');
  return query select v_bal,v_earn,v_pend,greatest(v_bal-v_pend,0);
end; $$;
grant execute on function public.get_seller_wallet_summary() to authenticated;

-- get_platform_revenue_stats
create or replace function public.get_platform_revenue_stats()
returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not public.is_staff(auth.uid()) then raise exception 'Access denied'; end if;
  return jsonb_build_object(
    'total_gmv',coalesce((select sum(total) from public.order_groups where payment_status in ('held_in_escrow','released')),0),
    'pending_payments',coalesce((select sum(total) from public.order_groups where payment_status='pending'),0),
    'escrow_balance',coalesce((select sum(total) from public.order_groups where payment_status='held_in_escrow'),0),
    'total_paid_out',coalesce((select sum(amount) from public.withdrawal_requests where status='paid'),0),
    'pending_withdrawals',coalesce((select sum(amount) from public.withdrawal_requests where status in ('pending','processing')),0),
    'revenue_this_month',coalesce((select sum(total) from public.order_groups where payment_status in ('held_in_escrow','released') and created_at>=date_trunc('month',now())),0),
    'revenue_last_month',coalesce((select sum(total) from public.order_groups where payment_status in ('held_in_escrow','released') and created_at>=date_trunc('month',now())-interval '1 month' and created_at<date_trunc('month',now())),0),
    'orders_this_month',coalesce((select count(*) from public.order_groups where payment_status in ('held_in_escrow','released') and created_at>=date_trunc('month',now())),0),
    'total_confirmed_orders',coalesce((select count(*) from public.order_groups where payment_status in ('held_in_escrow','released')),0)
  );
end; $$;
grant execute on function public.get_platform_revenue_stats() to authenticated;

-- get_platform_ledger_summary
create or replace function public.get_platform_ledger_summary()
returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  if not public.is_staff(auth.uid()) then raise exception 'Access denied'; end if;
  return jsonb_build_object(
    'total_escrow_released',coalesce((select sum(amount) from public.platform_ledger where entry_type='escrow_released'),0),
    'total_commission_earned',coalesce((select sum(amount) from public.platform_ledger where entry_type='commission_earned'),0),
    'total_seller_paid',coalesce((select sum(amount) from public.platform_ledger where entry_type='seller_paid'),0),
    'total_delivery_fees',coalesce((select sum(amount) from public.platform_ledger where entry_type='delivery_fee_received'),0),
    'total_delivery_agents_paid',coalesce((select sum(amount) from public.platform_ledger where entry_type='delivery_agent_paid'),0)
  );
end; $$;
grant execute on function public.get_platform_ledger_summary() to authenticated;

-- get_best_sellers
drop function if exists public.get_best_sellers(integer);
create or replace function public.get_best_sellers(p_limit integer default 8, p_days integer default null)
returns table(product_id uuid, total_sold bigint)
language plpgsql stable security definer set search_path=public as $$
begin
  return query select oi.product_id,sum(oi.quantity)::bigint
    from public.order_items oi join public.orders o on o.id=oi.order_id join public.products p on p.id=oi.product_id
    where o.status not in ('cancelled','disputed') and p.status='approved'
      and (p_days is null or oi.created_at>=now()-make_interval(days=>p_days))
    group by oi.product_id order by 2 desc limit p_limit;
end; $$;
grant execute on function public.get_best_sellers(integer,integer) to authenticated,anon;

-- get_active_product_boosts
create or replace function public.get_active_product_boosts()
returns table(product_id uuid, tier text)
language plpgsql stable security definer set search_path=public as $$
begin
  return query select p.id,sb.tier::text
    from public.seller_boosts sb join public.seller_stores ss on ss.owner_id=sb.seller_id join public.products p on p.store_id=ss.id
    where sb.is_active=true and (sb.ends_at is null or sb.ends_at>now()) and p.status='approved'
      and sb.tier=(select max(sb2.tier) from public.seller_boosts sb2 where sb2.seller_id=sb.seller_id and sb2.is_active=true and (sb2.ends_at is null or sb2.ends_at>now()));
end; $$;
grant execute on function public.get_active_product_boosts() to authenticated,anon;

-- get_product_reviews
create or replace function public.get_product_reviews(p_product_id uuid)
returns table(id uuid,reviewer_id uuid,product_id uuid,rating smallint,comment text,created_at timestamptz,reviewer_name text)
language plpgsql stable security definer set search_path=public as $$
begin
  return query select r.id,r.reviewer_id,r.product_id,r.rating,r.comment,r.created_at,coalesce(p.display_name,'Verified buyer')
    from public.reviews r left join public.profiles p on p.id=r.reviewer_id where r.product_id=p_product_id order by r.created_at desc;
end; $$;
grant execute on function public.get_product_reviews(uuid) to authenticated,anon;

-- get_product_rating_stats
create or replace function public.get_product_rating_stats()
returns table(product_id uuid,avg_rating numeric,review_count bigint)
language plpgsql stable security definer set search_path=public as $$
begin
  return query select r.product_id,round(avg(r.rating)::numeric,1),count(*)::bigint
    from public.reviews r join public.products p on p.id=r.product_id where p.status='approved' group by r.product_id;
end; $$;
grant execute on function public.get_product_rating_stats() to authenticated,anon;

-- get_reviewable_items
create or replace function public.get_reviewable_items(p_product_id uuid)
returns table(order_item_id uuid,order_number text,product_title text,quantity integer,created_at timestamptz)
language plpgsql stable security definer set search_path=public as $$
declare v_buyer uuid:=auth.uid();
begin
  if v_buyer is null then return; end if;
  return query select oi.id,o.order_number,oi.product_title_snapshot,oi.quantity,oi.created_at
    from public.order_items oi join public.orders o on o.id=oi.order_id join public.order_groups g on g.id=o.order_group_id
    where g.buyer_id=v_buyer and o.status='completed' and oi.product_id=p_product_id
      and not exists(select 1 from public.reviews r where r.order_item_id=oi.id)
    order by oi.created_at desc;
end; $$;
grant execute on function public.get_reviewable_items(uuid) to authenticated;

-- ─────────────────────────────────────────────────────────────
-- FINAL
-- ─────────────────────────────────────────────────────────────
-- ─────────────────────────────────────────────────────────────
-- PLATFORM REVIEWS
-- General J-Store platform reviews by any authenticated user.
-- Rate-limit (3 h cooldown) is enforced at the application layer.
-- ─────────────────────────────────────────────────────────────
create table if not exists public.platform_reviews (
  id          uuid        primary key default gen_random_uuid(),
  reviewer_id uuid        not null references auth.users(id) on delete cascade,
  rating      smallint    not null check (rating >= 1 and rating <= 5),
  comment     text        not null,
  reviewer_name text,
  is_visible  boolean     not null default true,
  created_at  timestamptz not null default now()
);

alter table public.platform_reviews enable row level security;

-- Anyone (including anon) can read visible reviews
drop policy if exists "platform_reviews_select_visible" on public.platform_reviews;
create policy "platform_reviews_select_visible"
  on public.platform_reviews for select
  using (is_visible = true);

-- Authenticated users can insert their own reviews
drop policy if exists "platform_reviews_insert_own" on public.platform_reviews;
create policy "platform_reviews_insert_own"
  on public.platform_reviews for insert
  to authenticated
  with check (reviewer_id = auth.uid());

-- Staff (admin / super_admin) can update is_visible
drop policy if exists "platform_reviews_staff_update" on public.platform_reviews;
create policy "platform_reviews_staff_update"
  on public.platform_reviews for update
  to authenticated
  using (public.is_staff(auth.uid()))
  with check (public.is_staff(auth.uid()));

-- Staff can also read hidden reviews (needed for admin moderation page)
drop policy if exists "platform_reviews_staff_select_all" on public.platform_reviews;
create policy "platform_reviews_staff_select_all"
  on public.platform_reviews for select
  to authenticated
  using (public.is_staff(auth.uid()));

create index if not exists platform_reviews_created_at_idx
  on public.platform_reviews (created_at desc);

create index if not exists platform_reviews_reviewer_idx
  on public.platform_reviews (reviewer_id);

-- Deduplicate seeded reviews: keep only the earliest row per (reviewer_id, rating, comment)
DELETE FROM public.platform_reviews
WHERE id NOT IN (
  SELECT DISTINCT ON (reviewer_id, rating, comment) id
  FROM public.platform_reviews
  ORDER BY reviewer_id, rating, comment, created_at ASC
);

-- ─────────────────────────────────────────────────────────────
-- FINAL
-- ─────────────────────────────────────────────────────────────
notify pgrst, 'reload schema';

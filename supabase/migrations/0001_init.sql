-- ترحيل 0001: الجداول الأساسية لدكان (المرحلة 1 — الإدارة).
-- يُطبَّق من لوحة تحكم Supabase (محرر SQL) أو عبر Supabase CLI بعد إنشاء المشروع.
-- لا يُنشئ هذا الملف أي مشروع؛ الهيكل جاهز للربط لاحقاً فقط.
-- العملة: ريال يمني (YER). المبالغ numeric(12,2)، والكميات numeric(12,3).

-- يلزم تفعيل pgcrypto للمعرّفات (أو تُمرَّر المعرّفات من التطبيق).
create extension if not exists pgcrypto;

-- التصنيفات
create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

-- المنتجات
create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  category_id uuid references public.categories (id) on delete set null,
  name text not null,
  price_yer numeric(12, 2) not null check (price_yer >= 0),
  barcode text not null default '',
  unit text not null default 'قطعة',
  stock numeric(12, 3) not null default 0 check (stock >= 0),
  low_stock_threshold numeric(12, 3) not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create index if not exists products_name_idx on public.products (name);
create index if not exists products_barcode_idx on public.products (barcode);
create index if not exists products_category_idx on public.products (category_id);

-- الزبائن
create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text not null default '',
  notes text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists customers_name_idx on public.customers (name);
create index if not exists customers_phone_idx on public.customers (phone);

-- المبيعات (فاتورة واحدة لكل عملية بيع)
create table if not exists public.sales (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid references public.customers (id) on delete set null,
  type text not null check (type in ('cash', 'credit')),
  total_yer numeric(12, 2) not null check (total_yer >= 0),
  paid_yer numeric(12, 2) not null check (paid_yer >= 0),
  created_at timestamptz not null default now()
);
create index if not exists sales_created_idx on public.sales (created_at desc);
create index if not exists sales_customer_idx on public.sales (customer_id);

-- أصناف الفاتورة (سعر لحظة البيع محفوظ كنسخة)
create table if not exists public.sale_items (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.sales (id) on delete cascade,
  product_id uuid references public.products (id) on delete set null,
  qty numeric(12, 3) not null check (qty > 0),
  price_snapshot numeric(12, 2) not null check (price_snapshot >= 0)
);
create index if not exists sale_items_sale_idx on public.sale_items (sale_id);
create index if not exists sale_items_product_idx on public.sale_items (product_id);

-- دفتر الديون: كل دين وكل تسديد حركة ترفع الرصيد أو تخفضه
create table if not exists public.debt_ledger (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers (id) on delete cascade,
  sale_id uuid references public.sales (id) on delete set null,
  kind text not null check (kind in ('debt', 'payment')),
  amount_yer numeric(12, 2) not null check (amount_yer > 0),
  balance_after numeric(12, 2) not null,
  created_at timestamptz not null default now()
);
create index if not exists debt_customer_idx on public.debt_ledger (customer_id, created_at desc);
create index if not exists debt_sale_idx on public.debt_ledger (sale_id);

-- ============================================================
-- أمان الصفوف (RLS): صاحب الدكان (المستخدم المسجّل) يدير كل شيء.
-- لا وصول عام أو مجهول لأي جدول.
-- ============================================================
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.customers enable row level security;
alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.debt_ledger enable row level security;

-- سياسة واحدة لكل جدول: كل العمليات للمستخدمين المسجّلين فقط.
create policy "owner_all_categories" on public.categories
  for all to authenticated using (true) with check (true);
create policy "owner_all_products" on public.products
  for all to authenticated using (true) with check (true);
create policy "owner_all_customers" on public.customers
  for all to authenticated using (true) with check (true);
create policy "owner_all_sales" on public.sales
  for all to authenticated using (true) with check (true);
create policy "owner_all_sale_items" on public.sale_items
  for all to authenticated using (true) with check (true);
create policy "owner_all_debt_ledger" on public.debt_ledger
  for all to authenticated using (true) with check (true);

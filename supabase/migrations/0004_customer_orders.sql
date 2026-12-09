-- ترحيل 0004: طلبات الزبائن عن بُعد (المرحلة 7).
-- جداول orders وorder_items + قراءة عامة للكتالوج + إدخال مجهول
-- للطلبات وتسجيل الزبون الذاتي.
-- يُطبَّق بعد 0001–0003 من محرر SQL في لوحة تحكم Supabase أو عبر CLI.
-- لا يُنشئ هذا الملف أي مشروع ولا يُطبَّق على المشروع الحي من هنا؛
-- يطبّقه سالم من لوحة التحكم بعد مراجعته (انظر docs/phase-7-orders.md).
-- لا يعدّل هذا الترحيل 0001 ولا 0002 ولا 0003.
--
-- ⚠️ حدود أمنية مقصودة في هذا الترحيل (مفصّلة في docs/phase-7-orders.md):
-- 1. القراءة العامة للكتالوج تعرض كل أعمدة products بما فيها
--    cost_price (سعر الشراء) — معلومات المحل التجارية مكشوفة
--    لأي جهاز. الخطوة اللاحقة: عرض (view) بلا cost_price.
-- 2. الزبون بلا حساب Supabase Auth، فقراءة «طلباتي» تتم بفلترة
--    رقم الجوال من التطبيق، وأي شخص يعرف رقم جوال زبون يستطيع
--    نظرياً قراءة طلباته. الخطوة اللاحقة: حسابات Auth للزبائن.
-- 3. سياسات المالك على orders/customers تسمح بصفوف owner_id
--    الفارغة (المنشأة مجهولاً من أجهزة الزبائن) — تطبيق أحادي
--    الدكان (مالك واحد) فلا دكان آخر يقرؤها عملياً.

-- ============================================================
-- 1. جداول الطلبات
-- ============================================================
create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid references public.customers (id) on delete set null,
  customer_name text not null,
  customer_phone text not null default '',
  method text not null check (method in ('delivery', 'pickup', 'credit')),
  address text not null default '',
  status text not null default 'pending'
    check (status in ('pending', 'confirmed', 'ready', 'delivered', 'cancelled')),
  total_yer numeric(12, 2) not null check (total_yer >= 0),
  owner_id uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists orders_phone_idx on public.orders (customer_phone);
create index if not exists orders_status_idx on public.orders (status);
create index if not exists orders_created_idx on public.orders (created_at desc);

create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders (id) on delete cascade,
  product_id uuid references public.products (id) on delete set null,
  qty numeric(12, 3) not null check (qty > 0),
  price_snapshot numeric(12, 2) not null check (price_snapshot >= 0)
);
create index if not exists order_items_order_idx on public.order_items (order_id);

alter table public.orders enable row level security;
alter table public.order_items enable row level security;

-- منح الدور المجهول (anon) ما تحتاجه السياسات أدناه؛ فالسياسات
-- وحدها لا تكفي بلا منح على مستوى الجدول (0002 منح authenticated فقط).
grant select on public.products, public.categories to anon;
grant select, insert on public.orders, public.order_items to anon;
grant insert on public.customers to anon;

-- ============================================================
-- 2. الكتالوج عام للقراءة
-- المنتجات وأسعارها معلومات المحل العامة، فيقرأها أي جهاز
-- (حتى بلا حساب) لتصفح الزبون من جواله.
-- ============================================================
create policy "public_read_products" on public.products
  for select to anon using (true);
create policy "public_read_categories" on public.categories
  for select to anon using (true);

-- ============================================================
-- 3. الطلبات: إنشاء وقراءة للمجهول، وكل العمليات للمالك
-- ============================================================
-- أي جهاز ينشئ طلباً (الزبون بلا حساب Supabase Auth)، فيُسمح
-- للمجهول بالإدخال فقط بحالة قيد الانتظار ومبالغ سليمة.
create policy "anon_insert_orders" on public.orders
  for insert to anon
  with check (
    status = 'pending'
    and method in ('delivery', 'pickup', 'credit')
    and total_yer >= 0
    and char_length(customer_phone) > 0
  );

-- قراءة الطلبات للمجهول: التطبيق يفلتر برقم جوال الزبون، لكن
-- قاعدة البيانات بلا مصادقة للزبون لا تستطيع إثبات ملكية الرقم
-- (انظر التحذير في رأس الملف).
create policy "anon_read_orders" on public.orders
  for select to anon using (true);

create policy "anon_insert_order_items" on public.order_items
  for insert to anon
  with check (qty > 0 and price_snapshot >= 0);

create policy "anon_read_order_items" on public.order_items
  for select to anon using (true);

-- المالك: كل العمليات على الطلبات، بما فيها الطلبات المنشأة
-- مجهولاً (owner_id فارغ) لأن الزبون بلا حساب؛ والتطبيق يختم
-- الطلب بمعرّف المالك متى عرفه من الكتالوج المسحوب.
create policy "owner_all_orders" on public.orders
  for all to authenticated
  using (public.is_shop_owner() and (owner_id = auth.uid() or owner_id is null))
  with check (public.is_shop_owner() and (owner_id = auth.uid() or owner_id is null));

-- أصناف الطلبات بلا owner_id خاص بها؛ مالك الدكان يديرها كلها.
create policy "owner_all_order_items" on public.order_items
  for all to authenticated
  using (public.is_shop_owner())
  with check (public.is_shop_owner());

-- ============================================================
-- 4. تسجيل الزبون الذاتي: إدخال مجهول بلا أي تجزئة PIN
-- التحقق من PIN محلي على جهاز الزبون فقط؛ التجزئة والملح
-- لا يصلان السحابة أبداً (يستثنيهما التطبيق من حمولة المزامنة،
-- وسياسة الإدخال هنا ترفض أي صف يحمل قيماً فيهما).
-- ============================================================
create policy "anon_insert_customers" on public.customers
  for insert to anon
  with check (
    pin_hash = '' and pin_salt = ''
    and char_length(phone) > 0
    and char_length(name) > 0
  );

-- المالك يقرأ الزبائن المسجّلين ذاتياً (owner_id فارغ) إضافة
-- إلى زبائنه المختومين بمعرّفه — قراءة فقط؛ فالكتابة على
-- زبائنه تبقى بسياسة owner_all_customers المشددة من 0003.
create policy "owner_read_self_registered_customers" on public.customers
  for select to authenticated
  using (public.is_shop_owner() and owner_id is null);

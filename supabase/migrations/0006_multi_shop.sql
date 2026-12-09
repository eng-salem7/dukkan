-- ترحيل 0006: دكاكين متعددة في مشروع Supabase واحد مشترك.
-- كل الدكاكين باسم «دكان»؛ والرمز الفريد (code) هو المميّز بينها.
-- يُطبَّق بعد 0001–0005 من محرر SQL في لوحة تحكم Supabase أو عبر CLI.
-- لا يُنشئ هذا الملف أي مشروع ولا يُطبَّق على المشروع الحي من هنا؛
-- يطبّقه سالم من لوحة التحكم بعد مراجعته (انظر docs/phase-8-multi-shop.md).
-- لا يعدّل هذا الترحيل 0001 ولا 0002 ولا 0003 ولا 0004 ولا 0005
-- إلا بإسقاط سياساتها واستبدالها (الجداول والدوال القديمة نفسها
-- تبقى كما هي، باستثناء دالة check_customer_approval أحادية
-- المعامل التي تُستبدل بنسخة تأخذ معرّف الدكان — انظر القسم 7).
--
-- ⚠️ حدود أمنية مقصودة في هذا الترحيل (مفصّلة في docs/phase-8-multi-shop.md):
-- 1. الزبون بلا حساب Supabase Auth، فقراءة «طلباتي» تتم عبر دالة
--    SECURITY DEFINER بفلترة رقم الجوال + رمز الدكان؛ وأي شخص يعرف
--    رقم جوال زبون ورمز دكانه يستطيع نظرياً قراءة طلباته.
--    الخطوة اللاحقة: حسابات Supabase Auth للزبائن وسياسة قراءة ذاتية.
-- 2. دالة check_shop_code تكشف حالة رمز (معتمد/بانتظار/مرفوض/غير
--    موجود) لأي سائل — ضرورية لواجهة إدخال الرمز، ولا تكشف أي
--    بيانات دكان أخرى.
-- 3. منع تكرار الجوال محلي فقط، وبلا قيد فريد على (phone, shop_id)
--    في قاعدة البيانات (انظر docs/phase-7-orders.md).
-- 4. مدير المنصة (is_admin) يستطيع تحديث أي عمود في صف دكان عبر
--    سياسة admin_update_shops؛ والتطبيق يرسل حالة الدكان فقط.
-- 5. دالة request_shop تعيد معرّف دكان موجود (بانتظار أو معتمد)
--    للمالك نفسه إن وجد — لا تكشف دكاكين الآخرين.
--
-- إصلاحات 9 ديسمبر 2026 (بعد فشل تطبيق حي):
-- أ. أُضيف منح select, update على جدول shops للمصدّقين
--    (القسم 1): كان غائباً، فقراءة الدكاكين وتحديث حالتها
--    من التطبيق كانت ستفشل بـ permission denied رغم السياسات.
-- ب. أُعيد تدقيق كل عبارة في هذا الترحيل ضد مخطط 0001–0005
--    (الجداول التسعة والأعمدة الحقيقية: products.price_yer
--    وsales.total_yer وغيرهما): لا إشارة فيه إلى جداول
--    expenses أو memberships أو debts أو payments، ولا إلى
--    أعمدة products.price أو sales.total_amount — فخطأ
--    التطبيق الحي `relation "public.expenses" does not exist`
--    لا يمكن أن يصدر عن هذا الملف، والمحتوى المطبَّق حياً
--    حينها كان مختلفاً عنه (مسودة قديمة على الأرجح).

-- ============================================================
-- 1. جدول الدكاكين + متسلسلة الرموز
-- ============================================================
-- الرمز فريد (DK-0001 لدكان سالم، ثم DK-0002، DK-0003، ...).
-- الحالة: pending بانتظار موافقة سالم (مدير المنصة)،
-- أو approved، أو rejected.
create table if not exists public.shops (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null default 'دكان',
  owner_id uuid references auth.users (id) on delete set null,
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected')),
  created_at timestamptz not null default now()
);
create index if not exists shops_owner_idx on public.shops (owner_id);
create index if not exists shops_status_idx on public.shops (status);
alter table public.shops enable row level security;

-- منح المصدّقين على جدول shops: السياسات وحدها لا تكفي بلا
-- منح على مستوى الجدول (كما في 0002 و0004)؛ فبلا هذا المنح
-- تفشل قراءة الدكاكين وتحديث حالتها من التطبيق بـ
-- permission denied (قائمة الدكاكين للمدير في
-- ShopService.listShops، وتحديث الحالة في setShopStatus،
-- وإعادة قراءة الدكان بعد request_shop). الإدخال والحذف
-- غير ممنوحين عمداً: الدكان يُنشأ عبر دالة request_shop()
-- فقط، ولا حذف للدكاكين عبر API.
-- (إصلاح 9 ديسمبر 2026: المنح كان غائباً في النسخة الأولى.)
grant select, update on public.shops to authenticated;

-- متسلسلة رموز الدكاكين الجديدة: تبدأ من 2 لأن DK-0001
-- محجوز لدكان سالم الحالي (القسم 3).
create sequence if not exists public.shop_code_seq start with 2;

-- ============================================================
-- 2. عمود shop_id على جداول الدكان
-- بنود الفواتير (sale_items) وأصناف الطلبات (order_items)
-- تتبع فواتيرها/طلباتها فلا عمود لها؛ ودفتر الديون يتبع
-- زبونه فلا عمود له. سياساتها تُقيَّد عبر جدولها الأب
-- (انظر القسم 8).
-- ============================================================
alter table public.products
  add column if not exists shop_id uuid references public.shops (id) on delete set null;
alter table public.categories
  add column if not exists shop_id uuid references public.shops (id) on delete set null;
alter table public.customers
  add column if not exists shop_id uuid references public.shops (id) on delete set null;
alter table public.orders
  add column if not exists shop_id uuid references public.shops (id) on delete set null;
alter table public.sales
  add column if not exists shop_id uuid references public.shops (id) on delete set null;
create index if not exists products_shop_idx on public.products (shop_id);
create index if not exists categories_shop_idx on public.categories (shop_id);
create index if not exists customers_shop_idx on public.customers (shop_id);
create index if not exists orders_shop_idx on public.orders (shop_id);
create index if not exists sales_shop_idx on public.sales (shop_id);

-- ============================================================
-- 3. دكان سالم الحالي + تعبئة الصفوف القديمة + مدير المنصة
-- معرّف مالك دكان سالم (auth.users) كما هو موثّق في
-- docs/phase-8-multi-shop.md.
-- الكتلة idempotent: إعادة تطبيق الترحيل لا تنشئ دكاناً ثانياً
-- ولا تعيد تعبئة صفوف معبأة أصلاً.
-- ============================================================
do $$
declare
  salem_shop_id uuid;
  salem_owner uuid := '7cb977f2-11e5-4dcc-857a-cee51bc9eb75';
begin
  select id into salem_shop_id
    from public.shops
    where code = 'DK-0001';
  if salem_shop_id is null then
    insert into public.shops (code, name, owner_id, status)
      values ('DK-0001', 'دكان', salem_owner, 'approved')
      returning id into salem_shop_id;
  else
    update public.shops
      set owner_id = salem_owner,
          status = 'approved',
          name = 'دكان'
      where id = salem_shop_id;
  end if;
  update public.products set shop_id = salem_shop_id where shop_id is null;
  update public.categories set shop_id = salem_shop_id where shop_id is null;
  update public.customers set shop_id = salem_shop_id where shop_id is null;
  update public.orders set shop_id = salem_shop_id where shop_id is null;
  update public.sales set shop_id = salem_shop_id where shop_id is null;
end $$;

-- ============================================================
-- 4. عمود مدير المنصة على profiles + سالم مديراً
-- ============================================================
alter table public.profiles
  add column if not exists is_admin boolean not null default false;

update public.profiles
  set is_admin = true
  where id = '7cb977f2-11e5-4dcc-857a-cee51bc9eb75';

-- ============================================================
-- 5. دوال مساعدة (SECURITY DEFINER، وsearch_path مثبّت)
-- ============================================================
-- هل المستخدم الحالي مدير المنصة؟ (يقرأ profiles متجاوزاً RLS).
create or replace function public.is_admin()
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin
  );
$$;

-- تُستدعى is_admin() داخل سياسات RLS (تُقيَّم بدور المستخدم
-- السائل)، فيلزم منح التنفيذ للمصدّقين.
grant execute on function public.is_admin() to authenticated;

-- معرّف الدكان المعتمد الذي يملكه المستخدم الحالي، أو null
-- (بلا دكان معتمد بعد: بانتظار موافقة سالم أو مرفوض).
create or replace function public.my_shop_id()
returns uuid
language sql stable security definer set search_path = public as $$
  select id
    from public.shops
    where owner_id = auth.uid() and status = 'approved'
    order by created_at
    limit 1;
$$;

grant execute on function public.my_shop_id() to authenticated;

-- معرّف الدكان المعتمد صاحب الرمز، أو null (رمز غير موجود
-- أو دكان غير معتمد بعد). يستخدمه التطبيق لربط الزبون بدكانه.
create or replace function public.resolve_shop_id(shop_code text)
returns uuid
language sql stable security definer set search_path = public as $$
  select id
    from public.shops
    where code = resolve_shop_id.shop_code and status = 'approved'
    limit 1;
$$;

grant execute on function public.resolve_shop_id(text)
  to anon, authenticated;

-- حالة رمز دكان لشاشة إدخال الرمز: approved / pending /
-- rejected / not_found. تكشف حالة الرمز فقط، بلا أي بيانات
-- دكان أخرى.
create or replace function public.check_shop_code(shop_code text)
returns text
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select status from public.shops
      where code = check_shop_code.shop_code limit 1),
    'not_found'
  );
$$;

grant execute on function public.check_shop_code(text)
  to anon, authenticated;

-- هل معرّف الدكان هذا لدكان معتمد؟ (للسياسات المجهولة أدناه،
-- لأن استعلاماً مباشراً على shops داخل WITH CHECK مجهول
-- تحجبه RLS عن anon فيفشل الإدخال دائماً).
create or replace function public.is_approved_shop(shop_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.shops
    where id = is_approved_shop.shop_id and status = 'approved'
  );
$$;

grant execute on function public.is_approved_shop(uuid)
  to anon, authenticated;

-- ============================================================
-- 6. إنشاء ملف المالك تلقائياً عند تسجيل Auth جديد
-- (بديل سياسة profiles_insert_self التي أسقطها ترحيل 0003):
-- صاحب دكان جديد يسجّل ببريده وكلمة مروره من التطبيق، فيُنشأ
-- ملفه (is_admin = false) تلقائياً، ثم ينشئ طلب دكان عبر
-- request_shop() أدناه. بلا هذا المحفّز يرفض التطبيق دخوله
-- «لا يوجد ملف مالك لهذا الحساب».
-- ============================================================
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, is_admin)
    values (new.id, new.email, false)
    on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ============================================================
-- 7. طلب دكان جديد + فحص الموافقة + الكتالوج والطلبات للمجهول
-- ============================================================
-- ينشئ المالك المصدّق طلب دكان (الاسم «دكان») برمز جديد
-- متسلسل (DK-0002، ...) وحالة pending. إن كان له طلب بانتظار
-- أو دكان معتمد أصلاً يعيد معرّفه (idempotent) بدل إنشاء
-- طلب ثانٍ؛ أما المرفوض فيستطيع تقديم طلب جديد برمز جديد.
create or replace function public.request_shop()
returns uuid
language plpgsql security definer set search_path = public as $$
declare
  existing_id uuid;
  new_id uuid;
  new_code text;
begin
  if auth.uid() is null then
    raise exception 'not authenticated';
  end if;
  select id into existing_id
    from public.shops
    where owner_id = auth.uid()
      and status in ('pending', 'approved')
    order by created_at
    limit 1;
  if existing_id is not null then
    return existing_id;
  end if;
  new_code := 'DK-' || lpad(nextval('public.shop_code_seq')::text, 4, '0');
  insert into public.shops (code, name, owner_id, status)
    values (new_code, 'دكان', auth.uid(), 'pending')
    returning id into new_id;
  return new_id;
end;
$$;

grant execute on function public.request_shop() to authenticated;

-- فحص موافقة المالك على زبون برقم جواله داخل دكان معيّن.
-- تستبدل دالة 0005 أحادية المعامل (phone فقط) التي كانت
-- تعبُر الدكاكين: أي جوال موافق عليه في أي دكان كان يُقبل
-- في كل دكان. النسخة القديمة تُسقط أولاً لأن سياسة
-- anon_insert_orders في 0005 تعتمد عليها.
drop policy if exists "anon_insert_orders" on public.orders;
drop function if exists public.check_customer_approval(text);

create or replace function public.check_customer_approval(phone text, shop_id uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists(
    select 1
    from public.customers c
    where c.phone = check_customer_approval.phone
      and c.shop_id = check_customer_approval.shop_id
      and c.is_approved
  );
$$;

grant execute on function public.check_customer_approval(text, uuid)
  to anon, authenticated;

-- كتالوج دكان معتمد صاحب الرمز: منتجاته وفئاته فقط،
-- بلا cost_price (سعر الشراء) وبلا owner_id وبلا shop_id.
-- رمز غير موجود أو دكان غير معتمد يعيد مجموعتين فارغتين
-- (بلا تمييز بين الحالتين هنا؛ فحص الرمز له check_shop_code).
-- الشكل: {"products": [...], "categories": [...]}.
create or replace function public.get_shop_catalog(shop_code text)
returns jsonb
language sql
security definer
stable
set search_path = public
as $$
  select jsonb_build_object(
    'products', coalesce((
      select jsonb_agg(to_jsonb(p) - 'cost_price' - 'owner_id' - 'shop_id')
      from public.products p
      join public.shops s on s.id = p.shop_id
      where s.code = get_shop_catalog.shop_code
        and s.status = 'approved'
    ), '[]'::jsonb),
    'categories', coalesce((
      select jsonb_agg(to_jsonb(c) - 'owner_id' - 'shop_id')
      from public.categories c
      join public.shops s on s.id = c.shop_id
      where s.code = get_shop_catalog.shop_code
        and s.status = 'approved'
    ), '[]'::jsonb)
  );
$$;

grant execute on function public.get_shop_catalog(text)
  to anon, authenticated;

-- طلبات جوال معيّن في دكان معتمد صاحب الرمز فقط، الأحدث أولاً.
create or replace function public.get_my_orders(phone text, shop_code text)
returns table (
  id uuid,
  customer_id uuid,
  customer_name text,
  customer_phone text,
  method text,
  address text,
  status text,
  total_yer numeric,
  created_at timestamptz
)
language sql
security definer
stable
set search_path = public
as $$
  select o.id, o.customer_id, o.customer_name, o.customer_phone,
         o.method, o.address, o.status, o.total_yer, o.created_at
  from public.orders o
  join public.shops s on s.id = o.shop_id
  where s.code = get_my_orders.shop_code
    and s.status = 'approved'
    and o.customer_phone = get_my_orders.phone
  order by o.created_at desc;
$$;

grant execute on function public.get_my_orders(text, text)
  to anon, authenticated;

-- أصناف طلبات جوال معيّن في دكان معتمد صاحب الرمز فقط.
create or replace function public.get_my_order_items(phone text, shop_code text)
returns table (
  id uuid,
  order_id uuid,
  product_id uuid,
  qty numeric,
  price_snapshot numeric
)
language sql
security definer
stable
set search_path = public
as $$
  select i.id, i.order_id, i.product_id, i.qty, i.price_snapshot
  from public.order_items i
  join public.orders o on o.id = i.order_id
  join public.shops s on s.id = o.shop_id
  where s.code = get_my_order_items.shop_code
    and s.status = 'approved'
    and o.customer_phone = get_my_order_items.phone;
$$;

grant execute on function public.get_my_order_items(text, text)
  to anon, authenticated;

-- هل يوجد طلب قيد الانتظار بهذا المعرّف؟ (لإدخال أصناف
-- الطلب المجهول: الأصناف تتبع طلبها، والتحقق المباشر من
-- جدول orders داخل WITH CHECK مجهول تحجبه RLS).
create or replace function public.can_add_order_item(order_id uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists (
    select 1 from public.orders o
    where o.id = can_add_order_item.order_id
      and o.status = 'pending'
  );
$$;

grant execute on function public.can_add_order_item(uuid)
  to anon, authenticated;

-- ============================================================
-- 8. شدّ سياسات RLS: كل دكان يرى بيانات دكانه فقط
-- ============================================================
-- إسقاط سياسات القراءة العامة (using (true)) وسياسات المالك
-- الواسعة من 0001–0005.
drop policy if exists "public_read_products" on public.products;
drop policy if exists "public_read_categories" on public.categories;
drop policy if exists "anon_read_orders" on public.orders;
drop policy if exists "anon_read_order_items" on public.order_items;
drop policy if exists "anon_insert_order_items" on public.order_items;
drop policy if exists "anon_insert_customers" on public.customers;
drop policy if exists "owner_all_orders" on public.orders;
drop policy if exists "owner_all_order_items" on public.order_items;
drop policy if exists "owner_read_self_registered_customers" on public.customers;
drop policy if exists "owner_approve_self_registered_customers" on public.customers;
drop policy if exists "owner_delete_self_registered_customers" on public.customers;
drop policy if exists "owner_all_categories" on public.categories;
drop policy if exists "owner_all_products" on public.products;
drop policy if exists "owner_all_customers" on public.customers;
drop policy if exists "owner_all_sales" on public.sales;
drop policy if exists "owner_all_sale_items" on public.sale_items;
drop policy if exists "owner_all_debt_ledger" on public.debt_ledger;

-- بلا سياسة قراءة على الجداول للمجهول بعد اليوم، تُسحب
-- المنح المباشرة على القراءة (الدوال SECURITY DEFINER أعلاه
-- هي الطريق الوحيد لقراءة الكتالوج والطلبات مجهولاً)؛
-- ويبقى منح الإدخال المجهول للطلبات والأصناف والزبائن
-- لأنه مقيّد بالسياسات الجديدة أدناه.
revoke select on public.products, public.categories from anon;
revoke select on public.orders, public.order_items from anon;

-- المالك: كل العمليات داخل دكانه المعتمد فقط
-- (shop_id = my_shop_id()). الصفوف بلا shop_id أو بدكان
-- آخر غير مرئية ولا قابلة للكتابة.
create policy "owner_all_categories" on public.categories
  for all to authenticated
  using (shop_id = public.my_shop_id())
  with check (shop_id = public.my_shop_id());
create policy "owner_all_products" on public.products
  for all to authenticated
  using (shop_id = public.my_shop_id())
  with check (shop_id = public.my_shop_id());
create policy "owner_all_customers" on public.customers
  for all to authenticated
  using (shop_id = public.my_shop_id())
  with check (shop_id = public.my_shop_id());
create policy "owner_all_orders" on public.orders
  for all to authenticated
  using (shop_id = public.my_shop_id())
  with check (shop_id = public.my_shop_id());
create policy "owner_all_sales" on public.sales
  for all to authenticated
  using (shop_id = public.my_shop_id())
  with check (shop_id = public.my_shop_id());

-- أصناف الفواتير وأصناف الطلبات ودفتر الديون: بلا shop_id
-- خاص بها، فتُقيَّد عبر جدولها الأب (الفاتورة / الطلب / الزبون).
create policy "owner_all_sale_items" on public.sale_items
  for all to authenticated
  using (exists (
    select 1 from public.sales s
    where s.id = sale_items.sale_id
      and s.shop_id = public.my_shop_id()
  ))
  with check (exists (
    select 1 from public.sales s
    where s.id = sale_items.sale_id
      and s.shop_id = public.my_shop_id()
  ));
create policy "owner_all_order_items" on public.order_items
  for all to authenticated
  using (exists (
    select 1 from public.orders o
    where o.id = order_items.order_id
      and o.shop_id = public.my_shop_id()
  ))
  with check (exists (
    select 1 from public.orders o
    where o.id = order_items.order_id
      and o.shop_id = public.my_shop_id()
  ));
create policy "owner_all_debt_ledger" on public.debt_ledger
  for all to authenticated
  using (exists (
    select 1 from public.customers c
    where c.id = debt_ledger.customer_id
      and c.shop_id = public.my_shop_id()
  ))
  with check (exists (
    select 1 from public.customers c
    where c.id = debt_ledger.customer_id
      and c.shop_id = public.my_shop_id()
  ));

-- سياسات الدكاكين: المالك يرى دكانه، والمدير يرى كل الدكاكين
-- ويغيّر حالتها فقط (قبول/رفض). لا إدخال عبر API أبداً:
-- الدكان يُنشأ عبر دالة request_shop() فقط.
create policy "shops_select_own" on public.shops
  for select to authenticated
  using (owner_id = auth.uid() or public.is_admin());
create policy "admin_update_shops" on public.shops
  for update to authenticated
  using (public.is_admin())
  with check (
    public.is_admin()
    and status in ('pending', 'approved', 'rejected')
  );

-- ============================================================
-- 9. إدخال المجهول مقيّد بالدكان المعتمد
-- ============================================================
-- تسجيل الزبون الذاتي: بلا أي تجزئة PIN، وفي دكان معتمد فقط.
create policy "anon_insert_customers" on public.customers
  for insert to anon
  with check (
    pin_hash = '' and pin_salt = ''
    and char_length(phone) > 0
    and char_length(name) > 0
    and public.is_approved_shop(shop_id)
  );

-- إنشاء الطلبات: حالة قيد الانتظار فقط، وفي دكان معتمد،
-- ولزبون موافق عليه في ذلك الدكان تحديداً.
create policy "anon_insert_orders" on public.orders
  for insert to anon
  with check (
    status = 'pending'
    and method in ('delivery', 'pickup', 'credit')
    and total_yer >= 0
    and char_length(customer_phone) > 0
    and public.is_approved_shop(shop_id)
    and public.check_customer_approval(customer_phone, shop_id)
  );

-- أصناف الطلب: للطلب قيد الانتظار فقط (الأصناف تتبع طلبها).
create policy "anon_insert_order_items" on public.order_items
  for insert to anon
  with check (
    qty > 0
    and price_snapshot >= 0
    and public.can_add_order_item(order_id)
  );

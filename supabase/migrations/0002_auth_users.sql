-- ترحيل 0002: الحسابات — المالك والزبائن (المرحلة 1 — تابع).
-- جدول profiles للمالك فقط + عمود owner_id على جداول المرحلة 1
-- + أعمدة حساب الزبون (PIN) على جدول customers.
-- يُطبَّق بعد 0001 من محرر SQL في لوحة تحكم Supabase أو عبر CLI.
-- لا يُنشئ هذا الملف أي مشروع؛ الهيكل جاهز للربط لاحقاً فقط.
--
-- القواعد المطبَّقة هنا:
-- 1. الدكان له مالك واحد: كل مستخدم مسجّل له ملف واحد في profiles
--    مرتبط بـ auth.users، وأول مستخدم يُنشئ ملفه يصبح المالك.
--    لا يوجد دور «أمين صندوق» ولا إدارة موظفين.
-- 2. المالك يدير كل شيء في دكانه (كل العمليات على صفوف دكانه).
-- 3. حسابات الزبائن ليست حسابات auth: الزبون سجل في جدول customers
--    مع تجزئة كلمة مرور (pin_hash + pin_salt) اختيارية يضعها المالك،
--    فيدخل الزبون برقم جواله وكلمة المرور ويطلب بالدين؛ والتحقق من
--    كلمة المرور محلي في التطبيق (الوضع المحلي وأوفلاين). ربط الزبون
--    بحساب auth.users (عمود auth_id) وسياسة قراءة ذاتية للزبون
--    عملٌ لاحق في المرحلة 2 (الطلب عن بُعد)، وليس في هذا الترحيل.
-- 4. الصفوف بلا owner_id (من قبل تعدد الدكاكين) تبقى مرئية للمالك،
--    لأنها بيانات قديمة بلا مالك؛ الصفوف الجديدة تحمل owner_id دائماً
--    (يختمها التطبيق عند المزامنة بمعرّف مالك الدكان).
-- 5. تعطيل حساب المالك (is_active = false) يمنع دخوله؛ وحذف حساب
--    المصادقة نفسه من لوحة تحكم Supabase (Auth → Users) إن أراد
--    المالك حذفه نهائياً.

-- ============================================================
-- جدول ملف المالك
-- ============================================================
create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  email text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create index if not exists profiles_email_idx on public.profiles (email);

-- عمود مالك الدكان على جداول المرحلة 1 (للتمييز بين الدكاكين).
alter table public.categories add column if not exists owner_id uuid references auth.users (id);
alter table public.products add column if not exists owner_id uuid references auth.users (id);
alter table public.customers add column if not exists owner_id uuid references auth.users (id);
alter table public.sales add column if not exists owner_id uuid references auth.users (id);
alter table public.sale_items add column if not exists owner_id uuid references auth.users (id);
alter table public.debt_ledger add column if not exists owner_id uuid references auth.users (id);
create index if not exists categories_owner_idx on public.categories (owner_id);
create index if not exists products_owner_idx on public.products (owner_id);
create index if not exists customers_owner_idx on public.customers (owner_id);
create index if not exists sales_owner_idx on public.sales (owner_id);
create index if not exists sale_items_owner_idx on public.sale_items (owner_id);
create index if not exists debt_ledger_owner_idx on public.debt_ledger (owner_id);

-- ============================================================
-- أعمدة حساب الزبون على جدول customers.
-- pin_hash/pin_salt: تجزئة SHA-256 لكلمة مرور الطلب مع ملح عشوائي
-- (يضعها المالك من التطبيق)؛ فارغان = زبون دفتر فقط بلا حساب دخول.
-- is_active: false تعني الحساب معطّل ولا يستطيع الزبون الدخول.
-- ============================================================
alter table public.customers add column if not exists pin_hash text not null default '';
alter table public.customers add column if not exists pin_salt text not null default '';
alter table public.customers add column if not exists is_active boolean not null default true;

-- الصلاحيات على الجداول (بلا وصول للمجهول أبداً).
grant select, insert, update, delete on public.profiles to authenticated;
grant select, insert, update, delete
  on public.categories, public.products, public.customers,
     public.sales, public.sale_items, public.debt_ledger
  to authenticated;

-- ============================================================
-- دالة مساعدة للسياسات: هل المستخدم الحالي مالك نشط؟
-- security definer لتجاوز RLS عند قراءة profiles وتفادي الاستدعاء الذاتي.
-- ============================================================
create or replace function public.is_shop_owner()
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and is_active
  );
$$;

-- ============================================================
-- سياسات profiles: المالك فقط.
-- ============================================================
alter table public.profiles enable row level security;

-- القراءة: ملفي فقط.
create policy "profiles_select_own" on public.profiles
  for select to authenticated
  using (id = auth.uid());

-- إنشاء الملف الذاتي عند أول دخول (المالك لنفسه).
create policy "profiles_insert_self" on public.profiles
  for insert to authenticated
  with check (id = auth.uid());

-- التحديث: ملفي فقط (ومنها التعطيل الذاتي — بحذر).
create policy "profiles_update_own" on public.profiles
  for update to authenticated
  using (id = auth.uid())
  with check (id = auth.uid());

-- الحذف: ملفي فقط (لا حذف لملفات آخرين — لا يوجد آخرون).
create policy "profiles_delete_own" on public.profiles
  for delete to authenticated
  using (id = auth.uid());

-- ============================================================
-- إسقاط سياسات 0001 الواسعة (كانت تسمح لأي مسجّل بكل شيء)
-- واستبدالها بسياسات المالك على صفوف دكانه.
-- ============================================================
drop policy if exists "owner_all_categories" on public.categories;
drop policy if exists "owner_all_products" on public.products;
drop policy if exists "owner_all_customers" on public.customers;
drop policy if exists "owner_all_sales" on public.sales;
drop policy if exists "owner_all_sale_items" on public.sale_items;
drop policy if exists "owner_all_debt_ledger" on public.debt_ledger;

-- ============================================================
-- سياسات جداول البيانات: المالك (كل العمليات على صفوف دكانه).
-- ============================================================
create policy "owner_all_categories" on public.categories
  for all to authenticated
  using (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()))
  with check (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()));
create policy "owner_all_products" on public.products
  for all to authenticated
  using (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()))
  with check (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()));
create policy "owner_all_customers" on public.customers
  for all to authenticated
  using (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()))
  with check (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()));
create policy "owner_all_sales" on public.sales
  for all to authenticated
  using (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()))
  with check (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()));
create policy "owner_all_sale_items" on public.sale_items
  for all to authenticated
  using (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()))
  with check (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()));
create policy "owner_all_debt_ledger" on public.debt_ledger
  for all to authenticated
  using (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()))
  with check (public.is_shop_owner() and (owner_id is null or owner_id = auth.uid()));

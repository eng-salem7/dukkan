-- ترحيل 0005: موافقة المالك على الزبائن المسجّلين ذاتياً.
-- الزبون يسجّل نفسه من جواله، والمالك يوافق عليه من جهازه؛
-- بلا موافقة لا تصفح ولا طلب.
-- يُطبَّق بعد 0001–0004 من محرر SQL في لوحة تحكم Supabase أو عبر CLI.
-- لا يُنشئ هذا الملف أي مشروع ولا يُطبَّق على المشروع الحي من هنا؛
-- يطبّقه سالم من لوحة التحكم بعد مراجعته (انظر docs/phase-7-orders.md).
-- لا يعدّل هذا الترحيل 0001 ولا 0002 ولا 0003 ولا 0004.
--
-- ⚠️ حدود أمنية مقصودة في هذا الترحيل (مفصّلة في docs/phase-7-orders.md):
-- 1. دالة check_customer_approval تعيد حالة الموافقة لأي جوال
--    يسأل عنها — بت واحد فقط، بلا اسم أو بيانات زبائن أخرى.
-- 2. قراءة «طلباتي» ما زالت بفلترة رقم الجوال فقط (انظر 0004).
-- 3. الكتالوج العام ما زال يعرض cost_price (انظر 0004).

-- ============================================================
-- 1. عمود الموافقة
-- ============================================================
-- القيمة الافتراضية false: الزبون المسجّل ذاتياً ينتظر موافقة
-- المالك. الزبون الذي أضافه المالك بنفسه يُدفع من التطبيق
-- بقيمة true (انظر Customer.isApproved في lib/core/models.dart).
alter table public.customers
  add column if not exists is_approved boolean not null default false;

-- ============================================================
-- 2. دالة فحص الموافقة برقم الجوال
-- ============================================================
-- SECURITY DEFINER لتقرأ جدول customers متجاوزة RLS (المجهول
-- بلا قراءة عليه)، وتعيد بتاً واحداً فقط: موافق أم لا.
-- search_path مثبّت على public لمنع اختطاف البحث.
-- معامل الدالة اسمه phone كعمود الجدول، فيُشار إليه مؤهلاً
-- باسم الدالة داخل الاستعلام.
create or replace function public.check_customer_approval(phone text)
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
      and c.is_approved
  );
$$;

grant execute on function public.check_customer_approval(text)
  to anon, authenticated;

-- ============================================================
-- 3. سياسات المالك على الزبائن المسجّلين ذاتياً (owner_id فارغ)
-- ============================================================
-- الموافقة فقط: تحديث صف بلا مالك لتعيين is_approved = true
-- وختم owner_id = auth.uid() — فيصير الزبون زبون دكانه رسمياً.
-- أي تعديل آخر على الصف (اسم أو جوال أو تعطيل) مرفوض هنا؛
-- فصفوف المالك المختومة أصلاً تديرها سياسة owner_all_customers
-- المشددة من 0003.
create policy "owner_approve_self_registered_customers"
  on public.customers
  for update to authenticated
  using (public.is_shop_owner() and owner_id is null)
  with check (
    public.is_shop_owner()
    and owner_id = auth.uid()
    and is_approved = true
  );

-- الرفض: حذف طلب الانضمام (صف بلا مالك).
create policy "owner_delete_self_registered_customers"
  on public.customers
  for delete to authenticated
  using (public.is_shop_owner() and owner_id is null);

-- ============================================================
-- 4. شدّ سياسة إنشاء الطلبات: لا طلب إلا لزبون موافق عليه
-- ============================================================
-- حتى لو تجاوز أحدهم واجهة التطبيق، قاعدة البيانات ترفض
-- الطلب من زبون لم يوافق عليه المالك بعد.
drop policy if exists "anon_insert_orders" on public.orders;
create policy "anon_insert_orders" on public.orders
  for insert to anon
  with check (
    status = 'pending'
    and method in ('delivery', 'pickup', 'credit')
    and total_yer >= 0
    and char_length(customer_phone) > 0
    and public.check_customer_approval(customer_phone)
  );

-- ترحيل 0007: تصليب أخير (المرحلة 9).
-- يُطبَّق بعد 0001–0006 من محرر SQL في لوحة تحكم Supabase أو عبر CLI.
-- لا يُنشئ هذا الملف أي مشروع ولا يُطبَّق على المشروع الحي من هنا؛
-- يطبّقه سالم من لوحة التحكم بعد مراجعته (انظر docs/phase-9-hardening.md).
-- لا يعدّل هذا الترحيل 0001–0005 إلا بإضافة ما يلي؛ ولا يعدّل
-- 0006 إلا بإضافة عمود ومحفّزات ودوال جديدة (لا إسقاط لسياساته).
--
-- الأقسام:
--   1. حارس الترتيب: يرفض التطبيق قبل ترحيل 0006 (جدول shops).
--   2. تعبئة أي صفوف زبائن بلا shop_id بدكان سالم (DK-0001).
--   3. قيد فريد (shop_id, phone) على customers مع أرشفة التكرارات
--      ودمج ديونها وطلباتها ومبيعاتها في الصف الأقدم — بلا حذف
--      بلا أرشفة. الجوال الفارغ مستثنى من القيد (زبون دفتر بلا جوال).
--   4. فرض تطابق إجمالي الفاتورة مع مجموع بنودها عند اكتمالها:
--      عمود sales.is_final + محفّز يرفض إغلاق فاتورة لا يطابق
--      إجماليها بنودها + محفّز يجمّد بنود فاتورة مغلقة +
--      دالة validate_sale_total للتحقق اليدوي + عرض
--      sales_total_mismatches لتدقيق الفواتير.
--
-- ⚠️ حدود موثقة بصراحة (مفصّلة في docs/phase-9-hardening.md):
-- 1. القيد الفريد يمنع التكرار في قاعدة البيانات فقط بعد تطبيق
--    الترحيل؛ وقبل ذلك يبقى المنع محلياً في التطبيق.
-- 2. بنود الفاتورة تُزامَن واحداً واحداً، فلا يمكن فرض المساواة
--    عند كل كتابة منفردة: الفرض يتم عند إغلاق الفاتورة فقط
--    (is_final = true). والحالات الوسيطة أثناء المزامنة
--    (فاتورة بلا كل بنودها بعد) تبقى غير مفروضة عمداً.
-- 3. دمج التكرارات يعيد توجيه sales.customer_id و
--    debt_ledger.customer_id وorders.customer_id إلى الصف الأقدم؛
--    أما الطلبات التي لا تحمل إلا رقم الجوال (customer_id فارغ)
--    فتبقى مربوطة بالجوال لا بالصف، فلا تحتاج دمجاً.
-- 4. الجوال الفارغ ('') مستثنى من القيد الجزئي، فيجوز وجود
--    زبائن دفتر بلا جوال في الدكان نفسه.
--
-- إصلاحات 9 ديسمبر 2026 (بعد فشل تطبيق حي):
-- أ. القسم 2 يعبّئ الآن الجداول الخمسة بلا shop_id
--    (products وcategories وcustomers وorders وsales) لا
--    الزبائن وحدهم: فصف بلا shop_id يختفي عن مالكه تحت
--    سياسات 0006.
-- ب. إدخال الأرشيف في القسم 3ب صار null-safe بـ coalesce
--    (name وphone وnotes وpin_hash وpin_salt وis_active
--    وis_approved): فحص حي أظهر أن name في customers ليست
--    NOT NULL رغم 0001، وصف مكرر باسم فارغ كان سيُسقط
--    الترحيل عند إدخاله في عمود أرشيف NOT NULL.
-- ج. أُعيد تدقيق كل عبارة في هذا الترحيل ضد مخطط 0001–0006
--    (الأعمدة الحقيقية: sales.total_yer وsale_items.qty و
--    price_snapshot وغيرها): لا إشارة فيه إلى جداول
--    expenses أو memberships أو debts أو payments، ولا إلى
--    أعمدة sales.total_amount أو products.price، ولا إلى
--    profiles بالاسم المستعار p — فخطأ التطبيق الحي
--    `column p.is_admin does not exist` لا يمكن أن يصدر عن
--    هذا الملف، والمحتوى المطبَّق حياً حينها كان مختلفاً
--    عنه (مسودة قديمة على الأرجح).

-- ============================================================
-- 1. حارس الترتيب: ترحيل 0006 أولاً
-- ============================================================
do $$
begin
  if to_regclass('public.shops') is null then
    raise exception 'migration 0007 requires migration 0006 first (public.shops missing)';
  end if;
  if to_regclass('public.customers') is null
     or to_regclass('public.sales') is null
     or to_regclass('public.sale_items') is null then
    raise exception 'migration 0007 requires migrations 0001-0006 first (base tables missing)';
  end if;
end $$;

-- ============================================================
-- 2. تعبئة أي صفوف بلا shop_id بدكان سالم (DK-0001)
-- ترحيل 0006 عبّأ كل الصفوف أصلاً؛ وهذه خطوة أمان لصفوف
-- سُجّلت من APK قديم بعد تطبيقه وقبل تطبيق هذا الترحيل —
-- وتشمل الجداول الخمسة كلها لا الزبائن وحدهم (إصلاح 9 ديسمبر
-- 2026): فصف بلا shop_id في أي جدول يختفي عن مالكه تحت
-- سياسات 0006 (shop_id = my_shop_id()) وإن وُجدت بياناته.
-- ============================================================
do $$
declare
  salem_shop_id uuid;
begin
  select id into salem_shop_id
    from public.shops
    where code = 'DK-0001';
  if salem_shop_id is null then
    raise exception 'migration 0007: shop DK-0001 not found (migration 0006 incomplete?)';
  end if;
  update public.products
    set shop_id = salem_shop_id
    where shop_id is null;
  update public.categories
    set shop_id = salem_shop_id
    where shop_id is null;
  update public.customers
    set shop_id = salem_shop_id
    where shop_id is null;
  update public.orders
    set shop_id = salem_shop_id
    where shop_id is null;
  update public.sales
    set shop_id = salem_shop_id
    where shop_id is null;
end $$;

-- ============================================================
-- 3. قيد فريد (shop_id, phone) على customers
-- ============================================================
-- 3أ. جدول أرشيف التكرارات: نسخة كاملة من صف الزبون المكرر
-- مع الصف الذي دُمج فيه وسبب النقل وتاريخ الأرشفة.
-- بلا حذف لبيانات زبون دون أرشفة أبداً.
create table if not exists public.customers_duplicates (
  id uuid primary key,
  shop_id uuid references public.shops (id) on delete set null,
  name text not null,
  phone text not null default '',
  notes text not null default '',
  pin_hash text not null default '',
  pin_salt text not null default '',
  is_active boolean not null default true,
  is_approved boolean not null default false,
  owner_id uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  merged_into uuid references public.customers (id) on delete set null,
  duplicate_reason text not null,
  archived_at timestamptz not null default now()
);
create index if not exists customers_duplicates_shop_idx
  on public.customers_duplicates (shop_id);
create index if not exists customers_duplicates_phone_idx
  on public.customers_duplicates (phone);
alter table public.customers_duplicates enable row level security;
grant select, insert, delete
  on public.customers_duplicates to authenticated;

-- الأرشيف لمالك الدكان نفسه فقط (كجدول customers في 0006)؛
-- ولا إدخال مجهول فيه أبداً (التعبئة تتم داخل هذا الترحيل فقط).
drop policy if exists "owner_all_customers_duplicates"
  on public.customers_duplicates;
create policy "owner_all_customers_duplicates"
  on public.customers_duplicates
  for all to authenticated
  using (shop_id = public.my_shop_id())
  with check (shop_id = public.my_shop_id());

-- 3ب. معالجة التكرارات الحالية داخل الترحيل نفسه:
-- لكل (shop_id, جوال منظّف غير فارغ) مكرر: يُحتفظ بأقدم صف
-- (created_at ثم id)، وتُعاد توجيه مبيعات الصفوف المكررة
-- وديونها وطلباتها (عبر customer_id) إلى الصف المحتفَظ به،
-- ثم تُنقل الصفوف المكررة إلى الأرشيف مع سبب النقل، ثم تُحذف.
-- الطلبات بلا customer_id (مربوطة بالجوال فقط) لا تحتاج دمجاً.
do $$
declare
  grp record;
  keep_id uuid;
  dup_id uuid;
begin
  for grp in
    select shop_id, btrim(phone) as clean_phone
      from public.customers
      where btrim(phone) <> ''
      group by shop_id, btrim(phone)
      having count(*) > 1
  loop
    select id into keep_id
      from public.customers
      where shop_id = grp.shop_id
        and btrim(phone) = grp.clean_phone
      order by created_at asc, id asc
      limit 1;
    for dup_id in
      select id
        from public.customers
        where shop_id = grp.shop_id
          and btrim(phone) = grp.clean_phone
          and id <> keep_id
        order by created_at asc, id asc
    loop
      -- دمج: مبيعات المكرر وديونه وطلباته (عبر customer_id)
      -- تصير على الصف المحتفَظ به.
      update public.sales
        set customer_id = keep_id
        where customer_id = dup_id;
      update public.debt_ledger
        set customer_id = keep_id
        where customer_id = dup_id;
      update public.orders
        set customer_id = keep_id
        where customer_id = dup_id;
      -- أرشفة الصف المكرر كاملاً قبل حذفه. coalesce هنا
      -- حماية من أعمدة قابلة للفراغ في قاعدة البيانات الحية
      -- (أظهر فحص حي أن name في customers ليست NOT NULL رغم
      -- 0001): فصف مكرر باسم فارغ كان سيُسقط الترحيل كله
      -- عند إدخاله في عمود أرشيف NOT NULL.
      insert into public.customers_duplicates (
        id, shop_id, name, phone, notes, pin_hash, pin_salt,
        is_active, is_approved, owner_id, created_at,
        merged_into, duplicate_reason
      )
      select
        id, shop_id,
        coalesce(name, ''), coalesce(phone, ''),
        coalesce(notes, ''), coalesce(pin_hash, ''),
        coalesce(pin_salt, ''),
        coalesce(is_active, true), coalesce(is_approved, false),
        owner_id, created_at,
        keep_id, 'duplicate_phone_in_shop'
      from public.customers
      where id = dup_id;
      delete from public.customers where id = dup_id;
    end loop;
  end loop;
end $$;

-- 3ج. القيد الفريد الجزئي: (shop_id, الجوال منظّفاً) لجوال
-- غير فارغ فقط. الجوال نفسه في دكان آخر مسموح (shop_id
-- مختلف)، والجوال الفارغ مستثنى (زبون دفتر بلا جوال).
-- فهرس جزئي (لا قيد جدول) لأن الاستثناء على القيم الفارغة
-- لا يعبَّر عنه بقيد UNIQUE عادي.
create unique index if not exists customers_shop_phone_unique
  on public.customers (shop_id, (btrim(phone)))
  where btrim(phone) <> '';

-- ============================================================
-- 4. فرض تطابق إجمالي الفاتورة مع مجموع بنودها عند اكتمالها
-- ============================================================
-- 4أ. علامة اكتمال الفاتورة: false عند الإنشاء، وtrue عند
-- إغلاق البيع بعد كتابة كل بنوده. التطبيق يرفعها true في
-- مزامنة أخيرة بعد بنود الفاتورة (انظر docs/phase-9-hardening.md).
alter table public.sales
  add column if not exists is_final boolean not null default false;

-- 4ب. دالة تحقق يدوية (للتدقيق ولاستدعاء RPC):
-- true إن كانت للفاتورة بنود ومجموعها (مقرباً لقرشين)
-- يساوي إجماليها؛ وfalse لفاتورة بلا بنود أو غير مطابقة.
create or replace function public.validate_sale_total(p_sale_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(
    exists (
      select 1 from public.sale_items where sale_id = p_sale_id
    )
    and round(
      (select total_yer from public.sales where id = p_sale_id), 2
    ) = coalesce(
      (select round(sum(qty * price_snapshot), 2)
         from public.sale_items where sale_id = p_sale_id),
      -1
    ),
    false
  );
$$;

grant execute on function public.validate_sale_total(uuid)
  to authenticated;

-- 4ج. محفّز: رفض إغلاق فاتورة لا يطابق إجماليها بنودها.
-- يعمل عند إدخال فاتورة مغلقة مباشرة أو عند تحويل فاتورة
-- إلى مغلقة؛ والفاتورة غير المغلقة (الحالة الوسيطة أثناء
-- مزامنة بنودها واحداً واحداً) لا يفحصها عمداً.
create or replace function public.enforce_final_sale_total()
returns trigger
language plpgsql as $$
declare
  items_total numeric(12, 2);
  item_count integer;
begin
  if new.is_final then
    select coalesce(round(sum(qty * price_snapshot), 2), 0),
           count(*)
      into items_total, item_count
      from public.sale_items
      where sale_id = new.id;
    if item_count = 0
       or round(new.total_yer, 2) <> items_total then
      raise exception
        'sale total does not match its items (sale %)', new.id;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists sales_final_total_check on public.sales;
create trigger sales_final_total_check
  before insert or update of total_yer, is_final on public.sales
  for each row execute function public.enforce_final_sale_total();

-- 4د. محفّز: تجميد بنود فاتورة مغلقة — أي إدخال أو تعديل
-- أو حذف في بنود فاتورة مغلقة مرفوض، حتى لا ينكسر التطابق
-- بعد إغلاقها. (قد يبقى إدخال بند أُعيدت محاولته بعد الإغلاق
-- في طابور مزامنة التطبيق؛ يُسقَط يدوياً إن ظهر — انظر
-- docs/phase-9-hardening.md.)
create or replace function public.forbid_final_sale_items_change()
returns trigger
language plpgsql as $$
declare
  parent_final boolean;
  parent_id uuid;
begin
  parent_id := coalesce(old.sale_id, new.sale_id);
  select is_final into parent_final
    from public.sales where id = parent_id;
  if parent_final then
    raise exception
      'cannot change items of a finalized sale (%)', parent_id;
  end if;
  return coalesce(new, old);
end;
$$;

drop trigger if exists sale_items_final_guard on public.sale_items;
create trigger sale_items_final_guard
  before insert or update or delete on public.sale_items
  for each row execute function public.forbid_final_sale_items_change();

-- 4هـ. عرض تدقيق: كل فاتورة لا يطابق إجماليها مجموع بنودها
-- (ومنها فواتير بلا بنود أصلاً). للتدقيق من محرر SQL بدور
-- postgres؛ وليس مسار فرض (الفرض عند الإغلاق أعلاه).
create or replace view public.sales_total_mismatches as
select
  s.id,
  s.shop_id,
  s.total_yer,
  coalesce(sum(i.qty * i.price_snapshot), 0) as items_total,
  count(i.id) as item_count,
  s.is_final,
  s.created_at
from public.sales s
left join public.sale_items i on i.sale_id = s.id
group by s.id
having round(s.total_yer, 2) <>
       round(coalesce(sum(i.qty * i.price_snapshot), 0), 2);
grant select on public.sales_total_mismatches to authenticated;

-- ترحيل 0003: تشديد RLS + تحقق السيرفر (المرحلة 3 — تدقيق أمني #6 و#16 و#7 و#12).
-- يُطبَّق بعد 0001 و0002 من محرر SQL في لوحة تحكم Supabase أو عبر CLI.
-- لا يُنشئ هذا الملف أي مشروع ولا يُطبَّق على المشروع الحي من هنا؛
-- يطبّقه سالم من لوحة التحكم بعد مراجعته (انظر docs/phase-1.md).
-- لا يعدّل هذا الترحيل 0001 ولا 0002.
--
-- ⚠️ قبل تطبيق هذا الترحيل — تعبئة owner_id للصفوف القديمة:
-- السياسات الجديدة تشترط owner_id = auth.uid() بلا استثناء للصفوف
-- بلا مالك، فأي صف قديم بـ owner_id فارغ سيختفي عن المالك (لا يُحذف،
-- لكنه يصير غير مرئي ولا قابلاً للكتابة عبر API). قبل التطبيق نفّذ
-- لكل جدول من الستة، بمعرّف مالك الدكان (uuid من auth.users):
--   update public.<table> set owner_id = '<owner-uuid>'
--   where owner_id is null;
-- التطبيق نفسه يختم كل صف جديد بـ owner_id عند المزامنة منذ هذه
-- المرحلة (lib/core/sync_service.dart)، فالصفوف الجديدة تحمل مالكها
-- دائماً ولا تحتاج تعبئة لاحقة.
--
-- ما يفعله هذا الترحيل:
-- 1. (#6/#16) إسقاط سياسة profiles_insert_self: لا أحد يستطيع إدخال
--    ملف مالك عبر API بعد اليوم؛ ملف المالك يُنشأ من لوحة التحكم فقط.
-- 2. (#6/#16) استبدال سياسات owner_all_* الست بسياسات تشترط
--    owner_id = auth.uid() فقط (أُزيل استثناء owner_id is null).
-- 3. (#16) تصفير pin_hash/pin_salt الموجودة في السحابة: التطبيق لا
--    يزامن هذين الحقلين أبداً بعد اليوم (انظر sync_service.dart)،
--    وهذا يمسح أي قيم قديمة وصلت إلى السحابة قبل هذا الترحيل.
--    التحقق من PIN يبقى محلياً في التطبيق فقط.
-- 4. (#7/#12) محفّزات تحقق عند الكتابة (انظر «تصميم المحفّزات» أدناه).

-- ============================================================
-- 1 + 2. تشديد سياسات RLS
-- ============================================================
drop policy if exists "profiles_insert_self" on public.profiles;

drop policy if exists "owner_all_categories" on public.categories;
drop policy if exists "owner_all_products" on public.products;
drop policy if exists "owner_all_customers" on public.customers;
drop policy if exists "owner_all_sales" on public.sales;
drop policy if exists "owner_all_sale_items" on public.sale_items;
drop policy if exists "owner_all_debt_ledger" on public.debt_ledger;

create policy "owner_all_categories" on public.categories
  for all to authenticated
  using (public.is_shop_owner() and owner_id = auth.uid())
  with check (public.is_shop_owner() and owner_id = auth.uid());
create policy "owner_all_products" on public.products
  for all to authenticated
  using (public.is_shop_owner() and owner_id = auth.uid())
  with check (public.is_shop_owner() and owner_id = auth.uid());
create policy "owner_all_customers" on public.customers
  for all to authenticated
  using (public.is_shop_owner() and owner_id = auth.uid())
  with check (public.is_shop_owner() and owner_id = auth.uid());
create policy "owner_all_sales" on public.sales
  for all to authenticated
  using (public.is_shop_owner() and owner_id = auth.uid())
  with check (public.is_shop_owner() and owner_id = auth.uid());
create policy "owner_all_sale_items" on public.sale_items
  for all to authenticated
  using (public.is_shop_owner() and owner_id = auth.uid())
  with check (public.is_shop_owner() and owner_id = auth.uid());
create policy "owner_all_debt_ledger" on public.debt_ledger
  for all to authenticated
  using (public.is_shop_owner() and owner_id = auth.uid())
  with check (public.is_shop_owner() and owner_id = auth.uid());

-- ============================================================
-- 3. تصفير تجزئات PIN في السحابة (لا تُزامَن بعد اليوم أبداً)
-- ============================================================
update public.customers
  set pin_hash = '', pin_salt = ''
  where pin_hash <> '' or pin_salt <> '';

-- ============================================================
-- 4. محفّزات التحقق عند الكتابة
-- ------------------------------------------------------------
-- تصميم المحفّزات (مهم — مرتبط بترتيب الإدخال في التطبيق):
-- التطبيق ينشئ الفاتورة أولاً ثم أصنافها واحداً واحداً، وكل upsert
-- من المزامنة معاملة مستقلة. لذلك لا يمكن فرض «مجموع الأصناف =
-- إجمالي الفاتورة» لحظة إدخال كل صنف: فأثناء المزامنة يكون المجموع
-- الجزئي أصغر من الإجمالي حتماً، ومساواة صارمة سترفض كتابات صحيحة.
-- فالمحفّزات تفرض ما يمكن فرضه بأمان لكل كتابة منفردة:
--  * المدفوع ≤ الإجمالي في الفاتورة نفسها.
--  * مجموع الأصناف ≤ إجمالي الفاتورة (يمنع تضخيم الفاتورة أو
--    تجاوز إجماليها، ويسمح بالمزامنة الجزئية أثناء رفع الأصناف).
--  * balance_after في دفتر الديون = الرصيد السابق ± المبلغ،
--    والتسديد لا يجعل الرصيد سالباً.
--  * المخزون لا يصير سالباً أبداً.
-- المساواة الكاملة (مجموع الأصناف = الإجمالي) لا تُفرض هنا؛
-- لفرضها لاحقاً يلزم إرسال الفاتورة وأصنافها في معاملة واحدة
-- أو إضافة علامة «فاتورة مكتملة» — عمل لاحق، لا في هذا الترحيل.
-- ============================================================

-- الفاتورة: المدفوع ≤ الإجمالي، وعند تعديل الإجمالي يجب أن يبقى
-- مجموع أصنافها الحالية ≤ الإجمالي الجديد.
create or replace function public.validate_sale_amounts()
returns trigger
language plpgsql as $$
declare
  items_total numeric(12, 2);
begin
  if new.paid_yer > new.total_yer then
    raise exception 'paid_yer (%) exceeds total_yer (%)', new.paid_yer, new.total_yer;
  end if;
  if tg_op = 'UPDATE' and new.total_yer <> old.total_yer then
    select coalesce(sum(qty * price_snapshot), 0)
      into items_total
      from public.sale_items
      where sale_id = new.id;
    if items_total > new.total_yer then
      raise exception 'sale_items total (%) exceeds total_yer (%)', items_total, new.total_yer;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists validate_sale_amounts_trigger on public.sales;
create trigger validate_sale_amounts_trigger
  before insert or update on public.sales
  for each row execute function public.validate_sale_amounts();

-- أصناف الفاتورة: بعد كل إدخال/تعديل/حذف، مجموع أصناف الفاتورة
-- يجب ألا يتجاوز إجماليها. يُفحص AFTER حتى يشمل الصف الجديد
-- نفسه (BEFORE لا يرى أثر الإدخال بعد).
create or replace function public.validate_sale_items_total()
returns trigger
language plpgsql as $$
declare
  sale_total numeric(12, 2);
  items_total numeric(12, 2);
  target_sale_id uuid;
begin
  target_sale_id := coalesce(new.sale_id, old.sale_id);
  select total_yer into sale_total
    from public.sales
    where id = target_sale_id;
  -- بلا فاتورة مطابقة (لا يحدث مع قيد FK) لا يُفرض شيء هنا.
  if sale_total is null then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;
  select coalesce(sum(qty * price_snapshot), 0)
    into items_total
    from public.sale_items
    where sale_id = target_sale_id;
  if items_total > sale_total then
    raise exception 'sale_items total (%) exceeds sale total (%)', items_total, sale_total;
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists validate_sale_items_total_trigger on public.sale_items;
create trigger validate_sale_items_total_trigger
  after insert or update or delete on public.sale_items
  for each row execute function public.validate_sale_items_total();

-- دفتر الديون: balance_after يجب أن يساوي الرصيد السابق ± المبلغ،
-- والتسديد لا يجعل الرصيد سالباً.
-- «السابق» هو آخر حركة للزبون نفسه قبل هذه الحركة زمنياً
-- (created_at ثم id لكسر التعادل). وتُستثنى الحركة نفسها عند
-- التحديث (إعادة مزامنة الصف نفسه).
-- قيد عملي: يُتحقق فقط عندما تكون الحركة الجديدة هي الأحدث
-- للزبون؛ فإعادة مزامنة حركة قديمة (أو إدخال حركة بتاريخ أقدم)
-- لا تُرفض بسبب حركات لاحقة وُجدت بعدها — فالتحقق حينها بلا
-- معنى لأن الرصيد بعدها تغيّر بحركات أحدث.
create or replace function public.validate_debt_balance()
returns trigger
language plpgsql as $$
declare
  prev_balance numeric(12, 2);
  expected numeric(12, 2);
  has_later boolean;
begin
  select exists (
    select 1 from public.debt_ledger
    where customer_id = new.customer_id
      and id <> new.id
      and (created_at, id) > (new.created_at, new.id)
  ) into has_later;
  if has_later then
    return new;
  end if;
  select balance_after into prev_balance
    from public.debt_ledger
    where customer_id = new.customer_id
      and id <> new.id
      and (created_at, id) < (new.created_at, new.id)
    order by created_at desc, id desc
    limit 1;
  prev_balance := coalesce(prev_balance, 0);
  if new.kind = 'debt' then
    expected := prev_balance + new.amount_yer;
  elsif new.kind = 'payment' then
    expected := prev_balance - new.amount_yer;
    if expected < 0 then
      raise exception 'payment exceeds outstanding balance (%)', prev_balance;
    end if;
  else
    raise exception 'unknown debt_ledger kind: %', new.kind;
  end if;
  if new.balance_after <> expected then
    raise exception 'balance_after (%) does not match expected (%)', new.balance_after, expected;
  end if;
  return new;
end;
$$;

drop trigger if exists validate_debt_balance_trigger on public.debt_ledger;
create trigger validate_debt_balance_trigger
  before insert or update on public.debt_ledger
  for each row execute function public.validate_debt_balance();

-- المنتجات: المخزون لا يصير سالباً أبداً (رسالة واضحة فوق قيد
-- CHECK الموجود في 0001).
create or replace function public.validate_product_stock()
returns trigger
language plpgsql as $$
begin
  if new.stock < 0 then
    raise exception 'stock must not be negative (product %)', new.id;
  end if;
  return new;
end;
$$;

drop trigger if exists validate_product_stock_trigger on public.products;
create trigger validate_product_stock_trigger
  before insert or update on public.products
  for each row execute function public.validate_product_stock();

-- ============================================================
-- 5. أعمدة صور المنتجات والتفاصيل (المرحلة 4)
-- ============================================================
-- image_path: مسار ملف الصورة على جهاز المالك كنص فقط؛ ملف
-- الصورة نفسه لا يُرفع إلى Supabase — فالمسار صالح على جهاز
-- المالك فقط، ولا يُعتمد عليه لعرض الصورة من جهاز آخر.
-- لرفع ملفات الصور نفسها يلزم إنشاء Bucket في Supabase
-- Storage ورفع الملف إليه وتسجيل رابطه بدل المسار المحلي
-- (خطوة لاحقة).
-- description: وصف اختياري للمنتج.
-- cost_price: سعر الشراء/التكلفة اختياري (للمقارنة مع سعر البيع).
alter table public.products
  add column if not exists image_path text not null default '',
  add column if not exists description text not null default '',
  add column if not exists cost_price numeric(12, 2)
    check (cost_price is null or cost_price >= 0);

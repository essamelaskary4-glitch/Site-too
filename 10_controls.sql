-- 10_controls.sql — الضوابط التشغيلية (قرارات تشغيلية افتراضية، كلها قابلة للتعديل من جدول settings)
-- شغّله بعد 1 و4 و6 و8 و9. لا يحذف بيانات. راجع BRIEFING_GAPS.md وDECISIONS.md.

-- ---------- سياسة التشغيل (أعمدة جديدة في settings بقيم افتراضية محافظة) ----------
alter table public.settings add column if not exists max_daily_hours numeric not null default 8 check (max_daily_hours>0 and max_daily_hours<=24);
alter table public.settings add column if not exists require_booking_hourly boolean not null default true;
alter table public.settings add column if not exists require_payment_hourly boolean not null default true;
alter table public.settings add column if not exists free_cancel_hours numeric not null default 24 check (free_cancel_hours>=0);

-- ---------- توسيع قيود الحالات (تُضاف قيم ولا يُحذف شيء) ----------
do $$ declare c record; begin
  for c in select conname from pg_constraint where conrelid='public.orders'::regclass and contype='c' and pg_get_constraintdef(oid) like '%قيد التنفيذ%' loop
    execute format('alter table public.orders drop constraint %I',c.conname); end loop;
  alter table public.orders add constraint orders_status_chk check (status in ('قيد التنفيذ','مسلّم','ملغى','منفذ جزئي','عدم حضور'));
  for c in select conname from pg_constraint where conrelid='public.bookings'::regclass and contype='c' and pg_get_constraintdef(oid) like '%بانتظار رد المقدم%' loop
    execute format('alter table public.bookings drop constraint %I',c.conname); end loop;
  alter table public.bookings add constraint bookings_status_chk check (status in ('بانتظار رد المقدم','مقبول','مؤكد','ملغى','مكتمل','لم يحضر'));
  for c in select conname from pg_constraint where conrelid='public.financial_movements'::regclass and contype='c' and pg_get_constraintdef(oid) like '%تحصيل%' loop
    execute format('alter table public.financial_movements drop constraint %I',c.conname); end loop;
  alter table public.financial_movements add constraint movements_type_chk check (movement_type in ('تحصيل','أجر مقدم','رسوم','استرداد','تسوية','تعديل','تعويض','تعديل فاتورة','تعديل أجر مقدم','إنجاز جزئي','تغيير نطاق'));
  for c in select conname from pg_constraint where conrelid='public.financial_movements'::regclass and contype='c' and pg_get_constraintdef(oid) like '%معلق%' loop
    execute format('alter table public.financial_movements drop constraint %I',c.conname); end loop;
  alter table public.financial_movements add constraint movements_status_chk check (status in ('مسودة','معلق','معتمد','تم التنفيذ','مرفوض','ملغي'));
end $$;

-- ---------- أعمدة جديدة ----------
alter table public.orders add column if not exists overtime_pending_minutes numeric not null default 0 check (overtime_pending_minutes>=0);
alter table public.orders add column if not exists client_billed_minutes numeric check (client_billed_minutes>=0);
alter table public.bookings add column if not exists overtime_status text not null default 'غير مطلوب' check (overtime_status in ('غير مطلوب','بانتظار الاعتماد','معتمد','مرفوض'));
alter table public.bookings add column if not exists overtime_ref text;
alter table public.bookings add column if not exists overtime_decided_by uuid references auth.users(id);
alter table public.bookings add column if not exists overtime_decided_at timestamptz;
alter table public.bookings add column if not exists cancelled_by text check (cancelled_by in ('العميل','المقدم','الإدارة'));
alter table public.bookings add column if not exists cancelled_at timestamptz;
alter table public.bookings add column if not exists late_cancel boolean;
alter table public.bookings add column if not exists executed_at timestamptz;
alter table public.provider_rates add column if not exists accepts_urgent boolean not null default true;

-- اعتماد التعديل منفصل عن اعتماد الأجر: الأجر المعتمد لا يشمل العلاوة/الخصم إلا بعد اعتمادها صراحة
do $$ begin
  if not exists(select 1 from information_schema.columns where table_schema='public' and table_name='provider_rates' and column_name='adjustment_approved') then
    alter table public.provider_rates add column adjustment_approved boolean not null default false;
    update public.provider_rates set adjustment_approved=true where admin_approved;  -- الاعتمادات السابقة شملت التعديل
    alter table public.provider_rates drop column approved_pay;
    alter table public.provider_rates add column approved_pay numeric generated always as (
      case when admin_approved then proposed_pay*(1+case when adjustment_approved then case adjust_type when 'علاوة' then adjust_pct when 'خصم' then -adjust_pct else 0 end else 0 end) end) stored;
  end if;
end $$;

-- ---------- إغلاق الأشهر ----------
create table if not exists public.monthly_closings(
  month date primary key check (month=date_trunc('month',month)::date),
  is_closed boolean not null default true,
  closed_at timestamptz not null default now(),
  closed_by uuid references auth.users(id),
  notes text,
  reopened_at timestamptz,
  reopened_by uuid references auth.users(id),
  reopen_reason text
);
alter table public.monthly_closings enable row level security;
drop policy if exists admin_all on public.monthly_closings;
create policy admin_all on public.monthly_closings for all using (public.is_admin()) with check (public.is_admin());
revoke all on public.monthly_closings from anon, authenticated;

create or replace function public.month_is_closed(p_date date) returns boolean
language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce((select is_closed from public.monthly_closings where month=date_trunc('month',p_date)::date),false) $$;

alter table public.bookings add column if not exists payment_reference text;

-- ---------- الوقت الفعلي: سقف الأجر بالساعة = الوقت المحجوز، والزائد ينتظر اعتماد المدير ----------
create or replace function public.apply_reported_minutes(p_order text,p_total numeric) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare o public.orders; s public.settings; cap numeric; ot_ok boolean; accepted numeric; pending numeric; b public.bookings; day date; others numeric; maxm numeric;
begin
  select * into o from public.orders where order_id=p_order for update;
  select * into s from public.settings limit 1;
  if o.order_type<>'بالساعة' or not coalesce(s.require_booking_hourly,true) then
    update public.orders set actual_minutes=p_total,overtime_pending_minutes=0 where order_id=p_order;
    return jsonb_build_object('accepted_minutes',p_total,'pending_overtime_minutes',0,'capped',false);
  end if;
  select coalesce(sum(extract(epoch from (b2.ends_at-b2.starts_at))/60),0),bool_or(b2.overtime_status='معتمد') into cap,ot_ok
    from public.bookings b2 where b2.order_id=p_order and b2.status in ('مؤكد','مكتمل');
  if cap<=0 then raise exception 'لا يمكن تسجيل وقت لطلب بالساعة قبل وجود حجز مؤكد له'; end if;
  if p_total<=cap or coalesce(ot_ok,false) then accepted:=p_total; pending:=0; else accepted:=cap; pending:=p_total-cap; end if;
  select * into b from public.bookings where order_id=p_order and status in ('مؤكد','مكتمل') order by starts_at limit 1;
  day:=(b.starts_at at time zone b.timezone)::date; maxm:=coalesce(s.max_daily_hours,8)*60;
  select coalesce(sum(o2.actual_minutes),0) into others from public.orders o2
    where o2.provider_name=o.provider_name and o2.order_id<>p_order and o2.order_type='بالساعة'
      and exists(select 1 from public.bookings b3 where b3.order_id=o2.order_id and b3.status in ('مؤكد','مكتمل') and (b3.starts_at at time zone b3.timezone)::date=day);
  if others+accepted>maxm+0.01 then raise exception 'يتجاوز الحد اليومي لساعات العمل (% ساعات) لهذا المقدم في ذلك اليوم',coalesce(s.max_daily_hours,8); end if;
  update public.orders set actual_minutes=accepted,overtime_pending_minutes=pending where order_id=p_order;
  if pending>0 then update public.bookings set overtime_status='بانتظار الاعتماد' where booking_id=b.booking_id and overtime_status in ('غير مطلوب','مرفوض'); end if;
  return jsonb_build_object('accepted_minutes',accepted,'pending_overtime_minutes',pending,'capped',pending>0);
end $$;

create or replace function public.provider_report_time(p_order text,p_minutes numeric,p_costs numeric default 0) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if public.provider_name_of_me() is null or p_minutes is null or p_minutes<=0 or p_minutes>1440*7 then raise exception 'بيانات الوقت غير صالحة'; end if;
  perform 1 from public.orders where order_id=p_order and provider_name=public.provider_name_of_me() and status='قيد التنفيذ' for update;
  if not found then raise exception 'الطلب غير موجود أو غير مسند إليك'; end if;
  perform public.apply_reported_minutes(p_order,p_minutes);
  update public.orders set actual_direct_costs=coalesce(p_costs,0) where order_id=p_order;
end $$;

create or replace function public.provider_log_work(p_order text,p_minutes numeric,p_note text default null) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
declare me text:=public.provider_name_of_me(); o public.orders;
begin
  if me is null or p_minutes<=0 or p_minutes>1440 then raise exception 'بيانات الوقت غير صالحة'; end if;
  select * into o from public.orders where order_id=p_order and provider_name=me and status='قيد التنفيذ' for update;
  if not found then raise exception 'الطلب غير موجود أو غير مسند إليك أو ليس قيد التنفيذ'; end if;
  perform public.apply_reported_minutes(p_order,coalesce(o.actual_minutes,0)+o.overtime_pending_minutes+p_minutes);
  insert into public.work_logs(order_id,provider_name,minutes,note) values(p_order,me,p_minutes,left(p_note,1000));
end $$;

create or replace function public.admin_decide_overtime(p_booking bigint,p_approve boolean,p_ref text default null,p_bill_client boolean default false) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare b public.bookings; o public.orders; s public.settings; day date; others numeric; pend numeric; maxm numeric; ref text:=nullif(trim(coalesce(p_ref,'')),'');
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select * into b from public.bookings where booking_id=p_booking for update;
  if not found or b.overtime_status<>'بانتظار الاعتماد' then raise exception 'لا يوجد وقت إضافي بانتظار الاعتماد لهذا الحجز'; end if;
  select * into o from public.orders where order_id=b.order_id for update; select * into s from public.settings limit 1;
  pend:=o.overtime_pending_minutes;
  if p_approve then
    if ref is null then raise exception 'مرجع الاعتماد مطلوب عند اعتماد الوقت الإضافي'; end if;
    day:=(b.starts_at at time zone b.timezone)::date; maxm:=coalesce(s.max_daily_hours,8)*60;
    select coalesce(sum(o2.actual_minutes),0) into others from public.orders o2 where o2.provider_name=o.provider_name and o2.order_id<>o.order_id and o2.order_type='بالساعة'
      and exists(select 1 from public.bookings b3 where b3.order_id=o2.order_id and b3.status in ('مؤكد','مكتمل') and (b3.starts_at at time zone b3.timezone)::date=day);
    if others+coalesce(o.actual_minutes,0)+pend>maxm+0.01 then raise exception 'لا يُعتمد الوقت الإضافي: يتجاوز الحد اليومي (% ساعات)',coalesce(s.max_daily_hours,8); end if;
    update public.orders set actual_minutes=coalesce(actual_minutes,0)+pend,overtime_pending_minutes=0,
      client_billed_minutes=case when p_bill_client then coalesce(client_billed_minutes,extract(epoch from (b.ends_at-b.starts_at))/60)+pend else client_billed_minutes end where order_id=o.order_id;
    update public.bookings set overtime_status='معتمد',overtime_ref=ref,overtime_decided_by=auth.uid(),overtime_decided_at=now() where booking_id=p_booking;
  else
    update public.orders set overtime_pending_minutes=0 where order_id=o.order_id;
    update public.bookings set overtime_status='مرفوض',overtime_ref=ref,overtime_decided_by=auth.uid(),overtime_decided_at=now() where booking_id=p_booking;
  end if;
  return jsonb_build_object('booking_id',p_booking,'approved',p_approve,'minutes',pend);
end $$;

-- ---------- الإتاحة: حد الساعات اليومي وسعر معتمد ----------
create or replace function public.provider_availability_save(p_type text,p_name text,p_weekday int,p_start time,p_end time,p_timezone text default 'Africa/Cairo') returns bigint
language plpgsql security definer set search_path=public,pg_temp as $$
declare me text:=public.provider_name_of_me(); wid bigint; s public.settings; existing numeric;
begin
  if me is null then raise exception 'غير مسموح'; end if;
  if p_type not in ('بالساعة','بالخدمة') or p_weekday not between 0 and 6 or p_end<=p_start then raise exception 'بيانات نافذة الإتاحة غير صالحة'; end if;
  if p_type='بالساعة' and not exists(select 1 from public.hourly_levels where skill_level=p_name) then raise exception 'مستوى الساعة غير موجود'; end if;
  if p_type='بالخدمة' and not exists(select 1 from public.services where service_name=p_name) then raise exception 'الخدمة غير موجودة'; end if;
  if not exists(select 1 from public.provider_rates r where r.provider_name=me and r.service_or_level=p_name and r.pricing_type=case p_type when 'بالساعة' then 'بالساعة' else 'بالوحدة' end and r.approved_pay>0) then
    raise exception 'لا يوجد أجر معتمد لهذا المستوى/الخدمة: اطلب اعتماد أجرك أولاً ثم أضف الإتاحة'; end if;
  select * into s from public.settings limit 1;
  perform pg_advisory_xact_lock(hashtext(me||':'||p_weekday)::bigint);
  if exists(select 1 from public.availability_windows w where w.provider_name=me and w.weekday=p_weekday and w.active and p_start<w.ends_at and p_end>w.starts_at) then raise exception 'تتداخل النافذة مع إتاحة مسجلة'; end if;
  select coalesce(sum(extract(epoch from (w.ends_at-w.starts_at))/60),0) into existing from public.availability_windows w where w.provider_name=me and w.weekday=p_weekday and w.active;
  if existing+extract(epoch from (p_end-p_start))/60>coalesce(s.max_daily_hours,8)*60+0.01 then raise exception 'إجمالي الإتاحة اليومية يتجاوز % ساعات',coalesce(s.max_daily_hours,8); end if;
  insert into public.availability_windows(provider_name,work_type,service_or_level,weekday,starts_at,ends_at,timezone)
  values(me,p_type,p_name,p_weekday,p_start,p_end,coalesce(nullif(p_timezone,''),'Africa/Cairo')) returning window_id into wid;
  return wid;
end $$;

-- ---------- الحجز: حد الساعات اليومية ----------
create or replace function public.client_create_booking(p_order text,p_start timestamptz,p_end timestamptz,p_timezone text default 'Africa/Cairo') returns bigint
language plpgsql security definer set search_path=public,pg_temp as $$
declare o public.orders; provider text; loc_dow int; loc_start time; loc_end time; duration_min numeric; bid bigint; tz text; day date; booked numeric; maxh numeric;
begin
  if auth.uid() is null or public.my_role() not in ('client','admin') then raise exception 'غير مسموح'; end if;
  if p_end<=p_start or p_start<=now() then raise exception 'موعد الحجز غير صالح'; end if;
  select * into o from public.orders where order_id=p_order and (client_id=auth.uid() or public.is_admin());
  if not found then raise exception 'الطلب غير موجود'; end if;
  provider:=o.provider_name; if provider is null then raise exception 'لا يوجد مقدم مسند للطلب'; end if;
  tz:=coalesce(nullif(p_timezone,''),'Africa/Cairo'); duration_min:=extract(epoch from (p_end-p_start))/60;
  if o.order_type='بالساعة' and duration_min+0.01<coalesce(o.quantity,0)*60 then raise exception 'مدة الموعد أقل من الساعات المتفق عليها'; end if;
  select extract(dow from (p_start at time zone tz))::int,(p_start at time zone tz)::time,(p_end at time zone tz)::time into loc_dow,loc_start,loc_end;
  if not exists(select 1 from public.availability_windows w where w.provider_name=provider and w.active and w.weekday=loc_dow
      and w.service_or_level=o.service_or_level and w.starts_at<=loc_start and w.ends_at>=loc_end) then raise exception 'الموعد خارج نوافذ إتاحة مقدم الخدمة'; end if;
  perform pg_advisory_xact_lock(hashtext(provider));
  if exists(select 1 from public.bookings b where b.provider_name=provider and b.status in ('بانتظار رد المقدم','مقبول','مؤكد') and p_start<b.ends_at and p_end>b.starts_at) then raise exception 'يوجد حجز آخر متداخل'; end if;
  day:=(p_start at time zone tz)::date; select max_daily_hours into maxh from public.settings limit 1;
  select coalesce(sum(extract(epoch from (b.ends_at-b.starts_at))/60),0) into booked from public.bookings b
    where b.provider_name=provider and b.status in ('بانتظار رد المقدم','مقبول','مؤكد','مكتمل') and (b.starts_at at time zone b.timezone)::date=day;
  if booked+duration_min>coalesce(maxh,8)*60+0.01 then raise exception 'يتجاوز الحد اليومي لساعات مقدم الخدمة (% ساعات)',coalesce(maxh,8); end if;
  insert into public.bookings(order_id,provider_name,client_id,starts_at,ends_at,timezone) values(o.order_id,provider,auth.uid(),p_start,p_end,tz) returning booking_id into bid;
  return bid;
end $$;

-- ---------- تأكيد العميل لا يسجل «مدفوع»؛ الدفع يسجله المدير بمرجع ----------
create or replace function public.client_confirm_booking(p_booking bigint,p_paid boolean default false) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  update public.bookings set status='مؤكد',client_confirmed_at=now(),payment_status=case when p_paid and payment_status='غير مسجل' then 'معلق' else payment_status end
  where booking_id=p_booking and client_id=auth.uid() and status='مقبول';
  if not found then raise exception 'الحجز غير موجود أو غير مقبول'; end if;
end $$;

create or replace function public.admin_set_booking_payment(p_booking bigint,p_status text,p_reference text default null) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if p_status not in ('غير مسجل','معلق','مدفوع','مسترد','متنازع عليه') then raise exception 'حالة دفع غير صالحة'; end if;
  if p_status in ('مدفوع','مسترد') and nullif(trim(coalesce(p_reference,'')),'') is null then raise exception 'مرجع العملية مطلوب لتسجيل %',p_status; end if;
  update public.bookings set payment_status=p_status,payment_reference=coalesce(nullif(trim(p_reference),''),payment_reference) where booking_id=p_booking;
  if not found then raise exception 'الحجز غير موجود'; end if;
end $$;

-- ---------- دورة الحجز: إلغاء، تنفيذ، عدم حضور ----------
create or replace function public.client_cancel_booking(p_booking bigint,p_note text default null) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare b public.bookings; s public.settings; late boolean; by_ text;
begin
  if auth.uid() is null then raise exception 'غير مسموح'; end if;
  select * into b from public.bookings where booking_id=p_booking and (client_id=auth.uid() or public.is_admin()) for update;
  if not found then raise exception 'الحجز غير موجود'; end if;
  if b.status not in ('بانتظار رد المقدم','مقبول','مؤكد') then raise exception 'لا يمكن إلغاء حجز بهذه الحالة'; end if;
  select * into s from public.settings limit 1;
  late:=(b.starts_at-now())<(coalesce(s.free_cancel_hours,24)*interval '1 hour');
  by_:=case when b.client_id=auth.uid() then 'العميل' else 'الإدارة' end;
  update public.bookings set status='ملغى',cancelled_by=by_,cancelled_at=now(),late_cancel=late,cancellation_note=left(p_note,1000) where booking_id=p_booking;
  return jsonb_build_object('late_cancel',late,'payment_status',b.payment_status,
    'advice',case when late and b.payment_status='مدفوع' then 'إلغاء متأخر لحجز مدفوع: سجّل حركة تعويض/استرداد بموافقة الطرفين' else null end);
end $$;

create or replace function public.provider_booking_execute(p_booking bigint) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  update public.bookings set status='مكتمل',executed_at=now() where booking_id=p_booking and provider_name=public.provider_name_of_me() and status='مؤكد' and starts_at<=now();
  if not found then raise exception 'الحجز غير موجود أو غير مؤكد أو لم يحن موعده بعد'; end if;
end $$;

create or replace function public.admin_mark_no_show(p_booking bigint,p_party text,p_note text default null) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
declare b public.bookings;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if p_party not in ('العميل','المقدم') then raise exception 'حدد الطرف الذي لم يحضر: العميل أو المقدم'; end if;
  select * into b from public.bookings where booking_id=p_booking for update;
  if not found or b.status not in ('مقبول','مؤكد') then raise exception 'الحجز غير موجود أو ليس في حالة تسمح بتسجيل عدم الحضور'; end if;
  if b.starts_at>now() then raise exception 'لم يحن موعد الحجز بعد'; end if;
  update public.bookings set status='لم يحضر',cancellation_note=left('عدم حضور '||p_party||coalesce(': '||p_note,''),1000) where booking_id=p_booking;
  update public.orders set status='عدم حضور' where order_id=b.order_id and status='قيد التنفيذ';
end $$;

create or replace function public.admin_set_order_status(p_order text,p_status text,p_note text default null) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if p_status not in ('منفذ جزئي','عدم حضور','ملغى') then raise exception 'حالة غير مسموحة من هذه الدالة'; end if;
  update public.orders set status=p_status where order_id=p_order and status='قيد التنفيذ';
  if not found then raise exception 'الطلب غير موجود أو ليس قيد التنفيذ'; end if;
end $$;

-- ---------- حارس التسليم وقفل الأشهر المغلقة على الطلبات ----------
create or replace function public.orders_guard() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare s public.settings; b public.bookings;
begin
  if (OLD.delivered_at is not null and public.month_is_closed(OLD.delivered_at)) or (NEW.delivered_at is not null and public.month_is_closed(NEW.delivered_at)) then
    raise exception 'الشهر مقفل: لا يمكن تعديل طلب مسلّم فيه (أعد فتح الشهر أولاً)'; end if;
  if NEW.status='مسلّم' and OLD.status is distinct from 'مسلّم' and NEW.order_type='بالساعة' then
    select * into s from public.settings limit 1;
    if coalesce(s.require_booking_hourly,true) then
      select * into b from public.bookings where order_id=NEW.order_id and status='مكتمل' order by executed_at desc nulls last limit 1;
      if not found then raise exception 'لا يمكن تسليم طلب بالساعة قبل تنفيذ حجز مؤكد له'; end if;
      if coalesce(NEW.actual_minutes,0)<=0 then raise exception 'لا وقت فعلي مسجل للطلب'; end if;
      if coalesce(NEW.overtime_pending_minutes,0)>0 or exists(select 1 from public.bookings x where x.order_id=NEW.order_id and x.overtime_status='بانتظار الاعتماد') then
        raise exception 'يوجد وقت إضافي بانتظار الاعتماد: قرّر فيه قبل التسليم'; end if;
      if coalesce(s.require_payment_hourly,true) and b.payment_status<>'مدفوع' then raise exception 'الدفع غير مسجل للحجز: لا يُسلَّم الطلب قبل تسجيل دفع العميل'; end if;
    end if;
  end if;
  return NEW;
end $$;
drop trigger if exists orders_guard_trg on public.orders;
create trigger orders_guard_trg before update on public.orders for each row execute function public.orders_guard();

-- ---------- الحركات المالية: أنواع جديدة، موافقة الطرفين، تنفيذ بمرجع، إلغاء، قفل الأشهر ----------
create or replace function public.movement_needs_both(p_type text) returns boolean
language sql immutable as $$ select p_type in ('استرداد','تعويض','تعديل فاتورة','تعديل أجر مقدم','إنجاز جزئي','تغيير نطاق') $$;

create or replace function public.admin_record_movement(p_reference text,p_order text,p_type text,p_amount numeric,p_date date default current_date,p_status text default 'معلق',p_beneficiary text default null,p_external text default null,p_notes text default null) returns bigint
language plpgsql security definer set search_path=public,pg_temp as $$
declare mid bigint; st text:=coalesce(p_status,'معلق');
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if nullif(trim(p_reference),'') is null or p_amount is null or p_amount<0 then raise exception 'مرجع/مبلغ غير صالح'; end if;
  if st not in ('مسودة','معلق','معتمد','تم التنفيذ') then raise exception 'حالة غير صالحة عند التسجيل'; end if;
  if public.movement_needs_both(p_type) and st in ('معتمد','تم التنفيذ') then raise exception 'حركات % لا تُسجَّل معتمدة مباشرة: يلزم موافقة المقدم والعميل ثم اعتماد الإدارة',p_type; end if;
  if st='تم التنفيذ' and nullif(trim(coalesce(p_external,'')),'') is null then raise exception 'مرجع التحويل الخارجي مطلوب لحركة منفذة'; end if;
  insert into public.financial_movements(reference_code,order_id,movement_type,amount,occurred_at,status,beneficiary,approved_by,approved_at,external_reference,notes)
  values(trim(p_reference),p_order,p_type,p_amount,coalesce(p_date,current_date),st,p_beneficiary,
    case when st in ('معتمد','تم التنفيذ') then auth.uid() end,case when st in ('معتمد','تم التنفيذ') then now() end,nullif(trim(p_external),''),p_notes) returning movement_id into mid;
  return mid;
end $$;

create or replace function public.admin_approve_movement(p_movement bigint,p_approved boolean,p_notes text default null) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
declare f public.financial_movements;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select * into f from public.financial_movements where movement_id=p_movement and status='معلق' for update;
  if not found then raise exception 'الحركة غير موجودة أو سبق اعتمادها'; end if;
  if p_approved and public.movement_needs_both(f.movement_type) and (f.provider_approved_at is null or f.client_approved_at is null) then
    raise exception 'يلزم موافقة المقدم والعميل قبل اعتماد حركة %',f.movement_type; end if;
  update public.financial_movements set status=case when p_approved then 'معتمد' else 'مرفوض' end,
    approved_by=case when p_approved then auth.uid() else null end,approved_at=case when p_approved then now() else null end,
    notes=coalesce(nullif(p_notes,''),notes) where movement_id=p_movement;
end $$;

create or replace function public.admin_execute_movement(p_movement bigint,p_external text) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if nullif(trim(coalesce(p_external,'')),'') is null then raise exception 'مرجع التحويل الخارجي مطلوب'; end if;
  update public.financial_movements set status='تم التنفيذ',external_reference=trim(p_external) where movement_id=p_movement and status='معتمد';
  if not found then raise exception 'الحركة غير موجودة أو ليست معتمدة'; end if;
end $$;

create or replace function public.admin_cancel_movement(p_movement bigint,p_note text default null) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  update public.financial_movements set status='ملغي',notes=coalesce(nullif(p_note,''),notes) where movement_id=p_movement and status in ('مسودة','معلق','معتمد');
  if not found then raise exception 'الحركة غير موجودة أو لا يمكن إلغاؤها (منفذة أو مرفوضة)'; end if;
end $$;

create or replace function public.provider_decide_movement(p_movement bigint,p_approve boolean) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if public.provider_name_of_me() is null then raise exception 'غير مسموح'; end if;
  update public.financial_movements f set provider_approved_at=case when p_approve then now() end,status=case when p_approve then f.status else 'مرفوض' end
   where f.movement_id=p_movement and f.status='معلق'
     and exists(select 1 from public.orders o where o.order_id=f.order_id and o.provider_name=public.provider_name_of_me());
  if not found then raise exception 'الحركة غير موجودة أو ليست بانتظار موافقتك'; end if;
end $$;

create or replace function public.client_decide_movement(p_movement bigint,p_approve boolean) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if auth.uid() is null then raise exception 'غير مسموح'; end if;
  update public.financial_movements f set client_approved_at=case when p_approve then now() end,status=case when p_approve then f.status else 'مرفوض' end
   where f.movement_id=p_movement and f.status='معلق'
     and exists(select 1 from public.orders o where o.order_id=f.order_id and o.client_id=auth.uid());
  if not found then raise exception 'الحركة غير موجودة أو ليست بانتظار موافقتك'; end if;
end $$;

create or replace function public.movements_guard() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if TG_OP='INSERT' then
    if public.month_is_closed(NEW.occurred_at) then raise exception 'الشهر مقفل: لا تُضاف حركات بتاريخ فيه'; end if; return NEW;
  elsif TG_OP='DELETE' then
    if public.month_is_closed(OLD.occurred_at) then raise exception 'الشهر مقفل: لا تُحذف حركات منه'; end if; return OLD;
  else
    if public.month_is_closed(OLD.occurred_at) or public.month_is_closed(NEW.occurred_at) then raise exception 'الشهر مقفل: لا تُعدَّل حركات فيه (أعد فتح الشهر أولاً)'; end if; return NEW;
  end if;
end $$;
drop trigger if exists movements_guard_trg on public.financial_movements;
create trigger movements_guard_trg before insert or update or delete on public.financial_movements for each row execute function public.movements_guard();

-- ---------- حارس الإغلاق الشهري ----------
create or replace function public.admin_close_check(p_month date) returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare m0 date:=date_trunc('month',p_month)::date; m1 date:=(date_trunc('month',p_month)+interval '1 month')::date; b jsonb:='[]'::jsonb; n int; ids text;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if m1>current_date then b:=b||jsonb_build_object('type','الشهر لم ينتهِ بعد','count',1,'detail','لا يُقفل شهر قبل انتهائه'); end if;
  select count(*),string_agg(o.order_id,', ' order by o.order_id) into n,ids from public.orders o
   where o.status='مسلّم' and o.delivered_at>=m0 and o.delivered_at<m1 and coalesce(o.approved_value,o.agreed_price,0)>0
     and not exists(select 1 from public.provider_rates r where r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
       and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end and r.approved_pay is not null);
  if n>0 then b:=b||jsonb_build_object('type','طلبات مسلّمة بلا أجر معتمد','count',n,'detail',left(ids,300)); end if;
  select count(*),string_agg(reference_code,', ') into n,ids from public.financial_movements where occurred_at>=m0 and occurred_at<m1 and status in ('مسودة','معلق');
  if n>0 then b:=b||jsonb_build_object('type','حركات مالية غير محسومة','count',n,'detail',left(ids,300)); end if;
  select count(*),string_agg(reference_code,', ') into n,ids from public.financial_movements where occurred_at>=m0 and occurred_at<m1 and status='معتمد' and movement_type in ('تحصيل','أجر مقدم','استرداد','تعويض');
  if n>0 then b:=b||jsonb_build_object('type','حركات معتمدة لم تُنفَّذ بمرجع تحويل','count',n,'detail',left(ids,300)); end if;
  select count(*),string_agg(booking_id::text,', ') into n,ids from public.bookings where starts_at>=m0 and starts_at<m1 and overtime_status='بانتظار الاعتماد';
  if n>0 then b:=b||jsonb_build_object('type','وقت إضافي بانتظار الاعتماد','count',n,'detail',left(ids,300)); end if;
  select count(*),string_agg(booking_id::text,', ') into n,ids from public.bookings where starts_at>=m0 and starts_at<m1 and status='مؤكد' and ends_at<now();
  if n>0 then b:=b||jsonb_build_object('type','حجوزات مؤكدة انتهى موعدها ولم تُنفَّذ ولم يُسجَّل عدم حضور','count',n,'detail',left(ids,300)); end if;
  return jsonb_build_object('month',to_char(m0,'YYYY-MM'),'ok',jsonb_array_length(b)=0,'blockers',b,'is_closed',public.month_is_closed(m0));
end $$;

create or replace function public.admin_close_month(p_month date,p_notes text default null) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare c jsonb; m0 date:=date_trunc('month',p_month)::date;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if public.month_is_closed(m0) then raise exception 'الشهر مقفل بالفعل'; end if;
  c:=public.admin_close_check(m0);
  if not (c->>'ok')::boolean then raise exception 'لا يمكن إقفال الشهر: %',(select string_agg((x->>'type')||' ('||(x->>'count')||')','، ') from jsonb_array_elements(c->'blockers') x); end if;
  insert into public.monthly_closings(month,is_closed,closed_at,closed_by,notes) values(m0,true,now(),auth.uid(),left(p_notes,1000))
  on conflict(month) do update set is_closed=true,closed_at=now(),closed_by=auth.uid(),notes=left(p_notes,1000);
  return jsonb_build_object('month',to_char(m0,'YYYY-MM'),'closed',true);
end $$;

create or replace function public.admin_reopen_month(p_month date,p_reason text) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare m0 date:=date_trunc('month',p_month)::date;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if length(trim(coalesce(p_reason,'')))<5 then raise exception 'سبب إعادة الفتح مطلوب (5 أحرف على الأقل)'; end if;
  update public.monthly_closings set is_closed=false,reopened_at=now(),reopened_by=auth.uid(),reopen_reason=left(p_reason,1000) where month=m0 and is_closed;
  if not found then raise exception 'الشهر غير مقفل'; end if;
  return jsonb_build_object('month',to_char(m0,'YYYY-MM'),'closed',false);
end $$;

-- ---------- اعتماد الأجور بفحوص جاهزية، والعاجل ----------
create or replace function public.provider_upsert_rate(p_service_or_level text,p_pricing_type text,p_pay numeric,p_adjust_type text default 'بدون تعديل',p_adjust_pct numeric default 0)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare me text:=public.provider_name_of_me();
begin
  if me is null then raise exception 'غير مسموح'; end if;
  insert into public.provider_rates(provider_name,service_or_level,pricing_type,proposed_pay,adjust_type,adjust_pct,admin_approved,adjustment_approved)
  values (me,p_service_or_level,p_pricing_type,p_pay,p_adjust_type,p_adjust_pct,false,false)
  on conflict (provider_name,service_or_level) do update set pricing_type=excluded.pricing_type,proposed_pay=excluded.proposed_pay,
     adjust_type=excluded.adjust_type,adjust_pct=excluded.adjust_pct,admin_approved=false,adjustment_approved=false;
end $$;

create or replace function public.admin_approve_rate(p_provider text,p_service text,p_approve boolean,p_approve_adjustment boolean default false) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare r public.provider_rates; prov public.providers; res public.provider_rates;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select * into r from public.provider_rates where provider_name=p_provider and service_or_level=p_service for update;
  if not found then raise exception 'لا يوجد أجر مقترح لهذا المقدم والخدمة'; end if;
  if p_approve then
    select * into prov from public.providers where provider_name=p_provider;
    if not found or not prov.is_active then raise exception 'المقدم غير نشط'; end if;
    if r.proposed_pay<=0 then raise exception 'الأجر المقترح غير صالح'; end if;
    if r.pricing_type='بالوحدة' and not exists(select 1 from public.services where service_name=r.service_or_level and base_minutes>0) then raise exception 'الخدمة غير موجودة أو دقائقها القياسية غير مدخلة'; end if;
    if r.pricing_type='بالساعة' and not exists(select 1 from public.hourly_levels where skill_level=r.service_or_level) then raise exception 'مستوى الساعة غير موجود'; end if;
  end if;
  update public.provider_rates set admin_approved=p_approve,adjustment_approved=(p_approve and p_approve_adjustment) where provider_name=p_provider and service_or_level=p_service returning * into res;
  return jsonb_build_object('provider_name',p_provider,'service_or_level',p_service,'approved',res.admin_approved,'adjustment_approved',res.adjustment_approved,'approved_pay',res.approved_pay,'proposed_pay',res.proposed_pay);
end $$;

create or replace function public.provider_set_urgent(p_service_or_level text,p_accept boolean) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if public.provider_name_of_me() is null then raise exception 'غير مسموح'; end if;
  update public.provider_rates set accepts_urgent=coalesce(p_accept,true) where provider_name=public.provider_name_of_me() and service_or_level=p_service_or_level;
  if not found then raise exception 'لا يوجد أجر مسجل لهذه الخدمة'; end if;
end $$;

create or replace function public.client_accept_quote(rid uuid) returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare uid uuid:=auth.uid(); qr public.quote_requests; res jsonb; oid text;
begin
  if uid is null or public.my_role() not in ('client','admin') then raise exception 'غير مسموح'; end if;
  select * into qr from public.quote_requests where request_id=rid and client_id=uid;
  if not found then raise exception 'العرض غير موجود'; end if;
  select result into res from public.quote_internal where request_id=rid;
  if res->>'status'<>'نطاق اتفاق' then raise exception 'العرض غير جاهز'; end if;
  if qr.created_at<now()-interval '2 days' then raise exception 'انتهت صلاحية العرض'; end if;
  if nullif(qr.inputs->>'urgency','')='مستعجل' and exists(select 1 from public.provider_rates r where r.provider_name=res->>'assigned'
       and r.service_or_level=coalesce(qr.inputs->>'service',qr.inputs->>'skill_level') and not r.accepts_urgent) then
    raise exception 'مقدم الخدمة المسند لا يقبل الطلبات المستعجلة: اطلب عرضاً عادياً أو تواصل مع الإدارة'; end if;
  insert into public.orders(client_id,provider_name,order_type,service_or_level,quantity,estimated_minutes_raw,agreed_price,quote_id)
  values (uid,res->>'assigned',qr.inputs->>'request_type',coalesce(qr.inputs->>'service',qr.inputs->>'skill_level'),
          coalesce(public.to_num(qr.inputs->>'quantity'),public.to_num(qr.inputs->>'hours')),
          (res->>'raw_minutes')::numeric,(res->>'price')::numeric,rid) returning order_id into oid;
  return oid;
exception when unique_violation then raise exception 'تم قبول هذا العرض من قبل';
end $$;

-- ---------- كشف الأجور: نصوص الحالات الجديدة ----------
create or replace function public.statement_row_pure(p_status text,p_type text,p_qty numeric,p_value numeric,p_rate numeric,p_actual_min numeric,
  p_est_min numeric,p_direct numeric,p_var_pct numeric,p_oh_per_hour numeric) returns jsonb
language plpgsql immutable set search_path=public,pg_temp as $$
declare val numeric:=coalesce(p_value,0); eligible boolean; pay numeric:=0; fees numeric; direct numeric:=coalesce(p_direct,0); mins numeric; oh numeric; contrib numeric; txt text;
begin
  eligible:=(p_status='مسلّم' and val>0 and coalesce(p_rate,0)>0 and (p_type<>'بالساعة' or coalesce(p_actual_min,0)>0));
  if eligible then pay:=case when p_type='بالساعة' then p_rate*p_actual_min/60.0 else p_rate*p_qty end; end if;
  fees:=val*coalesce(p_var_pct,0);
  mins:=coalesce(nullif(p_actual_min,0),nullif(p_est_min,0),0);
  oh:=case when p_oh_per_hour is not null then mins/60.0*p_oh_per_hour else 0 end;
  contrib:=case when p_status='مسلّم' then val-pay-direct-fees-oh end;
  txt:=case when p_status='ملغى' then 'ملغى — لا تسوية'
            when p_status='منفذ جزئي' then 'منفذ جزئي — لا أجر آلي: يلزم اعتماد مبلغ بحركة مالية موافَق عليها من الطرفين'
            when p_status='عدم حضور' then 'عدم حضور — لا تسوية آلية: سجّل حركة تعويض أو استرداد عند الاقتضاء'
            when p_status<>'مسلّم' then 'غير مستحق بعد: الطلب لم يُسلَّم'
            when val<=0 then 'غير مستحق: لا قيمة معتمدة للطلب'
            when coalesce(p_rate,0)<=0 then 'لا يوجد أجر معتمد لهذا المقدم/الخدمة — الأجر المستحق غير مكتمل'
            when p_type='بالساعة' and coalesce(p_actual_min,0)<=0 then 'لا يوجد وقت فعلي مسجل للطلب بالساعة'
            else 'مستحق' end;
  return jsonb_build_object('eligible',eligible,'provider_pay',pay,'fees_and_provisions',fees,'direct_costs',direct,'minutes_used',mins,
    'overhead_absorbed',oh,'contribution',contrib,'contribution_margin',case when contrib is not null and val>0 then contrib/val end,'eligibility',txt);
end $$;

-- ---------- التقرير الشهري يحتسب الحركات المنفذة أيضاً ----------
create or replace function public.admin_monthly_report(p_month date) returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
declare result jsonb;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select jsonb_build_object(
    'month',to_char(date_trunc('month',p_month),'YYYY-MM'),
    'delivered_orders',count(*) filter(where o.status='مسلّم'),
    'cancelled_orders',count(*) filter(where o.status='ملغى'),
    'sales',coalesce(sum(coalesce(o.approved_value,o.agreed_price)) filter(where o.status='مسلّم'),0),
    'collected',coalesce((select sum(f.amount) from public.financial_movements f where f.movement_type='تحصيل' and f.status in ('معتمد','تم التنفيذ') and f.occurred_at>=date_trunc('month',p_month)::date and f.occurred_at<(date_trunc('month',p_month)+interval '1 month')::date),0),
    'payouts',coalesce((select sum(f.amount) from public.financial_movements f where f.movement_type in ('أجر مقدم','تسوية') and f.status in ('معتمد','تم التنفيذ') and f.occurred_at>=date_trunc('month',p_month)::date and f.occurred_at<(date_trunc('month',p_month)+interval '1 month')::date),0),
    'payout_due',coalesce((select sum(case when o.order_type='بالساعة' then r.approved_pay*o.actual_minutes/60 else r.approved_pay*o.quantity end)
      from public.orders o left join public.provider_rates r on r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
        and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end
      where o.status='مسلّم' and coalesce(o.approved_value,o.agreed_price,0)>0 and (o.order_type<>'بالساعة' or o.actual_minutes>0)
        and o.created_at>=date_trunc('month',p_month) and o.created_at<date_trunc('month',p_month)+interval '1 month' and r.approved_pay is not null),0),
    'contribution_after_variable',coalesce((select sum(coalesce(o.approved_value,o.agreed_price,0)
      -case when r.approved_pay is null or (o.order_type='بالساعة' and coalesce(o.actual_minutes,0)<=0) then null when o.order_type='بالساعة' then r.approved_pay*o.actual_minutes/60 else r.approved_pay*o.quantity end
      -coalesce(o.actual_direct_costs,0)-coalesce(o.approved_value,o.agreed_price,0)*coalesce((select fees_pct+bad_debt_pct+rework_pct from public.settings limit 1),0))
      from public.orders o left join public.provider_rates r on r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
        and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end
      where o.status='مسلّم' and o.created_at>=date_trunc('month',p_month) and o.created_at<date_trunc('month',p_month)+interval '1 month'),0),
    'contribution_after_overhead',coalesce((select sum(coalesce(o.approved_value,o.agreed_price,0)
      -case when r.approved_pay is null or (o.order_type='بالساعة' and coalesce(o.actual_minutes,0)<=0) then null when o.order_type='بالساعة' then r.approved_pay*o.actual_minutes/60 else r.approved_pay*o.quantity end
      -coalesce(o.actual_direct_costs,0)-coalesce(o.approved_value,o.agreed_price,0)*coalesce((select fees_pct+bad_debt_pct+rework_pct from public.settings limit 1),0))
      from public.orders o left join public.provider_rates r on r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
        and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end
      where o.status='مسلّم' and o.created_at>=date_trunc('month',p_month) and o.created_at<date_trunc('month',p_month)+interval '1 month'),0)
      -coalesce((select overhead_total from public.settings limit 1),0),
    'refunds',coalesce((select sum(f.amount) from public.financial_movements f where f.movement_type='استرداد' and f.status in ('معتمد','تم التنفيذ') and f.occurred_at>=date_trunc('month',p_month)::date and f.occurred_at<(date_trunc('month',p_month)+interval '1 month')::date),0),
    'unpriced_delivered_orders',(select count(*) from public.orders o left join public.provider_rates r on r.provider_name=o.provider_name and r.service_or_level=o.service_or_level and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end where o.status='مسلّم' and o.created_at>=date_trunc('month',p_month) and o.created_at<date_trunc('month',p_month)+interval '1 month' and (r.approved_pay is null or (o.order_type='بالساعة' and coalesce(o.actual_minutes,0)<=0))),
    'pending_movements',(select count(*) from public.financial_movements f where f.status='معلق' and f.occurred_at>=date_trunc('month',p_month)::date and f.occurred_at<(date_trunc('month',p_month)+interval '1 month')::date),
    'payout_by_provider',(select coalesce(jsonb_agg(to_jsonb(x) order by x.provider_name),'[]'::jsonb) from
      (select o.provider_name,sum(case when o.order_type='بالساعة' then r.approved_pay*o.actual_minutes/60 else r.approved_pay*o.quantity end) due,count(*) executions
       from public.orders o join public.provider_rates r on r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
        and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end and r.approved_pay is not null
       where o.status='مسلّم' and coalesce(o.approved_value,o.agreed_price,0)>0 and (o.order_type<>'بالساعة' or o.actual_minutes>0)
        and o.created_at>=date_trunc('month',p_month) and o.created_at<date_trunc('month',p_month)+interval '1 month' group by o.provider_name) x),
    'orders',(select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) from
      (select o.order_id,o.provider_name,o.order_type,o.service_or_level,o.quantity,o.status,o.agreed_price,o.approved_value,o.actual_minutes,o.actual_direct_costs,o.delivered_at,o.created_at from public.orders o where o.created_at>=date_trunc('month',p_month) and o.created_at<date_trunc('month',p_month)+interval '1 month') x),
    'movements',(select coalesce(jsonb_agg(to_jsonb(f) order by f.occurred_at desc),'[]'::jsonb) from public.financial_movements f where f.occurred_at>=date_trunc('month',p_month)::date and f.occurred_at<(date_trunc('month',p_month)+interval '1 month')::date)
  ) into result from public.orders o where o.created_at>=date_trunc('month',p_month) and o.created_at<date_trunc('month',p_month)+interval '1 month';
  return coalesce(result,'{}'::jsonb);
end $$;

-- ---------- قوائم الواجهة وسياسة التشغيل ----------
drop function if exists public.provider_bookings();
create or replace function public.provider_bookings() returns table(booking_id bigint,order_id text,starts_at timestamptz,ends_at timestamptz,timezone text,status text,provider_response text,payment_status text,overtime_status text,pending_overtime_minutes numeric)
language sql stable security definer set search_path=public,pg_temp as $$
  select b.booking_id,b.order_id,b.starts_at,b.ends_at,b.timezone,b.status,b.provider_response,b.payment_status,b.overtime_status,o.overtime_pending_minutes
  from public.bookings b join public.orders o on o.order_id=b.order_id where b.provider_name=public.provider_name_of_me() order by b.starts_at desc $$;
drop function if exists public.client_bookings();
create or replace function public.client_bookings() returns table(booking_id bigint,order_id text,provider_name text,starts_at timestamptz,ends_at timestamptz,timezone text,status text,payment_status text,late_cancel boolean,cancelled_by text)
language sql stable security definer set search_path=public,pg_temp as $$
  select b.booking_id,b.order_id,coalesce(nullif(p.alias,''),'مقدم الخدمة'),b.starts_at,b.ends_at,b.timezone,b.status,b.payment_status,b.late_cancel,b.cancelled_by
  from public.bookings b join public.providers p using(provider_name) where b.client_id=auth.uid() order by b.starts_at desc $$;

create or replace function public.admin_set_policy(p_max_daily numeric,p_require_booking boolean,p_require_payment boolean,p_free_cancel numeric) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if p_max_daily is null or p_max_daily<=0 or p_max_daily>24 then raise exception 'الحد اليومي بين 0 و24 ساعة'; end if;
  if p_free_cancel is null or p_free_cancel<0 or p_free_cancel>720 then raise exception 'مهلة الإلغاء المجاني بين 0 و720 ساعة'; end if;
  update public.settings set max_daily_hours=p_max_daily,require_booking_hourly=coalesce(p_require_booking,true),require_payment_hourly=coalesce(p_require_payment,true),free_cancel_hours=p_free_cancel where id=1;
  if not found then raise exception 'لا توجد إعدادات'; end if;
  return jsonb_build_object('max_daily_hours',p_max_daily,'require_booking_hourly',coalesce(p_require_booking,true),'require_payment_hourly',coalesce(p_require_payment,true),'free_cancel_hours',p_free_cancel);
end $$;

create or replace function public.admin_controls_overview(p_month date) returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  return jsonb_build_object(
   'policy',(select jsonb_build_object('max_daily_hours',max_daily_hours,'require_booking_hourly',require_booking_hourly,'require_payment_hourly',require_payment_hourly,'free_cancel_hours',free_cancel_hours) from public.settings limit 1),
   'overtime_pending',(select coalesce(jsonb_agg(jsonb_build_object('booking_id',b.booking_id,'order_id',b.order_id,'provider_name',b.provider_name,
        'booked_minutes',round(extract(epoch from (b.ends_at-b.starts_at))/60),'actual_minutes',o.actual_minutes,'pending_minutes',o.overtime_pending_minutes) order by b.booking_id),'[]'::jsonb)
        from public.bookings b join public.orders o on o.order_id=b.order_id where b.overtime_status='بانتظار الاعتماد'),
   'payments_pending',(select coalesce(jsonb_agg(x order by (x->>'booking_id')::bigint),'[]'::jsonb) from (select jsonb_build_object('booking_id',b.booking_id,'order_id',b.order_id,'provider_name',b.provider_name,'status',b.status,'payment_status',b.payment_status) x
        from public.bookings b join public.orders o on o.order_id=b.order_id where o.order_type='بالساعة' and b.status in ('مؤكد','مكتمل') and b.payment_status<>'مدفوع' order by b.booking_id limit 100) q),
   'movements_open',(select coalesce(jsonb_agg(x order by (x->>'movement_id')::bigint desc),'[]'::jsonb) from (select jsonb_build_object('movement_id',f.movement_id,'reference_code',f.reference_code,'order_id',f.order_id,'movement_type',f.movement_type,'amount',f.amount,'status',f.status,
        'provider_approved',f.provider_approved_at is not null,'client_approved',f.client_approved_at is not null,'needs_both',public.movement_needs_both(f.movement_type)) x
        from public.financial_movements f where f.status in ('معلق','معتمد') order by f.movement_id desc limit 100) q),
   'rates_pending',(select coalesce(jsonb_agg(x order by x->>'provider_name',x->>'service_or_level'),'[]'::jsonb) from (select jsonb_build_object('provider_name',r.provider_name,'service_or_level',r.service_or_level,'pricing_type',r.pricing_type,'proposed_pay',r.proposed_pay,
        'adjust_type',r.adjust_type,'adjust_pct',r.adjust_pct,'admin_approved',r.admin_approved,'adjustment_approved',r.adjustment_approved,'provider_active',p.is_active) x
        from public.provider_rates r join public.providers p using(provider_name) where not r.admin_approved or (r.adjust_type<>'بدون تعديل' and r.adjust_pct>0 and not r.adjustment_approved) limit 100) q),
   'closing',public.admin_close_check(p_month),
   'closings',(select coalesce(jsonb_agg(jsonb_build_object('month',to_char(month,'YYYY-MM'),'is_closed',is_closed,'closed_at',closed_at,'reopen_reason',reopen_reason) order by month desc),'[]'::jsonb) from public.monthly_closings));
end $$;

-- ---------- صلاحيات ----------
revoke all on function public.apply_reported_minutes(text,numeric),public.orders_guard(),public.movements_guard(),public.month_is_closed(date),public.movement_needs_both(text) from public,anon,authenticated;
do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'
     and p.proname in ('admin_decide_overtime','admin_set_booking_payment','admin_mark_no_show','admin_set_order_status','admin_record_movement','admin_approve_movement','admin_execute_movement','admin_cancel_movement',
       'admin_close_check','admin_close_month','admin_reopen_month','admin_approve_rate','admin_set_policy','admin_controls_overview','client_cancel_booking','provider_booking_execute','provider_decide_movement','client_decide_movement',
       'provider_set_urgent','provider_upsert_rate','client_accept_quote','client_confirm_booking','client_create_booking','provider_availability_save','provider_report_time','provider_log_work','provider_bookings','client_bookings') loop
    execute format('revoke all on function %s from public,anon',f); execute format('grant execute on function %s to authenticated',f);
  end loop; end $$;

-- ---------- حركات بانتظار موافقة المقدم / العميل (لعرضها في واجهتيهما) ----------
create or replace function public.provider_movements_pending() returns table(movement_id bigint,order_id text,movement_type text,amount numeric,notes text,my_approved boolean)
language sql stable security definer set search_path=public,pg_temp as $$
  select f.movement_id,f.order_id,f.movement_type,f.amount,f.notes,f.provider_approved_at is not null
  from public.financial_movements f join public.orders o on o.order_id=f.order_id
  where f.status='معلق' and o.provider_name=public.provider_name_of_me() order by f.movement_id desc $$;
create or replace function public.client_movements_pending() returns table(movement_id bigint,order_id text,movement_type text,amount numeric,notes text,my_approved boolean)
language sql stable security definer set search_path=public,pg_temp as $$
  select f.movement_id,f.order_id,f.movement_type,f.amount,f.notes,f.client_approved_at is not null
  from public.financial_movements f join public.orders o on o.order_id=f.order_id
  where f.status='معلق' and o.client_id=auth.uid() order by f.movement_id desc $$;
revoke all on function public.provider_movements_pending(),public.client_movements_pending() from public,anon;
grant execute on function public.provider_movements_pending(),public.client_movements_pending() to authenticated;

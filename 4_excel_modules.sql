-- امتداد تكميلي للمخطط القائم؛ شغّله بعد 1_schema.sql.
-- لا يغيّر البنية: يضيف جداول وRPC فوق Supabase/PostgreSQL الحالي.

alter table public.profiles add column if not exists display_name text;
alter table public.profiles add column if not exists phone text;
alter table public.profiles add column if not exists timezone text not null default 'Africa/Cairo';

create table if not exists public.provider_profiles(
  provider_name text primary key references public.providers(provider_name) on update cascade on delete cascade,
  bio text not null default '',
  portfolio_url text,
  timezone text not null default 'Africa/Cairo',
  updated_at timestamptz not null default now()
);

create table if not exists public.provider_skills(
  provider_name text not null references public.providers(provider_name) on update cascade on delete cascade,
  skill_name text not null,
  years_experience numeric not null default 0 check(years_experience>=0),
  approved boolean not null default false,
  primary key(provider_name,skill_name)
);

create table if not exists public.availability_windows(
  window_id bigserial primary key,
  provider_name text not null references public.providers(provider_name) on update cascade on delete cascade,
  work_type text not null check(work_type in ('بالساعة','بالخدمة')),
  service_or_level text not null,
  weekday smallint not null check(weekday between 0 and 6),
  starts_at time not null,
  ends_at time not null,
  timezone text not null default 'Africa/Cairo',
  active boolean not null default true,
  created_at timestamptz not null default now(),
  check(ends_at>starts_at)
);
create index if not exists availability_lookup on public.availability_windows(provider_name,weekday,active);

create table if not exists public.bookings(
  booking_id bigserial primary key,
  order_id text not null references public.orders(order_id) on delete cascade,
  provider_name text not null references public.providers(provider_name),
  client_id uuid not null references auth.users(id) on delete cascade,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  timezone text not null default 'Africa/Cairo',
  status text not null default 'بانتظار رد المقدم' check(status in ('بانتظار رد المقدم','مقبول','مؤكد','ملغى','مكتمل')),
  provider_response text,
  client_confirmed_at timestamptz,
  payment_status text not null default 'غير مسجل' check(payment_status in ('غير مسجل','معلق','مدفوع','مسترد','متنازع عليه')),
  cancellation_note text,
  created_at timestamptz not null default now(),
  check(ends_at>starts_at)
);
create index if not exists bookings_provider_time on public.bookings(provider_name,starts_at,ends_at);
create index if not exists bookings_client_date on public.bookings(client_id,starts_at desc);

create table if not exists public.work_logs(
  log_id bigserial primary key,
  order_id text not null references public.orders(order_id) on delete cascade,
  provider_name text not null references public.providers(provider_name),
  minutes numeric not null check(minutes>0),
  note text,
  logged_at timestamptz not null default now()
);
create index if not exists work_logs_order on public.work_logs(order_id,logged_at);

create table if not exists public.order_deliverables(
  deliverable_id bigserial primary key,
  order_id text not null references public.orders(order_id) on delete cascade,
  uploaded_by uuid not null references auth.users(id),
  storage_path text not null,
  file_name text not null,
  note text,
  created_at timestamptz not null default now(),
  unique(order_id,storage_path)
);

create table if not exists public.financial_movements(
  movement_id bigserial primary key,
  reference_code text not null unique,
  order_id text not null references public.orders(order_id),
  occurred_at date not null default current_date,
  movement_type text not null check(movement_type in ('تحصيل','أجر مقدم','رسوم','استرداد','تسوية','تعديل')),
  amount numeric not null check(amount>=0),
  status text not null default 'معلق' check(status in ('معلق','معتمد','مرفوض')),
  beneficiary text,
  provider_approved_at timestamptz,
  client_approved_at timestamptz,
  approved_by uuid references auth.users(id),
  approved_at timestamptz,
  external_reference text,
  notes text,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists financial_month_order on public.financial_movements(occurred_at,order_id,status);

-- تقييد الوصول المباشر؛ جميع التغييرات تمر عبر RPC يتحقق من الهوية والدور وملكية الطلب.
do $$ declare t text; begin
  foreach t in array array['provider_profiles','provider_skills','availability_windows','bookings','work_logs','order_deliverables','financial_movements'] loop
    execute format('alter table public.%I enable row level security',t);
    execute format('revoke all on public.%I from anon,authenticated',t);
    execute format('drop policy if exists admin_all on public.%I',t);
    execute format('create policy admin_all on public.%I for all to authenticated using (public.is_admin()) with check (public.is_admin())',t);
  end loop;
end $$;

create or replace function public.provider_orders() returns table(order_id text,order_type text,service_or_level text,quantity numeric,status text,my_pay numeric,created_at timestamptz)
language sql stable security definer set search_path=public,pg_temp as $$
  select o.order_id,o.order_type,o.service_or_level,o.quantity,o.status,
    case when o.order_type='بالساعة' then r.approved_pay*coalesce(o.actual_minutes/60,o.quantity) else r.approved_pay*o.quantity end as my_pay,
    o.created_at
  from public.orders o left join public.provider_rates r on r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
    and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end
  where o.provider_name=public.provider_name_of_me() order by o.created_at desc $$;

create or replace function public.provider_profile_save(p_bio text default '',p_portfolio_url text default null,p_timezone text default 'Africa/Cairo') returns void
language plpgsql security definer set search_path=public,pg_temp as $$
declare me text:=public.provider_name_of_me();
begin
  if me is null then raise exception 'غير مسموح'; end if;
  insert into public.provider_profiles(provider_name,bio,portfolio_url,timezone,updated_at)
  values(me,left(coalesce(p_bio,''),4000),nullif(p_portfolio_url,''),coalesce(nullif(p_timezone,''),'Africa/Cairo'),now())
  on conflict(provider_name) do update set bio=excluded.bio,portfolio_url=excluded.portfolio_url,timezone=excluded.timezone,updated_at=now();
end $$;

create or replace function public.provider_profile_get() returns jsonb language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce((select to_jsonb(p) from public.provider_profiles p where p.provider_name=public.provider_name_of_me()),
    jsonb_build_object('bio','','portfolio_url',null,'timezone','Africa/Cairo')) $$;

create or replace function public.provider_skill_save(p_skill text,p_years numeric default 0) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
declare me text:=public.provider_name_of_me();
begin
  if me is null or nullif(trim(p_skill),'') is null then raise exception 'غير مسموح أو المهارة فارغة'; end if;
  insert into public.provider_skills(provider_name,skill_name,years_experience,approved) values(me,left(trim(p_skill),120),p_years,false)
  on conflict(provider_name,skill_name) do update set years_experience=excluded.years_experience,approved=false;
end $$;

create or replace function public.provider_skills_mine() returns table(skill_name text,years_experience numeric,approved boolean)
language sql stable security definer set search_path=public,pg_temp as $$
  select s.skill_name,s.years_experience,s.approved from public.provider_skills s where s.provider_name=public.provider_name_of_me() order by s.skill_name $$;

create or replace function public.provider_availability_list() returns setof public.availability_windows language sql stable security definer set search_path=public,pg_temp as $$
  select * from public.availability_windows where provider_name=public.provider_name_of_me() order by weekday,starts_at $$;

create or replace function public.provider_availability_save(p_type text,p_name text,p_weekday int,p_start time,p_end time,p_timezone text default 'Africa/Cairo') returns bigint
language plpgsql security definer set search_path=public,pg_temp as $$
declare me text:=public.provider_name_of_me(); wid bigint;
begin
  if me is null then raise exception 'غير مسموح'; end if;
  if p_type not in ('بالساعة','بالخدمة') or p_weekday not between 0 and 6 or p_end<=p_start then raise exception 'بيانات نافذة الإتاحة غير صالحة'; end if;
  if p_type='بالساعة' and not exists(select 1 from public.hourly_levels where skill_level=p_name) then raise exception 'مستوى الساعة غير موجود'; end if;
  if p_type='بالخدمة' and not exists(select 1 from public.services where service_name=p_name) then raise exception 'الخدمة غير موجودة'; end if;
  perform pg_advisory_xact_lock(hashtext(me||':'||p_weekday)::bigint);
  if exists(select 1 from public.availability_windows w where w.provider_name=me and w.weekday=p_weekday and w.active and p_start<w.ends_at and p_end>w.starts_at) then raise exception 'تتداخل النافذة مع إتاحة مسجلة'; end if;
  insert into public.availability_windows(provider_name,work_type,service_or_level,weekday,starts_at,ends_at,timezone)
  values(me,p_type,p_name,p_weekday,p_start,p_end,coalesce(nullif(p_timezone,''),'Africa/Cairo')) returning window_id into wid;
  return wid;
end $$;

create or replace function public.provider_availability_remove(p_window bigint) returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  update public.availability_windows set active=false where window_id=p_window and provider_name=public.provider_name_of_me();
  if not found then raise exception 'نافذة الإتاحة غير موجودة'; end if;
end $$;

create or replace function public.client_bookings() returns table(booking_id bigint,order_id text,provider_name text,starts_at timestamptz,ends_at timestamptz,timezone text,status text,payment_status text)
language sql stable security definer set search_path=public,pg_temp as $$
  select b.booking_id,b.order_id,coalesce(nullif(p.alias,''),'مقدم الخدمة'),b.starts_at,b.ends_at,b.timezone,b.status,b.payment_status
  from public.bookings b join public.providers p using(provider_name) where b.client_id=auth.uid() order by b.starts_at desc $$;

create or replace function public.provider_bookings() returns table(booking_id bigint,order_id text,starts_at timestamptz,ends_at timestamptz,timezone text,status text,provider_response text,payment_status text)
language sql stable security definer set search_path=public,pg_temp as $$
  select b.booking_id,b.order_id,b.starts_at,b.ends_at,b.timezone,b.status,b.provider_response,b.payment_status
  from public.bookings b where b.provider_name=public.provider_name_of_me() order by b.starts_at desc $$;

create or replace function public.client_create_booking(p_order text,p_start timestamptz,p_end timestamptz,p_timezone text default 'Africa/Cairo') returns bigint
language plpgsql security definer set search_path=public,pg_temp as $$
declare o public.orders; provider text; loc_dow int; loc_start time; loc_end time; duration_min numeric; wid bigint; bid bigint;
begin
  if auth.uid() is null or public.my_role() not in ('client','admin') then raise exception 'غير مسموح'; end if;
  if p_end<=p_start or p_start<=now() then raise exception 'موعد الحجز غير صالح'; end if;
  select * into o from public.orders where order_id=p_order and (client_id=auth.uid() or public.is_admin());
  if not found then raise exception 'الطلب غير موجود'; end if;
  provider:=o.provider_name; if provider is null then raise exception 'لا يوجد مقدم مسند للطلب'; end if;
  duration_min:=extract(epoch from (p_end-p_start))/60;
  if o.order_type='بالساعة' and duration_min+0.01<coalesce(o.quantity,0)*60 then raise exception 'مدة الموعد أقل من الساعات المتفق عليها'; end if;
  select extract(dow from (p_start at time zone coalesce(nullif(p_timezone,''),'Africa/Cairo')))::int,
         (p_start at time zone coalesce(nullif(p_timezone,''),'Africa/Cairo'))::time,
         (p_end at time zone coalesce(nullif(p_timezone,''),'Africa/Cairo'))::time
    into loc_dow,loc_start,loc_end;
  if not exists(select 1 from public.availability_windows w where w.provider_name=provider and w.active and w.weekday=loc_dow
      and w.service_or_level=o.service_or_level and w.starts_at<=loc_start and w.ends_at>=loc_end) then raise exception 'الموعد خارج نوافذ إتاحة مقدم الخدمة'; end if;
  perform pg_advisory_xact_lock(hashtext(provider));
  if exists(select 1 from public.bookings b where b.provider_name=provider and b.status in ('بانتظار رد المقدم','مقبول','مؤكد') and p_start<b.ends_at and p_end>b.starts_at) then raise exception 'يوجد حجز آخر متداخل'; end if;
  insert into public.bookings(order_id,provider_name,client_id,starts_at,ends_at,timezone)
    values(o.order_id,provider,auth.uid(),p_start,p_end,coalesce(nullif(p_timezone,''),'Africa/Cairo')) returning booking_id into bid;
  return bid;
end $$;

create or replace function public.provider_booking_decide(p_booking bigint,p_accept boolean,p_response text default null) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  update public.bookings set status=case when p_accept then 'مقبول' else 'ملغى' end,provider_response=left(p_response,1000)
  where booking_id=p_booking and provider_name=public.provider_name_of_me() and status='بانتظار رد المقدم';
  if not found then raise exception 'الحجز غير موجود أو سبق الرد عليه'; end if;
end $$;

create or replace function public.client_confirm_booking(p_booking bigint,p_paid boolean default false) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  update public.bookings set status='مؤكد',client_confirmed_at=now(),payment_status=case when p_paid then 'مدفوع' else payment_status end
  where booking_id=p_booking and client_id=auth.uid() and status='مقبول';
  if not found then raise exception 'الحجز غير موجود أو غير مقبول'; end if;
end $$;

create or replace function public.provider_log_work(p_order text,p_minutes numeric,p_note text default null) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
declare me text:=public.provider_name_of_me();
begin
  if me is null or p_minutes<=0 or p_minutes>1440 then raise exception 'بيانات الوقت غير صالحة'; end if;
  perform 1 from public.orders where order_id=p_order and provider_name=me and status='قيد التنفيذ' for update;
  if not found then raise exception 'الطلب غير موجود أو غير مسند إليك أو ليس قيد التنفيذ'; end if;
  insert into public.work_logs(order_id,provider_name,minutes,note) values(p_order,me,p_minutes,left(p_note,1000));
  update public.orders set actual_minutes=coalesce(actual_minutes,0)+p_minutes where order_id=p_order;
end $$;

create or replace function public.provider_add_deliverable(p_order text,p_path text,p_file_name text,p_note text default null) returns bigint
language plpgsql security definer set search_path=public,pg_temp as $$
declare me text:=public.provider_name_of_me(); did bigint;
begin
  if me is null or nullif(trim(p_path),'') is null or nullif(trim(p_file_name),'') is null then raise exception 'بيانات التسليم غير مكتملة'; end if;
  if not exists(select 1 from public.orders where order_id=p_order and provider_name=me and status='قيد التنفيذ') then raise exception 'الطلب غير موجود أو غير مسند إليك'; end if;
  insert into public.order_deliverables(order_id,uploaded_by,storage_path,file_name,note) values(p_order,auth.uid(),p_path,left(p_file_name,255),left(p_note,1000)) returning deliverable_id into did;
  return did;
end $$;

create or replace function public.order_deliverables_for_me(p_order text) returns table(deliverable_id bigint,file_name text,storage_path text,note text,created_at timestamptz)
language plpgsql stable security definer set search_path=public,pg_temp as $$
begin
  if not exists(select 1 from public.orders where order_id=p_order and (client_id=auth.uid() or provider_name=public.provider_name_of_me() or public.is_admin())) then raise exception 'غير مسموح'; end if;
  return query select d.deliverable_id,d.file_name,d.storage_path,d.note,d.created_at from public.order_deliverables d where d.order_id=p_order order by d.created_at;
end $$;

create or replace function public.admin_record_movement(p_reference text,p_order text,p_type text,p_amount numeric,p_date date default current_date,p_status text default 'معلق',p_beneficiary text default null,p_external text default null,p_notes text default null) returns bigint
language plpgsql security definer set search_path=public,pg_temp as $$
declare mid bigint;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if nullif(trim(p_reference),'') is null or p_amount<0 then raise exception 'مرجع/مبلغ غير صالح'; end if;
  insert into public.financial_movements(reference_code,order_id,movement_type,amount,occurred_at,status,beneficiary,approved_by,approved_at,external_reference,notes)
  values(trim(p_reference),p_order,p_type,p_amount,coalesce(p_date,current_date),coalesce(p_status,'معلق'),p_beneficiary,
    case when p_status='معتمد' then auth.uid() end,case when p_status='معتمد' then now() end,p_external,p_notes) returning movement_id into mid;
  return mid;
end $$;

create or replace function public.admin_approve_movement(p_movement bigint,p_approved boolean,p_notes text default null) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  update public.financial_movements set status=case when p_approved then 'معتمد' else 'مرفوض' end,
    approved_by=case when p_approved then auth.uid() else null end,approved_at=case when p_approved then now() else null end,
    notes=coalesce(nullif(p_notes,''),notes) where movement_id=p_movement and status='معلق';
  if not found then raise exception 'الحركة غير موجودة أو سبق اعتمادها'; end if;
end $$;

create or replace function public.admin_pending_skills() returns table(provider_name text,skill_name text,years_experience numeric)
language plpgsql stable security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  return query select s.provider_name,s.skill_name,s.years_experience from public.provider_skills s where not s.approved order by s.provider_name,s.skill_name;
end $$;

create or replace function public.admin_approve_skill(p_provider text,p_skill text) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  update public.provider_skills set approved=true where provider_name=p_provider and skill_name=p_skill;
  if not found then raise exception 'المهارة غير موجودة'; end if;
end $$;

create or replace function public.admin_monthly_report(p_month date) returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
declare result jsonb;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select jsonb_build_object(
    'month',to_char(date_trunc('month',p_month),'YYYY-MM'),
    'delivered_orders',count(*) filter(where o.status='مسلّم'),
    'cancelled_orders',count(*) filter(where o.status='ملغى'),
    'sales',coalesce(sum(coalesce(o.approved_value,o.agreed_price)) filter(where o.status='مسلّم'),0),
    'collected',coalesce((select sum(f.amount) from public.financial_movements f where f.movement_type='تحصيل' and f.status='معتمد' and f.occurred_at>=date_trunc('month',p_month)::date and f.occurred_at<(date_trunc('month',p_month)+interval '1 month')::date),0),
    'payouts',coalesce((select sum(f.amount) from public.financial_movements f where f.movement_type in ('أجر مقدم','تسوية') and f.status='معتمد' and f.occurred_at>=date_trunc('month',p_month)::date and f.occurred_at<(date_trunc('month',p_month)+interval '1 month')::date),0),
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
    'refunds',coalesce((select sum(f.amount) from public.financial_movements f where f.movement_type='استرداد' and f.status='معتمد' and f.occurred_at>=date_trunc('month',p_month)::date and f.occurred_at<(date_trunc('month',p_month)+interval '1 month')::date),0),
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

-- قيود الصلاحيات: الدوال فقط، ولا توجد صلاحيات anon على السجلات الحساسة.
revoke all on function public.provider_profile_save(text,text,text),public.provider_profile_get(),public.provider_skill_save(text,numeric),public.provider_skills_mine(),public.admin_pending_skills(),public.admin_approve_skill(text,text),public.provider_availability_list(),public.provider_availability_save(text,text,int,time,time,text),public.provider_availability_remove(bigint),public.client_bookings(),public.provider_bookings(),public.client_create_booking(text,timestamptz,timestamptz,text),public.provider_booking_decide(bigint,boolean,text),public.client_confirm_booking(bigint,boolean),public.provider_log_work(text,numeric,text),public.provider_add_deliverable(text,text,text,text),public.order_deliverables_for_me(text),public.admin_record_movement(text,text,text,numeric,date,text,text,text,text),public.admin_approve_movement(bigint,boolean,text),public.admin_monthly_report(date) from public,anon,authenticated;
grant execute on function public.provider_profile_save(text,text,text),public.provider_profile_get(),public.provider_skill_save(text,numeric),public.provider_skills_mine(),public.admin_pending_skills(),public.admin_approve_skill(text,text),public.provider_availability_list(),public.provider_availability_save(text,text,int,time,time,text),public.provider_availability_remove(bigint),public.client_bookings(),public.provider_bookings(),public.client_create_booking(text,timestamptz,timestamptz,text),public.provider_booking_decide(bigint,boolean,text),public.client_confirm_booking(bigint,boolean),public.provider_log_work(text,numeric,text),public.provider_add_deliverable(text,text,text,text),public.order_deliverables_for_me(text),public.admin_record_movement(text,text,text,numeric,date,text,text,text,text),public.admin_approve_movement(bigint,boolean,text),public.admin_monthly_report(date) to authenticated;
-- إعادة منح الدوال الأساسية بعد سياسة revoke العامة؛ لا نمنح engine_pure/build_cfg للعميل.
grant execute on function public.client_quote(jsonb),public.client_accept_quote(uuid),public.client_orders(),public.engine_quote(jsonb),public.provider_orders(),public.provider_my_rates(),public.provider_my_special(),public.provider_upsert_rate(text,text,numeric,text,numeric),public.provider_upsert_special(text,numeric,text),public.provider_report_time(text,numeric,numeric),public.my_role(),public.is_admin(),public.admin_set_role(text,text),public.admin_link_provider(text,text),public.security_report(),public.self_test() to authenticated;
grant execute on function public.security_report() to anon;

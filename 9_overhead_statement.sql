-- 9_overhead_statement.sql
-- (أ) المصاريف العامة تُشتق من بنود حقيقية بدل رقم ثابت، والساعات المتوقعة من الطاقة.
-- (ب) كشف الأجور والربح لكل طلب ولكل مقدم (ورقة كشف_الأجور_والربح في المصنف).
-- شغّله بعد 1 و4 و6 و8. لا يحذف بيانات.

-- ---------- (أ) بنود المصاريف العامة ----------
-- قيم الطاقة المزروعة في الترحيل 6 افتراضية؛ لا تُعدّ حقيقية حتى يحفظها المدير مرة على الأقل.
alter table public.capacity_config add column if not exists confirmed boolean not null default false;
create table if not exists public.overhead_items(
  item_id bigserial primary key,
  label text not null check (length(trim(label))>0),
  monthly_amount numeric not null check (monthly_amount>=0),
  is_example boolean not null default false
);
alter table public.overhead_items enable row level security;
drop policy if exists admin_all on public.overhead_items;
create policy admin_all on public.overhead_items for all using (public.is_admin()) with check (public.is_admin());
revoke all on public.overhead_items from anon, authenticated;

create or replace function public.costs_derive_pure(p_items jsonb,p_cap jsonb) returns jsonb
language plpgsql immutable set search_path=public,pg_temp as $$
declare n int; total numeric; sold numeric; ex int; unconf int;
begin
  select count(*),coalesce(sum((x->>'monthly_amount')::numeric),0),count(*) filter (where coalesce((x->>'is_example')::boolean,false))
    into n,total,ex from jsonb_array_elements(coalesce(p_items,'[]'::jsonb)) x;
  select coalesce(sum(coalesce((c->>'headcount')::numeric,0)*coalesce((c->>'paid_hours')::numeric,0)*coalesce((c->>'expected_util')::numeric,0)),0)
    into sold from jsonb_array_elements(coalesce(p_cap,'[]'::jsonb)) c;
  select count(*) into unconf from jsonb_array_elements(coalesce(p_cap,'[]'::jsonb)) c
    where coalesce((c->>'headcount')::numeric,0)>0 and not coalesce((c->>'confirmed')::boolean,true);
  return jsonb_build_object('items',n,'overhead_total',total,'expected_sold_hours',sold,'example_items',ex,'unconfirmed_capacity_levels',unconf,
    'overhead_per_billable_hour',case when sold>0 then total/sold end,
    'ready',(n>0 and total>0 and sold>0 and ex=0 and unconf=0),
    'reasons',(select coalesce(jsonb_agg(r),'[]'::jsonb) from (
        select 'لا توجد بنود مصاريف عامة' r where n=0
        union all select 'مجموع المصاريف العامة صفر' where n>0 and total<=0
        union all select 'الطاقة المفوترة صفر: أضف مقدمين وساعات واستغلالاً متوقعاً' where sold<=0
        union all select 'بعض البنود مُعلَّمة كمثال تجريبي' where ex>0
        union all select 'طاقة بعض المستويات قيم افتراضية لم تؤكدها بعد: احفظها من قسم الاستغلال' where unconf>0) q));
end $$;

create or replace function public.derive_settings() returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare items jsonb; cap jsonb; r jsonb;
begin
  select coalesce(jsonb_agg(to_jsonb(o)),'[]'::jsonb) into items from public.overhead_items o;
  select coalesce(jsonb_agg(to_jsonb(c)),'[]'::jsonb) into cap from public.capacity_config c;
  r:=public.costs_derive_pure(items,cap);
  if (r->>'items')::int>0 and (r->>'overhead_total')::numeric>0 and (r->>'expected_sold_hours')::numeric>0 then
    update public.settings set overhead_total=(r->>'overhead_total')::numeric,expected_sold_hours=(r->>'expected_sold_hours')::numeric where id=1;
  end if;
  return r;
end $$;

create or replace function public.admin_overhead_save(p_items jsonb) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare x jsonb; lab text; amt numeric;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if p_items is null or jsonb_typeof(p_items)<>'array' then raise exception 'أرسل قائمة بنود'; end if;
  if jsonb_array_length(p_items)>60 then raise exception 'عدد البنود أكبر من المسموح (60)'; end if;
  for x in select e from jsonb_array_elements(p_items) e loop
    lab:=trim(coalesce(x->>'label','')); begin amt:=(x->>'monthly_amount')::numeric; exception when others then amt:=null; end;
    if lab='' then raise exception 'اسم البند مطلوب'; end if;
    if amt is null or amt<0 then raise exception 'مبلغ البند «%» غير صالح',lab; end if;
  end loop;
  delete from public.overhead_items where true;
  insert into public.overhead_items(label,monthly_amount,is_example)
    select trim(e->>'label'),(e->>'monthly_amount')::numeric,false from jsonb_array_elements(p_items) e;
  return public.derive_settings();
end $$;

create or replace function public.admin_costs_status() returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare items jsonb; cap jsonb; r jsonb; s record;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select * into s from public.settings limit 1;
  select coalesce(jsonb_agg(to_jsonb(o) order by o.item_id),'[]'::jsonb) into items from public.overhead_items o;
  select coalesce(jsonb_agg(to_jsonb(c)),'[]'::jsonb) into cap from public.capacity_config c;
  r:=public.costs_derive_pure(items,cap);
  return r||jsonb_build_object('items_list',items,'settings_overhead_total',s.overhead_total,'settings_expected_sold_hours',s.expected_sold_hours,
    'settings_match',(s is not null and abs((r->>'overhead_total')::numeric-s.overhead_total)<0.01 and abs((r->>'expected_sold_hours')::numeric-s.expected_sold_hours)<0.01),
    'cost_from_books',s.cost_from_books);
end $$;

-- حفظ الطاقة يعيد اشتقاق الإعدادات تلقائياً
create or replace function public.admin_capacity_save(p_level text,p_headcount int,p_paid_hours numeric,p_util numeric) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare d jsonb;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if p_headcount is null or p_headcount<0 then raise exception 'عدد المقدمين غير صالح'; end if;
  if p_paid_hours is null or p_paid_hours<0 or p_paid_hours>744 then raise exception 'الساعات الشهرية بين 0 و744'; end if;
  if p_util is null or p_util<0 or p_util>1 then raise exception 'الاستغلال المتوقع بين 0 و1'; end if;
  update public.capacity_config set headcount=p_headcount,paid_hours=p_paid_hours,expected_util=p_util,confirmed=true where skill_level=p_level;
  if not found then raise exception 'مستوى غير معروف'; end if;
  d:=public.derive_settings();
  return jsonb_build_object('skill_level',p_level,'headcount',p_headcount,'paid_hours',p_paid_hours,'expected_util',p_util,'derived',d);
end $$;

-- ---------- (ب) كشف الأجور والربح ----------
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
            when p_status<>'مسلّم' then 'غير مستحق بعد: الطلب لم يُسلَّم'
            when val<=0 then 'غير مستحق: لا قيمة معتمدة للطلب'
            when coalesce(p_rate,0)<=0 then 'لا يوجد أجر معتمد لهذا المقدم/الخدمة — الأجر المستحق غير مكتمل'
            when p_type='بالساعة' and coalesce(p_actual_min,0)<=0 then 'لا يوجد وقت فعلي مسجل للطلب بالساعة'
            else 'مستحق' end;
  return jsonb_build_object('eligible',eligible,'provider_pay',pay,'fees_and_provisions',fees,'direct_costs',direct,'minutes_used',mins,
    'overhead_absorbed',oh,'contribution',contrib,'contribution_margin',case when contrib is not null and val>0 then contrib/val end,'eligibility',txt);
end $$;

create or replace function public.admin_payroll_profit_statement(p_month date) returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare s record; m0 date:=date_trunc('month',p_month)::date; m1 date:=(date_trunc('month',p_month)+interval '1 month')::date;
  var_pct numeric; ohh numeric; rows jsonb; provs jsonb; tot jsonb; cost jsonb; unabsorbed numeric; sales numeric; pay numeric; fees numeric; direct numeric; oh numeric; incomplete int;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select * into s from public.settings limit 1; if s is null then raise exception 'لا توجد إعدادات'; end if;
  var_pct:=s.fees_pct+s.bad_debt_pct+s.rework_pct;
  ohh:=case when s.expected_sold_hours>0 then s.overhead_total/s.expected_sold_hours end;
  cost:=public.admin_costs_status();
  with base as (
    select o.order_id,o.provider_name,o.order_type,o.service_or_level,o.quantity,o.status,o.delivered_at,o.created_at,
      coalesce(o.approved_value,o.agreed_price,0) val,o.actual_minutes,o.estimated_minutes_raw,o.actual_direct_costs,
      (select r.approved_pay from public.provider_rates r where r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
          and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end and r.approved_pay is not null limit 1) rate
    from public.orders o where (o.delivered_at>=m0 and o.delivered_at<m1) or (o.created_at>=m0 and o.created_at<m1 and o.status<>'مسلّم')),
  calc as (
    select b.*,public.statement_row_pure(b.status,b.order_type,b.quantity,b.val,b.rate,b.actual_minutes,b.estimated_minutes_raw,b.actual_direct_costs,var_pct,ohh) r from base b),
  numbered as (
    select c.*,case when (c.r->>'eligible')::boolean then count(*) filter (where (c.r->>'eligible')::boolean)
        over (partition by c.provider_name,c.service_or_level order by c.delivered_at,c.created_at,c.order_id) end exec_no from calc c)
  select coalesce(jsonb_agg(jsonb_build_object('order_id',order_id,'delivered_at',delivered_at,'provider_name',provider_name,'order_type',order_type,
      'service_or_level',service_or_level,'quantity',quantity,'status',status,'value',val,'approved_rate',rate,
      'execution_no',exec_no,'batch_of_5',case when exec_no is not null then ceil(exec_no/5.0) end)||r order by delivered_at nulls last,created_at),'[]'::jsonb)
    into rows from numbered;
  select coalesce(jsonb_agg(p order by (p->>'provider_pay')::numeric desc),'[]'::jsonb) into provs from (
    select jsonb_build_object('provider_name',x->>'provider_name','delivered_orders',count(*) filter (where x->>'status'='مسلّم'),
      'eligible_orders',count(*) filter (where (x->>'eligible')::boolean),'sales',coalesce(sum((x->>'value')::numeric) filter (where x->>'status'='مسلّم'),0),
      'provider_pay',coalesce(sum((x->>'provider_pay')::numeric),0),'contribution',coalesce(sum((x->>'contribution')::numeric),0)) p
    from jsonb_array_elements(rows) x group by x->>'provider_name') q;
  select coalesce(sum((x->>'value')::numeric) filter (where x->>'status'='مسلّم'),0),coalesce(sum((x->>'provider_pay')::numeric),0),
    coalesce(sum((x->>'fees_and_provisions')::numeric) filter (where x->>'status'='مسلّم'),0),coalesce(sum((x->>'direct_costs')::numeric) filter (where x->>'status'='مسلّم'),0),
    coalesce(sum((x->>'overhead_absorbed')::numeric) filter (where x->>'status'='مسلّم'),0),
    count(*) filter (where x->>'status'='مسلّم' and not (x->>'eligible')::boolean)
    into sales,pay,fees,direct,oh,incomplete from jsonb_array_elements(rows) x;
  unabsorbed:=s.overhead_total-oh;
  tot:=jsonb_build_object('sales',sales,'provider_pay',pay,'fees_and_provisions',fees,'direct_costs',direct,'overhead_absorbed',oh,
    'contribution_before_overhead',sales-pay-fees-direct,'contribution_after_absorbed_overhead',sales-pay-fees-direct-oh,
    'overhead_total',s.overhead_total,'unabsorbed_overhead',unabsorbed,'operating_result',sales-pay-fees-direct-s.overhead_total,
    'margin_after_all_overhead',case when sales>0 then (sales-pay-fees-direct-s.overhead_total)/sales end,
    'delivered_orders_without_approved_pay',incomplete);
  return jsonb_build_object('month',to_char(m0,'YYYY-MM'),'orders',rows,'providers',provs,'totals',tot,'overhead_per_billable_hour',ohh,
    'costs_ready',(cost->>'ready')::boolean,'costs_reasons',cost->'reasons',
    'validity',case when not (cost->>'ready')::boolean then 'غير موثوق: المصاريف العامة أو الطاقة من بيانات غير حقيقية أو ناقصة'
                    when incomplete>0 then 'غير مكتمل: طلبات مسلّمة بلا أجر معتمد' when sales<=0 then 'لا مبيعات مسلّمة في الشهر' else 'مكتمل مبدئياً' end,
    'note','الحالات الجزئية وعدم الحضور الموجودة في المصنف غير مدعومة في قاعدة البيانات؛ الطلب إما قيد التنفيذ أو مسلّم أو ملغى. المصاريف العامة الموزعة تعتمد على الدقائق الفعلية أو التقديرية للطلب.');
end $$;

revoke all on function public.costs_derive_pure(jsonb,jsonb),public.statement_row_pure(text,text,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric),public.derive_settings() from public,anon,authenticated;
revoke all on function public.admin_overhead_save(jsonb),public.admin_costs_status(),public.admin_payroll_profit_statement(date),public.admin_capacity_save(text,int,numeric,numeric) from public,anon;
grant execute on function public.admin_overhead_save(jsonb),public.admin_costs_status(),public.admin_payroll_profit_statement(date),public.admin_capacity_save(text,int,numeric,numeric) to authenticated;

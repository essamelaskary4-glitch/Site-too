-- 8_cashflow_budget.sql
-- يضيف ورقتي «التدفق_النقدي» و«ميزانية_الوسيط» من uvp_pricing_system_v5.xlsx.
-- شغّله بعد 1 و4 و6. لا يغيّر أي جدول قائم ولا يحذف بيانات.

-- ---------- خطة التدفق النقدي (صف واحد، مدخلات المدير) ----------
create table if not exists public.cashflow_plan(
  id int primary key default 1 check (id=1),
  opening_cash numeric not null default 200000,
  collection_lag int not null default 1 check (collection_lag between 0 and 3),
  provider_pay_pct numeric check (provider_pay_pct is null or (provider_pay_pct>=0 and provider_pay_pct<=1)),
  sales numeric[] not null default array[40000,60000,80000,100000,110000,120000]::numeric[] check (array_length(sales,1)=6)
);
-- القيم الأولية = مدخلات المصنف (تجريبية). نسبة أجر المقدمين فارغة عمداً كما في المصنف: لا تُفترض أجور.
insert into public.cashflow_plan(id) values (1) on conflict do nothing;
alter table public.cashflow_plan enable row level security;
drop policy if exists admin_all on public.cashflow_plan;
create policy admin_all on public.cashflow_plan for all using (public.is_admin()) with check (public.is_admin());
revoke all on public.cashflow_plan from anon, authenticated;

-- ---------- سيناريوهات الميزانية ----------
create table if not exists public.budget_scenarios(
  scenario text primary key,
  sort_no int not null default 0,
  monthly_sales numeric not null check (monthly_sales>=0),
  provider_pay_pct numeric not null check (provider_pay_pct>=0 and provider_pay_pct<=1)
);
insert into public.budget_scenarios(scenario,sort_no,monthly_sales,provider_pay_pct) values
 ('منخفض',1,40000,0.80),('أساسي',2,80000,0.70),('مرتفع',3,120000,0.65),('ضغط سعر',4,60000,0.82),('مقدمون أقوى',5,80000,0.78)
on conflict(scenario) do nothing;
alter table public.budget_scenarios enable row level security;
drop policy if exists admin_all on public.budget_scenarios;
create policy admin_all on public.budget_scenarios for all using (public.is_admin()) with check (public.is_admin());
revoke all on public.budget_scenarios from anon, authenticated;

-- ---------- دالة نقية: التدفق النقدي لستة أشهر ----------
create or replace function public.cashflow_pure(p_opening numeric,p_lag int,p_pay_pct numeric,p_sales numeric[],p_overhead numeric,p_var_pct numeric) returns jsonb
language plpgsql immutable set search_path=public,pg_temp as $$
declare
  i int; coll numeric; fee numeric; pay numeric; net numeric; closing numeric; prev numeric;
  months jsonb:='[]'::jsonb; min_bal numeric; first_def int; any_closing boolean:=false; pay1 numeric;
begin
  for i in 1..6 loop
    coll:=case when p_lag is not null then case when i-p_lag>=1 then p_sales[i-p_lag] else 0 end end;
    fee:=case when coll is not null and p_var_pct is not null then coll*p_var_pct end;
    pay:=case when p_sales[i] is not null and p_pay_pct is not null then p_sales[i]*p_pay_pct end;
    if i=1 then pay1:=pay; end if;
    net:=case when coll is not null and fee is not null and pay is not null and p_overhead is not null then coll-fee-pay-p_overhead end;
    closing:=case when i=1 then case when p_opening is not null and net is not null then p_opening+net end
                  else case when prev is not null and net is not null then prev+net end end;
    prev:=closing;
    if closing is not null then
      any_closing:=true; min_bal:=case when min_bal is null then closing else least(min_bal,closing) end;
      if closing<0 and first_def is null then first_def:=i; end if;
    end if;
    months:=months||jsonb_build_object('month_no',i,'invoiced_sales',p_sales[i],'collected',coll,'fees_and_provisions',fee,'provider_pay',pay,
       'overhead',p_overhead,'net_flow',net,'closing_balance',closing);
  end loop;
  return jsonb_build_object('months',months,'min_balance',min_bal,
    'first_cash_out_month',case when not any_closing then null when first_def is not null then to_jsonb(first_def) else to_jsonb('لا ينفد خلال 6 أشهر'::text) end,
    'extra_funding_needed',case when min_bal is not null then greatest(0,-min_bal) end,
    'cash_breakeven_collection',case when pay1 is not null and p_overhead is not null and p_var_pct is not null and p_var_pct<1 then (pay1+p_overhead)/(1-p_var_pct) end,
    'complete',(p_pay_pct is not null));
end $$;

-- ---------- دالة نقية: سيناريوهات الميزانية ----------
create or replace function public.budget_scenarios_pure(p_overhead numeric,p_var_pct numeric,p_target_margin numeric,p_scen jsonb) returns jsonb
language plpgsql immutable set search_path=public,pg_temp as $$
declare x jsonb; sales numeric; pp numeric; fee numeric; contrib numeric; mg numeric; rows jsonb:='[]'::jsonb;
begin
  for x in select e from jsonb_array_elements(p_scen) e loop
    sales:=(x->>'monthly_sales')::numeric; pp:=(x->>'provider_pay_pct')::numeric;
    fee:=sales*p_var_pct; contrib:=sales-sales*pp-fee-p_overhead; mg:=case when sales>0 then contrib/sales end;
    rows:=rows||jsonb_build_object('scenario',x->>'scenario','monthly_sales',sales,'provider_pay_pct',pp,'fees_and_provisions',fee,'overhead',p_overhead,
      'contribution',contrib,'contribution_margin',mg,
      'verdict',case when contrib>=0 and mg>=p_target_margin then 'مقبول مع هامش مستهدف' else 'يحتاج تعديل' end);
  end loop;
  return rows;
end $$;

-- ---------- واجهات المدير ----------
create or replace function public.admin_cashflow() returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare s record; p record; res jsonb;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select * into s from public.settings limit 1; if s is null then raise exception 'لا توجد إعدادات'; end if;
  select * into p from public.cashflow_plan where id=1; if p is null then raise exception 'لا توجد خطة تدفق نقدي'; end if;
  res:=public.cashflow_pure(p.opening_cash,p.collection_lag,p.provider_pay_pct,p.sales,s.overhead_total,s.fees_pct+s.bad_debt_pct+s.rework_pct);
  return res||jsonb_build_object('opening_cash',p.opening_cash,'collection_lag',p.collection_lag,'provider_pay_pct',p.provider_pay_pct,
    'note',case when p.provider_pay_pct is null then 'نسبة أجر المقدمين غير مدخلة، فالتوقعات النقدية غير مكتملة بدل افتراض أجر. أدخلها في جدول cashflow_plan.' else 'لا أجور شهرية مضمونة؛ الأجر المتغير يُحسب على مبيعات الشهر نفسه، بينما التحصيل متأخر بعدد الأشهر المحدد.' end);
end $$;

create or replace function public.admin_budget(p_month date) returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare s record; m0 date:=date_trunc('month',p_month)::date; m1 date:=(date_trunc('month',p_month)+interval '1 month')::date;
  sales numeric; pay_due numeric; direct numeric; fees numeric; contrib numeric; be jsonb; ut jsonb; cf jsonb; scen jsonb; var_pct numeric; incomplete int;
  active_p int; svc_n int; measured_n int; auto_n int; cfg jsonb;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select * into s from public.settings limit 1; if s is null then raise exception 'لا توجد إعدادات'; end if;
  var_pct:=s.fees_pct+s.bad_debt_pct+s.rework_pct;
  select coalesce(sum(coalesce(o.approved_value,o.agreed_price,0)),0), coalesce(sum(o.actual_direct_costs),0) into sales,direct
    from public.orders o where o.status='مسلّم' and o.delivered_at>=m0 and o.delivered_at<m1;
  select coalesce(sum(case when o.order_type='بالساعة' then r.approved_pay*o.actual_minutes/60.0 else r.approved_pay*o.quantity end),0) into pay_due
    from public.orders o join public.provider_rates r on r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
     and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end and r.approved_pay is not null
    where o.status='مسلّم' and o.delivered_at>=m0 and o.delivered_at<m1;
  fees:=sales*var_pct; contrib:=sales-pay_due-fees-direct-s.overhead_total;
  be:=public.admin_break_even(p_month); ut:=public.admin_utilization(p_month); cf:=public.admin_cashflow();
  incomplete:=coalesce((be->>'incomplete_delivered_orders')::int,0);
  select coalesce(jsonb_agg(jsonb_build_object('scenario',scenario,'monthly_sales',monthly_sales,'provider_pay_pct',provider_pay_pct) order by sort_no),'[]'::jsonb) into scen from public.budget_scenarios;
  select count(*) into active_p from public.providers where is_active;
  select count(*), count(*) filter (where auto_pricing) into svc_n,auto_n from public.services;
  cfg:=public.build_cfg();
  select count(*) into measured_n from jsonb_each_text(coalesce(cfg->'measured','{}'::jsonb)) where value='true';
  return jsonb_build_object('month',to_char(m0,'YYYY-MM'),
    'actual',jsonb_build_object('overhead',s.overhead_total,'guaranteed_provider_pay',0,'provider_pay_due',pay_due,'sales',sales,'fees_and_provisions',fees,
       'direct_costs',direct,'contribution',contrib,'contribution_margin',case when sales>0 then contrib/sales end,
       'validity',case when incomplete>0 then 'غير مكتمل — تظهر الأرقام كعينة إرشادية فقط؛ استكمل الأجور المعتمدة' when sales<=0 then 'لا مبيعات مسلّمة في الشهر' when contrib>=0 then 'موجب قبل الضريبة' else 'خسارة قبل الضريبة' end,
       'incomplete_delivered_orders',incomplete),
    'scenarios',public.budget_scenarios_pure(s.overhead_total,var_pct,s.target_margin_pct,scen),
    'indicators',jsonb_build_object('active_providers',active_p,'services',svc_n,'measured_services',measured_n,'auto_priced_services',auto_n,
       'not_auto_priced_services',svc_n-auto_n,'actual_utilization',ut->'totals'->'actual_util','breakeven_utilization',be->'breakeven_utilization',
       'breakeven_status',be->>'status','min_cash_balance',cf->'min_balance','extra_funding_needed',cf->'extra_funding_needed'),
    'note','لا تعتمد الربح أو الخسارة التجارية حتى تكتمل أجور جميع العمليات وأسعارها الفعلية. السيناريوهات تقديرات مدخلة لا نتائج.');
end $$;

revoke all on function public.cashflow_pure(numeric,int,numeric,numeric[],numeric,numeric),public.budget_scenarios_pure(numeric,numeric,numeric,jsonb) from public,anon,authenticated;
revoke all on function public.admin_cashflow(),public.admin_budget(date) from public,anon;
grant execute on function public.admin_cashflow(),public.admin_budget(date) to authenticated;

-- ---------- حفظ المدخلات من الواجهة (للمدير فقط، مع تحقق) ----------
create or replace function public.admin_cashflow_save(p_opening numeric,p_lag int,p_pay_pct numeric,p_sales numeric[]) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if p_opening is null then raise exception 'الرصيد الافتتاحي مطلوب'; end if;
  if p_lag is null or p_lag<0 or p_lag>3 then raise exception 'تأخر التحصيل من 0 إلى 3 أشهر'; end if;
  if p_pay_pct is not null and (p_pay_pct<0 or p_pay_pct>1) then raise exception 'نسبة الأجر بين 0 و1'; end if;
  if p_sales is null or array_length(p_sales,1)<>6 or exists(select 1 from unnest(p_sales) x where x is null or x<0) then raise exception 'أدخل مبيعات ستة أشهر، أرقاماً غير سالبة'; end if;
  update public.cashflow_plan set opening_cash=p_opening,collection_lag=p_lag,provider_pay_pct=p_pay_pct,sales=p_sales where id=1;
  return public.admin_cashflow();
end $$;

create or replace function public.admin_capacity_save(p_level text,p_headcount int,p_paid_hours numeric,p_util numeric) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if p_headcount is null or p_headcount<0 then raise exception 'عدد المقدمين غير صالح'; end if;
  if p_paid_hours is null or p_paid_hours<0 or p_paid_hours>744 then raise exception 'الساعات الشهرية بين 0 و744'; end if;
  if p_util is null or p_util<0 or p_util>1 then raise exception 'الاستغلال المتوقع بين 0 و1'; end if;
  update public.capacity_config set headcount=p_headcount,paid_hours=p_paid_hours,expected_util=p_util where skill_level=p_level;
  if not found then raise exception 'مستوى غير معروف'; end if;
  return jsonb_build_object('skill_level',p_level,'headcount',p_headcount,'paid_hours',p_paid_hours,'expected_util',p_util);
end $$;
revoke all on function public.admin_cashflow_save(numeric,int,numeric,numeric[]),public.admin_capacity_save(text,int,numeric,numeric) from public,anon;
grant execute on function public.admin_cashflow_save(numeric,int,numeric,numeric[]),public.admin_capacity_save(text,int,numeric,numeric) to authenticated;

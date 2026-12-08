-- 6_utilization_breakeven.sql
-- يضيف ورقتي «الاستغلال_الفعلي» و«نقطة_التعادل» من uvp_pricing_system_v5.xlsx.
-- شغّله بعد 1 و4 على قاعدة اختبار أولاً. لا يغيّر أي جدول موجود ولا يحذف بيانات.

create table if not exists public.capacity_config(
  skill_level text primary key check (skill_level in ('مبتدئ','متوسط','خبير','متخصص')),
  headcount int not null default 0 check (headcount>=0),
  paid_hours numeric not null default 160 check (paid_hours>=0),
  expected_util numeric not null default 0.65 check (expected_util between 0 and 1)
);
-- قيم البداية = صفوف 18–21 من ورقة تكاليف_الشركة في المصنف (تجريبية، عدّلها من Table Editor).
insert into public.capacity_config(skill_level,headcount,paid_hours,expected_util) values
 ('مبتدئ',3,160,0.65),('متوسط',4,160,0.65),('خبير',2,160,0.65),('متخصص',0,160,0.65)
on conflict(skill_level) do nothing;
alter table public.capacity_config enable row level security;
drop policy if exists admin_all on public.capacity_config;
create policy admin_all on public.capacity_config for all using (public.is_admin()) with check (public.is_admin());
revoke all on public.capacity_config from anon, authenticated;

-- ---------- دالة نقية: الاستغلال والطاقة (ورقة الاستغلال_الفعلي) ----------
create or replace function public.utilization_pure(p_cap jsonb,p_overhead numeric,p_actual jsonb,p_booked jsonb) returns jsonb
language plpgsql immutable set search_path=public,pg_temp as $$
declare
  c jsonb; lv text; hc numeric; ph numeric; ut numeric; offered numeric; sold numeric; act numeric; bk numeric;
  tot_off numeric:=0; tot_sold numeric:=0; tot_act numeric:=0; tot_bk numeric:=0; tot_free numeric:=0; tot_hc numeric:=0;
  oh_plan numeric; oh_act_row numeric; oh_plan_row numeric; act_util numeric; gap numeric; freeh numeric; ratio numeric; fcost numeric; st text;
  rows jsonb:='[]'::jsonb;
begin
  for c in select x from jsonb_array_elements(p_cap) x loop
    tot_off:=tot_off+coalesce((c->>'headcount')::numeric,0)*coalesce((c->>'paid_hours')::numeric,0);
    tot_sold:=tot_sold+coalesce((c->>'headcount')::numeric,0)*coalesce((c->>'paid_hours')::numeric,0)*coalesce((c->>'expected_util')::numeric,0);
    tot_hc:=tot_hc+coalesce((c->>'headcount')::numeric,0);
  end loop;
  oh_plan:=case when tot_sold>0 then p_overhead/tot_sold end;
  for c in select x from jsonb_array_elements(p_cap) x loop
    lv:=c->>'skill_level'; hc:=coalesce((c->>'headcount')::numeric,0); ph:=coalesce((c->>'paid_hours')::numeric,0); ut:=coalesce((c->>'expected_util')::numeric,0);
    offered:=hc*ph; sold:=hc*ph*ut;
    act:=coalesce((p_actual->>lv)::numeric,0); bk:=coalesce((p_booked->>lv)::numeric,0);
    act_util:=case when offered>0 then act/offered end;
    gap:=case when act_util is not null then act_util-ut end;
    oh_plan_row:=case when sold>0 then oh_plan end;
    oh_act_row:=case when act>0 then p_overhead/act end;
    freeh:=sold-bk;
    ratio:=case when sold>0 then bk/sold end;
    fcost:=case when oh_plan_row is not null then greatest(0,freeh)*oh_plan_row end;
    st:=case when ratio is null then null when ratio>1 then 'تجاوز الطاقة: لا تقبل طلبات جديدة لهذا المستوى' else 'ضمن الطاقة' end;
    tot_act:=tot_act+act; tot_bk:=tot_bk+bk; tot_free:=tot_free+coalesce(fcost,0);
    rows:=rows||jsonb_build_object('skill_level',lv,'headcount',hc,'paid_hours',ph,'offered_hours',offered,'expected_util',ut,'expected_sold_hours',sold,
      'actual_hours',act,'actual_util',act_util,'util_gap',gap,'overhead_per_hour_planned',oh_plan_row,'overhead_per_hour_actual',oh_act_row,
      'booked_hours',bk,'free_hours',freeh,'booking_ratio',ratio,'free_hours_cost',fcost,'capacity_status',st);
  end loop;
  return jsonb_build_object('levels',rows,
    'totals',jsonb_build_object('headcount',tot_hc,'offered_hours',tot_off,'expected_sold_hours',tot_sold,
       'expected_util',case when tot_off>0 then tot_sold/tot_off end,'actual_hours',tot_act,
       'actual_util',case when tot_off>0 then tot_act/tot_off end,
       'util_gap',case when tot_off>0 then tot_act/tot_off-tot_sold/tot_off end,
       'booked_hours',tot_bk,'free_hours',tot_sold-tot_bk,'booking_ratio',case when tot_sold>0 then tot_bk/tot_sold end,'free_hours_cost',tot_free),
    'overhead_per_hour_planned',oh_plan,
    'overhead_per_hour_actual',case when tot_act>0 then p_overhead/tot_act end,
    'overhead_per_hour_diff',case when tot_act>0 and oh_plan is not null then p_overhead/tot_act-oh_plan end);
end $$;

-- ---------- دالة نقية: نقطة التعادل والحساسية (ورقة نقطة_التعادل) ----------
create or replace function public.breakeven_pure(p_offered numeric,p_planned_sold numeric,p_fixed numeric,p_var numeric,p_margin numeric,
  p_price numeric,p_min_safety numeric,p_actual_util numeric,p_cap jsonb,p_grid numeric[]) returns jsonb
language plpgsql immutable set search_path=public,pg_temp as $$
declare
  planned numeric; be_ratio numeric; be_ratio_m numeric; be_price numeric; safety numeric; st text; st_act text;
  u numeric; hrs numeric; costh numeric; bep numeric; tgt numeric; profit numeric; sens jsonb:='[]'::jsonb; lvl jsonb:='[]'::jsonb;
  c jsonb; vals jsonb;
begin
  planned:=case when p_offered>0 then p_planned_sold/p_offered end;
  be_ratio:=case when p_price>0 and p_offered>0 and p_var is not null and p_var<1 then p_fixed/(p_offered*p_price*(1-p_var)) end;
  be_ratio_m:=case when p_price>0 and p_offered>0 and p_var is not null and p_margin is not null and p_var+p_margin<1 then p_fixed/(p_offered*p_price*(1-p_var-p_margin)) end;
  be_price:=case when planned>0 and p_offered>0 and p_var is not null and p_var<1 then p_fixed/(p_offered*planned)/(1-p_var) end;
  safety:=case when planned is not null and be_ratio is not null then planned-be_ratio end;
  st:=case when p_var is not null and p_var>=1 then 'التكاليف المتغيرة تعادل المبيعات أو تزيد عليها: لا تعادل ممكن بهذا السعر'
       when be_ratio is null or planned is null then 'أدخل بيانات كافية'
       when be_ratio>1 then 'مستحيل: يلزم أكثر من 100% استغلال'
       when be_ratio>=planned then 'تحت التعادل عند الاستغلال المفترض'
       when safety<p_min_safety then 'فوق التعادل بهامش ضيق' else 'فوق التعادل بهامش مقبول' end;
  -- تصحيح: في المصنف خلية B22 تشير إلى نص (B21) فتظهر فارغة دائماً؛ هنا تُقارن بالاستغلال الفعلي.
  st_act:=case when p_actual_util is null or be_ratio is null then null
       when p_actual_util<be_ratio then 'الاستغلال الفعلي تحت نقطة التعادل'
       when p_actual_util-be_ratio<p_min_safety then 'فوق التعادل بهامش ضيق' else 'فوق التعادل بهامش مقبول' end;
  foreach u in array p_grid loop
    hrs:=case when u is not null then p_offered*u end;
    costh:=case when hrs>0 then p_fixed/hrs end;
    bep:=case when costh is not null and p_var is not null and p_var<1 then costh/(1-p_var) end;
    tgt:=case when costh is not null and p_var is not null and p_margin is not null and p_var+p_margin<1 then costh/(1-p_var-p_margin) end;
    profit:=case when hrs is not null and p_price is not null and p_var is not null then hrs*p_price*(1-p_var)-p_fixed end;
    sens:=sens||jsonb_build_object('utilization',u,'billable_hours',hrs,'cost_per_hour',costh,'breakeven_price',bep,'target_margin_price',tgt,
       'monthly_profit',profit,'verdict',case when profit is null then null when profit>=0 then 'ربح' else 'خسارة' end);
  end loop;
  for c in select x from jsonb_array_elements(p_cap) x loop
    vals:='[]'::jsonb;
    foreach u in array p_grid loop
      vals:=vals||to_jsonb(case when u>0 and coalesce((c->>'headcount')::numeric,0)>0 and coalesce((c->>'paid_hours')::numeric,0)>0 and p_var is not null and p_var<1
         then p_fixed/((c->>'headcount')::numeric*(c->>'paid_hours')::numeric*u*(1-p_var)) end);
    end loop;
    lvl:=lvl||jsonb_build_object('skill_level',c->>'skill_level','values',vals);
  end loop;
  return jsonb_build_object('offered_hours',p_offered,'planned_utilization',planned,'breakeven_utilization',be_ratio,
    'breakeven_utilization_with_margin',be_ratio_m,'breakeven_price_per_hour',be_price,'safety_margin',safety,'min_safety',p_min_safety,
    'status',st,'status_at_actual_utilization',st_act,'sensitivity',sens,'by_level',lvl);
end $$;

-- ---------- واجهات المدير ----------
create or replace function public.admin_utilization(p_month date) returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare cap jsonb; act jsonb; bk jsonb; s record; res jsonb; derived numeric;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select * into s from public.settings limit 1;
  if s is null then raise exception 'لا توجد إعدادات'; end if;
  select coalesce(jsonb_agg(to_jsonb(c) order by case c.skill_level when 'مبتدئ' then 1 when 'متوسط' then 2 when 'خبير' then 3 else 4 end),'[]'::jsonb) into cap from public.capacity_config c;
  select coalesce(jsonb_object_agg(lv,h),'{}'::jsonb) into act from (
    select case when o.order_type='بالساعة' then o.service_or_level else pr.skill_level end lv, sum(o.actual_minutes)/60.0 h
    from public.orders o left join public.providers pr on pr.provider_name=o.provider_name
    where o.status='مسلّم' and o.actual_minutes>0 and o.delivered_at>=date_trunc('month',p_month)::date
      and o.delivered_at<(date_trunc('month',p_month)+interval '1 month')::date group by 1) x where lv is not null;
  select coalesce(jsonb_object_agg(lv,h),'{}'::jsonb) into bk from (
    select case when o.order_type='بالساعة' then o.service_or_level else pr.skill_level end lv, sum(o.estimated_minutes_raw)/60.0 h
    from public.orders o left join public.providers pr on pr.provider_name=o.provider_name
    where o.status='قيد التنفيذ' and o.estimated_minutes_raw>0 group by 1) x where lv is not null;
  res:=public.utilization_pure(cap,s.overhead_total,act,bk);
  derived:=(res->'totals'->>'expected_sold_hours')::numeric;
  return res||jsonb_build_object('month',to_char(date_trunc('month',p_month),'YYYY-MM'),
    'settings_expected_sold_hours',s.expected_sold_hours,'derived_expected_sold_hours',derived,
    'settings_match',abs(coalesce(derived,0)-s.expected_sold_hours)<0.01,
    'note','الساعات الحرة تكلفة عليك؛ ساعات المستويات المختلفة لا تُستبدل. الحجوزات = الطلبات قيد التنفيذ.');
end $$;

create or replace function public.admin_break_even(p_month date,p_alt_price numeric default null) returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare cap jsonb; s record; offered numeric; sales numeric; pay_due numeric; direct numeric; missing int; var_pct numeric;
  mkt numeric; price numeric; price_src text; act_util numeric; sample_status text; res jsonb; m0 date:=date_trunc('month',p_month)::date; m1 date:=(date_trunc('month',p_month)+interval '1 month')::date;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select * into s from public.settings limit 1;
  if s is null then raise exception 'لا توجد إعدادات'; end if;
  select coalesce(jsonb_agg(to_jsonb(c) order by case c.skill_level when 'مبتدئ' then 1 when 'متوسط' then 2 when 'خبير' then 3 else 4 end),'[]'::jsonb),
         coalesce(sum(c.headcount*c.paid_hours),0) into cap,offered from public.capacity_config c;
  select coalesce(sum(coalesce(o.approved_value,o.agreed_price,0)),0), coalesce(sum(o.actual_direct_costs),0) into sales,direct
    from public.orders o where o.status='مسلّم' and o.delivered_at>=m0 and o.delivered_at<m1;
  select coalesce(sum(case when o.order_type='بالساعة' then r.approved_pay*o.actual_minutes/60.0 else r.approved_pay*o.quantity end),0) into pay_due
    from public.orders o join public.provider_rates r on r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
     and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end and r.approved_pay is not null
    where o.status='مسلّم' and o.delivered_at>=m0 and o.delivered_at<m1;
  select count(*) into missing from public.orders o
    where o.status='مسلّم' and o.delivered_at>=m0 and o.delivered_at<m1 and coalesce(o.approved_value,o.agreed_price,0)>0
      and not exists(select 1 from public.provider_rates r where r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
        and r.pricing_type=case when o.order_type='بالساعة' then 'بالساعة' else 'بالوحدة' end and r.approved_pay is not null)
      or (o.status='مسلّم' and o.delivered_at>=m0 and o.delivered_at<m1 and coalesce(o.approved_value,o.agreed_price,0)>0
          and (o.order_type='بالساعة' and coalesce(o.actual_minutes,0)<=0));
  if sales>0 and missing=0 then var_pct:=s.fees_pct+s.bad_debt_pct+s.rework_pct+(pay_due+direct)/sales; end if;
  sample_status:=case when missing>0 then 'غير مكتملة — لا تعتمد الناتج' when sales<=0 then 'لا توجد عينة كافية' else 'مكتملة مبدئياً' end;
  if p_alt_price is not null and p_alt_price>0 then price:=p_alt_price; price_src:='سعر الساعة الذي أدخلته';
  else
    select percentile_cont(0.5) within group (order by market_median/(base_minutes/60.0)) into mkt from public.services
      where base_minutes>0 and market_median is not null;
    price:=mkt; price_src:='تقريبي: وسيط سعر الساعة المكافئ من الخدمات بالدقائق الأساسية، دون الوقت الإداري';
  end if;
  act_util:=(select case when offered>0 then coalesce(sum(o.actual_minutes),0)/60.0/offered end from public.orders o
     where o.status='مسلّم' and o.actual_minutes>0 and o.delivered_at>=m0 and o.delivered_at<m1);
  res:=public.breakeven_pure(offered,s.expected_sold_hours,s.overhead_total,var_pct,s.target_margin_pct,price,0.10,act_util,cap,array[0.3,0.4,0.5,0.6,0.65,0.8]::numeric[]);
  return res||jsonb_build_object('month',to_char(m0,'YYYY-MM'),'variable_cost_pct',var_pct,'sample_status',sample_status,'incomplete_delivered_orders',missing,
    'price_per_hour_used',price,'price_source',price_src,'actual_utilization',act_util,
    'note','لا يوجد أجر ثابت للمقدمين؛ الثابت هو المصاريف العامة فقط. لا تعتمد النسب إذا كانت العينة غير مكتملة.');
end $$;

revoke all on function public.utilization_pure(jsonb,numeric,jsonb,jsonb),public.breakeven_pure(numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,jsonb,numeric[]) from public,anon,authenticated;
revoke all on function public.admin_utilization(date),public.admin_break_even(date,numeric) from public,anon;
grant execute on function public.admin_utilization(date),public.admin_break_even(date,numeric) to authenticated;

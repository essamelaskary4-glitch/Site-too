-- 7_config_diagnose_restore.sql
-- أدوات للمدير فقط: لقطة احتياطية للإعدادات، مقارنة بالقيم الأساسية، فحص تناقضات، واستعادة لقطة.
-- لا تمس الطلبات ولا الحسابات ولا أجور المقدمين. الاستعادة تأخذ لقطة تلقائية قبل أي تغيير.

create table if not exists public.config_backups(
  backup_id bigserial primary key,
  label text not null,
  taken_at timestamptz not null default now(),
  taken_by uuid,
  snapshot jsonb not null
);
alter table public.config_backups enable row level security;
drop policy if exists admin_all on public.config_backups;
create policy admin_all on public.config_backups for all using (public.is_admin()) with check (public.is_admin());
revoke all on public.config_backups from anon, authenticated;

create or replace function public.config_snapshot_now() returns jsonb
language sql stable security definer set search_path=public,pg_temp as $$
  select jsonb_build_object(
    'settings',(select to_jsonb(s) from public.settings s limit 1),
    'services',(select coalesce(jsonb_agg(to_jsonb(x) order by x.service_name),'[]'::jsonb) from public.services x),
    'questions',(select coalesce(jsonb_agg(to_jsonb(q) order by q.service_name,q.question_no),'[]'::jsonb) from public.service_questions q),
    'hourly',(select coalesce(jsonb_agg(to_jsonb(h) order by h.skill_level),'[]'::jsonb) from public.hourly_levels h),
    'capacity',(select coalesce(jsonb_agg(to_jsonb(c) order by c.skill_level),'[]'::jsonb) from public.capacity_config c)) $$;

create or replace function public.admin_config_backup(p_label text default 'لقطة يدوية') returns bigint
language plpgsql security definer set search_path=public,pg_temp as $$
declare id bigint;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  insert into public.config_backups(label,taken_by,snapshot) values(left(coalesce(nullif(p_label,''),'لقطة يدوية'),200),auth.uid(),public.config_snapshot_now()) returning backup_id into id;
  return id;
end $$;

create or replace function public.admin_config_backups() returns table(backup_id bigint,label text,taken_at timestamptz,services int)
language plpgsql stable security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  return query select b.backup_id,b.label,b.taken_at,jsonb_array_length(b.snapshot->'services') from public.config_backups b order by b.taken_at desc limit 50;
end $$;

create or replace function public.admin_config_restore(p_backup_id bigint) returns jsonb
language plpgsql security definer set search_path=public,pg_temp as $$
declare snap jsonb; safety bigint; ns int; nq int; nh int;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select snapshot into snap from public.config_backups where backup_id=p_backup_id;
  if snap is null then raise exception 'اللقطة غير موجودة'; end if;
  safety:=public.admin_config_backup('تلقائية قبل استعادة اللقطة '||p_backup_id);
  if snap->'settings' is not null and jsonb_typeof(snap->'settings')='object' then
    update public.settings s set overhead_total=(snap->'settings'->>'overhead_total')::numeric,expected_sold_hours=(snap->'settings'->>'expected_sold_hours')::numeric,
      fees_pct=(snap->'settings'->>'fees_pct')::numeric,bad_debt_pct=(snap->'settings'->>'bad_debt_pct')::numeric,rework_pct=(snap->'settings'->>'rework_pct')::numeric,
      target_margin_pct=(snap->'settings'->>'target_margin_pct')::numeric,admin_minutes=(snap->'settings'->>'admin_minutes')::numeric,
      surplus_share=(snap->'settings'->>'surplus_share')::numeric,urgency_premium=(snap->'settings'->>'urgency_premium')::numeric,tax_rate=(snap->'settings'->>'tax_rate')::numeric,
      cost_from_books=(snap->'settings'->>'cost_from_books')::boolean,min_executions=(snap->'settings'->>'min_executions')::int,
      deviation_limit=(snap->'settings'->>'deviation_limit')::numeric,special_cap_pct=(snap->'settings'->>'special_cap_pct')::numeric,
      max_quotes_per_day=(snap->'settings'->>'max_quotes_per_day')::int where s.id=1;
  end if;
  delete from public.service_questions where true;
  delete from public.services where true;
  delete from public.hourly_levels where true;
  insert into public.services(service_name,unit,skill_level,direct_cost,base_minutes,auto_pricing,max_qty_auto,market_1,market_2,market_3,scope_text)
    select x.service_name,x.unit,x.skill_level,coalesce(x.direct_cost,0),x.base_minutes,coalesce(x.auto_pricing,false),x.max_qty_auto,x.market_1,x.market_2,x.market_3,x.scope_text
    from jsonb_to_recordset(snap->'services') as x(service_name text,unit text,skill_level text,direct_cost numeric,base_minutes numeric,auto_pricing boolean,max_qty_auto numeric,market_1 numeric,market_2 numeric,market_3 numeric,scope_text text);
  get diagnostics ns=row_count;
  insert into public.service_questions(service_name,question_no,question_text,answer_type,minutes_yes,minutes_no,applies_to,usual_max)
    select q.service_name,q.question_no,q.question_text,q.answer_type,q.minutes_yes,q.minutes_no,q.applies_to,q.usual_max
    from jsonb_to_recordset(snap->'questions') as q(service_name text,question_no int,question_text text,answer_type text,minutes_yes numeric,minutes_no numeric,applies_to text,usual_max numeric);
  get diagnostics nq=row_count;
  insert into public.hourly_levels(skill_level,market_1,market_2,market_3,min_booking_hours)
    select h.skill_level,h.market_1,h.market_2,h.market_3,coalesce(h.min_booking_hours,0)
    from jsonb_to_recordset(snap->'hourly') as h(skill_level text,market_1 numeric,market_2 numeric,market_3 numeric,min_booking_hours numeric);
  get diagnostics nh=row_count;
  if jsonb_typeof(snap->'capacity')='array' and jsonb_array_length(snap->'capacity')>0 then
    update public.capacity_config c set headcount=x.headcount,paid_hours=x.paid_hours,expected_util=x.expected_util
      from jsonb_to_recordset(snap->'capacity') as x(skill_level text,headcount int,paid_hours numeric,expected_util numeric) where c.skill_level=x.skill_level;
  end if;
  return jsonb_build_object('restored_backup',p_backup_id,'safety_backup',safety,'services',ns,'questions',nq,'hourly_levels',nh);
end $$;

-- مقارنة بالقيم الأساسية للمصنف (نفس قيم ملف 2_seed_demo_optional.sql) + فحص تناقضات الإعداد.
create or replace function public.admin_config_diff() returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare s jsonb; base jsonb:='{"overhead_total":17700,"expected_sold_hours":936,"fees_pct":0.03,"bad_debt_pct":0.02,"rework_pct":0.03,"target_margin_pct":0.2,"admin_minutes":15,"surplus_share":0.5,"urgency_premium":0.2,"tax_rate":0.14,"cost_from_books":false,"min_executions":5,"deviation_limit":0.2,"special_cap_pct":0.3}';
  k text; diffs jsonb:='[]'::jsonb; issues jsonb:='[]'::jsonb; r record; cap numeric;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select to_jsonb(x) into s from public.settings x limit 1;
  if s is null then
    issues:=issues||jsonb_build_object('severity','حرج','where','settings','what','لا يوجد صف إعدادات: لا يعمل التسعير');
  else
    for k in select jsonb_object_keys(base) loop
      if (s->k) is distinct from (base->k) and not (jsonb_typeof(s->k)='number' and jsonb_typeof(base->k)='number' and (s->>k)::numeric=(base->>k)::numeric) then
        diffs:=diffs||jsonb_build_object('field',k,'live',s->k,'baseline',base->k);
      end if;
    end loop;
  end if;
  for r in select sv.service_name from public.services sv where sv.auto_pricing and not exists(select 1 from public.service_questions q where q.service_name=sv.service_name) loop
    issues:=issues||jsonb_build_object('severity','تنبيه','where','services','what','خدمة مفعّلة للتسعير الآلي بلا أسئلة: '||r.service_name);
  end loop;
  for r in select sv.service_name from public.services sv where sv.auto_pricing and sv.base_minutes<=0 loop
    issues:=issues||jsonb_build_object('severity','حرج','where','services','what','تسعير آلي ودقائق أساسية صفر: '||r.service_name);
  end loop;
  for r in select sv.service_name from public.services sv where sv.market_median is null loop
    issues:=issues||jsonb_build_object('severity','تنبيه','where','services','what','أقل من 3 مقارنات سوق: '||r.service_name);
  end loop;
  for r in select sv.service_name,sv.skill_level from public.services sv where sv.auto_pricing
     and not exists(select 1 from public.providers p where p.is_active and p.skill_level=sv.skill_level
        and exists(select 1 from public.provider_rates pr where pr.provider_name=p.provider_name and pr.service_or_level=sv.service_name and pr.approved_pay>0)) loop
    issues:=issues||jsonb_build_object('severity','حرج','where','providers','what','لا يوجد مقدّم نشط بأجر معتمد لخدمة: '||r.service_name||' ('||r.skill_level||')');
  end loop;
  for r in select pr.provider_name,pr.service_or_level from public.provider_rates pr where pr.pricing_type='بالوحدة' and not exists(select 1 from public.services sv where sv.service_name=pr.service_or_level) loop
    issues:=issues||jsonb_build_object('severity','تنبيه','where','provider_rates','what','أجر لخدمة غير موجودة: '||r.provider_name||' / '||r.service_or_level);
  end loop;
  for r in select m.provider_name,m.service_or_hourly from public.special_minimums m where not coalesce(m.admin_approved,false) loop
    issues:=issues||jsonb_build_object('severity','معلومة','where','special_minimums','what','حد خاص غير معتمد (يُهمل في التسعير): '||r.provider_name||' / '||r.service_or_hourly);
  end loop;
  select coalesce(sum(headcount*paid_hours*expected_util),0) into cap from public.capacity_config;
  if s is not null and abs(cap-(s->>'expected_sold_hours')::numeric)>=0.01 then
    issues:=issues||jsonb_build_object('severity','تنبيه','where','capacity_config','what','الساعات المتوقع بيعها في الإعدادات ('||(s->>'expected_sold_hours')||') لا تساوي الطاقة المحسوبة ('||round(cap,2)||'): نصيب المصاريف العامة لكل ساعة سيكون غير متسق مع خطة الاستغلال');
  end if;
  if s is not null and (s->>'cost_from_books')::boolean is not true then
    issues:=issues||jsonb_build_object('severity','معلومة','where','settings','what','أرقام التكلفة مسجلة بأنها ليست من دفاتر الشركة: تنخفض الثقة في كل عرض سعر');
  end if;
  return jsonb_build_object('settings_differences',diffs,'issues',issues,'baseline_note','القيم الأساسية = بيانات المصنف التجريبية؛ الاختلاف عنها ليس خطأً بالضرورة، المهم أن تكون اختلافاتك مقصودة.');
end $$;

revoke all on function public.config_snapshot_now(),public.admin_config_backup(text),public.admin_config_backups(),public.admin_config_restore(bigint),public.admin_config_diff() from public,anon;
grant execute on function public.admin_config_backup(text),public.admin_config_backups(),public.admin_config_restore(bigint),public.admin_config_diff() to authenticated;

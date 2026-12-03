-- =====================================================================
-- منصة وسيط الخدمات: قاعدة البيانات والمحرك (Supabase / PostgreSQL 15+)
-- الإكسل uvp_pricing_system_v5.xlsx هو مرجع المنطق. هذا الملف ينفّذ المنطق نفسه.
-- شغّله مرة واحدة في Supabase > SQL Editor.
-- =====================================================================

-- ---------- 1) الجداول ----------
create table public.settings(
  id int primary key default 1 check (id=1),
  overhead_total numeric not null check (overhead_total>=0),
  expected_sold_hours numeric not null check (expected_sold_hours>0),
  fees_pct numeric not null check (fees_pct>=0),
  bad_debt_pct numeric not null check (bad_debt_pct>=0),
  rework_pct numeric not null check (rework_pct>=0),
  target_margin_pct numeric not null check (target_margin_pct>=0),
  admin_minutes numeric not null check (admin_minutes>=0),
  surplus_share numeric not null check (surplus_share between 0 and 1),
  urgency_premium numeric not null check (urgency_premium>=0),
  tax_rate numeric not null check (tax_rate>=0),
  cost_from_books boolean not null default false,
  min_executions int not null default 5 check (min_executions>=1),
  deviation_limit numeric not null default 0.2 check (deviation_limit>=0),
  special_cap_pct numeric not null default 0.3 check (special_cap_pct>=0),
  max_quotes_per_day int not null default 3 check (max_quotes_per_day>=1),
  check (fees_pct+bad_debt_pct+rework_pct+target_margin_pct < 1)
);

create table public.services(
  service_name text primary key,
  unit text not null,
  skill_level text not null check (skill_level in ('مبتدئ','متوسط','خبير','متخصص')),
  direct_cost numeric not null default 0 check (direct_cost>=0),
  base_minutes numeric not null check (base_minutes>=0),
  auto_pricing boolean not null default false,
  max_qty_auto numeric check (max_qty_auto>0),
  market_1 numeric, market_2 numeric, market_3 numeric,
  market_median numeric generated always as (
    case when market_1 is not null and market_2 is not null and market_3 is not null
         then market_1+market_2+market_3-greatest(market_1,market_2,market_3)-least(market_1,market_2,market_3) end) stored,
  scope_text text
);

create table public.hourly_levels(
  skill_level text primary key check (skill_level in ('مبتدئ','متوسط','خبير','متخصص')),
  market_1 numeric, market_2 numeric, market_3 numeric,
  market_median numeric generated always as (
    case when market_1 is not null and market_2 is not null and market_3 is not null
         then market_1+market_2+market_3-greatest(market_1,market_2,market_3)-least(market_1,market_2,market_3) end) stored,
  min_booking_hours numeric not null default 0 check (min_booking_hours>=0)
);

-- القيود هنا تمنع أخطاء الإعداد التي كانت تمر بصمت في الإكسل (تكرار، رقم خارج 1-5، دقائق ناقصة)
create table public.service_questions(
  service_name text not null references public.services(service_name) on update cascade on delete cascade,
  question_no int not null check (question_no between 1 and 5),
  question_text text not null check (length(trim(question_text))>0),
  answer_type text not null check (answer_type in ('رقم','نعم/لا')),
  minutes_yes numeric not null check (minutes_yes>=0),
  minutes_no numeric check (minutes_no>=0),
  applies_to text not null check (applies_to in ('كل وحدة','الطلب كله')),
  usual_max numeric check (usual_max>0),
  primary key (service_name, question_no),
  check (answer_type<>'نعم/لا' or minutes_no is not null)
);

create table public.providers(
  sort_no bigserial,
  provider_name text primary key,
  user_id uuid unique references auth.users(id) on delete set null,
  alias text,
  skill_level text not null check (skill_level in ('مبتدئ','متوسط','خبير','متخصص')),
  is_active boolean not null default true
);

create table public.provider_rates(
  provider_name text not null references public.providers(provider_name) on update cascade on delete cascade,
  service_or_level text not null,
  pricing_type text not null check (pricing_type in ('بالوحدة','بالساعة')),
  proposed_pay numeric not null check (proposed_pay>0),
  adjust_type text not null default 'بدون تعديل' check (adjust_type in ('بدون تعديل','علاوة','خصم')),
  adjust_pct numeric not null default 0 check (adjust_pct>=0),
  admin_approved boolean not null default false,
  approved_pay numeric generated always as (
    case when admin_approved then proposed_pay*(1+case adjust_type when 'علاوة' then adjust_pct when 'خصم' then -adjust_pct else 0 end) end) stored,
  primary key (provider_name, service_or_level)
);

create table public.special_minimums(
  provider_name text not null references public.providers(provider_name) on update cascade on delete cascade,
  service_or_hourly text not null,
  min_price numeric not null check (min_price>0),
  admin_approved boolean not null default false,
  reason text,
  primary key (provider_name, service_or_hourly)
);

create table public.profiles(
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('client','provider','admin')),
  alias text
);

create table public.orders(
  order_id text primary key default ('ORD-'||substr(gen_random_uuid()::text,1,8)),
  client_id uuid references auth.users(id) on delete set null,
  provider_name text references public.providers(provider_name) on update cascade,
  order_type text not null check (order_type in ('بالخدمة','بالساعة')),
  service_or_level text not null,
  quantity numeric not null check (quantity>0),
  status text not null default 'قيد التنفيذ' check (status in ('قيد التنفيذ','مسلّم','ملغى')),
  estimated_minutes_raw numeric check (estimated_minutes_raw>0),
  agreed_price numeric check (agreed_price>=0),
  approved_value numeric check (approved_value>=0),
  actual_minutes numeric check (actual_minutes>0),
  actual_direct_costs numeric not null default 0 check (actual_direct_costs>=0),
  delivered_at date,
  created_at timestamptz not null default now()
);

create table public.quote_requests(
  request_id uuid primary key default gen_random_uuid(),
  client_id uuid references auth.users(id) on delete set null,
  inputs jsonb not null,
  created_at timestamptz not null default now()
);
create table public.quote_internal(
  request_id uuid primary key references public.quote_requests(request_id) on delete cascade,
  result jsonb not null
);

-- ---------- 2) دوال مساعدة ----------
create or replace function public.to_num(t text) returns numeric language sql immutable as $$
  select case when t ~ '^\s*-?[0-9]+(\.[0-9]+)?\s*$' then t::numeric end $$;

create or replace function public.my_role() returns text language sql stable security definer set search_path=public,pg_temp as $$
  select role from public.profiles where user_id=auth.uid() $$;
create or replace function public.is_admin() returns boolean language sql stable security definer set search_path=public,pg_temp as $$
  select coalesce((select role='admin' from public.profiles where user_id=auth.uid()),false) $$;

-- ---------- 3) المحرك: دالة نقية (config + طلب → نتيجة) تطابق محرك_الطلب في الإكسل ----------
create or replace function public.engine_pure(p jsonb, cfg jsonb) returns jsonb
language plpgsql stable set search_path=public,pg_temp as $$
declare
  s jsonb := cfg->'settings';
  typ text := nullif(p->>'request_type','');
  admin numeric := (s->>'admin_minutes')::numeric;
  var_sum numeric := (s->>'fees_pct')::numeric+(s->>'bad_debt_pct')::numeric+(s->>'rework_pct')::numeric;
  rates_sum numeric := var_sum+(s->>'target_margin_pct')::numeric;
  oh_hour numeric := (s->>'overhead_total')::numeric/nullif((s->>'expected_sold_hours')::numeric,0);
  svc jsonb; hl jsonb; qq jsonb; pr jsonb; rt jsonb; sp jsonb; pj jsonb;
  qty numeric; hours numeric; level_req text; base numeric; unit_q numeric:=0; req_q numeric:=0; k numeric:=1;
  raw_total numeric; total numeric; direct numeric; market numeric; auto boolean; maxq numeric; scope text; minh numeric;
  miss_path int:=0; miss_q int:=0; unusual int:=0; miss_all int:=0; cfg_err int:=0;
  budget numeric := public.to_num(p->>'budget'); src text := nullif(p->>'budget_source',''); urg_txt text := nullif(p->>'urgency','');
  extra numeric := coalesce(public.to_num(p->>'extra_costs'),0);
  urg numeric := 1; total_hours numeric; mult numeric; key text; mode text; provs jsonb:='[]'::jsonb;
  n int; a jsonb; at text; an numeric; mins numeric; qn int:=0; elg int:=0; asg jsonb; floor_eff numeric; status text;
  price numeric; cost numeric; margin numeric; tol numeric; conf numeric; e1 int:=0; mflag boolean;
  pay_unit numeric; pay_total numeric; sysf numeric; sp_total numeric; sp_min numeric; med numeric; cap numeric; eff numeric;
  want_type text; want_name text; qualified boolean; plevel text; idx int:=0; pname text;
begin
  if typ is not null and typ not in ('بالساعة','بالخدمة') then typ:=null; end if;
  if urg_txt='مستعجل' then urg:=1+(s->>'urgency_premium')::numeric; end if;
  -- مسار الخدمة
  if typ='بالخدمة' then
    select x into svc from jsonb_array_elements(cfg->'services') x where x->>'service_name'=p->>'service' limit 1;
    qty := public.to_num(p->>'quantity'); if qty is not null and qty<=0 then qty:=null; end if;
    if svc is not null then
      base := public.to_num(svc->>'base_minutes'); level_req := nullif(svc->>'skill_level','');
      auto := coalesce((svc->>'auto_pricing')::boolean,false); maxq := public.to_num(svc->>'max_qty_auto'); scope := svc->>'scope_text';
      market := public.to_num(svc->>'market_median');
      k := coalesce(public.to_num(cfg->'calibration'->>(p->>'service')),1);
      mflag := coalesce((cfg->'measured'->>(p->>'service'))::boolean,false);
      cfg_err := coalesce(public.to_num(cfg->'config_errors'->>(p->>'service')),0)::int;
    end if;
    for n in 1..5 loop
      select x into qq from jsonb_array_elements(cfg->'questions') x where x->>'service_name'=p->>'service' and (x->>'question_no')::int=n limit 1;
      if qq is not null then
        a := p->'answers'->(n-1); at := case when a is null or jsonb_typeof(a)='null' then null else a #>> '{}' end;
        mins := null;
        if qq->>'answer_type'='نعم/لا' then
          if at in ('نعم','لا') then mins := case when at='نعم' then (qq->>'minutes_yes')::numeric else (qq->>'minutes_no')::numeric end; end if;
        else
          an := public.to_num(at);
          if an is not null and an>=0 then
            mins := an*(qq->>'minutes_yes')::numeric;
            if public.to_num(qq->>'usual_max') is not null and an>public.to_num(qq->>'usual_max') then unusual:=unusual+1; end if;
          end if;
        end if;
        if mins is null then miss_q:=miss_q+1;
        elsif qq->>'applies_to'='كل وحدة' then unit_q:=unit_q+mins; else req_q:=req_q+mins; end if;
      end if;
    end loop;
    if base is not null and qty is not null then
      raw_total := admin+qty*(base+unit_q)+req_q;
      total := admin+k*(qty*(base+unit_q)+req_q);
      direct := qty*coalesce(public.to_num(svc->>'direct_cost'),0)+extra;
      market := case when market is not null then qty*market end;
    else market := null; end if;
    miss_path := case when nullif(p->>'service','') is null then 1
      else (case when svc is null then 1 else 0 end)+(case when base is null then 1 else 0 end)+(case when total is null then 1 else 0 end)
           +(case when level_req is null then 1 else 0 end)+miss_q+cfg_err end;
    mult := qty; want_type:='بالوحدة'; want_name:=p->>'service';
  elsif typ='بالساعة' then
    select x into hl from jsonb_array_elements(cfg->'hourly') x where x->>'skill_level'=p->>'skill_level' limit 1;
    hours := public.to_num(p->>'hours'); if hours is not null and hours<=0 then hours:=null; end if;
    if hl is not null then level_req:=p->>'skill_level'; minh:=coalesce(public.to_num(hl->>'min_booking_hours'),0); market:=public.to_num(hl->>'market_median'); end if;
    if hours is not null then
      total := hours*60+admin; raw_total := total; direct := extra;
      market := case when market is not null then hours*market end;
    else market := null; end if;
    miss_path := (case when hl is null then 1 else 0 end)+(case when hours is null then 1 else 0 end);
    mult := hours; want_type:='بالساعة'; want_name:=p->>'skill_level';
  end if;
  total_hours := total/60;
  -- المقدّمون
  mode := case when nullif(p->>'provider_name','') is null then 'تلقائي'
    when exists(select 1 from jsonb_array_elements(cfg->'providers') x where x->>'provider_name'=p->>'provider_name') then 'مختار' else 'غير معروف' end;
  if typ is not null then
    for pj in select x from jsonb_array_elements(cfg->'providers') x loop
      pname := pj->>'provider_name'; plevel := pj->>'skill_level'; idx:=idx+1;
      select x into rt from jsonb_array_elements(cfg->'rates') x where x->>'provider_name'=pname and x->>'service_or_level'=want_name
         and x->>'pricing_type'=want_type and public.to_num(x->>'approved_pay')>0 limit 1;
      qualified := coalesce((pj->>'is_active')::boolean,false) and plevel=level_req and rt is not null;
      pay_unit:=null; pay_total:=null; sysf:=null; sp_total:=0; eff:=null;
      if qualified then
        pay_unit := (rt->>'approved_pay')::numeric; pay_total := case when mult is not null then pay_unit*mult end;
        if pay_total is not null and oh_hour is not null and direct is not null and total_hours is not null and rates_sum<1 then
          sysf := (pay_total+total_hours*oh_hour+direct)/(1-rates_sum)*urg;
          select x into sp from jsonb_array_elements(cfg->'special') x where x->>'provider_name'=pname
             and x->>'service_or_hourly'=case when typ='بالساعة' then 'بالساعة' else p->>'service' end and coalesce((x->>'admin_approved')::boolean,false) limit 1;
          if sp is not null then
            sp_min := (sp->>'min_price')::numeric;
            if typ='بالساعة' then select public.to_num(x->>'market_median') into med from jsonb_array_elements(cfg->'hourly') x where x->>'skill_level'=plevel limit 1;
            else med := public.to_num(svc->>'market_median'); end if;
            cap := case when med is not null then med*(1+(s->>'special_cap_pct')::numeric) end;
            if cap is null or sp_min<=cap then sp_total := sp_min*mult; end if;
          end if;
          eff := greatest(sysf,sp_total);
        end if;
      end if;
      provs := provs||jsonb_build_object('name',pname,'qualified',qualified,'pay_unit',pay_unit,'pay_total',pay_total,'sys_floor',sysf,'eff',eff,
         'eligible',(qualified and eff is not null and budget is not null and eff<=budget),'idx',idx);
    end loop;
    select count(*) filter (where (x->>'qualified')::boolean), count(*) filter (where (x->>'eligible')::boolean) into qn, elg from jsonb_array_elements(provs) x;
    if mode='مختار' then
      select x into asg from jsonb_array_elements(provs) x where x->>'name'=p->>'provider_name' and (x->>'qualified')::boolean and x->>'eff' is not null limit 1;
    elsif mode='تلقائي' then
      select x into asg from jsonb_array_elements(provs) x where (x->>'qualified')::boolean and x->>'eff' is not null
        order by (x->>'eff')::numeric, (x->>'idx')::int limit 1;
    end if;
  end if;
  floor_eff := (asg->>'eff')::numeric;
  miss_all := case when typ is null then 1 else miss_path+(case when budget is null then 1 else 0 end)+(case when src is null then 1 else 0 end)
              +(case when urg_txt is null then 1 else 0 end)+(case when oh_hour is null then 1 else 0 end) end;
  status := case
    when typ is null then 'اختر نوع الطلب'
    when miss_all>0 then 'بيانات غير كافية'
    when typ='بالخدمة' and auto is not true then 'يحتاج عرض سعر'
    when typ='بالخدمة' and maxq is not null and qty>maxq then 'الكمية أكبر من حد التسعير الآلي'
    when typ='بالساعة' and hours<minh then 'أقل من الحد الأدنى للحجز'
    when mode='غير معروف' then 'المقدم المختار غير موجود'
    when asg is null and mode='مختار' then 'المقدم المختار غير مؤهل (غير نشط أو بلا أجر معتمد)'
    when asg is null then 'لا يوجد مقدم مؤهل بأجر معتمد'
    when floor_eff>budget then 'لا اتفاق'
    else 'نطاق اتفاق' end;
  if asg is not null and total_hours is not null and oh_hour is not null and direct is not null then
    cost := (asg->>'pay_total')::numeric+total_hours*oh_hour+direct;
  end if;
  if status='نطاق اتفاق' then
    price := least(budget, greatest(floor_eff, round(floor_eff+(s->>'surplus_share')::numeric*(budget-floor_eff),0)));
    margin := (price*(1-(rates_sum-(s->>'target_margin_pct')::numeric))-cost)/price;
    if (asg->>'pay_total')::numeric+total_hours*oh_hour>0 then
      tol := (price*(1-var_sum)-direct)/((asg->>'pay_total')::numeric+total_hours*oh_hour)-1; end if;
  end if;
  e1 := case when typ='بالساعة' then 1 when coalesce(mflag,false) then 1 else 0 end;
  conf := (e1+(case when coalesce((s->>'cost_from_books')::boolean,false) then 1 else 0 end)+(case when market is not null then 1 else 0 end)
           +(case when src in ('عرض سعر آخر','ميزانية معتمدة') then 1 else 0 end))/4.0;
  return jsonb_build_object('status',status,'price',price,'effective_floor',floor_eff,'system_floor',(asg->>'sys_floor')::numeric,
    'assigned',asg->>'name','provider_pay',(asg->>'pay_total')::numeric,'unit_pay',(asg->>'pay_unit')::numeric,
    'cost_before_rates',cost,'total_minutes',total,'raw_minutes',raw_total,'calibration',case when typ='بالخدمة' then k end,
    'qualified_providers',qn,'eligible_in_budget',elg,'margin',margin,'time_tolerance',tol,'missing_fields',miss_all,
    'scope_text',scope,'unusual_answers',unusual,'confidence',conf,'mode',mode,'tax_rate',(s->>'tax_rate')::numeric,
    'market',market,'budget',budget);
end $$;

-- ---------- 4) بناء الإعدادات من الجداول (للمحرك الحقيقي) ----------
create or replace function public.build_cfg() returns jsonb language sql stable security definer set search_path=public,pg_temp as $$
  with st as (select * from public.settings),
  agg as (
    select o.service_or_level svc, count(*) n, sum(o.estimated_minutes_raw) est, sum(o.actual_minutes) act
    from public.orders o where o.order_type='بالخدمة' and o.status='مسلّم' and o.estimated_minutes_raw>0 and o.actual_minutes>0 group by 1),
  cal as (
    select a.svc, a.n,
      case when a.est-a.n*(select admin_minutes from st)>0 and a.act-a.n*(select admin_minutes from st)>=0
           then (a.act-a.n*(select admin_minutes from st))/(a.est-a.n*(select admin_minutes from st))-1 end as dev
    from agg a)
  select jsonb_build_object(
    'settings',(select to_jsonb(st) from st),
    'services',coalesce((select jsonb_agg(to_jsonb(x)) from public.services x),'[]'::jsonb),
    'hourly',coalesce((select jsonb_agg(to_jsonb(x)) from public.hourly_levels x),'[]'::jsonb),
    'questions',coalesce((select jsonb_agg(to_jsonb(x) order by x.service_name,x.question_no) from public.service_questions x),'[]'::jsonb),
    'providers',coalesce((select jsonb_agg(jsonb_build_object('provider_name',provider_name,'skill_level',skill_level,'is_active',is_active) order by sort_no) from public.providers),'[]'::jsonb),
    'rates',coalesce((select jsonb_agg(jsonb_build_object('provider_name',provider_name,'service_or_level',service_or_level,'pricing_type',pricing_type,'approved_pay',approved_pay)) from public.provider_rates where approved_pay is not null),'[]'::jsonb),
    'special',coalesce((select jsonb_agg(to_jsonb(x)) from public.special_minimums x),'[]'::jsonb),
    'calibration',coalesce((select jsonb_object_agg(c.svc,case when c.n>=(select min_executions from st) and c.dev is not null and abs(c.dev)<=(select deviation_limit from st) then 1+c.dev else 1 end) from cal c),'{}'::jsonb),
    'measured',coalesce((select jsonb_object_agg(c.svc,(c.n>=(select min_executions from st) and c.dev is not null and abs(c.dev)<=(select deviation_limit from st))) from cal c),'{}'::jsonb),
    'config_errors','{}'::jsonb) $$;

-- =====================================================================
-- 5) الأمان: كل شيء مغلق افتراضياً، والعميل والمقدّم يمرّان عبر دوال محددة فقط
-- =====================================================================
alter table public.orders add column quote_id uuid unique references public.quote_requests(request_id);

create or replace function public.handle_new_user() returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
begin insert into public.profiles(user_id,role) values (new.id,'client') on conflict do nothing; return new; end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();

-- ---------- عروض عامة محدودة الأعمدة (لا دقائق ولا أسعار سوق ولا تكاليف) ----------
create or replace view public.public_services as
  select service_name, unit, scope_text from public.services where auto_pricing;
create or replace view public.public_questions as
  select q.service_name, q.question_no, q.question_text, q.answer_type
  from public.service_questions q join public.services s using(service_name) where s.auto_pricing;
create or replace view public.public_hourly_levels as
  select skill_level, min_booking_hours from public.hourly_levels;
create or replace view public.public_providers as
  select alias, skill_level from public.providers where is_active and alias is not null;

-- ---------- دوال الإدارة ----------
create or replace function public.engine_quote(p jsonb) returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  return public.engine_pure(p, public.build_cfg());
end $$;

-- ---------- دوال العميل ----------
create or replace function public.client_quote(p jsonb) returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare uid uuid:=auth.uid(); me text:=public.my_role(); q jsonb; res jsonb; rid uuid; key text; n int; mx int; pub text; price numeric; tr numeric;
begin
  if uid is null or me not in ('client','admin') then raise exception 'غير مسموح'; end if;
  select max_quotes_per_day, tax_rate into mx, tr from public.settings;
  -- تنظيف المدخلات: العميل لا يرسل اسم المقدّم الحقيقي ولا مصاريف استثنائية
  q := (p - 'provider_name' - 'extra_costs' - 'provider_alias') || jsonb_build_object('extra_costs',0);
  if nullif(p->>'provider_alias','') is not null then
    q := q || jsonb_build_object('provider_name',
         coalesce((select provider_name from public.providers where alias=p->>'provider_alias' and is_active),'__غير_موجود__'));
  end if;
  key := coalesce(q->>'request_type','')||'|'||coalesce(q->>'service',q->>'skill_level','');
  select count(*) into n from public.quote_requests where client_id=uid and created_at>now()-interval '1 day' and inputs->>'_key'=key;
  if n>=mx then
    return jsonb_build_object('status','تجاوزت عدد المحاولات اليومية لهذا الطلب','price',null,'message','حاول غداً أو تواصل معنا');
  end if;
  res := public.engine_pure(q, public.build_cfg());
  insert into public.quote_requests(client_id,inputs) values (uid, q||jsonb_build_object('_key',key)) returning request_id into rid;
  insert into public.quote_internal(request_id,result) values (rid,res);
  pub := case res->>'status'
    when 'نطاق اتفاق' then 'عرض جاهز'
    when 'لا اتفاق' then 'لا نستطيع تنفيذ الطلب بهذه الميزانية'
    when 'يحتاج عرض سعر' then 'سنرسل لك عرض سعر يدوياً'
    when 'الكمية أكبر من حد التسعير الآلي' then 'سنرسل لك عرض سعر يدوياً'
    when 'أقل من الحد الأدنى للحجز' then 'المدة أقل من الحد الأدنى للحجز'
    when 'بيانات غير كافية' then 'أكمل بيانات الطلب'
    when 'اختر نوع الطلب' then 'أكمل بيانات الطلب'
    else 'غير متاح حالياً: جرّب مقدّماً آخر أو اتركه للتوزيع التلقائي' end;
  price := case when res->>'status'='نطاق اتفاق' then (res->>'price')::numeric end;
  return jsonb_build_object('request_id',rid,'status',pub,'price',price,
    'tax',case when price is not null then round(price*tr,2) end,
    'total_due',case when price is not null then round(price*(1+tr),2) end,
    'scope_text',case when price is not null then res->>'scope_text' end);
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
  insert into public.orders(client_id,provider_name,order_type,service_or_level,quantity,estimated_minutes_raw,agreed_price,quote_id)
  values (uid,res->>'assigned',qr.inputs->>'request_type',coalesce(qr.inputs->>'service',qr.inputs->>'skill_level'),
          coalesce(public.to_num(qr.inputs->>'quantity'),public.to_num(qr.inputs->>'hours')),
          (res->>'raw_minutes')::numeric,(res->>'price')::numeric,rid) returning order_id into oid;
  return oid;
exception when unique_violation then raise exception 'تم قبول هذا العرض من قبل';
end $$;

create or replace function public.client_orders() returns table(order_id text,order_type text,service_or_level text,quantity numeric,status text,agreed_price numeric,created_at timestamptz)
language sql stable security definer set search_path=public,pg_temp as $$
  select o.order_id,o.order_type,o.service_or_level,o.quantity,o.status,o.agreed_price,o.created_at from public.orders o where o.client_id=auth.uid() order by o.created_at desc $$;

-- ---------- دوال المقدّم ----------
create or replace function public.provider_name_of_me() returns text language sql stable security definer set search_path=public,pg_temp as $$
  select provider_name from public.providers where user_id=auth.uid() $$;

create or replace function public.provider_orders() returns table(order_id text,order_type text,service_or_level text,quantity numeric,status text,my_pay numeric,created_at timestamptz)
language sql stable security definer set search_path=public,pg_temp as $$
  select o.order_id,o.order_type,o.service_or_level,o.quantity,o.status,
         r.approved_pay*o.quantity as my_pay,o.created_at
  from public.orders o
  left join public.provider_rates r on r.provider_name=o.provider_name and r.service_or_level=o.service_or_level
       and r.pricing_type=case o.order_type when 'بالساعة' then 'بالساعة' else 'بالوحدة' end
  where o.provider_name=public.provider_name_of_me() order by o.created_at desc $$;

create or replace function public.provider_my_rates() returns table(service_or_level text,pricing_type text,proposed_pay numeric,adjust_type text,adjust_pct numeric,admin_approved boolean,approved_pay numeric)
language sql stable security definer set search_path=public,pg_temp as $$
  select service_or_level,pricing_type,proposed_pay,adjust_type,adjust_pct,admin_approved,approved_pay from public.provider_rates where provider_name=public.provider_name_of_me() $$;

create or replace function public.provider_upsert_rate(p_service_or_level text,p_pricing_type text,p_pay numeric,p_adjust_type text default 'بدون تعديل',p_adjust_pct numeric default 0)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare me text:=public.provider_name_of_me();
begin
  if me is null then raise exception 'غير مسموح'; end if;
  insert into public.provider_rates(provider_name,service_or_level,pricing_type,proposed_pay,adjust_type,adjust_pct,admin_approved)
  values (me,p_service_or_level,p_pricing_type,p_pay,p_adjust_type,p_adjust_pct,false)
  on conflict (provider_name,service_or_level) do update set pricing_type=excluded.pricing_type,proposed_pay=excluded.proposed_pay,
     adjust_type=excluded.adjust_type,adjust_pct=excluded.adjust_pct,admin_approved=false;   -- أي تعديل يحتاج اعتماداً جديداً
end $$;

create or replace function public.provider_upsert_special(p_service_or_hourly text,p_min numeric,p_reason text default null)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare me text:=public.provider_name_of_me();
begin
  if me is null then raise exception 'غير مسموح'; end if;
  insert into public.special_minimums(provider_name,service_or_hourly,min_price,admin_approved,reason) values (me,p_service_or_hourly,p_min,false,p_reason)
  on conflict (provider_name,service_or_hourly) do update set min_price=excluded.min_price,reason=excluded.reason,admin_approved=false;
end $$;


create or replace function public.provider_my_special() returns table(service_or_hourly text,min_price numeric,admin_approved boolean,reason text)
language sql stable security definer set search_path=public,pg_temp as $$
  select service_or_hourly,min_price,admin_approved,reason from public.special_minimums where provider_name=public.provider_name_of_me() $$;

create or replace function public.provider_report_time(p_order text,p_minutes numeric,p_costs numeric default 0) returns void
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  update public.orders set actual_minutes=p_minutes,actual_direct_costs=coalesce(p_costs,0)
  where order_id=p_order and provider_name=public.provider_name_of_me() and status='قيد التنفيذ';
  if not found then raise exception 'الطلب غير موجود أو غير مسند إليك'; end if;
end $$;


-- ---------- إدارة المستخدمين (للمدير فقط) ----------
create or replace function public.admin_set_role(p_email text,p_role text) returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  if p_role not in ('client','provider','admin') then raise exception 'دور غير صالح'; end if;
  update public.profiles set role=p_role where user_id=(select id from auth.users where lower(email)=lower(p_email));
  if not found then raise exception 'لا يوجد مستخدم بهذا البريد (يجب أن يسجّل أولاً)'; end if;
end $$;
create or replace function public.admin_link_provider(p_provider text,p_email text) returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare uid uuid;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  select id into uid from auth.users where lower(email)=lower(p_email);
  if uid is null then raise exception 'لا يوجد مستخدم بهذا البريد (يجب أن يسجّل أولاً)'; end if;
  update public.providers set user_id=uid where provider_name=p_provider;
  if not found then raise exception 'المقدّم غير موجود في قائمة المقدمين'; end if;
  update public.profiles set role='provider' where user_id=uid;
end $$;

-- ---------- RLS: الإدارة فقط على الجداول مباشرة ----------
do $$ declare t text; begin
  for t in select unnest(array['settings','services','hourly_levels','service_questions','providers','provider_rates','special_minimums','profiles','orders','quote_requests','quote_internal']) loop
    execute format('alter table public.%I enable row level security',t);
    execute format('drop policy if exists admin_all on public.%I',t);
    execute format('create policy admin_all on public.%I for all to authenticated using (public.is_admin()) with check (public.is_admin())',t);
  end loop; end $$;
drop policy if exists own_profile on public.profiles;
create policy own_profile on public.profiles for select to authenticated using (user_id=auth.uid());

-- ---------- الصلاحيات ----------
revoke all on all tables in schema public from public, anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on public.settings,public.services,public.hourly_levels,public.service_questions,public.providers,
  public.provider_rates,public.special_minimums,public.profiles,public.orders,public.quote_requests,public.quote_internal to authenticated;
grant usage, select on all sequences in schema public to authenticated;
grant select on public.public_services,public.public_questions,public.public_hourly_levels,public.public_providers to authenticated;
grant execute on function public.client_quote(jsonb),public.client_accept_quote(uuid),public.client_orders(),public.engine_quote(jsonb),
  public.provider_orders(),public.provider_my_rates(),public.provider_my_special(),public.provider_upsert_rate(text,text,numeric,text,numeric),
  public.provider_upsert_special(text,numeric,text),public.provider_report_time(text,numeric,numeric),public.my_role(),public.is_admin(),public.admin_set_role(text,text),public.admin_link_provider(text,text) to authenticated;
alter default privileges in schema public revoke all on functions from public, anon, authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;

-- ---------- 6) فحوصات جاهزة للنشر (تُستدعى من صفحة الفحص الذاتي) ----------
create or replace function public.security_report() returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
declare out jsonb:='[]'; t text; bad int;
begin
  foreach t in array array['settings','services','hourly_levels','service_questions','providers','provider_rates','special_minimums','profiles','orders','quote_requests','quote_internal'] loop
    out:=out||jsonb_build_object('name','anon لا يصل إلى '||t,'ok',not (has_table_privilege('anon','public.'||t,'select') or has_table_privilege('anon','public.'||t,'insert') or has_table_privilege('anon','public.'||t,'update') or has_table_privilege('anon','public.'||t,'delete')));
    out:=out||jsonb_build_object('name','الحماية على مستوى الصف مفعّلة في '||t,'ok',(select relrowsecurity from pg_class where oid=('public.'||t)::regclass));
  end loop;
  select count(*) into bad from pg_policies where schemaname='public' and (qual is null or qual='true' or qual ilike '%true%' and qual not ilike '%is_admin%' and qual not ilike '%auth.uid%');
  out:=out||jsonb_build_object('name','لا توجد سياسة مفتوحة للجميع','ok',bad=0);
  out:=out||jsonb_build_object('name','anon لا ينفذ دوال التسعير','ok',not (has_function_privilege('anon','public.client_quote(jsonb)','execute') or has_function_privilege('anon','public.engine_quote(jsonb)','execute') or has_function_privilege('anon','public.engine_pure(jsonb,jsonb)','execute') or has_function_privilege('anon','public.build_cfg()','execute')));
  out:=out||jsonb_build_object('name','العميل لا ينفذ المحرك الخام ولا build_cfg','ok',not (has_function_privilege('authenticated','public.engine_pure(jsonb,jsonb)','execute') or has_function_privilege('authenticated','public.build_cfg()','execute')));
  return out;
end $$;

create or replace function public.self_test() returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
declare cfg jsonb:=$cfg${"settings": {"overhead_total": 17700, "expected_sold_hours": 936, "fees_pct": 0.03, "bad_debt_pct": 0.02, "rework_pct": 0.03, "target_margin_pct": 0.2, "admin_minutes": 15, "surplus_share": 0.5, "urgency_premium": 0.2, "tax_rate": 0.14, "cost_from_books": false, "special_cap_pct": 0.3}, "services": [{"service_name": "إصدار فاتورة إلكترونية", "unit": "فاتورة", "skill_level": "متوسط", "direct_cost": 0.5, "base_minutes": 8, "auto_pricing": true, "max_qty_auto": 200, "market_median": 100, "scope_text": "فاتورة واحدة بالبيانات المرسلة؛ لا تشمل استكمال بيانات العميل الناقصة."}], "hourly": [], "questions": [{"service_name": "إصدار فاتورة إلكترونية", "question_no": 1, "question_text": "كم بنداً في الفاتورة الواحدة (المتوسط)؟", "answer_type": "رقم", "minutes_yes": 1.5, "minutes_no": null, "applies_to": "كل وحدة", "usual_max": 50}, {"service_name": "إصدار فاتورة إلكترونية", "question_no": 2, "question_text": "هل فيها ضرائب أو خصومات خاصة؟", "answer_type": "نعم/لا", "minutes_yes": 8, "minutes_no": 0, "applies_to": "كل وحدة", "usual_max": null}, {"service_name": "إصدار فاتورة إلكترونية", "question_no": 3, "question_text": "هل هي تصحيح أو إشعار دائن لفاتورة سابقة؟", "answer_type": "نعم/لا", "minutes_yes": 15, "minutes_no": 0, "applies_to": "كل وحدة", "usual_max": null}, {"service_name": "إصدار فاتورة إلكترونية", "question_no": 4, "question_text": "هل بيانات العميل (الاسم، الرقم الضريبي، البنود) كاملة وجاهزة؟", "answer_type": "نعم/لا", "minutes_yes": 0, "minutes_no": 12, "applies_to": "كل وحدة", "usual_max": null}], "providers": [{"provider_name": "مقدم متوسط 1", "skill_level": "متوسط", "is_active": true}], "rates": [{"provider_name": "مقدم متوسط 1", "service_or_level": "إصدار فاتورة إلكترونية", "pricing_type": "بالوحدة", "approved_pay": 50}], "special": [], "calibration": {}, "measured": {}, "config_errors": {}}$cfg$::jsonb; base jsonb:=$b${"request_type": "بالخدمة", "provider_name": "مقدم متوسط 1", "service": "إصدار فاتورة إلكترونية", "quantity": 1, "answers": [2, "لا", "لا", "نعم", null], "budget": 90, "budget_source": "عرض سعر آخر", "urgency": "عادي"}$b$::jsonb; r jsonb; out jsonb:='[]';
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  r:=public.engine_pure(base,cfg);
  out:=out||jsonb_build_object('name','الأساس: سعر 86 وحد 81.52','ok',(r->>'status')='نطاق اتفاق' and (r->>'price')::numeric=86 and abs((r->>'effective_floor')::numeric-81.5139)<0.01);
  r:=public.engine_pure(base||'{"budget":80}'::jsonb,cfg);
  out:=out||jsonb_build_object('name','ميزانية 80: لا اتفاق','ok',(r->>'status')='لا اتفاق');
  r:=public.engine_pure(base||'{"quantity":15,"budget":1300}'::jsonb,cfg);
  out:=out||jsonb_build_object('name','15 فاتورة: سعر 1215','ok',(r->>'status')='نطاق اتفاق' and (r->>'price')::numeric=1215);
  r:=public.engine_pure(base||'{"provider_name":"اسم غير موجود"}'::jsonb,cfg);
  out:=out||jsonb_build_object('name','مقدّم غير موجود يُرفض','ok',(r->>'status')='المقدم المختار غير موجود');
  return out||public.security_report();
end $$;
grant execute on function public.security_report() to anon, authenticated;
grant execute on function public.self_test() to authenticated;

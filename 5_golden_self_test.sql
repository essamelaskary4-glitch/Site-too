-- اختبارات الانحدار لحالات ورقة «حالات_الاختبار» (21 حالة ذهبية).
-- شغّل بعد 1_schema.sql و4_excel_modules.sql. لا يقرأ بيانات الإنتاج ولا يكتبها.
create or replace function public.golden_self_test() returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare
  cfg jsonb := $cfg${
    "settings":{"overhead_total":17700,"expected_sold_hours":936,"fees_pct":0.03,"bad_debt_pct":0.02,"rework_pct":0.03,"target_margin_pct":0.2,"admin_minutes":15,"surplus_share":0.5,"urgency_premium":0.2,"tax_rate":0.14,"cost_from_books":false,"min_executions":5,"deviation_limit":0.2,"special_cap_pct":0.3},
    "services":[{"service_name":"إصدار فاتورة إلكترونية","unit":"فاتورة","skill_level":"متوسط","direct_cost":0.5,"base_minutes":8,"auto_pricing":true,"max_qty_auto":200,"market_median":100,"scope_text":"فاتورة واحدة بالبيانات المرسلة؛ لا تشمل استكمال بيانات العميل الناقصة."}],
    "hourly":[],
    "questions":[
      {"service_name":"إصدار فاتورة إلكترونية","question_no":1,"question_text":"كم بنداً في الفاتورة الواحدة (المتوسط)؟","answer_type":"رقم","minutes_yes":1.5,"minutes_no":null,"applies_to":"كل وحدة","usual_max":50},
      {"service_name":"إصدار فاتورة إلكترونية","question_no":2,"question_text":"هل فيها ضرائب أو خصومات خاصة؟","answer_type":"نعم/لا","minutes_yes":8,"minutes_no":0,"applies_to":"كل وحدة","usual_max":null},
      {"service_name":"إصدار فاتورة إلكترونية","question_no":3,"question_text":"هل هي تصحيح أو إشعار دائن لفاتورة سابقة؟","answer_type":"نعم/لا","minutes_yes":15,"minutes_no":0,"applies_to":"كل وحدة","usual_max":null},
      {"service_name":"إصدار فاتورة إلكترونية","question_no":4,"question_text":"هل بيانات العميل (الاسم، الرقم الضريبي، البنود) كاملة وجاهزة؟","answer_type":"نعم/لا","minutes_yes":0,"minutes_no":12,"applies_to":"كل وحدة","usual_max":null}],
    "providers":[{"provider_name":"مقدم متوسط 1","skill_level":"متوسط","is_active":true}],
    "rates":[{"provider_name":"مقدم متوسط 1","service_or_level":"إصدار فاتورة إلكترونية","pricing_type":"بالوحدة","approved_pay":50}],
    "special":[],"calibration":{},"measured":{},"config_errors":{}
  }$cfg$::jsonb;
  p jsonb; r jsonb; out jsonb:='[]'::jsonb; i int;
  nm text; exp_status text; exp_provider text; exp_price numeric; exp_floor numeric;
  exp_pay numeric; exp_minutes numeric; exp_raw numeric; exp_cal numeric; exp_system_floor numeric;
  ok boolean; id text;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  for i in 1..21 loop
    p:=$base${"request_type":"بالخدمة","provider_name":"مقدم متوسط 1","service":"إصدار فاتورة إلكترونية","quantity":1,"answers":[2,"لا","لا","نعم",null],"budget":90,"budget_source":"عرض سعر آخر","urgency":"عادي"}$base$::jsonb;
    exp_status:='نطاق اتفاق'; exp_provider:='مقدم متوسط 1'; exp_price:=86; exp_floor:=81.5201; exp_system_floor:=81.5201; exp_pay:=50; exp_minutes:=26; exp_raw:=26; exp_cal:=1;
    case i
      when 1 then id:='T01_baseline';
      when 2 then id:='T02_auto_single_provider'; p:=p-'provider_name';
      when 3 then id:='T03_auto_picks_cheaper'; p:=p-'provider_name';
        cfg:=cfg||jsonb_build_object('providers',cfg->'providers'||'[{"provider_name":"مقدم متوسط 2","skill_level":"متوسط","is_active":true}]'::jsonb,
          'rates',cfg->'rates'||'[{"provider_name":"مقدم متوسط 2","service_or_level":"إصدار فاتورة إلكترونية","pricing_type":"بالوحدة","approved_pay":45}]'::jsonb);
        exp_provider:='مقدم متوسط 2'; exp_price:=82; exp_floor:=74.5756; exp_system_floor:=74.5756; exp_pay:=45;
      when 4 then id:='T04_auto_special_min_excludes_cheaper'; p:=p-'provider_name';
        cfg:=cfg||jsonb_build_object('providers',cfg->'providers'||'[{"provider_name":"مقدم متوسط 2","skill_level":"متوسط","is_active":true}]'::jsonb,
          'rates',cfg->'rates'||'[{"provider_name":"مقدم متوسط 2","service_or_level":"إصدار فاتورة إلكترونية","pricing_type":"بالوحدة","approved_pay":45}]'::jsonb,
          'special','[{"provider_name":"مقدم متوسط 2","service_or_hourly":"إصدار فاتورة إلكترونية","min_price":95,"admin_approved":true}]'::jsonb);
      when 5 then id:='T05_chosen_provider_no_pay'; p:=p||'{"provider_name":"مقدم متوسط 3"}'::jsonb;
        cfg:=cfg||jsonb_build_object('providers',cfg->'providers'||'[{"provider_name":"مقدم متوسط 3","skill_level":"متوسط","is_active":true}]'::jsonb);
        exp_status:='المقدم المختار غير مؤهل (غير نشط أو بلا أجر معتمد)'; exp_provider:=null; exp_price:=null; exp_floor:=null; exp_system_floor:=null; exp_pay:=null;
      when 6 then id:='T06_auto_nobody_active'; p:=p-'provider_name';
        cfg:=jsonb_set(cfg,'{providers,0,is_active}','false'::jsonb);
        exp_status:='لا يوجد مقدم مؤهل بأجر معتمد'; exp_provider:=null; exp_price:=null; exp_floor:=null; exp_system_floor:=null; exp_pay:=null;
      when 7 then id:='T07_qty15_budget1300'; exp_floor:=1130.8761; exp_system_floor:=1130.8761; p:=p||'{"quantity":15,"budget":1300}'::jsonb;
        exp_price:=1215; exp_floor:=1130.8761; exp_pay:=750; exp_minutes:=180; exp_raw:=180;
      when 8 then id:='T08_budget_below_floor'; p:=p||'{"budget":80}'::jsonb;
        exp_status:='لا اتفاق'; exp_price:=null;
      when 9 then id:='T09_hourly_chosen_3h'; exp_cal:=null;
        p:='{"request_type":"بالساعة","provider_name":"مقدم متوسط 1","skill_level":"متوسط","hours":3,"budget":1000,"budget_source":"عرض سعر آخر","urgency":"عادي"}'::jsonb;
        cfg:=cfg||jsonb_build_object('hourly','[{"skill_level":"متوسط","market_median":250,"min_booking_hours":2}]'::jsonb,
          'rates',cfg->'rates'||'[{"provider_name":"مقدم متوسط 1","service_or_level":"متوسط","pricing_type":"بالساعة","approved_pay":192.31}]'::jsonb);
        exp_price:=943; exp_floor:=886.6505; exp_system_floor:=886.6505; exp_pay:=576.93; exp_minutes:=195; exp_raw:=195;
      when 10 then id:='T10_hourly_auto_cheaper'; exp_cal:=null;
        p:='{"request_type":"بالساعة","skill_level":"متوسط","hours":3,"budget":1000,"budget_source":"عرض سعر آخر","urgency":"عادي"}'::jsonb;
        cfg:=cfg||jsonb_build_object('providers',cfg->'providers'||'[{"provider_name":"مقدم متوسط 2","skill_level":"متوسط","is_active":true}]'::jsonb,
          'hourly','[{"skill_level":"متوسط","market_median":250,"min_booking_hours":2}]'::jsonb,
          'rates',cfg->'rates'||'[{"provider_name":"مقدم متوسط 1","service_or_level":"متوسط","pricing_type":"بالساعة","approved_pay":192.31},{"provider_name":"مقدم متوسط 2","service_or_level":"متوسط","pricing_type":"بالساعة","approved_pay":173.08}]'::jsonb);
        exp_provider:='مقدم متوسط 2'; exp_price:=903; exp_floor:=806.5255; exp_system_floor:=806.5255; exp_pay:=519.24; exp_minutes:=195; exp_raw:=195;
      when 11 then id:='T11_calibration_k';
        cfg:=jsonb_set(cfg,'{calibration}','{"إصدار فاتورة إلكترونية":1.0848}'::jsonb);
        cfg:=jsonb_set(cfg,'{measured}','{"إصدار فاتورة إلكترونية":true}'::jsonb);
        exp_floor:=81.9286; exp_system_floor:=81.9286; exp_minutes:=26.9333; exp_cal:=1.0848;
      when 12 then id:='T12_urgent'; exp_floor:=97.8241; exp_system_floor:=97.8241; p:=p||'{"budget":120,"urgency":"مستعجل"}'::jsonb;
        exp_price:=109; exp_floor:=97.8241;
      when 13 then id:='T13_dup_question_key';
        cfg:=jsonb_set(cfg,'{config_errors}','{"إصدار فاتورة إلكترونية":1}'::jsonb);
        exp_status:='بيانات غير كافية'; exp_price:=null;
      when 14 then id:='T14_minutes_blank';
        cfg:=jsonb_set(cfg,'{questions,0,minutes_yes}','null'::jsonb);
        exp_status:='بيانات غير كافية'; exp_price:=null; exp_floor:=80.2068; exp_system_floor:=80.2068; exp_minutes:=23; exp_raw:=23;
      when 15 then id:='T15a_special_min_95_approved';
        cfg:=cfg||jsonb_build_object('special','[{"provider_name":"مقدم متوسط 1","service_or_hourly":"إصدار فاتورة إلكترونية","min_price":95,"admin_approved":true}]'::jsonb);
        exp_status:='لا اتفاق'; exp_price:=null; exp_floor:=95; exp_system_floor:=81.5201;
      when 16 then id:='T15b_special_min_95_unapproved';
        cfg:=cfg||jsonb_build_object('special','[{"provider_name":"مقدم متوسط 1","service_or_hourly":"إصدار فاتورة إلكترونية","min_price":95,"admin_approved":false}]'::jsonb);
      when 17 then id:='T15c_special_min_150_over_cap';
        cfg:=cfg||jsonb_build_object('special','[{"provider_name":"مقدم متوسط 1","service_or_hourly":"إصدار فاتورة إلكترونية","min_price":150,"admin_approved":true}]'::jsonb);
      when 18 then id:='T16_qty_over_max'; p:=p||'{"quantity":300,"budget":30000}'::jsonb;
        exp_status:='الكمية أكبر من حد التسعير الآلي'; exp_price:=null; exp_floor:=22492.7662; exp_system_floor:=22492.7662; exp_pay:=15000; exp_minutes:=3315; exp_raw:=3315;
      when 19 then id:='T17_service_not_auto'; p:=p||'{"service":"إدخال بيانات"}'::jsonb;
        cfg:=cfg||jsonb_build_object('services',cfg->'services'||'[{"service_name":"إدخال بيانات","unit":"100 سجل","skill_level":"مبتدئ","direct_cost":0,"base_minutes":40,"auto_pricing":false,"max_qty_auto":null,"market_median":40,"scope_text":null}]'::jsonb);
        exp_status:='يحتاج عرض سعر'; exp_provider:=null; exp_price:=null; exp_floor:=null; exp_system_floor:=null; exp_pay:=null; exp_minutes:=55; exp_raw:=55;
      when 20 then id:='T18_unknown_provider'; p:=p||'{"provider_name":"اسم غير موجود"}'::jsonb;
        exp_status:='المقدم المختار غير موجود'; exp_provider:=null; exp_price:=null; exp_floor:=null; exp_system_floor:=null; exp_pay:=null;
      when 21 then id:='T19_hourly_below_min'; exp_cal:=null;
        p:='{"request_type":"بالساعة","provider_name":"مقدم متوسط 1","skill_level":"متوسط","hours":1,"budget":1000,"budget_source":"عرض سعر آخر","urgency":"عادي"}'::jsonb;
        cfg:=cfg||jsonb_build_object('hourly','[{"skill_level":"متوسط","market_median":250,"min_booking_hours":2}]'::jsonb,
          'rates',cfg->'rates'||'[{"provider_name":"مقدم متوسط 1","service_or_level":"متوسط","pricing_type":"بالساعة","approved_pay":192.31}]'::jsonb);
        exp_status:='أقل من الحد الأدنى للحجز'; exp_price:=null; exp_floor:=299.9275; exp_system_floor:=299.9275; exp_pay:=192.31; exp_minutes:=75; exp_raw:=75;
    end case;
    r:=public.engine_pure(p,cfg);
    ok:=coalesce(r->>'status'=exp_status,false)
      and ((exp_provider is null and r->>'assigned' is null) or (exp_provider is not null and r->>'assigned'=exp_provider))
      and ((exp_price is null and r->>'price' is null) or (exp_price is not null and r->>'price' is not null and abs((r->>'price')::numeric-exp_price)<=0.01))
      and ((exp_floor is null and r->>'effective_floor' is null) or (exp_floor is not null and r->>'effective_floor' is not null and abs((r->>'effective_floor')::numeric-exp_floor)<=0.01))
      and ((exp_system_floor is null and r->>'system_floor' is null) or (exp_system_floor is not null and r->>'system_floor' is not null and abs((r->>'system_floor')::numeric-exp_system_floor)<=0.01))
      and ((exp_pay is null and r->>'provider_pay' is null) or (exp_pay is not null and r->>'provider_pay' is not null and abs((r->>'provider_pay')::numeric-exp_pay)<=0.01))
      and ((exp_minutes is null and r->>'total_minutes' is null) or (exp_minutes is not null and r->>'total_minutes' is not null and abs((r->>'total_minutes')::numeric-exp_minutes)<=0.01))
      and ((exp_raw is null and r->>'raw_minutes' is null) or (exp_raw is not null and r->>'raw_minutes' is not null and abs((r->>'raw_minutes')::numeric-exp_raw)<=0.01))
      and ((exp_cal is null and r->>'calibration' is null) or (exp_cal is not null and r->>'calibration' is not null and abs((r->>'calibration')::numeric-exp_cal)<=0.01));
    out:=out||jsonb_build_object('name',id,'ok',ok,'expected_status',exp_status,'actual_status',r->>'status',
      'expected_price',exp_price,'actual_price',(r->>'price')::numeric,'expected_floor',exp_floor,'actual_floor',(r->>'effective_floor')::numeric,'expected_system_floor',exp_system_floor,'actual_system_floor',(r->>'system_floor')::numeric);
    -- استعادة config baseline بين الحالات حتى لا تتسرب تعديلات حالة إلى التالية.
    cfg:=$cfg${
      "settings":{"overhead_total":17700,"expected_sold_hours":936,"fees_pct":0.03,"bad_debt_pct":0.02,"rework_pct":0.03,"target_margin_pct":0.2,"admin_minutes":15,"surplus_share":0.5,"urgency_premium":0.2,"tax_rate":0.14,"cost_from_books":false,"min_executions":5,"deviation_limit":0.2,"special_cap_pct":0.3},
      "services":[{"service_name":"إصدار فاتورة إلكترونية","unit":"فاتورة","skill_level":"متوسط","direct_cost":0.5,"base_minutes":8,"auto_pricing":true,"max_qty_auto":200,"market_median":100,"scope_text":"فاتورة واحدة بالبيانات المرسلة؛ لا تشمل استكمال بيانات العميل الناقصة."}],
      "hourly":[],"questions":[
        {"service_name":"إصدار فاتورة إلكترونية","question_no":1,"question_text":"كم بنداً في الفاتورة الواحدة (المتوسط)؟","answer_type":"رقم","minutes_yes":1.5,"minutes_no":null,"applies_to":"كل وحدة","usual_max":50},
        {"service_name":"إصدار فاتورة إلكترونية","question_no":2,"question_text":"هل فيها ضرائب أو خصومات خاصة؟","answer_type":"نعم/لا","minutes_yes":8,"minutes_no":0,"applies_to":"كل وحدة","usual_max":null},
        {"service_name":"إصدار فاتورة إلكترونية","question_no":3,"question_text":"هل هي تصحيح أو إشعار دائن لفاتورة سابقة؟","answer_type":"نعم/لا","minutes_yes":15,"minutes_no":0,"applies_to":"كل وحدة","usual_max":null},
        {"service_name":"إصدار فاتورة إلكترونية","question_no":4,"question_text":"هل بيانات العميل (الاسم، الرقم الضريبي، البنود) كاملة وجاهزة؟","answer_type":"نعم/لا","minutes_yes":0,"minutes_no":12,"applies_to":"كل وحدة","usual_max":null}],
      "providers":[{"provider_name":"مقدم متوسط 1","skill_level":"متوسط","is_active":true}],
      "rates":[{"provider_name":"مقدم متوسط 1","service_or_level":"إصدار فاتورة إلكترونية","pricing_type":"بالوحدة","approved_pay":50}],
      "special":[],"calibration":{},"measured":{},"config_errors":{}
    }$cfg$::jsonb;
  end loop;
  return out||public.security_report();
end $$;

create or replace function public.security_report() returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
declare out jsonb:='[]'::jsonb; t text; bad int;
begin
  foreach t in array array['settings','services','hourly_levels','service_questions','providers','provider_rates','special_minimums','profiles','orders','quote_requests','quote_internal','provider_profiles','provider_skills','availability_windows','bookings','work_logs','order_deliverables','financial_movements'] loop
    out:=out||jsonb_build_object('name','anon لا يصل إلى '||t,'ok',not (has_table_privilege('anon','public.'||t,'select') or has_table_privilege('anon','public.'||t,'insert') or has_table_privilege('anon','public.'||t,'update') or has_table_privilege('anon','public.'||t,'delete')));
    out:=out||jsonb_build_object('name','الحماية على مستوى الصف مفعّلة في '||t,'ok',(select relrowsecurity from pg_class where oid=('public.'||t)::regclass));
  end loop;
  select count(*) into bad from pg_policies where schemaname='public' and (qual is null or qual='true' or qual ilike '%true%' and qual not ilike '%is_admin%' and qual not ilike '%auth.uid%');
  out:=out||jsonb_build_object('name','لا توجد سياسة مفتوحة للجميع','ok',bad=0);
  out:=out||jsonb_build_object('name','anon لا ينفذ دوال التسعير','ok',not (has_function_privilege('anon','public.client_quote(jsonb)','execute') or has_function_privilege('anon','public.engine_quote(jsonb)','execute') or has_function_privilege('anon','public.engine_pure(jsonb,jsonb)','execute') or has_function_privilege('anon','public.build_cfg()','execute')));
  out:=out||jsonb_build_object('name','العميل لا ينفذ المحرك الخام ولا build_cfg','ok',not (has_function_privilege('authenticated','public.engine_pure(jsonb,jsonb)','execute') or has_function_privilege('authenticated','public.build_cfg()','execute')));
  return out;
end $$;
revoke all on function public.golden_self_test() from public,anon,authenticated;
grant execute on function public.golden_self_test() to authenticated;
revoke all on function public.security_report() from public,anon,authenticated;
grant execute on function public.security_report() to anon,authenticated;

-- 9b_golden_statement_test.sql — اختبار statement_row_pure وcosts_derive_pure.
-- لا تخزّن أرقام المصنف قيماً لهذه الصفوف (عينته ناقصة)، فالقيم المتوقعة محسوبة مستقلاً من معادلات أعمدة O وR وS وT وU وV في كشف_الأجور_والربح:
-- الأجر = معدل × كمية (أو × ساعات)، الرسوم = القيمة × (رسوم+ديون+إعادة عمل)، المصاريف العامة = دقائق/60 × (17700/936)، المساهمة = القيمة − الأجر − المباشرة − الرسوم − العامة.
create or replace function public.golden_statement_test() returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare out jsonb:='[]'::jsonb; r jsonb; oh numeric:=17700/936.0; d jsonb;
  cap jsonb:='[{"headcount":3,"paid_hours":160,"expected_util":0.65},{"headcount":4,"paid_hours":160,"expected_util":0.65},{"headcount":2,"paid_hours":160,"expected_util":0.65},{"headcount":0,"paid_hours":160,"expected_util":0.65}]';
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  r:=public.statement_row_pure('مسلّم','بالخدمة',3,150,20,55,48,1.5,0.08,oh);
  out:=out||jsonb_build_array(
    jsonb_build_object('name','خدمة: الأجر 60','ok',abs((r->>'provider_pay')::numeric-60)<=0.001),
    jsonb_build_object('name','خدمة: الرسوم 12','ok',abs((r->>'fees_and_provisions')::numeric-12)<=0.001),
    jsonb_build_object('name','خدمة: المصاريف العامة الموزعة 17.3344','ok',abs((r->>'overhead_absorbed')::numeric-17.334401709)<=0.0001),
    jsonb_build_object('name','خدمة: المساهمة 59.1656','ok',abs((r->>'contribution')::numeric-59.165598291)<=0.0001),
    jsonb_build_object('name','خدمة: الهامش 39.44%','ok',abs((r->>'contribution_margin')::numeric-0.394437322)<=0.00001),
    jsonb_build_object('name','خدمة: مستحق','ok',r->>'eligibility'='مستحق'));
  r:=public.statement_row_pure('مسلّم','بالساعة',1,600,192.31,195,180,0,0.08,oh);
  out:=out||jsonb_build_array(
    jsonb_build_object('name','ساعة: الأجر 625.0075 (أعلى من القيمة)','ok',abs((r->>'provider_pay')::numeric-625.0075)<=0.0001),
    jsonb_build_object('name','ساعة: مساهمة سالبة −134.4658','ok',abs((r->>'contribution')::numeric+134.465833333)<=0.0001),
    jsonb_build_object('name','ساعة: هامش −22.41%','ok',abs((r->>'contribution_margin')::numeric+0.224109722)<=0.00001));
  r:=public.statement_row_pure('قيد التنفيذ','بالخدمة',2,100,20,null,40,0,0.08,oh);
  out:=out||jsonb_build_array(
    jsonb_build_object('name','قيد التنفيذ: لا أجر','ok',(r->>'provider_pay')::numeric=0),
    jsonb_build_object('name','قيد التنفيذ: لا مساهمة','ok',(r->>'contribution') is null),
    jsonb_build_object('name','قيد التنفيذ: غير مستحق بعد','ok',r->>'eligibility' like 'غير مستحق بعد%'),
    jsonb_build_object('name','قيد التنفيذ: الدقائق التقديرية 40','ok',(r->>'minutes_used')::numeric=40));
  r:=public.statement_row_pure('مسلّم','بالخدمة',2,100,null,50,40,0,0.08,oh);
  out:=out||jsonb_build_array(
    jsonb_build_object('name','بلا أجر معتمد: غير مكتمل','ok',r->>'eligibility' like 'لا يوجد أجر معتمد%'),
    jsonb_build_object('name','بلا أجر معتمد: غير مؤهل','ok',(r->>'eligible')::boolean=false),
    jsonb_build_object('name','بلا أجر معتمد: الأجر صفر','ok',(r->>'provider_pay')::numeric=0));
  r:=public.statement_row_pure('ملغى','بالخدمة',2,100,20,null,40,0,0.08,oh);
  out:=out||jsonb_build_array(jsonb_build_object('name','ملغى: لا تسوية','ok',r->>'eligibility' like 'ملغى%' and (r->>'provider_pay')::numeric=0));
  r:=public.statement_row_pure('مسلّم','بالساعة',1,600,192.31,null,180,0,0.08,oh);
  out:=out||jsonb_build_array(jsonb_build_object('name','ساعة بلا وقت فعلي: غير مؤهل','ok',(r->>'eligible')::boolean=false and r->>'eligibility' like 'لا يوجد وقت فعلي%'));
  r:=public.statement_row_pure('مسلّم','بالخدمة',1,100,20,30,null,0,0.08,null);
  out:=out||jsonb_build_array(jsonb_build_object('name','بلا سعر ساعة عامة: المصاريف الموزعة صفر','ok',(r->>'overhead_absorbed')::numeric=0));
  -- اشتقاق المصاريف العامة والطاقة
  d:=public.costs_derive_pure('[{"label":"إيجار","monthly_amount":3000},{"label":"إنترنت","monthly_amount":800}]'::jsonb,cap);
  out:=out||jsonb_build_array(
    jsonb_build_object('name','اشتقاق: المصاريف 3800','ok',abs((d->>'overhead_total')::numeric-3800)<=0.001),
    jsonb_build_object('name','اشتقاق: الساعات المتوقعة 936','ok',abs((d->>'expected_sold_hours')::numeric-936)<=0.001),
    jsonb_build_object('name','اشتقاق: جاهز','ok',(d->>'ready')::boolean),
    jsonb_build_object('name','اشتقاق: مصاريف/ساعة 4.0598','ok',abs((d->>'overhead_per_billable_hour')::numeric-4.05982906)<=0.0001));
  d:=public.costs_derive_pure('[]'::jsonb,cap);
  out:=out||jsonb_build_array(jsonb_build_object('name','بلا بنود: غير جاهز','ok',(d->>'ready')::boolean=false and (d->'reasons')->>0='لا توجد بنود مصاريف عامة'));
  d:=public.costs_derive_pure('[{"label":"إيجار","monthly_amount":3000}]'::jsonb,'[]'::jsonb);
  out:=out||jsonb_build_array(jsonb_build_object('name','بلا طاقة: غير جاهز','ok',(d->>'ready')::boolean=false and d->'reasons' @> '["الطاقة المفوترة صفر: أضف مقدمين وساعات واستغلالاً متوقعاً"]'::jsonb));
  d:=public.costs_derive_pure('[{"label":"مثال","monthly_amount":3000,"is_example":true}]'::jsonb,cap);
  out:=out||jsonb_build_array(jsonb_build_object('name','بند مثال: غير جاهز','ok',(d->>'ready')::boolean=false and (d->>'example_items')::int=1));
  d:=public.costs_derive_pure('[{"label":"صفر","monthly_amount":0}]'::jsonb,cap);
  out:=out||jsonb_build_array(jsonb_build_object('name','مجموع صفر: غير جاهز','ok',(d->>'ready')::boolean=false));
  d:=public.costs_derive_pure('[{"label":"إيجار","monthly_amount":3000}]'::jsonb,'[{"headcount":3,"paid_hours":160,"expected_util":0.65,"confirmed":false}]'::jsonb);
  out:=out||jsonb_build_array(jsonb_build_object('name','طاقة افتراضية غير مؤكدة: غير جاهز','ok',(d->>'ready')::boolean=false and (d->>'unconfirmed_capacity_levels')::int=1));
  d:=public.costs_derive_pure('[{"label":"إيجار","monthly_amount":3000}]'::jsonb,'[{"headcount":3,"paid_hours":160,"expected_util":0.65,"confirmed":true},{"headcount":0,"paid_hours":160,"expected_util":0.65,"confirmed":false}]'::jsonb);
  out:=out||jsonb_build_array(jsonb_build_object('name','مؤكدة، ومستوى بلا موظفين غير مؤكد لا يمنع: جاهز','ok',(d->>'ready')::boolean));
  return out;
end $$;
revoke all on function public.golden_statement_test() from public,anon;
grant execute on function public.golden_statement_test() to authenticated;

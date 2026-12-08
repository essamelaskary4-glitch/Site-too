-- 6b_golden_utilization_test.sql — يقارن utilization_pure وbreakeven_pure بقيم ورقتي الاستغلال_الفعلي ونقطة_التعادل في uvp_pricing_system_v5.xlsx.
-- القيم الأولى (الساعات والتكلفة للساعة والحدود الحرة) مأخوذة من القيم المخزّنة في المصنف. بنود «حساب مستقل» مأخوذة من إعادة حساب معادلة المصنف بقيم افتراضية معلنة (متغيرة 10%، هامش 20%، سعر 80.61)،
-- لأن عينة الطلبات في المصنف غير مكتملة فلا يعرض النسب (B9 فارغة فيه).
create or replace function public.golden_util_test() returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare
  cap jsonb:='[{"skill_level":"مبتدئ","headcount":3,"paid_hours":160,"expected_util":0.65},{"skill_level":"متوسط","headcount":4,"paid_hours":160,"expected_util":0.65},{"skill_level":"خبير","headcount":2,"paid_hours":160,"expected_util":0.65},{"skill_level":"متخصص","headcount":0,"paid_hours":160,"expected_util":0.65}]';
  u jsonb; b jsonb; out jsonb:='[]'::jsonb; lv jsonb; i int;
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  u:=public.utilization_pure(cap,17700,'{"مبتدئ":2.3333333333333335,"متوسط":8.116666666666667,"خبير":31.083333333333332}'::jsonb,'{"خبير":24.25}'::jsonb);
  out:=out||jsonb_build_array(
    jsonb_build_object('name','الساعات المعروضة 1440','ok',abs((u->'totals'->>'offered_hours')::numeric-1440)<=0.01),
    jsonb_build_object('name','الساعات المتوقع بيعها 936','ok',abs((u->'totals'->>'expected_sold_hours')::numeric-936)<=0.01),
    jsonb_build_object('name','الساعات المنفذة 41.5333','ok',abs((u->'totals'->>'actual_hours')::numeric-41.53333333)<=0.01),
    jsonb_build_object('name','الاستغلال الفعلي 2.884%','ok',abs((u->'totals'->>'actual_util')::numeric-0.02884259259)<=0.0001),
    jsonb_build_object('name','مصاريف عامة/ساعة مخططة 18.9103','ok',abs((u->>'overhead_per_hour_planned')::numeric-18.91025641)<=0.01),
    jsonb_build_object('name','مصاريف عامة/ساعة فعلية 426.16','ok',abs((u->>'overhead_per_hour_actual')::numeric-426.1637239)<=0.01),
    jsonb_build_object('name','فرق المصاريف 407.25','ok',abs((u->>'overhead_per_hour_diff')::numeric-407.2534675)<=0.01),
    jsonb_build_object('name','تكلفة ساعات حرة مبتدئ 5900','ok',abs((u->'levels'->0->>'free_hours_cost')::numeric-5900)<=0.01),
    jsonb_build_object('name','تكلفة ساعات حرة متوسط 7866.67','ok',abs((u->'levels'->1->>'free_hours_cost')::numeric-7866.666667)<=0.01),
    jsonb_build_object('name','تكلفة ساعات حرة خبير 3474.76','ok',abs((u->'levels'->2->>'free_hours_cost')::numeric-3474.759615)<=0.01),
    jsonb_build_object('name','تكلفة الساعات الحرة الإجمالية 17241.43','ok',abs((u->'totals'->>'free_hours_cost')::numeric-17241.42628)<=0.01),
    jsonb_build_object('name','نسبة حجز الخبير 11.66%','ok',abs((u->'levels'->2->>'booking_ratio')::numeric-0.1165865385)<=0.0001),
    jsonb_build_object('name','حالة الطاقة ضمن الطاقة','ok',u->'levels'->2->>'capacity_status'='ضمن الطاقة'),
    jsonb_build_object('name','متخصص بلا موظفين: بلا حالة','ok',(u->'levels'->3->>'capacity_status') is null),
    jsonb_build_object('name','متخصص بلا موظفين: بلا تكلفة حرة','ok',(u->'levels'->3->>'free_hours_cost') is null));
  u:=public.utilization_pure(cap,17700,'{}'::jsonb,'{"خبير":400}'::jsonb);
  out:=out||jsonb_build_array(jsonb_build_object('name','حجز يفوق الطاقة يمنع الطلبات','ok',u->'levels'->2->>'capacity_status' like 'تجاوز الطاقة%'));
  -- نقطة التعادل: بدون نسبة متغيرة (كما في المصنف: B9 فارغة) تظل ساعات العرض والحساسية للتكلفة تعمل
  b:=public.breakeven_pure(1440,936,17700,null,0.2,null,0.10,null,cap,array[0.3,0.4,0.5,0.6,0.65,0.8]::numeric[]);
  out:=out||jsonb_build_array(
    jsonb_build_object('name','نسبة البيع المخططة 65%','ok',abs((b->>'planned_utilization')::numeric-0.65)<=0.0001),
    jsonb_build_object('name','بلا نسبة متغيرة: بيانات غير كافية','ok',b->>'status'='أدخل بيانات كافية'),
    jsonb_build_object('name','بلا نسبة متغيرة: لا سعر تعادل','ok',(b->>'breakeven_price_per_hour') is null));
  for i in 0..5 loop
    out:=out||jsonb_build_array(jsonb_build_object('name','تكلفة الساعة المفوترة عند استغلال '||(b->'sensitivity'->i->>'utilization'),
      'ok',abs((b->'sensitivity'->i->>'cost_per_hour')::numeric-(array[40.97222222222222,30.729166666666668,24.583333333333332,20.48611111111111,18.91025641025641,15.364583333333334])[i+1])<=0.0001));
  end loop;
  -- حساب مستقل بقيم افتراضية معلنة
  b:=public.breakeven_pure(1440,936,17700,0.1,0.2,80.61068702290076,0.10,0.2,cap,array[0.3,0.4,0.5,0.6,0.65,0.8]::numeric[]);
  out:=out||jsonb_build_array(
    jsonb_build_object('name','نسبة التعادل (حساب مستقل)','ok',abs((b->>'breakeven_utilization')::numeric-0.16942427749719416)<=0.000001),
    jsonb_build_object('name','نسبة التعادل مع الهامش (حساب مستقل)','ok',abs((b->>'breakeven_utilization_with_margin')::numeric-0.2178312139249639)<=0.000001),
    jsonb_build_object('name','سعر التعادل عند 65% (حساب مستقل)','ok',abs((b->>'breakeven_price_per_hour')::numeric-21.01139601139601)<=0.000001),
    jsonb_build_object('name','حساسية 30%: ربح/خسارة (حساب مستقل)','ok',abs((b->'sensitivity'->0->>'monthly_profit')::numeric-(13641.435114503816))<=0.001),
    jsonb_build_object('name','حساسية 80%: سعر الهامش (حساب مستقل)','ok',abs((b->'sensitivity'->5->>'target_margin_price')::numeric-(21.949404761904763))<=0.000001),
    jsonb_build_object('name','تكلفة الساعة لمستوى متوسط عند 30% (حساب مستقل)','ok',abs((b->'by_level'->1->'values'->>0)::numeric-102.43055555555554)<=0.000001),
    jsonb_build_object('name','حالة فوق التعادل بهامش مقبول','ok',b->>'status'='فوق التعادل بهامش مقبول'),
    jsonb_build_object('name','الاستغلال الفعلي 20% فوق التعادل بهامش ضيق (تصحيح B22)','ok',b->>'status_at_actual_utilization'='فوق التعادل بهامش ضيق'));
  b:=public.breakeven_pure(1440,936,17700,0.1,0.2,80.61068702290076,0.10,0.15,cap,array[0.3]::numeric[]);
  out:=out||jsonb_build_array(jsonb_build_object('name','استغلال فعلي 15% تحت التعادل','ok',b->>'status_at_actual_utilization'='الاستغلال الفعلي تحت نقطة التعادل'));
  b:=public.breakeven_pure(1440,936,17700,0.1,0.2,80.61068702290076,0.10,0.35,cap,array[0.3]::numeric[]);
  out:=out||jsonb_build_array(jsonb_build_object('name','استغلال فعلي 35% فوق التعادل بهامش مقبول','ok',b->>'status_at_actual_utilization'='فوق التعادل بهامش مقبول'));
  b:=public.breakeven_pure(1440,936,17700,0.1,0.2,1,0.10,0.5,cap,array[0.3]::numeric[]);
  out:=out||jsonb_build_array(jsonb_build_object('name','سعر ساعة منخفض جداً: مستحيل','ok',b->>'status'='مستحيل: يلزم أكثر من 100% استغلال'));
  b:=public.breakeven_pure(1440,936,17700,1.09,0.2,80.61,0.10,0.3,cap,array[0.3]::numeric[]);
  out:=out||jsonb_build_array(jsonb_build_object('name','متغيرة 109% من المبيعات: لا تعادل','ok',b->>'status' like 'التكاليف المتغيرة تعادل%'));
  return out;
end $$;
revoke all on function public.golden_util_test() from public,anon;
grant execute on function public.golden_util_test() to authenticated;

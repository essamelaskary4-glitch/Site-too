-- 8b_golden_cashflow_test.sql — يقارن cashflow_pure وbudget_scenarios_pure بقيم ورقتي التدفق_النقدي وميزانية_الوسيط في المصنف.
-- القيم المخزّنة في المصنف: التحصيل والرسوم والمصاريف لستة أشهر (الأجور فارغة لأن B5 فارغة)، ونتائج السيناريوهات الخمسة.
-- بنود «حساب مستقل» أعيد حسابها من معادلات المصنف بنسبة أجر 70% لأن المصنف لا يخزّن قيماً لها.
create or replace function public.golden_cashflow_test() returns jsonb
language plpgsql stable security definer set search_path=public,pg_temp as $$
declare
  sales numeric[]:=array[40000,60000,80000,100000,110000,120000]; c jsonb; out jsonb:='[]'::jsonb; i int; k int;
  coll numeric[]:=array[0,40000,60000,80000,100000,110000]; fee numeric[]:=array[0,3200,4800,6400,8000,8800];
  clos numeric[]:=array[154300,131400,112900,98800,96100,95600]; clos2 numeric[]:=array[-25700,-48600,-67100,-81200,-83900,-84400];
  clos3 numeric[]:=array[191100,186600,186500,190800,197300,206000]; sc jsonb; contr numeric[]:=array[-12900,-100,14700,-11700,-6500];
  mg numeric[]:=array[-0.3225,-0.00125,0.1225,-0.195,-0.08125];
begin
  if not public.is_admin() then raise exception 'غير مسموح'; end if;
  -- كما في المصنف: نسبة الأجر فارغة
  c:=public.cashflow_pure(200000,1,null,sales,17700,0.08);
  for i in 0..5 loop
    out:=out||jsonb_build_array(
      jsonb_build_object('name','تحصيل شهر '||(i+1),'ok',abs((c->'months'->i->>'collected')::numeric-coll[i+1])<=0.01),
      jsonb_build_object('name','رسوم ومخصصات شهر '||(i+1),'ok',abs((c->'months'->i->>'fees_and_provisions')::numeric-fee[i+1])<=0.01),
      jsonb_build_object('name','مصاريف عامة شهر '||(i+1),'ok',abs((c->'months'->i->>'overhead')::numeric-17700)<=0.01),
      jsonb_build_object('name','أجر شهر '||(i+1)||' فارغ بلا نسبة','ok',(c->'months'->i->>'provider_pay') is null),
      jsonb_build_object('name','صافي شهر '||(i+1)||' فارغ بلا نسبة','ok',(c->'months'->i->>'net_flow') is null),
      jsonb_build_object('name','رصيد شهر '||(i+1)||' فارغ بلا نسبة','ok',(c->'months'->i->>'closing_balance') is null));
  end loop;
  out:=out||jsonb_build_array(
    jsonb_build_object('name','أدنى رصيد فارغ بلا نسبة','ok',(c->>'min_balance') is null),
    jsonb_build_object('name','أول شهر ينفد فارغ بلا نسبة','ok',(c->>'first_cash_out_month') is null),
    jsonb_build_object('name','التمويل الإضافي فارغ بلا نسبة','ok',(c->>'extra_funding_needed') is null),
    jsonb_build_object('name','غير مكتمل بلا نسبة','ok',(c->>'complete')::boolean=false));
  -- حساب مستقل: نسبة أجر 70%
  c:=public.cashflow_pure(200000,1,0.7,sales,17700,0.08);
  for i in 0..5 loop
    out:=out||jsonb_build_array(jsonb_build_object('name','رصيد الإغلاق شهر '||(i+1)||' (حساب مستقل)','ok',abs((c->'months'->i->>'closing_balance')::numeric-clos[i+1])<=0.01));
  end loop;
  out:=out||jsonb_build_array(
    jsonb_build_object('name','أدنى رصيد 95600 (حساب مستقل)','ok',abs((c->>'min_balance')::numeric-95600)<=0.01),
    jsonb_build_object('name','لا ينفد النقد خلال 6 أشهر','ok',c->>'first_cash_out_month'='لا ينفد خلال 6 أشهر'),
    jsonb_build_object('name','تمويل إضافي صفر','ok',(c->>'extra_funding_needed')::numeric=0),
    jsonb_build_object('name','تعادل التحصيل النقدي 49673.91 (حساب مستقل)','ok',abs((c->>'cash_breakeven_collection')::numeric-49673.91304347826)<=0.01),
    jsonb_build_object('name','مكتمل مع النسبة','ok',(c->>'complete')::boolean));
  c:=public.cashflow_pure(20000,1,0.7,sales,17700,0.08);
  for i in 0..5 loop
    out:=out||jsonb_build_array(jsonb_build_object('name','رصيد عجز شهر '||(i+1)||' (حساب مستقل)','ok',abs((c->'months'->i->>'closing_balance')::numeric-clos2[i+1])<=0.01));
  end loop;
  out:=out||jsonb_build_array(
    jsonb_build_object('name','أول شهر عجز = 1','ok',(c->>'first_cash_out_month')::int=1),
    jsonb_build_object('name','تمويل إضافي 84400','ok',abs((c->>'extra_funding_needed')::numeric-84400)<=0.01));
  c:=public.cashflow_pure(200000,0,0.7,sales,17700,0.08);
  for i in 0..5 loop
    out:=out||jsonb_build_array(jsonb_build_object('name','تأخر تحصيل 0: رصيد شهر '||(i+1),'ok',abs((c->'months'->i->>'closing_balance')::numeric-clos3[i+1])<=0.01));
  end loop;
  c:=public.cashflow_pure(200000,1,0.7,sales,17700,1.0);
  out:=out||jsonb_build_array(jsonb_build_object('name','نسبة رسوم 100%: لا تعادل نقدي','ok',(c->>'cash_breakeven_collection') is null));
  -- سيناريوهات الميزانية (قيم المصنف المخزنة)
  sc:=public.budget_scenarios_pure(17700,0.08,0.2,'[{"scenario":"منخفض","monthly_sales":40000,"provider_pay_pct":0.8},{"scenario":"أساسي","monthly_sales":80000,"provider_pay_pct":0.7},{"scenario":"مرتفع","monthly_sales":120000,"provider_pay_pct":0.65},{"scenario":"ضغط سعر","monthly_sales":60000,"provider_pay_pct":0.82},{"scenario":"مقدمون أقوى","monthly_sales":80000,"provider_pay_pct":0.78}]'::jsonb);
  for k in 0..4 loop
    out:=out||jsonb_build_array(
      jsonb_build_object('name','مساهمة سيناريو '||(sc->k->>'scenario'),'ok',abs((sc->k->>'contribution')::numeric-contr[k+1])<=0.01),
      jsonb_build_object('name','هامش سيناريو '||(sc->k->>'scenario'),'ok',abs((sc->k->>'contribution_margin')::numeric-mg[k+1])<=0.0001),
      jsonb_build_object('name','حكم سيناريو '||(sc->k->>'scenario')||' يحتاج تعديل','ok',sc->k->>'verdict'='يحتاج تعديل'));
  end loop;
  sc:=public.budget_scenarios_pure(17700,0.08,0.2,'[{"scenario":"قوي","monthly_sales":200000,"provider_pay_pct":0.5}]'::jsonb);
  out:=out||jsonb_build_array(
    jsonb_build_object('name','سيناريو قوي: مساهمة 66300 (حساب مستقل)','ok',abs((sc->0->>'contribution')::numeric-66300)<=0.01),
    jsonb_build_object('name','سيناريو قوي: مقبول','ok',sc->0->>'verdict'='مقبول مع هامش مستهدف'));
  return out;
end $$;
revoke all on function public.golden_cashflow_test() from public,anon;
grant execute on function public.golden_cashflow_test() to authenticated;

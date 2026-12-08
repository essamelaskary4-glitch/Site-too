-- 10b_scenarios_test.sql — اختبار سيناريوهات الضوابط التشغيلية (الترحيل 10).
-- يعمل داخل معاملة ويُلغي كل ما أنشأه في النهاية (ROLLBACK): لا يترك بيانات. شغّله على قاعدة تجريبية بحساب postgres.
-- الاستخدام:  psql -d <db> -f 10b_scenarios_test.sql   — النتيجة: جدول PASS/FAIL وعدّاد نهائي.
\set ON_ERROR_STOP off
begin;
create temp table res(n serial, name text, ok boolean, detail text);
create function pg_temp.ck(p_name text,p_ok boolean,p_detail text default null) returns void language sql as $$ insert into res(name,ok,detail) values(p_name,coalesce(p_ok,false),p_detail) $$;
create function pg_temp.err(p_name text,p_sql text,p_pat text) returns void language plpgsql as $$
declare msg text; begin
  begin execute p_sql; insert into res(name,ok,detail) values(p_name,false,'لم يُرفع خطأ');
  exception when others then get stacked diagnostics msg=message_text; insert into res(name,ok,detail) values(p_name,position(p_pat in msg)>0,msg); end; end $$;
create function pg_temp.as_(p_uid text) returns void language sql as $$ select set_config('request.jwt.claim.sub',p_uid,true) $$;

-- ---------- تجهيز ----------
insert into auth.users(id,email) values ('a0000000-0000-0000-0000-000000000001','adm@t.local'),('a0000000-0000-0000-0000-000000000002','prov@t.local'),('a0000000-0000-0000-0000-000000000003','cli@t.local'),('a0000000-0000-0000-0000-000000000004','cli2@t.local');
insert into public.profiles(user_id,role,alias) values ('a0000000-0000-0000-0000-000000000001','admin','adm'),('a0000000-0000-0000-0000-000000000002','provider','p1'),('a0000000-0000-0000-0000-000000000003','client','c1'),('a0000000-0000-0000-0000-000000000004','client','c2')
 on conflict(user_id) do update set role=excluded.role;
insert into public.settings(id,overhead_total,expected_sold_hours,fees_pct,bad_debt_pct,rework_pct,target_margin_pct,admin_minutes,surplus_share,urgency_premium,tax_rate) values (1,5300,936,0.03,0.02,0.03,0.2,15,0.5,0.2,0.14) on conflict(id) do nothing;
update public.settings set max_daily_hours=8,require_booking_hourly=true,require_payment_hourly=true,free_cancel_hours=24 where id=1;
insert into public.hourly_levels(skill_level,market_1,market_2,market_3,min_booking_hours) values ('متوسط',100,120,140,1) on conflict do nothing;
insert into public.providers(provider_name,user_id,alias,skill_level,is_active) values ('P1','a0000000-0000-0000-0000-000000000002','p1','متوسط',true);
insert into public.provider_rates(provider_name,service_or_level,pricing_type,proposed_pay,adjust_type,adjust_pct) values ('P1','متوسط','بالساعة',100,'بدون تعديل',0);
insert into public.orders(order_id,client_id,provider_name,order_type,service_or_level,quantity,estimated_minutes_raw,agreed_price) values
 ('O1','a0000000-0000-0000-0000-000000000003','P1','بالساعة','متوسط',2,120,600),('O2','a0000000-0000-0000-0000-000000000003','P1','بالساعة','متوسط',1,60,300),
 ('O5','a0000000-0000-0000-0000-000000000003','P1','بالساعة','متوسط',1,60,300),('O6','a0000000-0000-0000-0000-000000000003','P1','بالساعة','متوسط',1,60,300),('O7','a0000000-0000-0000-0000-000000000003','P1','بالساعة','متوسط',1,60,300);
create temp table ctx as select (current_date+10) d0, extract(dow from (current_date+10))::int dow0, (date_trunc('month',current_date)-interval '1 month')::date prev;

-- ---------- الأجور والإتاحة ----------
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select pg_temp.err('إتاحة بلا أجر معتمد مرفوضة',format($q$select public.provider_availability_save('بالساعة','متوسط',%s,'09:00','17:00')$q$,(select dow0 from ctx)),'لا يوجد أجر معتمد');
select pg_temp.as_('a0000000-0000-0000-0000-000000000001');
select pg_temp.ck('اعتماد الأجر يعيد approved_pay=100',(public.admin_approve_rate('P1','متوسط',true,false))->>'approved_pay'='100.0000000000000000' or ((public.admin_approve_rate('P1','متوسط',true,false))->>'approved_pay')::numeric=100);
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select pg_temp.ck('إتاحة 9–17 (8 ساعات) مقبولة',public.provider_availability_save('بالساعة','متوسط',(select dow0 from ctx),'09:00','17:00') is not null);
select pg_temp.err('إتاحة تتجاوز 8 ساعات يومياً مرفوضة',format($q$select public.provider_availability_save('بالساعة','متوسط',%s,'17:00','18:00')$q$,(select dow0 from ctx)),'يتجاوز');
select pg_temp.err('نافذة متداخلة مرفوضة',format($q$select public.provider_availability_save('بالساعة','متوسط',%s,'12:00','13:00')$q$,(select dow0 from ctx)),'تتداخل');

-- ---------- الحجز ----------
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
create temp table bk(name text primary key, id bigint);
insert into bk select 'b1',public.client_create_booking('O1',((select d0 from ctx)::timestamp+time '10:00') at time zone 'Africa/Cairo',((select d0 from ctx)::timestamp+time '12:00') at time zone 'Africa/Cairo');
select pg_temp.ck('حجز 10–12 مقبول',(select id from bk where name='b1') is not null);
select pg_temp.err('حجز متداخل مرفوض',format($q$select public.client_create_booking('O2','%s'::timestamptz,'%s'::timestamptz)$q$,(((select d0 from ctx)::timestamp+time '11:00') at time zone 'Africa/Cairo'),(((select d0 from ctx)::timestamp+time '13:00') at time zone 'Africa/Cairo')),'متداخل');
select pg_temp.as_('a0000000-0000-0000-0000-000000000001');
select public.admin_set_policy(3,true,true,24);
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
select pg_temp.err('حد الساعات اليومية للحجوزات (3 ساعات) مانع',format($q$select public.client_create_booking('O2','%s'::timestamptz,'%s'::timestamptz)$q$,(((select d0 from ctx)::timestamp+time '13:00') at time zone 'Africa/Cairo'),(((select d0 from ctx)::timestamp+time '15:00') at time zone 'Africa/Cairo')),'الحد اليومي');
select pg_temp.as_('a0000000-0000-0000-0000-000000000001');
select public.admin_set_policy(8,true,true,24);
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
insert into bk select 'b2',public.client_create_booking('O5',((select d0 from ctx)::timestamp+time '13:00') at time zone 'Africa/Cairo',((select d0 from ctx)::timestamp+time '15:00') at time zone 'Africa/Cairo');
select pg_temp.ck('حجز ثانٍ بعد رفع الحد إلى 8 ساعات',(select id from bk where name='b2') is not null);
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select public.provider_booking_decide((select id from bk where name='b1'),true,'تمام');
select public.provider_booking_decide((select id from bk where name='b2'),true,'تمام');
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
select public.client_confirm_booking((select id from bk where name='b1'),true);
select public.client_confirm_booking((select id from bk where name='b2'),false);
select pg_temp.ck('تأكيد العميل لا يسجل «مدفوع» (يصبح معلق)',(select payment_status from public.bookings where booking_id=(select id from bk where name='b1'))='معلق');
select pg_temp.err('منع التسليم قبل تنفيذ الحجز',$q$update public.orders set status='مسلّم',delivered_at=current_date where order_id='O1'$q$,'قبل تنفيذ حجز');

-- نقل الحجزين إلى يوم ماضٍ ثابت للتجربة
update public.bookings set starts_at=((current_date-3)::timestamp+time '10:00') at time zone 'Africa/Cairo',ends_at=((current_date-3)::timestamp+time '12:00') at time zone 'Africa/Cairo' where booking_id=(select id from bk where name='b1');
update public.bookings set starts_at=((current_date-3)::timestamp+time '13:00') at time zone 'Africa/Cairo',ends_at=((current_date-3)::timestamp+time '15:00') at time zone 'Africa/Cairo' where booking_id=(select id from bk where name='b2');

-- ---------- الوقت الفعلي والوقت الإضافي ----------
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select public.provider_log_work('O1',150,'عمل');
select pg_temp.ck('الأجر محدود بالوقت المحجوز (120 دقيقة)',(select actual_minutes from public.orders where order_id='O1')=120,(select actual_minutes::text from public.orders where order_id='O1'));
select pg_temp.ck('30 دقيقة زائدة تنتظر الاعتماد',(select overtime_pending_minutes from public.orders where order_id='O1')=30);
select pg_temp.ck('حالة الوقت الإضافي في الحجز «بانتظار الاعتماد»',(select overtime_status from public.bookings where booking_id=(select id from bk where name='b1'))='بانتظار الاعتماد');
select public.provider_booking_execute((select id from bk where name='b1'));
select pg_temp.ck('تنفيذ الحجز يجعله «مكتمل»',(select status from public.bookings where booking_id=(select id from bk where name='b1'))='مكتمل');
select pg_temp.err('منع التسليم والوقت الإضافي معلق',$q$update public.orders set status='مسلّم',delivered_at=current_date where order_id='O1'$q$,'وقت إضافي بانتظار');
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
select pg_temp.err('العميل لا يعتمد الوقت الإضافي',format($q$select public.admin_decide_overtime(%s,true,'x')$q$,(select id from bk where name='b1')),'غير مسموح');
select pg_temp.as_('a0000000-0000-0000-0000-000000000001');
select pg_temp.err('اعتماد الوقت الإضافي بلا مرجع مرفوض',format($q$select public.admin_decide_overtime(%s,true,'')$q$,(select id from bk where name='b1')),'مرجع الاعتماد');
select public.admin_decide_overtime((select id from bk where name='b1'),true,'REF-OT-1',true);
select pg_temp.ck('بعد الاعتماد: الأجر 150 دقيقة',(select actual_minutes from public.orders where order_id='O1')=150);
select pg_temp.ck('العميل يُفوتر 150 دقيقة بعد الاعتماد',(select client_billed_minutes from public.orders where order_id='O1')=150);
select pg_temp.err('منع التسليم قبل تسجيل الدفع',$q$update public.orders set status='مسلّم',delivered_at=current_date where order_id='O1'$q$,'الدفع غير مسجل');
select pg_temp.err('تسجيل «مدفوع» بلا مرجع مرفوض',format($q$select public.admin_set_booking_payment(%s,'مدفوع','')$q$,(select id from bk where name='b1')),'مرجع العملية');
select public.admin_set_booking_payment((select id from bk where name='b1'),'مدفوع','BANK-123');
update public.orders set status='مسلّم',delivered_at=(select prev+9 from ctx),approved_value=600 where order_id='O1';
select pg_temp.ck('التسليم ينجح بعد تنفيذ الحجز وتسجيل الدفع',(select status from public.orders where order_id='O1')='مسلّم');
-- حد 8 ساعات يومياً على الوقت الفعلي: O1 مسلّم 150 + نضع 400 لاحقاً
update public.orders set actual_minutes=400 where order_id='O1';
update public.bookings set status='مؤكد' where booking_id=(select id from bk where name='b2');
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select pg_temp.err('تسجيل وقت يتجاوز 8 ساعات في اليوم مرفوض','select public.provider_log_work(''O5'',120)','الحد اليومي');
update public.orders set actual_minutes=150 where order_id='O1';
select public.provider_log_work('O5',60);
select pg_temp.ck('وقت ضمن الحجز والحد اليومي يُقبل',(select actual_minutes from public.orders where order_id='O5')=60);
select pg_temp.err('تسجيل وقت لطلب بلا حجز مؤكد مرفوض','select public.provider_log_work(''O6'',30)','قبل وجود حجز مؤكد');

-- ---------- الحركات المالية ----------
select pg_temp.as_('a0000000-0000-0000-0000-000000000001');
select pg_temp.err('استرداد لا يُسجَّل معتمداً مباشرة',format($q$select public.admin_record_movement('R-1','O1','استرداد',50,'%s','معتمد')$q$,(select prev+10 from ctx)),'لا تُسجَّل معتمدة');
create temp table mv(name text primary key,id bigint);
insert into mv select 'refund',public.admin_record_movement('R-1','O1','استرداد',50,(select prev+10 from ctx));
select pg_temp.err('اعتماد الاسترداد بلا موافقة الطرفين مرفوض',format($q$select public.admin_approve_movement(%s,true)$q$,(select id from mv where name='refund')),'يلزم موافقة');
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select pg_temp.ck('المقدم يرى الحركة المعلقة المتعلقة بطلبه',(select count(*) from public.provider_movements_pending())=1);
select public.provider_decide_movement((select id from mv where name='refund'),true);
select pg_temp.ck('الحركة تبقى معلقة بعد موافقة المقدم وتظهر موافقته',(select my_approved from public.provider_movements_pending() limit 1));
select pg_temp.as_('a0000000-0000-0000-0000-000000000004');
select pg_temp.ck('عميل آخر لا يرى الحركة',(select count(*) from public.client_movements_pending())=0);
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
select pg_temp.ck('العميل صاحب الطلب يرى الحركة',(select count(*) from public.client_movements_pending())=1);
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select pg_temp.as_('a0000000-0000-0000-0000-000000000004');
select pg_temp.err('عميل آخر لا يوافق على حركة ليست له',format($q$select public.client_decide_movement(%s,true)$q$,(select id from mv where name='refund')),'ليست بانتظار موافقتك');
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
select public.client_decide_movement((select id from mv where name='refund'),true);
select pg_temp.as_('a0000000-0000-0000-0000-000000000001');
select public.admin_approve_movement((select id from mv where name='refund'),true);
select pg_temp.ck('الاسترداد معتمد بعد موافقة الطرفين',(select status from public.financial_movements where movement_id=(select id from mv where name='refund'))='معتمد');
select pg_temp.err('تنفيذ بلا مرجع تحويل مرفوض',format($q$select public.admin_execute_movement(%s,'')$q$,(select id from mv where name='refund')),'مرجع التحويل');
select public.admin_execute_movement((select id from mv where name='refund'),'TRX-9');
select pg_temp.ck('الحالة «تم التنفيذ» بمرجع',(select status||'/'||external_reference from public.financial_movements where movement_id=(select id from mv where name='refund'))='تم التنفيذ/TRX-9');
insert into mv select 'coll',public.admin_record_movement('C-1','O1','تحصيل',600,(select prev+10 from ctx),'معتمد');
select public.admin_execute_movement((select id from mv where name='coll'),'BANK-123');
select pg_temp.ck('التقرير الشهري يحتسب التحصيل المنفذ',((public.admin_monthly_report((select prev from ctx)))->>'collected')::numeric=600,(public.admin_monthly_report((select prev from ctx)))->>'collected');

-- ---------- إغلاق الشهر ----------
insert into mv select 'fee',public.admin_record_movement('F-1','O1','رسوم',10,(select prev+11 from ctx));
select pg_temp.err('الإغلاق مرفوض بحركة غير محسومة',format($q$select public.admin_close_month('%s')$q$,(select prev from ctx)),'حركات مالية غير محسومة');
select public.admin_cancel_movement((select id from mv where name='fee'),'خطأ إدخال');
select pg_temp.ck('الفحص قبل الإغلاق: لا موانع',(public.admin_close_check((select prev from ctx)))->>'ok'='true',(public.admin_close_check((select prev from ctx)))::text);
select public.admin_close_month((select prev from ctx),'إغلاق تجريبي');
select pg_temp.ck('الشهر مقفل',public.month_is_closed((select prev from ctx)));
select pg_temp.err('إضافة حركة في شهر مقفل مرفوضة',format($q$select public.admin_record_movement('X-1','O1','رسوم',1,'%s')$q$,(select prev+12 from ctx)),'مقفل');
select pg_temp.err('تعديل طلب مسلّم في شهر مقفل مرفوض',$q$update public.orders set actual_direct_costs=5 where order_id='O1'$q$,'مقفل');
select pg_temp.err('إعادة الفتح بلا سبب مرفوضة',format($q$select public.admin_reopen_month('%s','')$q$,(select prev from ctx)),'سبب');
select public.admin_reopen_month((select prev from ctx),'تصحيح قيد');
update public.orders set actual_direct_costs=5 where order_id='O1';
select pg_temp.ck('بعد إعادة الفتح يُسمح بالتعديل',(select actual_direct_costs from public.orders where order_id='O1')=5);

-- ---------- الأجور: اعتماد التعديل منفصل ----------
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select public.provider_upsert_rate('متوسط','بالساعة',100,'علاوة',0.1);
select pg_temp.ck('تعديل الأجر يلغي الاعتماد',(select not admin_approved and not adjustment_approved from public.provider_rates where provider_name='P1'));
select pg_temp.as_('a0000000-0000-0000-0000-000000000001');
select public.admin_approve_rate('P1','متوسط',true,false);
select pg_temp.ck('العلاوة غير المعتمدة لا تدخل الأجر (100)',(select approved_pay from public.provider_rates where provider_name='P1')=100);
select public.admin_approve_rate('P1','متوسط',true,true);
select pg_temp.ck('العلاوة المعتمدة تدخل الأجر (110)',(select approved_pay from public.provider_rates where provider_name='P1')=110);
update public.providers set is_active=false where provider_name='P1';
select pg_temp.err('اعتماد أجر مقدم غير نشط مرفوض',$q$select public.admin_approve_rate('P1','متوسط',true,false)$q$,'غير نشط');
update public.providers set is_active=true where provider_name='P1';

-- ---------- حالات الطلب وإلغاء الحجز وعدم الحضور ----------
select public.admin_set_order_status('O6','منفذ جزئي');
select pg_temp.ck('الحالة «منفذ جزئي» مقبولة',(select status from public.orders where order_id='O6')='منفذ جزئي');
select pg_temp.err('لا تسليم عبر دالة الحالات','select public.admin_set_order_status(''O7'',''مسلّم'')','غير مسموحة');
select pg_temp.ck('نص كشف الأجور للجزئي',(public.statement_row_pure('منفذ جزئي','بالساعة',1,0,100,null,60,0,0.08,5))->>'eligibility' like 'منفذ جزئي%');
select pg_temp.ck('نص كشف الأجور لعدم الحضور',(public.statement_row_pure('عدم حضور','بالساعة',1,0,100,null,60,0,0.08,5))->>'eligibility' like 'عدم حضور%');
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
insert into bk select 'b3',public.client_create_booking('O7',((select d0 from ctx)::timestamp+time '10:00') at time zone 'Africa/Cairo',((select d0 from ctx)::timestamp+time '12:00') at time zone 'Africa/Cairo') ;
select pg_temp.ck('إلغاء قبل المهلة ليس متأخراً',((public.client_cancel_booking((select id from bk where name='b3'),'تغيّر الموعد'))->>'late_cancel')='false');
select pg_temp.err('إلغاء حجز ملغى مرفوض',format($q$select public.client_cancel_booking(%s)$q$,(select id from bk where name='b3')),'لا يمكن إلغاء');
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
insert into bk select 'b4',public.client_create_booking('O7',((select d0 from ctx)::timestamp+time '10:00') at time zone 'Africa/Cairo',((select d0 from ctx)::timestamp+time '12:00') at time zone 'Africa/Cairo');
update public.bookings set starts_at=now()+interval '2 hours',ends_at=now()+interval '4 hours' where booking_id=(select id from bk where name='b4');
select pg_temp.ck('إلغاء قبل الموعد بساعتين يُعدّ متأخراً',((public.client_cancel_booking((select id from bk where name='b4'),'طارئ'))->>'late_cancel')='true');
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
insert into bk select 'b5',public.client_create_booking('O7',((select d0 from ctx)::timestamp+time '10:00') at time zone 'Africa/Cairo',((select d0 from ctx)::timestamp+time '12:00') at time zone 'Africa/Cairo');
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select public.provider_booking_decide((select id from bk where name='b5'),true);
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
select public.client_confirm_booking((select id from bk where name='b5'),false);
select pg_temp.as_('a0000000-0000-0000-0000-000000000001');
select pg_temp.err('عدم الحضور قبل الموعد مرفوض',format($q$select public.admin_mark_no_show(%s,'العميل')$q$,(select id from bk where name='b5')),'لم يحن موعد');
update public.bookings set starts_at=now()-interval '3 hours',ends_at=now()-interval '1 hour' where booking_id=(select id from bk where name='b5');
select public.admin_mark_no_show((select id from bk where name='b5'),'العميل','لم يتصل');
select pg_temp.ck('عدم الحضور يضع الطلب في «عدم حضور»',(select status from public.orders where order_id='O7')='عدم حضور');
select pg_temp.err('عدم الحضور يلزمه تحديد الطرف',format($q$select public.admin_mark_no_show(%s,'غير')$q$,(select id from bk where name='b5')),'حدد الطرف');

-- ---------- العاجل ----------
insert into public.quote_requests(request_id,client_id,inputs) values ('b0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000003','{"request_type":"بالساعة","skill_level":"متوسط","hours":1,"urgency":"مستعجل"}');
insert into public.quote_internal(request_id,result) values ('b0000000-0000-0000-0000-000000000001','{"status":"نطاق اتفاق","assigned":"P1","raw_minutes":60,"price":300}');
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select public.provider_set_urgent('متوسط',false);
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
select pg_temp.err('قبول عرض عاجل لمقدم لا يقبل العاجل مرفوض',$q$select public.client_accept_quote('b0000000-0000-0000-0000-000000000001')$q$,'لا يقبل الطلبات المستعجلة');
select pg_temp.as_('a0000000-0000-0000-0000-000000000002');
select public.provider_set_urgent('متوسط',true);
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
select pg_temp.ck('قبول العرض العاجل بعد موافقة المقدم',public.client_accept_quote('b0000000-0000-0000-0000-000000000001') is not null);

-- ---------- صلاحيات ----------
select pg_temp.as_('a0000000-0000-0000-0000-000000000003');
select pg_temp.err('العميل لا يعتمد أجراً','select public.admin_approve_rate(''P1'',''متوسط'',true,true)','غير مسموح');
select pg_temp.err('العميل لا يقفل شهراً',format($q$select public.admin_close_month('%s')$q$,(select prev from ctx)),'غير مسموح');
select pg_temp.err('العميل لا يرى لوحة الضوابط',format($q$select public.admin_controls_overview('%s')$q$,(select prev from ctx)),'غير مسموح');
select pg_temp.as_('a0000000-0000-0000-0000-000000000001');
select pg_temp.ck('لوحة الضوابط تعمل وتحمل السياسة',(public.admin_controls_overview((select prev from ctx)))->'policy'->>'max_daily_hours'='8');
select pg_temp.err('سياسة بحد يومي 30 ساعة مرفوضة','select public.admin_set_policy(30,true,true,24)','الحد اليومي');

\echo
select case when ok then 'PASS' else 'FAIL' end as r,name,case when ok then '' else coalesce(detail,'') end as detail from res order by n;
select count(*) filter (where ok) as passed,count(*) as total from res;
rollback;

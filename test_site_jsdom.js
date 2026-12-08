const {JSDOM}=require('jsdom');const fs=require('fs');
const D=fs.readFileSync('/tmp/jt/rpc_data.txt','utf8').split('\n').filter(Boolean).reduce((a,l)=>{const i=l.indexOf('|');a[l.slice(0,i)]=JSON.parse(l.slice(i+1));return a;},{});
const D2=fs.readFileSync('/tmp/jt/rpc_sample_controls.txt','utf8').split('\n').filter(Boolean).reduce((a,l)=>{const i=l.indexOf('|');a[l.slice(0,i)]=JSON.parse(l.slice(i+1));return a;},{});
const site='/home/claude/pkg/site/';
const dom=new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body><header><div id="who"></div></header><main id="app" tabindex="-1"></main></body></html>',{runScripts:'outside-only',pretendToBeVisual:true});
const w=dom.window; let calls=[]; w.confirm=()=>true;
for(const f of ['api.js','app.js']) w.eval(fs.readFileSync(site+f,'utf8'));
const mk=(role)=>({auth:{getSession:async()=>({data:{session:{user:{email:'a@test'}}}}),signOut:async()=>{}},
  rpc:async(fn,args)=>{calls.push([fn,args]);const m={my_role:role,admin_utilization:D.UTIL,admin_break_even:D.BE,admin_config_diff:D.DIFF,admin_config_backups:D.BK,admin_config_backup:7,admin_config_restore:{safety_backup:9},admin_cashflow:D.CF,admin_budget:D.BUDGET,admin_cashflow_save:D.CF,admin_payroll_profit_statement:D.STATEMENT,admin_costs_status:D.COSTS,admin_overhead_save:D.COSTS,admin_capacity_save:{ok:1},admin_controls_overview:D2.CTRL,admin_decide_overtime:{ok:1},admin_set_booking_payment:{ok:1},admin_mark_no_show:{ok:1},admin_set_order_status:{ok:1},admin_approve_rate:{ok:1},admin_approve_movement:{ok:1},admin_execute_movement:{ok:1},admin_cancel_movement:{ok:1},admin_close_month:{month:'2026-11',closed:true},admin_reopen_month:{month:'2026-11',closed:false},admin_set_policy:{ok:1},provider_bookings:D2.PBK,client_bookings:D2.CBK,provider_movements_pending:D2.PMOV,client_movements_pending:D2.CMOV,provider_booking_execute:null,client_cancel_booking:{late_cancel:false},provider_decide_movement:null,client_decide_movement:null,provider_orders:[],client_orders:[]};
    if(!(fn in m)) return {data:null,error:{message:'rpc '+fn}}; return {data:m[fn],error:null};},
  from:()=>{const q={select:()=>q,order:()=>q,eq:()=>q,then:(r)=>r({data:[],error:null})};return q;}});
const sleep=ms=>new Promise(r=>setTimeout(r,ms)); const doc=w.document; let fails=0;
const ok=(c,m)=>{console.log((c?'PASS ':'FAIL ')+m); if(!c) fails++;};
(async()=>{
  await w.App.start({client:mk('admin')}); await sleep(50);
  ok(doc.querySelector('nav')?.getAttribute('aria-label')==='أقسام الموقع','nav له اسم');
  ok(doc.querySelectorAll('nav button[aria-current="page"]').length===1,'تبويب نشط واحد aria-current');
  ok([...doc.querySelectorAll('nav button')].some(b=>b.textContent==='نقطة التعادل'),'تبويب نقطة التعادل ظاهر');
  for(const [tab,label] of [['util','الاستغلال'],['breakeven','نقطة التعادل'],['config','الإعدادات والنسخ']]){
    doc.querySelector(`nav button[data-tab="${tab}"]`).click(); await sleep(120);
    const v=doc.getElementById('view'); const bad=[...v.querySelectorAll('label')].filter(l=>!l.htmlFor||!doc.getElementById(l.htmlFor));
    ok(v.querySelector('table')!==null,`${label}: جدول مرسوم`);
    ok(bad.length===0,`${label}: كل label مرتبط بحقل (${v.querySelectorAll('label').length} label)`);
    ok([...v.querySelectorAll('th')].every(t=>t.getAttribute('scope')==='col'),`${label}: كل th له scope`);
    ok(v.querySelectorAll('.tw[role=region][tabindex="0"]').length>=1,`${label}: الجداول داخل منطقة قابلة للتمرير بالكيبورد`);
    ok(doc.querySelector('nav button.on')===doc.activeElement,`${label}: التركيز بقي على التبويب`);
    ok(v.getAttribute('aria-busy')==='false',`${label}: aria-busy انتهى`);
    ok(!/undefined|NaN|\[object/.test(v.textContent),`${label}: لا undefined/NaN في النص`);
  }
  doc.querySelector('nav button[data-tab="util"]').click(); await sleep(120);
  ok(doc.getElementById('view').textContent.includes(Number(D.UTIL.overhead_per_hour_planned).toLocaleString('en-US',{maximumFractionDigits:2})),'الاستغلال: يظهر نصيب المصاريف العامة المخطط للساعة (من البيانات)');
  doc.querySelector('nav button[data-tab="breakeven"]').click(); await sleep(120);
  ok(/لا تعادل ممكن|فوق التعادل|تحت التعادل|أدخل بيانات كافية/.test(doc.getElementById('view').textContent),'التعادل: تظهر الحالة');
  doc.querySelector('nav button[data-tab="config"]').click(); await sleep(120);
  const btn=doc.querySelector('button[data-action="cfgrestore"]'); ok(!!btn,'الإعدادات: زر استعادة موجود');
  btn.click(); await sleep(80); ok(calls.some(c=>c[0]==='admin_config_restore'&&typeof c[1].p_backup_id==='number'),'الاستعادة تنادي RPC برقم صحيح');
  doc.querySelector('button[data-action="cfgbackup"]').click(); await sleep(80);
  ok(calls.some(c=>c[0]==='admin_config_backup'&&c[1].p_label==='قبل التعديل'),'النسخة الاحتياطية تنادي RPC');
  ok(doc.querySelector('#flash [role=status]')!==null,'رسالة النجاح داخل role=status');

  // ---- التدفق النقدي ----
  calls.length=0;
  doc.querySelector('nav button[data-tab="cashflow"]').click(); await sleep(150);
  let v=doc.getElementById('view'); let bad=[...v.querySelectorAll('label')].filter(l=>!l.htmlFor||!doc.getElementById(l.htmlFor));
  ok(v.querySelectorAll('label').length===9&&bad.length===0,'التدفق: 9 حقول كلها لها label مرتبط');
  ok(v.querySelector('fieldset legend')!==null,'التدفق: مبيعات الأشهر داخل fieldset بعنوان');
  ok(doc.getElementById('cf_s1').value==='40000'&&doc.getElementById('cf_lag').value==='1','التدفق: النموذج معبأ من الخطة');
  ok(v.querySelectorAll('#cf_result table').length===2&&/\b95,?600\b|ينفد/.test(v.textContent),'التدفق: جدولا النتائج والمؤشرات يظهران');
  doc.getElementById('cf_s3').value=''; doc.querySelector('button[data-action="cfsave"]').click(); await sleep(80);
  ok(doc.querySelector('#flash [role=alert]')!==null&&!calls.some(c=>c[0]==='admin_cashflow_save'),'التدفق: مبيعات ناقصة تمنع الحفظ وتعلن الخطأ');
  doc.getElementById('cf_s3').value='80000'; doc.getElementById('cf_pay').value='70'; doc.getElementById('cf_lag').value='2';
  doc.querySelector('button[data-action="cfsave"]').click(); await sleep(80);
  const sv=calls.find(c=>c[0]==='admin_cashflow_save');
  ok(sv&&sv[1].p_pay_pct===0.7&&sv[1].p_lag===2&&sv[1].p_sales.length===6&&sv[1].p_opening===200000,'التدفق: الحفظ يرسل 70% كـ0.7 وستة أشهر');
  doc.getElementById('cf_pay').value='150'; calls.length=0; doc.querySelector('button[data-action="cfsave"]').click(); await sleep(80);
  ok(!calls.some(c=>c[0]==='admin_cashflow_save'),'التدفق: نسبة أجر 150% لا تُرسل');
  // ---- ميزانية الوسيط ----
  doc.querySelector('nav button[data-tab="budget"]').click(); await sleep(150); v=doc.getElementById('view');
  bad=[...v.querySelectorAll('label')].filter(l=>!l.htmlFor||!doc.getElementById(l.htmlFor));
  ok(bad.length===0&&v.querySelectorAll('table').length===3,'الميزانية: ثلاثة جداول وlabel سليم');
  ok(v.textContent.includes('مقدمون أقوى')&&v.textContent.includes('يحتاج تعديل'),'الميزانية: السيناريوهات وأحكامها');
  ok(!/undefined|NaN|\[object/.test(v.textContent),'الميزانية: لا undefined/NaN');
  // ---- تعديل الطاقة ----
  doc.querySelector('nav button[data-tab="util"]').click(); await sleep(200); v=doc.getElementById('view');
  const sel=doc.getElementById('cap_level'); ok(sel&&sel.options.length===4,'الطاقة: أربعة مستويات في القائمة');
  ok(doc.getElementById('cap_head').value==='3'&&doc.getElementById('cap_util').value==='65','الطاقة: النموذج معبأ بالمستوى الأول (3 مقدمين، 65%)');
  sel.value='خبير'; sel.dispatchEvent(new w.Event('change',{bubbles:true})); await sleep(50);
  ok(doc.getElementById('cap_head').value==='2','الطاقة: تغيير المستوى يملأ قيمه');
  bad=[...v.querySelectorAll('label')].filter(l=>!l.htmlFor||!doc.getElementById(l.htmlFor)); ok(bad.length===0,'الطاقة: كل label مرتبط');
  doc.getElementById('cap_util').value='70'; calls.length=0; doc.querySelector('button[data-action="capsave"]').click(); await sleep(100);
  const cs=calls.find(c=>c[0]==='admin_capacity_save'); ok(cs&&cs[1].p_util===0.7&&cs[1].p_level==='خبير'&&cs[1].p_headcount===2,'الطاقة: الحفظ يرسل 70% كـ0.7');
  doc.getElementById('cap_util').value='170'; calls.length=0; doc.querySelector('button[data-action="capsave"]').click(); await sleep(80);
  ok(!calls.some(c=>c[0]==='admin_capacity_save')&&doc.querySelector('#flash [role=alert]')!==null,'الطاقة: استغلال 170% لا يُرسل');
  doc.getElementById('cap_head').value='1.5'; doc.getElementById('cap_util').value='70'; calls.length=0; doc.querySelector('button[data-action="capsave"]').click(); await sleep(80);
  ok(!calls.some(c=>c[0]==='admin_capacity_save'),'الطاقة: عدد مقدمين كسري لا يُرسل');

  // ---- كشف الأجور والربح ----
  calls.length=0;
  doc.querySelector('nav button[data-tab="statement"]').click(); await sleep(150); v=doc.getElementById('view');
  bad=[...v.querySelectorAll('label')].filter(l=>!l.htmlFor||!doc.getElementById(l.htmlFor));
  ok(v.querySelectorAll('table').length===3&&bad.length===0,'الكشف: ثلاثة جداول (إجماليات، مقدمون، طلبات) وlabel سليم');
  ok(v.textContent.includes('T-3')&&v.textContent.includes('لا يوجد أجر معتمد'),'الكشف: طلب بلا أجر معتمد ظاهر مع سببه');
  ok(v.textContent.includes('غير مكتمل'),'الكشف: حالة الصلاحية «غير مكتمل» ظاهرة');
  ok(v.textContent.includes('ملغى — لا تسوية')&&v.textContent.includes('غير مستحق بعد'),'الكشف: حالات الإلغاء والتنفيذ ظاهرة');
  ok(!/undefined|NaN|\[object/.test(v.textContent),'الكشف: لا undefined/NaN');
  ok([...v.querySelectorAll('th')].every(t=>t.getAttribute('scope')==='col'),'الكشف: كل th له scope');
  // ---- المصاريف العامة في قسم الإعدادات ----
  doc.querySelector('nav button[data-tab="config"]').click(); await sleep(200); v=doc.getElementById('view');
  const nItems=D.COSTS.items_list.length; ok(doc.querySelectorAll('[id^="oh_l"]').length===Math.max(nItems,3)+3,'المصاريف: صفوف البنود = الموجود + 3 فارغة');
  bad=[...v.querySelectorAll('label')].filter(l=>!l.htmlFor||!doc.getElementById(l.htmlFor)); ok(bad.length===0,'المصاريف: كل label مرتبط');
  ok(/جاهزتان للتسعير/.test(v.textContent),'المصاريف: حالة الجاهزية ظاهرة');
  calls.length=0; doc.getElementById('oh_l0').value='إيجار'; doc.getElementById('oh_a0').value='-5'; doc.querySelector('button[data-action="ohsave"]').click(); await sleep(80);
  ok(!calls.some(c=>c[0]==='admin_overhead_save')&&doc.querySelector('#flash [role=alert]')!==null,'المصاريف: مبلغ سالب لا يُرسل');
  doc.getElementById('oh_a0').value=''; doc.querySelector('button[data-action="ohsave"]').click(); await sleep(80);
  ok(!calls.some(c=>c[0]==='admin_overhead_save'),'المصاريف: بند بلا مبلغ لا يُرسل');
  doc.getElementById('oh_l0').value=''; doc.getElementById('oh_a0').value='100'; doc.querySelector('button[data-action="ohsave"]').click(); await sleep(80);
  ok(!calls.some(c=>c[0]==='admin_overhead_save'),'المصاريف: مبلغ بلا اسم لا يُرسل');
  for(let i=0;i<doc.querySelectorAll('[id^="oh_l"]').length;i++){doc.getElementById('oh_l'+i).value='';doc.getElementById('oh_a'+i).value='';}
  doc.querySelector('button[data-action="ohsave"]').click(); await sleep(80);
  ok(!calls.some(c=>c[0]==='admin_overhead_save'),'المصاريف: قائمة فارغة لا تُرسل');
  doc.getElementById('oh_l0').value=' إيجار '; doc.getElementById('oh_a0').value='3000'; doc.getElementById('oh_l1').value='إنترنت'; doc.getElementById('oh_a1').value='800';
  doc.querySelector('button[data-action="ohsave"]').click(); await sleep(100);
  const os=calls.find(c=>c[0]==='admin_overhead_save'); ok(os&&os[1].p_items.length===2&&os[1].p_items[0].label==='إيجار'&&os[1].p_items[0].monthly_amount===3000&&os[1].p_items[1].monthly_amount===800,'المصاريف: الحفظ يرسل البنود مقصوصة المسافات بمبالغ رقمية');
  // حالة غير جاهز
  const m4=mk('admin'); const o4=m4.rpc; const notReady=Object.assign({},D.COSTS,{ready:false,reasons:['لا توجد بنود مصاريف عامة']});
  m4.rpc=async(fn,a)=>fn==='admin_costs_status'?{data:notReady,error:null}:o4(fn,a);
  await w.App.start({client:m4}); await sleep(50); doc.querySelector('nav button[data-tab="config"]').click(); await sleep(150);
  ok(/غير جاهز للتسعير الموثوق: لا توجد بنود/.test(doc.getElementById('view').textContent)&&doc.querySelector('#oh_box .flash.e')!==null,'المصاريف: غير جاهز يظهر بسببه وبلون الخطأ');

  // ---- الضوابط التشغيلية (مدير) ----
  await w.App.start({client:mk('admin')}); await sleep(50); calls.length=0;
  doc.querySelector('nav button[data-tab="controls"]').click(); await sleep(200); v=doc.getElementById('view');
  const cres=doc.getElementById('ct_result');
  bad=[...cres.querySelectorAll('label')].filter(l=>!l.htmlFor&&!l.querySelector('input,select,textarea')||(l.htmlFor&&!doc.getElementById(l.htmlFor)));
  ok(bad.length===0&&cres.querySelectorAll('table').length>=5,'الضوابط: الجداول موجودة وكل label مرتبط ('+cres.querySelectorAll('table').length+' جداول)');
  ok(doc.getElementById('pl_max').value==='8'&&doc.getElementById('pl_rb').checked&&doc.getElementById('pl_rp').checked,'الضوابط: السياسة معروضة بقيمها');
  ok(!/undefined|NaN|\[object/.test(cres.textContent),'الضوابط: لا undefined/NaN');
  doc.getElementById('pl_max').value='30'; doc.querySelector('button[data-action="ctlpolicy"]').click(); await sleep(60);
  ok(!calls.some(c=>c[0]==='admin_set_policy')&&doc.querySelector('#flash [role=alert]')!==null,'الضوابط: حد يومي 30 ساعة لا يُرسل');
  doc.getElementById('pl_max').value='7'; doc.getElementById('pl_rp').checked=false; doc.querySelector('button[data-action="ctlpolicy"]').click(); await sleep(80);
  const sp=calls.find(c=>c[0]==='admin_set_policy'); ok(sp&&sp[1].p_max_daily===7&&sp[1].p_require_payment===false&&sp[1].p_require_booking===true,'الضوابط: حفظ السياسة يرسل القيم المعدّلة');
  calls.length=0;
  // وقت إضافي
  let b1=doc.querySelector('button[data-action="ctlot"][data-ok="1"]'); ok(!!b1,'الضوابط: زر اعتماد الوقت الإضافي موجود');
  b1.click(); await sleep(60); ok(!calls.some(c=>c[0]==='admin_decide_overtime')&&doc.querySelector('#flash [role=alert]')!==null,'الضوابط: اعتماد الوقت الإضافي بلا مرجع لا يُرسل');
  doc.getElementById('ot_ref').value='REF-77'; doc.getElementById('ot_bill').checked=true; doc.querySelector('button[data-action="ctlot"][data-ok="1"]').click(); await sleep(80);
  let ov=calls.find(c=>c[0]==='admin_decide_overtime'); ok(ov&&ov[1].p_approve===true&&ov[1].p_ref==='REF-77'&&ov[1].p_bill_client===true&&typeof ov[1].p_booking==='number','الضوابط: اعتماد الوقت الإضافي يرسل المرجع والفوترة');
  doc.querySelector('button[data-action="ctlot"][data-ok="0"]').click(); await sleep(80);
  ok(calls.filter(c=>c[0]==='admin_decide_overtime').some(c=>c[1].p_approve===false),'الضوابط: رفض الوقت الإضافي لا يحتاج مرجعاً');
  // دفع
  calls.length=0; doc.querySelector('button[data-action="ctlpay"]').click(); await sleep(60);
  ok(!calls.some(c=>c[0]==='admin_set_booking_payment'),'الضوابط: تسجيل الدفع بلا مرجع لا يُرسل');
  doc.getElementById('pay_ref').value='BANK-9'; doc.querySelector('button[data-action="ctlpay"]').click(); await sleep(80);
  let pay=calls.find(c=>c[0]==='admin_set_booking_payment'); ok(pay&&pay[1].p_status==='مدفوع'&&pay[1].p_reference==='BANK-9','الضوابط: تسجيل الدفع بمرجع');
  // حركات
  calls.length=0; const exec=doc.querySelector('button[data-action="ctlmov"][data-op="exec"]'); const appr=doc.querySelector('button[data-action="ctlmov"][data-op="approve"]');
  ok(!!exec&&!!appr,'الضوابط: أزرار تنفيذ واعتماد الحركات حسب الحالة');
  exec.click(); await sleep(60); ok(!calls.some(c=>c[0]==='admin_execute_movement'),'الضوابط: تنفيذ حركة بلا مرجع تحويل لا يُرسل');
  doc.getElementById('mov_ref').value='TRX-1'; doc.querySelector('button[data-action="ctlmov"][data-op="exec"]').click(); await sleep(80);
  ok(calls.some(c=>c[0]==='admin_execute_movement'&&c[1].p_external==='TRX-1'),'الضوابط: تنفيذ الحركة بمرجع');
  doc.querySelector('button[data-action="ctlmov"][data-op="approve"]').click(); await sleep(80);
  ok(calls.some(c=>c[0]==='admin_approve_movement'&&c[1].p_approved===true),'الضوابط: اعتماد حركة');
  // أجور
  calls.length=0; doc.querySelector('button[data-action="ctlrate"][data-op="ab"]').click(); await sleep(80);
  ok(calls.some(c=>c[0]==='admin_approve_rate'&&c[1].p_approve===true&&c[1].p_approve_adjustment===true&&c[1].p_provider==='P1'),'الضوابط: اعتماد الأجر مع التعديل');
  doc.querySelector('button[data-action="ctlrate"][data-op="r"]').click(); await sleep(80);
  ok(calls.some(c=>c[0]==='admin_approve_rate'&&c[1].p_approve===false),'الضوابط: رفض الأجر');
  // الإقفال
  calls.length=0; doc.querySelector('button[data-action="ctlclose"]').click(); await sleep(80);
  ok(calls.some(c=>c[0]==='admin_close_month'&&/^\d{4}-\d{2}-01$/.test(c[1].p_month)),'الضوابط: الإقفال يرسل أول الشهر');
  calls.length=0; doc.getElementById('reopen_reason').value='خطأ'; doc.querySelector('button[data-action="ctlreopen"]').click(); await sleep(60);
  ok(!calls.some(c=>c[0]==='admin_reopen_month'),'الضوابط: سبب إعادة فتح أقل من 5 أحرف لا يُرسل');
  doc.getElementById('reopen_reason').value='تصحيح قيد'; doc.querySelector('button[data-action="ctlreopen"]').click(); await sleep(80);
  ok(calls.some(c=>c[0]==='admin_reopen_month'&&c[1].p_reason==='تصحيح قيد'),'الضوابط: إعادة الفتح بسبب');
  // عدم حضور وحالة الطلب
  calls.length=0; doc.getElementById('ns_booking').value='1.5'; doc.querySelector('button[data-action="ctlnoshow"]').click(); await sleep(60);
  ok(!calls.some(c=>c[0]==='admin_mark_no_show'),'الضوابط: رقم حجز كسري لا يُرسل');
  doc.getElementById('ns_booking').value='7'; doc.getElementById('ns_party').value='المقدم'; doc.querySelector('button[data-action="ctlnoshow"]').click(); await sleep(80);
  ok(calls.some(c=>c[0]==='admin_mark_no_show'&&c[1].p_booking===7&&c[1].p_party==='المقدم'),'الضوابط: تسجيل عدم الحضور');
  doc.getElementById('os_order').value='O9'; doc.getElementById('os_status').value='منفذ جزئي'; doc.querySelector('button[data-action="ctlorderstatus"]').click(); await sleep(80);
  ok(calls.some(c=>c[0]==='admin_set_order_status'&&c[1].p_status==='منفذ جزئي'&&c[1].p_order==='O9'),'الضوابط: تغيير حالة الطلب');
  // ---- المقدّم ----
  await w.App.start({client:mk('provider')}); await sleep(50); calls.length=0;
  doc.querySelector('nav button[data-tab="pbookings"]').click(); await sleep(200); v=doc.getElementById('view');
  bad=[...v.querySelectorAll('label')].filter(l=>!l.htmlFor||!doc.getElementById(l.htmlFor));
  ok(bad.length===0&&/الوقت الإضافي/.test(v.textContent)&&/بانتظار الاعتماد/.test(v.textContent),'المقدّم: عمود الوقت الإضافي وحالته ظاهران');
  const ex=doc.querySelector('button[data-action="execbooking"]'); ok(!!ex,'المقدّم: زر «تم التنفيذ» لحجز مؤكد انتهى موعده');
  ex.click(); await sleep(80); ok(calls.some(c=>c[0]==='provider_booking_execute'&&typeof c[1].p_booking==='number'),'المقدّم: تنفيذ الحجز يرسل رقمه');
  const pm=doc.querySelector('button[data-action="movdecide"][data-kind="provider"][data-ok="1"]'); ok(!!pm,'المقدّم: حركة مالية بانتظار موافقته ظاهرة');
  pm.click(); await sleep(80); ok(calls.some(c=>c[0]==='provider_decide_movement'&&c[1].p_approve===true),'المقدّم: موافقة على حركة');
  // ---- العميل ----
  await w.App.start({client:mk('client')}); await sleep(80); calls.length=0;
  doc.querySelector('nav button[data-tab="bookings"]').click(); await sleep(200); v=doc.getElementById('view');
  bad=[...v.querySelectorAll('label')].filter(l=>!l.htmlFor||!doc.getElementById(l.htmlFor)); ok(bad.length===0,'العميل: كل label في شاشة الحجوزات مرتبط');
  const cb=doc.querySelector('button[data-action="cancelbooking"]'); ok(!!cb,'العميل: زر إلغاء لحجز نشط');
  cb.click(); await sleep(80); ok(calls.some(c=>c[0]==='client_cancel_booking'&&typeof c[1].p_booking==='number'),'العميل: إلغاء الحجز يرسل رقمه');
  const cm=doc.querySelector('button[data-action="movdecide"][data-kind="client"][data-ok="0"]'); ok(!!cm,'العميل: حركة مالية بانتظار موافقته ظاهرة');
  cm.click(); await sleep(80); ok(calls.some(c=>c[0]==='client_decide_movement'&&c[1].p_approve===false),'العميل: رفض حركة');
  // خطأ: يجب أن يصل كـ alert
  const m2=mk('admin'); const orig=m2.rpc; m2.rpc=async(fn,a)=>fn==='admin_config_backup'?{data:null,error:{message:'فشل تجريبي'}}:orig(fn,a);
  await w.App.start({client:m2}); await sleep(50); doc.querySelector('nav button[data-tab="config"]').click(); await sleep(120);
  doc.querySelector('button[data-action="cfgbackup"]').click(); await sleep(80);
  ok(doc.querySelector('#flash [role=alert]')?.textContent.includes('فشل تجريبي'),'الخطأ يصل كـ role=alert');
  // شاشة الدخول
  const m3=mk('admin'); m3.auth.getSession=async()=>({data:{session:null}}); await w.App.start({client:m3}); await sleep(50);
  const bad3=[...doc.querySelectorAll('#app label')].filter(l=>!l.htmlFor||!doc.getElementById(l.htmlFor));
  ok(doc.querySelectorAll('#app label').length===2&&bad3.length===0,'شاشة الدخول: label البريد وكلمة المرور مرتبطان');
  console.log(fails?`\n${fails} FAILED`:'\nALL PASSED'); process.exit(fails?1:0);
})();

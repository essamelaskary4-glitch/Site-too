(function(g){
const $=(s,r)=>(r||document).querySelector(s);
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const fmt=n=>(n==null||n==='')?'':Number(n).toLocaleString('en-US',{maximumFractionDigits:2});
const pct=n=>(n==null||n==='')?'':(Number(n)*100).toLocaleString('en-US',{maximumFractionDigits:1})+'%';
const monthNow=()=>{const n=new Date();return `${n.getFullYear()}-${String(n.getMonth()+1).padStart(2,'0')}`;};
let _fid=0;
function fixLabels(){ // يربط كل label بالحقل التالي له ليقرأه قارئ الشاشة ويركّز عليه عند النقر
  if(!root) return;
  root.querySelectorAll('label:not([for])').forEach(l=>{
    if(l.querySelector('input,select,textarea')) return;
    let n=l.nextElementSibling;
    while(n&&n.tagName!=='LABEL'&&!/^(INPUT|SELECT|TEXTAREA)$/.test(n.tagName)) n=n.nextElementSibling;
    if(n&&/^(INPUT|SELECT|TEXTAREA)$/.test(n.tagName)){ if(!n.id) n.id='f_'+(++_fid); l.setAttribute('for',n.id); }
  });
}
const num=v=>(v===''||v==null)?null:Number(v);
let sb,api,root,tab=null,me={email:null,role:null},cache={};
const TABS={client:[['quote','طلب جديد'],['orders','طلباتي'],['bookings','الحجوزات']],
  provider:[['porders','طلباتي'],['rates','أسعاري'],['special','حدّي الخاص'],['availability','الإتاحة'],['pbookings','الحجوزات'],['profile','ملفي']],
  admin:[['approvals','الاعتمادات'],['aorders','الطلبات'],['atest','اختبار تسعير'],['users','المستخدمون'],['finance','المالية'],['util','الاستغلال'],['breakeven','نقطة التعادل'],['cashflow','التدفق النقدي'],['budget','ميزانية الوسيط'],['statement','كشف الأجور والربح'],['controls','الضوابط التشغيلية'],['config','الإعدادات والنسخ']]};
const LABELS={status:'الحالة',price:'السعر المقترح',effective_floor:'الحد الأدنى الفعلي',system_floor:'حد النظام',assigned:'المقدّم المُسند',provider_pay:'أجر المقدّم للطلب',
  unit_pay:'أجر الوحدة/الساعة',cost_before_rates:'التكلفة قبل النسب',total_minutes:'إجمالي الدقائق',raw_minutes:'الدقائق قبل المعايرة',calibration:'معامل المعايرة',
  qualified_providers:'المقدّمون المؤهلون',eligible_in_budget:'المؤهلون ضمن الميزانية',margin:'هامش الربح',time_tolerance:'تحمّل زيادة الوقت',missing_fields:'حقول ناقصة',
  scope_text:'نطاق الخدمة',unusual_answers:'إجابات غير معتادة',confidence:'درجة الثقة',mode:'وضع الإسناد',market:'مرجع السوق',budget:'الميزانية',tax_rate:'نسبة الضريبة'};
const flash=(t,ok)=>{const f=$('#flash');if(f)f.innerHTML=t?`<div class="flash ${ok?'s':'e'}" role="${ok?'status':'alert'}">${esc(t)}</div>`:'';};
const table=(cols,rows,extra)=>`<div class="tw" role="region" tabindex="0" aria-label="جدول بيانات"><table><tr>${cols.map(c=>`<th scope="col">${esc(c[1])}</th>`).join('')}${extra?'<th scope="col"><span class="sr">إجراء</span></th>':''}</tr>`+
  (rows.length?rows.map(r=>`<tr>${cols.map(c=>`<td>${esc(c[2]?c[2](r[c[0]],r):r[c[0]])}</td>`).join('')}${extra?`<td>${extra(r)}</td>`:''}</tr>`).join(''):`<tr><td colspan="${cols.length+(extra?1:0)}">لا توجد بيانات</td></tr>`)+'</table></div>';

async function start(opts){
  opts=opts||{}; root=document.getElementById('app');
  if(!opts.client){
    if(!g.supabase||!g.APP_CONFIG||/ضع/.test(g.APP_CONFIG.SUPABASE_URL)){root.innerHTML='<div class="card"><b>الموقع غير مُعدّ بعد.</b><p>افتح ملف config.js والصق رابط مشروعك والمفتاح العام (anon) من Supabase.</p></div>';return;}
    sb=g.supabase.createClient(g.APP_CONFIG.SUPABASE_URL,g.APP_CONFIG.SUPABASE_ANON_KEY);
  } else sb=opts.client;
  api=g.makeApi(sb); root.onclick=onClick; root.onchange=onChange; if(g.MutationObserver) new g.MutationObserver(fixLabels).observe(root,{childList:true,subtree:true});
  const s=await sb.auth.getSession();
  if(!s.data||!s.data.session) return renderAuth();
  me.email=s.data.session.user.email;
  try{me.role=await api.role();}catch(e){root.innerHTML=`<div class="card"><div class="flash e">${esc(e.message)}</div></div>`;return;}
  tab=(TABS[me.role]||[[null]])[0][0]; shell();
}
function renderAuth(){
  const w=$('#who'); if(w) w.innerHTML='';
  root.innerHTML=`<div class="card"><h2>الدخول</h2><div id="flash"></div>
  <label>البريد الإلكتروني</label><input id="a_email" type="email" autocomplete="username">
  <label>كلمة المرور</label><input id="a_pass" type="password" autocomplete="current-password">
  <div class="row"><button class="go" data-action="login">دخول</button><button class="go gray" data-action="signup">إنشاء حساب جديد</button></div>
  <p class="note">الحساب الجديد يبدأ كعميل. إن كنت مقدّم خدمة فسيربطك المدير بحسابك.</p></div>`;
}
function shell(){
  $('#who').innerHTML=`${esc(me.email)} · ${({client:'عميل',provider:'مقدّم خدمة',admin:'مدير'})[me.role]||esc(me.role)} <button class="sm gray" data-action="logout">خروج</button>`;
  const tabs=TABS[me.role]||[];
  root.innerHTML=`<nav aria-label="أقسام الموقع">${tabs.map(t=>`<button data-tab="${t[0]}" class="${t[0]===tab?'on':''}"${t[0]===tab?' aria-current="page"':''}>${t[1]}</button>`).join('')}</nav><div id="flash"></div><div id="view" tabindex="-1" aria-live="polite">جارٍ التحميل…</div>`;
  view();
}
async function view(){
  const v=$('#view'); v.setAttribute('aria-busy','true'); v.innerHTML='جارٍ التحميل…';
  try{ await ({quote:()=>quoteView(false),atest:()=>quoteView(true),orders:ordersView,porders:pordersView,rates:ratesView,special:specialView,approvals:approvalsView,aorders:aordersView,users:usersView,availability:availabilityView,pbookings:providerBookingsView,bookings:clientBookingsView,profile:profileView,finance:financeView,util:utilView,breakeven:breakEvenView,config:configView,cashflow:cashflowView,budget:budgetView,statement:statementView,controls:controlsView})[tab](v); }
  catch(e){ v.innerHTML=''; flash(e.message,false); }
  v.setAttribute('aria-busy','false');
}
async function quoteView(admin){
  const [svcs,levels,provs]=await Promise.all([api.services(),api.hourly(),admin?[]:api.providers()]);
  cache.svcs=svcs; cache.levels=levels;
  const opt=(a,v,t)=>a.map(x=>`<option value="${esc(x[v])}">${esc(x[t||v])}</option>`).join('');
  $('#view').innerHTML=`<div class="card"><h2>${admin?'اختبار تسعير (نتيجة كاملة للمدير)':'طلب جديد'}</h2>
  <label>نوع الطلب</label><select id="q_type"><option>بالخدمة</option><option>بالساعة</option></select>
  <div id="q_sbox"><label>الخدمة</label><select id="q_service">${opt(svcs,'service_name')}</select>
   <label>الكمية <span id="q_unit" class="note"></span></label><input id="q_qty" type="number" min="0" step="any" value="1" required aria-required="true"><div id="q_questions"></div></div>
  <div id="q_hbox" hidden><label>مستوى الخبرة</label><select id="q_level">${opt(levels,'skill_level')}</select>
   <label>عدد الساعات</label><input id="q_hours" type="number" min="0" step="any" value="2"><div class="note" id="q_minh"></div></div>
  <label>أقصى ميزانية للطلب كله</label><input id="q_budget" type="number" min="0" step="any" required aria-required="true">
  <label>مصدر هذه الميزانية</label><select id="q_src"><option>عرض سعر آخر</option><option>ميزانية معتمدة</option><option>تقدير شخصي</option></select>
  <label>الاستعجال</label><select id="q_urg"><option>عادي</option><option>مستعجل</option></select>
  ${admin?`<label>اسم المقدّم (اتركه فارغاً للتوزيع التلقائي)</label><input id="q_provname"><label>مصاريف استثنائية</label><input id="q_extra" type="number" value="0">`
   :`<label>مقدّم الخدمة</label><select id="q_prov"><option value="">توزيع تلقائي (موصى به)</option>${provs.map(p=>`<option value="${esc(p.alias)}">${esc(p.alias)} (${esc(p.skill_level)})</option>`).join('')}</select>`}
  <button class="go" data-action="${admin?'aquote':'quote'}">احسب السعر</button><div id="q_result"></div></div>`;
  await loadQuestions(); syncType();
}
function syncType(){
  const h=$('#q_type').value==='بالساعة'; $('#q_sbox').hidden=h; $('#q_hbox').hidden=!h;
  if(h&&cache.levels){const l=cache.levels.find(x=>x.skill_level===$('#q_level').value); $('#q_minh').textContent=l&&Number(l.min_booking_hours)>0?`الحد الأدنى للحجز: ${l.min_booking_hours} ساعة`:'';}
}
async function loadQuestions(){
  const s=$('#q_service'); if(!s) return; const svc=s.value; const sv=(cache.svcs||[]).find(x=>x.service_name===svc);
  $('#q_unit').textContent=sv?`(${sv.unit})`:''; const box=$('#q_questions'); box.innerHTML='';
  if(!svc) return; const qs=await api.questions(svc);
  box.innerHTML=qs.map(q=>`<label>${esc(q.question_text)}</label>`+(q.answer_type==='نعم/لا'
    ?`<select id="q_a${q.question_no}" data-type="نعم/لا"><option value="">اختر…</option><option>نعم</option><option>لا</option></select>`
    :`<input id="q_a${q.question_no}" data-type="رقم" type="number" min="0" step="any">`)).join('');
}
function readQuote(admin){
  const type=$('#q_type').value; const p={request_type:type,budget:num($('#q_budget').value),budget_source:$('#q_src').value,urgency:$('#q_urg').value};
  if(type==='بالخدمة'){p.service=$('#q_service').value;p.quantity=num($('#q_qty').value);
    p.answers=[1,2,3,4,5].map(i=>{const el=$('#q_a'+i);if(!el)return null;return el.dataset.type==='رقم'?num(el.value):(el.value||null);});}
  else{p.skill_level=$('#q_level').value;p.hours=num($('#q_hours').value);}
  if(admin){const pn=$('#q_provname').value.trim();if(pn)p.provider_name=pn;p.extra_costs=num($('#q_extra').value)||0;}
  else{const al=$('#q_prov').value;if(al)p.provider_alias=al;}
  return p;
}
async function doQuote(){
  const r=await api.quote(readQuote(false)); const box=$('#q_result');
  if(r.price!=null){box.innerHTML=`<div class="card"><div class="ok">${esc(r.status)}</div><div class="price">${fmt(r.price)}</div>
   <div>الضريبة: ${fmt(r.tax)} · الإجمالي المستحق: <b>${fmt(r.total_due)}</b></div><p class="note">${esc(r.scope_text||'')}</p>
   <button class="go" data-action="accept" data-rid="${esc(r.request_id)}">قبول العرض</button><p class="note">العرض صالح يومين.</p></div>`;}
  else box.innerHTML=`<div class="card"><div class="bad">${esc(r.status)}</div>${r.message?`<p>${esc(r.message)}</p>`:''}</div>`;
}
async function doAQuote(){
  const r=await api.adminQuote(readQuote(true));
  $('#q_result').innerHTML='<div class="card"><table>'+Object.keys(LABELS).filter(k=>k in r).map(k=>`<tr><th>${LABELS[k]}</th><td>${esc(typeof r[k]==='number'?fmt(r[k]):(r[k]==null?'—':r[k]))}</td></tr>`).join('')+'</table></div>';
}
async function ordersView(v){const rows=await api.clientOrders();
  v.innerHTML='<div class="card"><h2>طلباتي</h2>'+table([['order_id','رقم الطلب'],['service_or_level','الخدمة'],['quantity','الكمية'],['status','الحالة'],['agreed_price','السعر المتفق عليه',fmt],['created_at','التاريخ',d=>String(d).slice(0,10)]],rows)+'</div><div class="card"><p class="note">للحجز، استخدم رقم طلب قيد التنفيذ في تبويب الحجوزات. لا يحجز الموعد إلا ضمن إتاحة مقدم الخدمة.</p></div>';}
async function pordersView(v){const rows=await api.providerOrders();
  v.innerHTML='<div class="card"><h2>طلباتي</h2>'+table([['order_id','رقم الطلب'],['service_or_level','الخدمة'],['quantity','الكمية'],['status','الحالة'],['my_pay','أجري',fmt]],rows,
   r=>r.status==='قيد التنفيذ'?`<input id="t_${esc(r.order_id)}" type="number" placeholder="دقائق هذه الفترة" style="width:120px"> <button class="sm" data-action="logtime" data-id="${esc(r.order_id)}">سجّل الوقت</button> <button class="sm" data-action="deliverable" data-id="${esc(r.order_id)}">أضف تسليماً</button>`:'')+'</div>';}
async function ratesView(v){
  const [rows,svcs,levels]=await Promise.all([api.myRates(),api.services(),api.hourly()]);
  const names=svcs.map(s=>s.service_name).concat(levels.map(l=>l.skill_level)); cache.levelNames=levels.map(l=>l.skill_level);
  v.innerHTML=`<div class="card"><h2>أسعاري</h2>`+table([['service_or_level','الخدمة / المستوى'],['pricing_type','النوع'],['proposed_pay','المقترح',fmt],['adjust_type','التعديل'],['adjust_pct','النسبة'],
   ['admin_approved','الحالة',a=>a?'معتمد':'بانتظار الاعتماد'],['approved_pay','المعتمد',fmt]],rows)+`</div>
   <div class="card"><h3>اقتراح أجر</h3><p class="note">أي تعديل يعيد الاعتماد من الإدارة، ولن تُسند إليك طلبات بهذا الأجر قبل اعتماده.</p>
   <label>الخدمة أو مستوى الساعة</label><select id="r_name">${names.map(n=>`<option>${esc(n)}</option>`).join('')}</select>
   <label>الأجر (للوحدة، أو للساعة إن كان مستوى)</label><input id="r_pay" type="number" min="0" step="any">
   <div class="row"><div><label>التعديل</label><select id="r_adj"><option>بدون تعديل</option><option>علاوة</option><option>خصم</option></select></div><div><label>النسبة (مثلاً 0.1)</label><input id="r_pct" type="number" min="0" step="any" value="0"></div></div>
   <button class="go" data-action="saverate">حفظ الاقتراح</button></div>`;}
async function specialView(v){const rows=await api.mySpecial(); const svcs=await api.services();
  v.innerHTML=`<div class="card"><h2>حدّي الأدنى الخاص</h2>`+table([['service_or_hourly','الخدمة'],['min_price','أدنى سعر للوحدة',fmt],['admin_approved','الحالة',a=>a?'معتمد':'بانتظار الاعتماد'],['reason','السبب']],rows)+`</div>
  <div class="card"><h3>اقتراح حد أدنى لخدمة</h3><p class="note">لا يُطبَّق إلا بعد اعتماد الإدارة وتحت سقف مرتبط بسعر السوق. لا يراه العميل.</p>
  <label>الخدمة (أو بالساعة)</label><select id="s_name">${svcs.map(s=>`<option>${esc(s.service_name)}</option>`).join('')}<option>بالساعة</option></select>
  <label>أدنى سعر للوحدة</label><input id="s_min" type="number" min="0" step="any"><label>السبب</label><input id="s_reason">
  <button class="go" data-action="savespecial">حفظ الاقتراح</button></div>`;}
async function approvalsView(v){const [r,s,skills]=await Promise.all([api.pendingRates(),api.pendingSpecial(),api.pendingSkills()]);
  v.innerHTML='<div class="card"><h2>أجور بانتظار الاعتماد</h2>'+table([['provider_name','المقدّم'],['service_or_level','الخدمة'],['pricing_type','النوع'],['proposed_pay','المقترح',fmt],['adjust_type','التعديل'],['adjust_pct','النسبة']],r,
   x=>`<button class="sm" data-action="apprate" data-p="${esc(x.provider_name)}" data-n="${esc(x.service_or_level)}">اعتماد</button>`)+'</div><div class="card"><h2>حدود خاصة بانتظار الاعتماد</h2>'+
   table([['provider_name','المقدّم'],['service_or_hourly','الخدمة'],['min_price','الحد',fmt],['reason','السبب']],s,
   x=>`<button class="sm" data-action="appspecial" data-p="${esc(x.provider_name)}" data-n="${esc(x.service_or_hourly)}">اعتماد</button>`)+'</div><div class="card"><h2>مهارات بانتظار الاعتماد</h2>'+table([['provider_name','المقدم'],['skill_name','المهارة'],['years_experience','سنوات الخبرة']],skills,x=>`<button class="sm" data-action="approveskill" data-p="${esc(x.provider_name)}" data-s="${esc(x.skill_name)}">اعتماد</button>`)+'</div>';}
async function aordersView(v){const rows=await api.allOrders();
  v.innerHTML='<div class="card"><h2>كل الطلبات</h2>'+table([['order_id','الطلب'],['provider_name','المقدّم'],['service_or_level','الخدمة'],['quantity','الكمية'],['agreed_price','السعر',fmt],['status','الحالة'],['actual_minutes','دقائق فعلية']],rows,
   x=>`<select id="os_${esc(x.order_id)}"><option ${x.status==='قيد التنفيذ'?'selected':''}>قيد التنفيذ</option><option ${x.status==='مسلّم'?'selected':''}>مسلّم</option><option ${x.status==='ملغى'?'selected':''}>ملغى</option></select>
   <input id="ov_${esc(x.order_id)}" type="number" placeholder="القيمة المعتمدة" value="${x.approved_value==null?'':esc(x.approved_value)}" style="width:110px"> <button class="sm" data-action="saveorder" data-id="${esc(x.order_id)}">حفظ</button>`)+'</div>';}
async function usersView(v){const names=await api.providerNames();
  v.innerHTML=`<div class="card"><h2>تغيير دور مستخدم</h2><p class="note">يجب أن يكون المستخدم قد سجّل حسابه أولاً.</p><label>البريد</label><input id="u_email" type="email">
  <label>الدور</label><select id="u_role"><option value="client">عميل</option><option value="provider">مقدّم</option><option value="admin">مدير</option></select><button class="go" data-action="setrole">حفظ</button></div>
  <div class="card"><h2>ربط مقدّم بحساب</h2><label>المقدّم</label><select id="l_prov">${names.map(n=>`<option>${esc(n.provider_name)}</option>`).join('')}</select>
  <label>بريد حسابه</label><input id="l_email" type="email"><button class="go" data-action="linkprov">ربط</button></div>`;}

async function availabilityView(v){
  const [rows,svcs,levels]=await Promise.all([api.availabilityList(),api.services(),api.hourly()]);
  const days=['الأحد','الاثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت'];
  v.innerHTML=`<div class="card"><h2>نوافذ الإتاحة الأسبوعية</h2><p class="note">أضف نوافذ غير متداخلة. الحجوزات تتحقق من المنطقة الزمنية والتعارض قبل الإنشاء.</p>`+
    table([['window_id','الرقم'],['work_type','النوع'],['service_or_level','الخدمة/المستوى'],['weekday','اليوم',d=>days[d]],['starts_at','من'],['ends_at','إلى'],['timezone','المنطقة الزمنية'],['active','نشطة',x=>x?'نعم':'لا']],rows,
      r=>r.active?`<button class="sm" data-action="removeavailability" data-id="${r.window_id}">إيقاف</button>`:'')+`</div>
    <div class="card"><h3>إضافة نافذة</h3><label>نوع العمل</label><select id="av_type"><option>بالساعة</option><option>بالخدمة</option></select>
    <label>الخدمة أو المستوى</label><select id="av_name">${levels.map(x=>`<option>${esc(x.skill_level)}</option>`).join('')}</select>
    <label>اليوم</label><select id="av_day">${days.map((d,i)=>`<option value="${i}">${d}</option>`).join('')}</select>
    <div class="row"><div><label>من (HH:MM)</label><input id="av_start" type="time" value="09:00"></div><div><label>إلى (HH:MM)</label><input id="av_end" type="time" value="17:00"></div></div>
    <label>المنطقة الزمنية (IANA)</label><input id="av_tz" value="Africa/Cairo"><button class="go" data-action="saveavailability">حفظ الإتاحة</button></div>`;
  cache.avSvcs=svcs;cache.avLevels=levels;
}
async function clientBookingsView(v){
  const rows=await api.clientBookings();
  v.innerHTML=`<div class="card"><h2>حجوزاتي</h2>`+table([['booking_id','الحجز'],['order_id','الطلب'],['provider_name','مقدم الخدمة'],['starts_at','البداية',x=>new Date(x).toLocaleString('ar-EG')],['ends_at','النهاية',x=>new Date(x).toLocaleString('ar-EG')],['timezone','المنطقة الزمنية'],['status','الحالة'],['payment_status','الدفع'],['late_cancel','إلغاء متأخر',x=>x==null?'':(x?'نعم':'لا')]],rows,
    r=>(r.status==='مقبول'?`<button class="sm" data-action="confirmbooking" data-id="${r.booking_id}">تأكيد</button> `:'')+(['بانتظار رد المقدم','مقبول','مؤكد'].includes(r.status)?`<button class="sm gray" data-action="cancelbooking" data-id="${r.booking_id}">إلغاء</button>`:''))+`</div>
    <div class="card"><h3>طلب موعد لطلب قائم</h3><p class="note">أدخل رقم الطلب وتوقيت البداية والنهاية المحليين. المنطقة الزمنية مطلوبة لتجنب اختلاف التوقيت.</p>
    <label>رقم الطلب</label><input id="b_order"><div class="row"><div><label>البداية</label><input id="b_start" type="datetime-local"></div><div><label>النهاية</label><input id="b_end" type="datetime-local"></div></div>
    <label>المنطقة الزمنية</label><input id="b_tz" value="Africa/Cairo"><button class="go" data-action="createbooking">إرسال طلب الحجز</button></div><div class="card" id="c_mov"></div>`;
  await renderMovPending('client');
}
async function providerBookingsView(v){const rows=await api.providerBookings();
  v.innerHTML=`<div class="card"><h2>طلبات الحجز</h2>`+table([['booking_id','الحجز'],['order_id','الطلب'],['starts_at','البداية',x=>new Date(x).toLocaleString('ar-EG')],['ends_at','النهاية',x=>new Date(x).toLocaleString('ar-EG')],['timezone','المنطقة الزمنية'],['status','الحالة'],['payment_status','الدفع'],['overtime_status','الوقت الإضافي'],['pending_overtime_minutes','زائد معلق (دقيقة)',fmt]],rows,
    r=>(r.status==='بانتظار رد المقدم'?`<button class="sm" data-action="bookingaccept" data-id="${r.booking_id}">قبول</button> <button class="sm gray" data-action="bookingdecline" data-id="${r.booking_id}">رفض</button>`:'')+(r.status==='مؤكد'&&new Date(r.starts_at)<=new Date()?`<button class="sm" data-action="execbooking" data-id="${r.booking_id}">تم التنفيذ</button>`:''))+`</div><div class="card" id="p_mov"></div>`;
  await renderMovPending('provider');
}
async function profileView(v){const [p,skills]=await Promise.all([api.profileGet(),api.skillsMine()]);
  v.innerHTML=`<div class="card"><h2>الملف المهني</h2><label>نبذة</label><textarea id="pf_bio" rows="5" style="width:100%">${esc(p.bio||'')}</textarea>
  <label>رابط معرض الأعمال (رابط عام فقط)</label><input id="pf_portfolio" type="url" value="${esc(p.portfolio_url||'')}">
  <label>المنطقة الزمنية</label><input id="pf_tz" value="${esc(p.timezone||'Africa/Cairo')}"><button class="go" data-action="saveprofile">حفظ الملف</button></div>
  <div class="card"><h3>المهارات</h3>`+table([['skill_name','المهارة'],['years_experience','سنوات الخبرة'],['approved','اعتماد الإدارة',x=>x?'معتمدة':'بانتظار الاعتماد']],skills)+
  `<label>مهارة جديدة</label><input id="sk_name"><label>سنوات الخبرة</label><input id="sk_years" type="number" min="0" step="0.5"><button class="go" data-action="saveskill">إضافة مهارة</button></div>`;
}
async function financeView(v){
  const now=new Date();const month=`${now.getFullYear()}-${String(now.getMonth()+1).padStart(2,'0')}-01`;
  v.innerHTML=`<div class="card"><h2>التقرير المالي الشهري والتسويات</h2><label>الشهر</label><input id="fin_month" type="month" value="${month.slice(0,7)}"><button class="go" data-action="loadfinance">تحميل التقرير</button><div id="fin_result"></div></div>
    <div class="card"><h3>تسجيل حركة مالية (توثيق يدوي؛ لا ينفذ دفعات)</h3><label>المرجع الفريد</label><input id="fm_ref"><label>رقم الطلب</label><input id="fm_order"><label>النوع</label><select id="fm_type"><option>تحصيل</option><option>أجر مقدم</option><option>رسوم</option><option>استرداد</option><option>تسوية</option><option>تعديل</option></select>
    <div class="row"><div><label>المبلغ</label><input id="fm_amount" type="number" min="0" step="0.01"></div><div><label>التاريخ</label><input id="fm_date" type="date" value="${new Date().toISOString().slice(0,10)}"></div></div>
    <label>المستفيد</label><input id="fm_beneficiary"><label>مرجع التحويل</label><input id="fm_external"><label>ملاحظات</label><input id="fm_notes"><button class="go" data-action="savemovement">تسجيل الحركة</button></div>`;
  await loadFinanceReport();
}
async function loadFinanceReport(){const m=$('#fin_month')?.value;if(!m)return;const r=await api.monthlyReport(m+'-01');const b=$('#fin_result');if(!b)return;
  b.innerHTML=`<p><b>المبيعات المسلّمة:</b> ${fmt(r.sales)} · <b>التحصيل المعتمد:</b> ${fmt(r.collected)} · <b>مدفوع من الأجور/التسويات:</b> ${fmt(r.payouts)} · <b>الأجور المستحقة حسب الطلبات:</b> ${fmt(r.payout_due)} · <b>مساهمة بعد المتغير:</b> ${fmt(r.contribution_after_variable)} · <b>بعد المصاريف العامة:</b> ${fmt(r.contribution_after_overhead)} · <b>طلبات تحتاج مراجعة الأجر:</b> ${fmt(r.unpriced_delivered_orders)} · <b>استردادات:</b> ${fmt(r.refunds)} · <b>حركات معلقة:</b> ${fmt(r.pending_movements)}</p>
    <h3>الطلبات</h3>`+table([['order_id','الطلب'],['provider_name','المقدم'],['service_or_level','الخدمة'],['status','الحالة'],['agreed_price','المتفق',fmt],['approved_value','المعتمد',fmt],['actual_minutes','الدقائق']],r.orders||[])+
    `<h3>الأجور المستحقة حسب مقدم الخدمة</h3>`+table([['provider_name','المقدم'],['due','الأجر المستحق',fmt],['executions','العمليات']],r.payout_by_provider||[])+
    `<h3>الحركات</h3>`+table([['reference_code','المرجع'],['order_id','الطلب'],['movement_type','النوع'],['amount','المبلغ',fmt],['status','الحالة'],['external_reference','مرجع التحويل']],r.movements||[],x=>x.status==='معلق'?`<button class="sm" data-action="approvemovement" data-id="${x.movement_id}">اعتماد</button>`:'');
}
async function utilView(v){
  v.innerHTML=`<div class="card"><h2>الاستغلال والطاقة</h2><label>الشهر</label><input id="u_month" type="month" value="${monthNow()}"><button class="go" data-action="loadutil">تحميل</button><div id="u_result"></div></div>
  <div class="card"><h3>تعديل طاقة مستوى</h3><p class="note">تغيير عدد المقدمين أو ساعاتهم أو استغلالهم المتوقع يغيّر الطاقة المحسوبة. إن لم تساوِ الساعات المتوقع بيعها في الإعدادات (936 افتراضياً) فسيظهر تنبيه.</p>
  <label>المستوى</label><select id="cap_level"></select><label>عدد المقدمين</label><input id="cap_head" type="number" min="0" step="1" required aria-required="true">
  <label>الساعات المدفوعة شهرياً لكل مقدّم</label><input id="cap_hours" type="number" min="0" max="744" step="any" required aria-required="true"><label>الاستغلال المتوقع (٪)</label><input id="cap_util" type="number" min="0" max="100" step="any" required aria-required="true">
  <button class="go" data-action="capsave">حفظ طاقة المستوى</button></div>`;
  await loadUtil();
}
async function loadUtil(){
  const m=$('#u_month')&&$('#u_month').value; if(!m) return; const r=await api.utilization(m+'-01'); const b=$('#u_result'); if(!b) return;
  const T=r.totals||{}; cache.capLevels=r.levels||[]; setTimeout(fillCapLevels,0);
  b.innerHTML=`<p><b>مصاريف عامة/ساعة مخططة:</b> ${esc(fmt(r.overhead_per_hour_planned))} · <b>الفعلية:</b> ${esc(fmt(r.overhead_per_hour_actual))} · <b>الفرق (موجب = أعلى من المخطط):</b> ${esc(fmt(r.overhead_per_hour_diff))}</p>`
   +(r.settings_match?'':`<div class="flash e" role="alert">الساعات المتوقع بيعها في الإعدادات (${esc(fmt(r.settings_expected_sold_hours))}) تختلف عن الطاقة المحسوبة (${esc(fmt(r.derived_expected_sold_hours))}). نصيب المصاريف العامة يعتمد على رقم الإعدادات، فوحّد الرقمين.</div>`)
   +`<h3>الاستغلال الفعلي لكل مستوى (${esc(r.month)})</h3>`
   +table([['skill_level','المستوى'],['headcount','عدد المقدمين',fmt],['offered_hours','الساعات المعروضة',fmt],['expected_util','المتوقع',pct],['expected_sold_hours','المتوقع بيعه (ساعة)',fmt],['actual_hours','المنفذ فعلياً (ساعة)',fmt],['actual_util','الاستغلال الفعلي',pct],['util_gap','الفرق عن المتوقع',pct]],r.levels||[])
   +`<p class="note">الإجمالي: معروض ${esc(fmt(T.offered_hours))} ساعة · منفذ ${esc(fmt(T.actual_hours))} ساعة · استغلال فعلي ${esc(pct(T.actual_util))} مقابل متوقع ${esc(pct(T.expected_util))}.</p>`
   +`<h3>الطاقة المتاحة للطلبات الجديدة</h3>`
   +table([['skill_level','المستوى'],['expected_sold_hours','الطاقة المفوترة',fmt],['booked_hours','محجوز (قيد التنفيذ)',fmt],['free_hours','ساعات حرة',fmt],['booking_ratio','نسبة الحجز',pct],['free_hours_cost','تكلفة الساعات الحرة',fmt],['capacity_status','الحالة']],r.levels||[])
   +`<p class="note">${esc(r.note||'')}</p>`;
}
function fillCapLevels(){
  const sel=$('#cap_level'); if(!sel) return; const L=cache.capLevels||[]; const cur=sel.value;
  sel.innerHTML=L.map(x=>`<option>${esc(x.skill_level)}</option>`).join(''); if(cur&&L.some(x=>x.skill_level===cur)) sel.value=cur; fillCap();
}
function fillCap(){
  const sel=$('#cap_level'); if(!sel) return; const x=(cache.capLevels||[]).find(l=>l.skill_level===sel.value); if(!x) return;
  $('#cap_head').value=x.headcount; $('#cap_hours').value=x.paid_hours; $('#cap_util').value=Math.round(Number(x.expected_util)*10000)/100;
}
async function cashflowView(v){
  const d=await api.cashflow(); cache.cf=d;
  const sales=(d.months||[]).map(m=>m.invoiced_sales);
  v.innerHTML=`<div class="card"><h2>التدفق النقدي لستة أشهر</h2>
   <p class="note">لا توجد أجور شهرية مضمونة. نسبة أجر المقدمين تُدخَل تقديراً؛ إن تركتها فارغة تبقى التوقعات غير مكتملة بدل افتراض أجر.</p>
   <label>رصيد الصندوق الافتتاحي</label><input id="cf_open" type="number" step="any" required aria-required="true" value="${esc(d.opening_cash)}">
   <label>تأخر تحصيل الفواتير (بالأشهر)</label><select id="cf_lag">${[0,1,2,3].map(n=>`<option${Number(d.collection_lag)===n?' selected':''}>${n}</option>`).join('')}</select>
   <label>نسبة أجر المقدمين من المبيعات (٪، اختياري)</label><input id="cf_pay" type="number" min="0" max="100" step="any" value="${d.provider_pay_pct==null?'':esc(Math.round(Number(d.provider_pay_pct)*10000)/100)}">
   <fieldset><legend>المبيعات المفوترة المتوقعة</legend>${[1,2,3,4,5,6].map(i=>`<label>شهر ${i}</label><input id="cf_s${i}" type="number" min="0" step="any" required aria-required="true" value="${esc(sales[i-1])}">`).join('')}</fieldset>
   <button class="go" data-action="cfsave">حفظ وإعادة الحساب</button></div><div class="card" id="cf_result"></div>`;
  renderCashflow(d);
}
function renderCashflow(d){
  const b=$('#cf_result'); if(!b) return;
  b.innerHTML=`<div class="flash ${d.complete?'s':'e'}" role="status">${d.complete?'الحساب مكتمل بالمدخلات الحالية':'غير مكتمل: لم تُدخل نسبة أجر المقدمين'}</div>`
   +table([['month_no','الشهر'],['invoiced_sales','مبيعات مفوترة',fmt],['collected','تحصيل فعلي',fmt],['fees_and_provisions','رسوم ومخصصات',fmt],['provider_pay','أجور المقدمين',fmt],['overhead','مصاريف عامة',fmt],['net_flow','صافي التدفق',fmt],['closing_balance','رصيد الإغلاق',fmt]],d.months||[])
   +table([['k','المؤشر'],['v','القيمة']],[{k:'أدنى رصيد خلال 6 أشهر',v:fmt(d.min_balance)},{k:'أول شهر ينفد فيه النقد',v:d.first_cash_out_month==null?'':String(d.first_cash_out_month)},
      {k:'تمويل إضافي لازم لتجنب العجز',v:fmt(d.extra_funding_needed)},{k:'تحصيل شهري يغطي الأجور والمصاريف (تعادل نقدي)',v:fmt(d.cash_breakeven_collection)}])
   +`<p class="note">${esc(d.note||'')}</p>`;
}
async function budgetView(v){
  v.innerHTML=`<div class="card"><h2>ميزانية الوسيط</h2><label>الشهر</label><input id="bd_month" type="month" value="${monthNow()}"><button class="go" data-action="loadbudget">تحميل</button><div id="bd_result"></div></div>`;
  await loadBudget();
}
async function loadBudget(){
  const m=$('#bd_month')&&$('#bd_month').value; if(!m) return; const r=await api.budget(m+'-01'); const b=$('#bd_result'); if(!b) return; const a=r.actual||{}, I=r.indicators||{};
  b.innerHTML=`<div class="flash ${a.validity==='موجب قبل الضريبة'?'s':'e'}" role="status">${esc(a.validity)}</div>`
   +`<h3>الوضع الفعلي (${esc(r.month)})</h3>`
   +table([['k','البند'],['v','القيمة']],[{k:'المصاريف العامة',v:fmt(a.overhead)},{k:'أجر مضمون للمقدمين',v:fmt(a.guaranteed_provider_pay)},{k:'أجور المقدمين المستحقة عن التنفيذات',v:fmt(a.provider_pay_due)},
      {k:'المبيعات المسلّمة المعتمدة',v:fmt(a.sales)},{k:'رسوم ومخصصات',v:fmt(a.fees_and_provisions)},{k:'مصاريف مباشرة',v:fmt(a.direct_costs)},{k:'مساهمة الوسيط',v:fmt(a.contribution)},{k:'هامش المساهمة',v:pct(a.contribution_margin)}])
   +`<h3>اختبار مرونة الميزانية الشهرية</h3>`
   +table([['scenario','السيناريو'],['monthly_sales','المبيعات',fmt],['provider_pay_pct','نسبة أجر المقدم',pct],['fees_and_provisions','رسوم ومخصصات',fmt],['overhead','مصاريف عامة',fmt],['contribution','المساهمة',fmt],['contribution_margin','الهامش',pct],['verdict','الحكم']],r.scenarios||[])
   +`<h3>مؤشرات الربط</h3>`
   +table([['k','المؤشر'],['v','القيمة']],[{k:'المقدمون النشطون',v:fmt(I.active_providers)},{k:'الخدمات في الكتالوج',v:fmt(I.services)},{k:'الخدمات المقيسة فعلياً',v:fmt(I.measured_services)},
      {k:'الخدمات المفعّلة للتسعير الآلي',v:fmt(I.auto_priced_services)},{k:'الخدمات التي تحتاج عرض سعر',v:fmt(I.not_auto_priced_services)},{k:'الاستغلال الفعلي',v:pct(I.actual_utilization)},
      {k:'نسبة بيع التعادل',v:pct(I.breakeven_utilization)},{k:'حالة نقطة التعادل',v:I.breakeven_status},{k:'أدنى رصيد نقدي',v:fmt(I.min_cash_balance)},{k:'تمويل إضافي لازم',v:fmt(I.extra_funding_needed)}])
   +`<p class="note">${esc(r.note||'')}</p>`;
}
function renderOverhead(c){
  const b=$('#oh_box'); if(!b) return; const items=(c.items_list||[]).map(x=>({l:x.label,a:x.monthly_amount})); while(items.length<3) items.push({l:'',a:''});
  items.push({l:'',a:''},{l:'',a:''},{l:'',a:''});
  b.innerHTML=`<div class="flash ${c.ready?'s':'e'}" role="status">${c.ready?'المصاريف العامة والطاقة جاهزتان للتسعير':'غير جاهز للتسعير الموثوق: '+esc((c.reasons||[]).join('، '))}</div>`
   +`<p class="note">المجموع المحسوب: ${esc(fmt(c.overhead_total))} شهرياً · الساعات المفوترة المتوقعة: ${esc(fmt(c.expected_sold_hours))} · نصيب الساعة: ${esc(fmt(c.overhead_per_billable_hour))}. تُكتب هذه القيم تلقائياً في الإعدادات عند الحفظ؛ لا تُدخَل يدوياً.</p>`
   +items.map((x,i)=>`<label>اسم البند ${i+1}</label><input id="oh_l${i}" value="${esc(x.l)}"><label>المبلغ الشهري للبند ${i+1}</label><input id="oh_a${i}" type="number" min="0" step="any" value="${esc(x.a)}">`).join('')
   +`<input type="hidden" id="oh_n" value="${items.length}"><button class="go" data-action="ohsave">حفظ المصاريف العامة وإعادة الاشتقاق</button>`;
}
async function statementView(v){
  v.innerHTML=`<div class="card"><h2>كشف الأجور والربح</h2><label>الشهر</label><input id="st_month" type="month" value="${monthNow()}"><button class="go" data-action="loadstatement">تحميل</button><div id="st_result"></div></div>`;
  await loadStatement();
}
async function loadStatement(){
  const m=$('#st_month')&&$('#st_month').value; if(!m) return; const r=await api.statement(m+'-01'); const b=$('#st_result'); if(!b) return; const T=r.totals||{};
  b.innerHTML=`<div class="flash ${r.validity==='مكتمل مبدئياً'?'s':'e'}" role="status">${esc(r.validity)}</div>`
   +(r.costs_ready?'':`<div class="flash e" role="alert">المصاريف العامة غير جاهزة: ${esc((r.costs_reasons||[]).join('، '))}. أرقام «المصاريف العامة الموزعة» والنتيجة التشغيلية غير موثوقة حتى تُصحَّح من قسم «الإعدادات والنسخ».</div>`)
   +`<h3>الإجماليات (${esc(r.month)})</h3>`
   +table([['k','البند'],['v','القيمة']],[{k:'المبيعات المسلّمة',v:fmt(T.sales)},{k:'أجور المقدمين المستحقة',v:fmt(T.provider_pay)},{k:'رسوم ومخصصات',v:fmt(T.fees_and_provisions)},{k:'مصاريف مباشرة',v:fmt(T.direct_costs)},
      {k:'المساهمة قبل المصاريف العامة',v:fmt(T.contribution_before_overhead)},{k:'مصاريف عامة موزعة على الطلبات',v:fmt(T.overhead_absorbed)},{k:'المساهمة بعد المصاريف الموزعة',v:fmt(T.contribution_after_absorbed_overhead)},
      {k:'المصاريف العامة الشهرية كاملة',v:fmt(T.overhead_total)},{k:'مصاريف عامة غير موزعة (طاقة غير مباعة)',v:fmt(T.unabsorbed_overhead)},{k:'النتيجة التشغيلية بعد كل المصاريف',v:fmt(T.operating_result)},
      {k:'الهامش بعد كل المصاريف',v:pct(T.margin_after_all_overhead)},{k:'طلبات مسلّمة بلا أجر معتمد',v:fmt(T.delivered_orders_without_approved_pay)}])
   +`<h3>حسب المقدّم</h3>`
   +table([['provider_name','المقدّم'],['delivered_orders','مسلّمة',fmt],['eligible_orders','مؤهلة للأجر',fmt],['sales','المبيعات',fmt],['provider_pay','الأجر المستحق',fmt],['contribution','المساهمة',fmt]],r.providers||[])
   +`<h3>تفصيل الطلبات</h3>`
   +table([['order_id','الطلب'],['delivered_at','التسليم'],['provider_name','المقدّم'],['service_or_level','الخدمة/المستوى'],['status','الحالة'],['quantity','الكمية',fmt],['value','القيمة',fmt],['approved_rate','الأجر المعتمد',fmt],
      ['provider_pay','الأجر المستحق',fmt],['fees_and_provisions','رسوم ومخصصات',fmt],['direct_costs','مباشرة',fmt],['overhead_absorbed','عامة موزعة',fmt],['contribution','المساهمة',fmt],['contribution_margin','الهامش',pct],['execution_no','رقم التنفيذ'],['eligibility','الاستحقاق']],r.orders||[])
   +`<p class="note">${esc(r.note||'')}</p>`;
}
async function renderMovPending(kind){
  const b=$(kind==='client'?'#c_mov':'#p_mov'); if(!b) return; const rows=await (kind==='client'?api.cMovPending():api.pMovPending());
  b.innerHTML=`<h3>حركات مالية بانتظار موافقتك</h3><p class="note">الاسترداد والتعويض وتعديل الفاتورة وتعديل الأجر والإنجاز الجزئي وتغيير النطاق لا تُعتمد إلا بموافقة المقدم والعميل معاً.</p>`
   +table([['movement_id','الحركة'],['order_id','الطلب'],['movement_type','النوع'],['amount','المبلغ',fmt],['notes','ملاحظات'],['my_approved','موافقتي',x=>x?'تمت':'لم تتم']],rows||[],
     x=>`<button class="sm" data-action="movdecide" data-kind="${kind}" data-ok="1" data-id="${esc(x.movement_id)}">موافقة</button> <button class="sm gray" data-action="movdecide" data-kind="${kind}" data-ok="0" data-id="${esc(x.movement_id)}">رفض</button>`);
}
async function controlsView(v){
  v.innerHTML=`<div class="card"><h2>الضوابط التشغيلية</h2><label>الشهر</label><input id="ct_month" type="month" value="${monthNow()}"><button class="go" data-action="loadcontrols">تحميل</button></div><div id="ct_result"></div>`;
  await loadControls();
}
async function loadControls(){
  const m=$('#ct_month')&&$('#ct_month').value; if(!m) return; const r=await api.controls(m+'-01'); const b=$('#ct_result'); if(!b) return; const P=r.policy||{}, C=r.closing||{};
  const yn=x=>x?'نعم':'لا';
  b.innerHTML=`<div class="card"><h3>سياسة التشغيل</h3><p class="note">قرارات تشغيلية افتراضية. التغيير يسري على الحجوزات والإتاحة وتسليم الطلبات الجديدة.</p>
    <label>الحد الأقصى لساعات العمل اليومية للمقدم</label><input id="pl_max" type="number" min="1" max="24" step="any" value="${esc(P.max_daily_hours)}">
    <label>مهلة الإلغاء المجاني قبل الموعد (ساعات)</label><input id="pl_free" type="number" min="0" max="720" step="any" value="${esc(P.free_cancel_hours)}">
    <label><input id="pl_rb" type="checkbox"${P.require_booking_hourly?' checked':''}> الطلب بالساعة يلزمه حجز منفذ قبل التسليم</label>
    <label><input id="pl_rp" type="checkbox"${P.require_payment_hourly?' checked':''}> تسجيل الدفع شرط لتسليم الطلب بالساعة</label>
    <button class="go" data-action="ctlpolicy">حفظ السياسة</button></div>`
   +`<div class="card"><h3>أجور بانتظار الاعتماد</h3>`
   +table([['provider_name','المقدم'],['service_or_level','الخدمة/المستوى'],['pricing_type','النوع'],['proposed_pay','الأجر المقترح',fmt],['adjust_type','التعديل'],['adjust_pct','نسبته',pct],['admin_approved','الأجر معتمد',yn],['adjustment_approved','التعديل معتمد',yn]],r.rates_pending||[],
      x=>`<button class="sm" data-action="ctlrate" data-op="a" data-p="${esc(x.provider_name)}" data-s="${esc(x.service_or_level)}">اعتماد الأجر</button> <button class="sm" data-action="ctlrate" data-op="ab" data-p="${esc(x.provider_name)}" data-s="${esc(x.service_or_level)}">اعتماد مع التعديل</button> <button class="sm gray" data-action="ctlrate" data-op="r" data-p="${esc(x.provider_name)}" data-s="${esc(x.service_or_level)}">رفض</button>`)+`</div>`
   +`<div class="card"><h3>وقت إضافي بانتظار الاعتماد</h3><label>مرجع الاعتماد (إلزامي عند الاعتماد)</label><input id="ot_ref"><label><input id="ot_bill" type="checkbox"> حمّل العميل الوقت الإضافي في الفوترة</label>`
   +table([['booking_id','الحجز'],['order_id','الطلب'],['provider_name','المقدم'],['booked_minutes','المحجوز (دقيقة)',fmt],['actual_minutes','المعتمد (دقيقة)',fmt],['pending_minutes','الزائد المعلق (دقيقة)',fmt]],r.overtime_pending||[],
      x=>`<button class="sm" data-action="ctlot" data-ok="1" data-id="${esc(x.booking_id)}">اعتماد</button> <button class="sm gray" data-action="ctlot" data-ok="0" data-id="${esc(x.booking_id)}">رفض</button>`)+`</div>`
   +`<div class="card"><h3>دفعات حجوزات بالساعة غير مسجلة</h3><p class="note">لا يُسلَّم طلب بالساعة قبل تسجيل الدفع بمرجع العملية (إن كانت السياسة مفعّلة). العميل لا يسجل الدفع بنفسه.</p><label>مرجع عملية الدفع</label><input id="pay_ref">`
   +table([['booking_id','الحجز'],['order_id','الطلب'],['provider_name','المقدم'],['status','حالة الحجز'],['payment_status','حالة الدفع']],r.payments_pending||[],
      x=>`<button class="sm" data-action="ctlpay" data-id="${esc(x.booking_id)}">تسجيل كمدفوع</button>`)+`</div>`
   +`<div class="card"><h3>حركات مالية مفتوحة</h3><label>مرجع التحويل الخارجي (للتنفيذ)</label><input id="mov_ref"><label>ملاحظة</label><input id="mov_note">`
   +table([['movement_id','الحركة'],['reference_code','المرجع'],['order_id','الطلب'],['movement_type','النوع'],['amount','المبلغ',fmt],['status','الحالة'],['needs_both','تحتاج الطرفين',yn],['provider_approved','المقدم وافق',yn],['client_approved','العميل وافق',yn]],r.movements_open||[],
      x=>(x.status==='معلق'?`<button class="sm" data-action="ctlmov" data-op="approve" data-id="${esc(x.movement_id)}">اعتماد</button> <button class="sm gray" data-action="ctlmov" data-op="reject" data-id="${esc(x.movement_id)}">رفض</button> `:'')
        +(x.status==='معتمد'?`<button class="sm" data-action="ctlmov" data-op="exec" data-id="${esc(x.movement_id)}">تنفيذ</button> `:'')
        +`<button class="sm gray" data-action="ctlmov" data-op="cancel" data-id="${esc(x.movement_id)}">إلغاء</button>`)+`</div>`
   +`<div class="card"><h3>إغلاق الشهر</h3>`
   +(C.ok?`<div class="flash s" role="status">لا موانع: يمكن إقفال ${esc(C.month)}</div>`:`<div class="flash e" role="alert">موانع الإقفال في ${esc(C.month)}</div>`+table([['type','المانع'],['count','العدد',fmt],['detail','التفاصيل']],C.blockers||[]))
   +`<p class="note">الشهر المقفل يمنع تعديل الطلبات المسلّمة وإضافة أو تعديل الحركات المالية بتاريخ فيه.</p>
     <label>ملاحظات الإقفال</label><input id="close_notes"><button class="go" data-action="ctlclose">إقفال الشهر</button>
     <label>سبب إعادة الفتح (5 أحرف على الأقل)</label><input id="reopen_reason"><button class="sm gray" data-action="ctlreopen">إعادة فتح الشهر</button>`
   +table([['month','الشهر'],['is_closed','مقفل',yn],['closed_at','تاريخ الإقفال',x=>x?String(x).slice(0,16).replace('T',' '):''],['reopen_reason','سبب إعادة الفتح']],r.closings||[])+`</div>`
   +`<div class="card"><h3>عدم الحضور وحالات الطلب</h3><label>رقم الحجز</label><input id="ns_booking" type="number" min="1" step="1"><label>الطرف الذي لم يحضر</label><select id="ns_party"><option>العميل</option><option>المقدم</option></select><label>ملاحظة</label><input id="ns_note"><button class="go" data-action="ctlnoshow">تسجيل عدم الحضور</button>
     <label>رقم الطلب</label><input id="os_order"><label>الحالة الجديدة</label><select id="os_status"><option>منفذ جزئي</option><option>عدم حضور</option><option>ملغى</option></select><button class="go" data-action="ctlorderstatus">تغيير حالة الطلب</button>
     <p class="note">«منفذ جزئي» و«عدم حضور» لا يولّدان أجراً آلياً؛ التسوية عبر حركة مالية بموافقة الطرفين.</p></div>`;
}
async function breakEvenView(v){
  v.innerHTML=`<div class="card"><h2>نقطة التعادل وحساسية الاستغلال</h2><label>الشهر</label><input id="b_month" type="month" value="${monthNow()}"><label>سعر الساعة البديل (اختياري، والأفضل أن يكون من مبيعاتك الفعلية)</label><input id="b_alt" type="number" min="0" step="any"><button class="go" data-action="loadbe">تحميل</button><div id="b_result"></div></div>`;
  await loadBE();
}
async function loadBE(){
  const m=$('#b_month')&&$('#b_month').value; if(!m) return; const alt=num($('#b_alt')&&$('#b_alt').value); const r=await api.breakEven(m+'-01',alt); const b=$('#b_result'); if(!b) return;
  const grid=(r.sensitivity||[]).map(x=>x.utilization);
  b.innerHTML=`<div class="flash ${r.sample_status==='مكتملة مبدئياً'?'s':'e'}" role="status">عينة الشهر: ${esc(r.sample_status)}${r.incomplete_delivered_orders>0?` (طلبات مسلّمة ناقصة الأجر أو الوقت: ${esc(r.incomplete_delivered_orders)})`:''}</div>`
   +`<p><b>الحالة عند الاستغلال المخطط:</b> ${esc(r.status)}<br><b>الحالة عند الاستغلال الفعلي:</b> ${esc(r.status_at_actual_utilization||'لا توجد بيانات')}</p>`
   +table([['k','المؤشر'],['v','القيمة']],[
      {k:'الساعات المعروضة شهرياً',v:fmt(r.offered_hours)},{k:'نسبة البيع المخططة',v:pct(r.planned_utilization)},
      {k:'نسبة البيع اللازمة للتعادل',v:pct(r.breakeven_utilization)},{k:'نسبة البيع اللازمة مع الهامش المستهدف',v:pct(r.breakeven_utilization_with_margin)},
      {k:'سعر التعادل للساعة عند الاستغلال المخطط',v:fmt(r.breakeven_price_per_hour)},{k:'هامش الأمان (نقاط)',v:pct(r.safety_margin)},
      {k:'نسبة التكاليف المتغيرة من البيع',v:pct(r.variable_cost_pct)},{k:'سعر الساعة المستخدم',v:fmt(r.price_per_hour_used)},{k:'مصدر سعر الساعة',v:r.price_source}])
   +`<h3>حساسية الاستغلال</h3>`
   +table([['utilization','الاستغلال',pct],['billable_hours','ساعات مفوترة',fmt],['cost_per_hour','تكلفة الساعة المفوترة',fmt],['breakeven_price','سعر التعادل للساعة',fmt],['target_margin_price','سعر الساعة بالهامش المستهدف',fmt],['monthly_profit','ربح/خسارة شهرية',fmt],['verdict','الحكم']],r.sensitivity||[])
   +`<h3>المصاريف الثابتة لو حملها مستوى واحد وحده</h3><p class="note">كما في المصنف: المصاريف الثابتة ÷ (عدد مقدمي المستوى × ساعاتهم × الاستغلال × (1 − المتغير)). للمقارنة بين المستويات فقط.</p>`
   +table([['skill_level','المستوى']].concat(grid.map((u,i)=>['v'+i,pct(u),fmt])),(r.by_level||[]).map(l=>{const o={skill_level:l.skill_level};(l.values||[]).forEach((x,i)=>o['v'+i]=x);return o;}))
   +`<p class="note">${esc(r.note||'')}</p>`;
}
async function configView(v){
  v.innerHTML=`<div class="card"><h2>فحص الإعدادات والنسخ الاحتياطي</h2>
   <p class="note">الفحص يقارن الإعدادات بقيم المصنف الأساسية ويبحث عن تناقضات. النسخ والاستعادة لا تمس الطلبات ولا الحسابات ولا أجور المقدمين.</p>
   <button class="go" data-action="loadcfg">تحديث الفحص</button><div id="c_diff"></div></div>
   <div class="card"><h3>نسخة احتياطية قبل أي تجربة</h3><label>اسم النسخة</label><input id="c_label" value="قبل التعديل"><button class="go" data-action="cfgbackup">أنشئ نسخة الآن</button><div id="c_list"></div></div>
   <div class="card"><h3>المصاريف العامة الشهرية</h3><p class="note">أدخل البنود الحقيقية فقط. من هذه البنود ومن طاقة المقدمين تُحسب المصاريف العامة وساعات البيع المتوقعة تلقائياً، ولا يوجد رقم ثابت يُدخَل يدوياً.</p><div id="oh_box"></div></div>`;
  await loadCfg();
}
async function loadCfg(){
  const [d,l,c]=await Promise.all([api.cfgDiff(),api.cfgBackups(),api.costsStatus()]); renderOverhead(c);
  const bd=$('#c_diff'),bl=$('#c_list'); if(!bd||!bl) return;
  bd.innerHTML=`<h3>اختلافات الإعدادات عن الأساس</h3>`+table([['field','الحقل'],['live','الحالي'],['baseline','الأساسي']],(d.settings_differences||[]).map(x=>({field:x.field,live:String(x.live),baseline:String(x.baseline)})))
   +`<h3>ملاحظات الفحص</h3>`+table([['severity','الأهمية'],['where','المكان'],['what','التفاصيل']],d.issues||[])+`<p class="note">${esc(d.baseline_note||'')}</p>`;
  bl.innerHTML=`<h3>النسخ المحفوظة</h3>`+table([['backup_id','الرقم'],['label','الاسم'],['taken_at','التاريخ',x=>String(x).slice(0,16).replace('T',' ')],['services','الخدمات']],l||[],x=>`<button class="sm gray" data-action="cfgrestore" data-id="${esc(x.backup_id)}">استعادة</button>`);
}
const ACT={
  async login(){const r=await sb.auth.signInWithPassword({email:$('#a_email').value.trim(),password:$('#a_pass').value}); if(r.error) throw new Error('بيانات الدخول غير صحيحة'); await start({client:sb});},
  async signup(){const r=await sb.auth.signUp({email:$('#a_email').value.trim(),password:$('#a_pass').value}); if(r.error) throw new Error(r.error.message);
    flash('تم إنشاء الحساب. إن طلب منك Supabase تأكيد البريد فافتح رسالة التأكيد ثم ادخل.',true);},
  async logout(){await sb.auth.signOut(); me={email:null,role:null}; renderAuth();},
  quote:doQuote, aquote:doAQuote,
  async loadbudget(){await loadBudget();},
  async loadcontrols(){await loadControls();},
  async execbooking(el){await api.bookingExecute(Number(el.dataset.id)); flash('سُجّل تنفيذ الحجز',true); await view();},
  async cancelbooking(el){ if(!confirm('إلغاء هذا الحجز؟ إن كان قريباً من الموعد فسيُسجَّل كإلغاء متأخر.')) return; const r=await api.bookingCancel(Number(el.dataset.id),null); flash(r&&r.late_cancel?'أُلغي الحجز (إلغاء متأخر'+(r.advice?': '+r.advice:'')+')':'أُلغي الحجز',true); await view();},
  async movdecide(el){const ok=el.dataset.ok==='1',id=Number(el.dataset.id); await (el.dataset.kind==='client'?api.cMovDecide(id,ok):api.pMovDecide(id,ok)); flash(ok?'سُجّلت موافقتك':'سُجّل رفضك',true); await renderMovPending(el.dataset.kind);},
  async ctlpolicy(){const max=num($('#pl_max').value),fr=num($('#pl_free').value); if(max==null||max<=0||max>24) throw new Error('الحد اليومي بين 1 و24 ساعة'); if(fr==null||fr<0||fr>720) throw new Error('مهلة الإلغاء بين 0 و720 ساعة');
    await api.setPolicy({max,reqBooking:$('#pl_rb').checked,reqPay:$('#pl_rp').checked,freeCancel:fr}); flash('تم حفظ سياسة التشغيل',true); await loadControls();},
  async ctlot(el){const ok=el.dataset.ok==='1'; const ref=($('#ot_ref').value||'').trim(); if(ok&&!ref) throw new Error('اكتب مرجع الاعتماد'); await api.decideOvertime(Number(el.dataset.id),ok,ref||null,$('#ot_bill').checked); flash(ok?'تم اعتماد الوقت الإضافي':'تم رفض الوقت الإضافي',true); await loadControls();},
  async ctlpay(el){const ref=($('#pay_ref').value||'').trim(); if(!ref) throw new Error('اكتب مرجع عملية الدفع'); await api.setPayment(Number(el.dataset.id),'مدفوع',ref); flash('سُجّل الدفع',true); await loadControls();},
  async ctlmov(el){const id=Number(el.dataset.id),op=el.dataset.op,ext=($('#mov_ref').value||'').trim(),note=($('#mov_note').value||'').trim();
    if(op==='approve') await api.movApprove(id,true,note); else if(op==='reject') await api.movApprove(id,false,note);
    else if(op==='exec'){ if(!ext) throw new Error('اكتب مرجع التحويل الخارجي'); await api.movExecute(id,ext); }
    else if(op==='cancel'){ if(!confirm('إلغاء هذه الحركة؟')) return; await api.movCancel(id,note); }
    flash('تم تنفيذ الإجراء',true); await loadControls();},
  async ctlrate(el){const op=el.dataset.op; await api.approveRate(el.dataset.p,el.dataset.s,op!=='r',op==='ab'); flash(op==='r'?'تم رفض الأجر':'تم اعتماد الأجر',true); await loadControls();},
  async ctlclose(){const r=await api.closeMonth($('#ct_month').value+'-01',($('#close_notes').value||'').trim()||null); flash('تم إقفال الشهر '+r.month,true); await loadControls();},
  async ctlreopen(){const reason=($('#reopen_reason').value||'').trim(); if(reason.length<5) throw new Error('اكتب سبب إعادة الفتح (5 أحرف على الأقل)'); const r=await api.reopenMonth($('#ct_month').value+'-01',reason); flash('أُعيد فتح الشهر '+r.month,true); await loadControls();},
  async ctlnoshow(){const id=num($('#ns_booking').value); if(id==null||!Number.isInteger(id)||id<=0) throw new Error('اكتب رقم الحجز'); await api.noShow(id,$('#ns_party').value,($('#ns_note').value||'').trim()||null); flash('سُجّل عدم الحضور',true); await loadControls();},
  async ctlorderstatus(){const o=($('#os_order').value||'').trim(); if(!o) throw new Error('اكتب رقم الطلب'); await api.setOrderStatus(o,$('#os_status').value,null); flash('تم تغيير حالة الطلب',true); await loadControls();},
  async loadstatement(){await loadStatement();},
  async ohsave(){const n=Number($('#oh_n').value)||0; const items=[];
    for(let i=0;i<n;i++){const l=($('#oh_l'+i).value||'').trim(), araw=$('#oh_a'+i).value; if(l===''&&araw==='') continue;
      if(l==='') throw new Error('اكتب اسم البند رقم '+(i+1)); const a=num(araw); if(a==null||a<0) throw new Error('اكتب مبلغاً غير سالب للبند «'+l+'»'); items.push({label:l,monthly_amount:a});}
    if(!items.length) throw new Error('أدخل بنداً واحداً على الأقل'); const r=await api.overheadSave(items); flash(r.ready?'تم الحفظ والمصاريف العامة جاهزة':'تم الحفظ لكن التسعير غير جاهز بعد: '+(r.reasons||[]).join('، '),!!r.ready); await loadCfg();},
  async cfsave(){const g2=id=>$('#'+id).value; const pay=num(g2('cf_pay')); const sales=[1,2,3,4,5,6].map(i=>num(g2('cf_s'+i)));
    if(num(g2('cf_open'))==null) throw new Error('اكتب الرصيد الافتتاحي'); if(sales.some(x=>x==null||x<0)) throw new Error('اكتب مبيعات الأشهر الستة، أرقاماً غير سالبة'); if(pay!=null&&(pay<0||pay>100)) throw new Error('نسبة الأجر بين 0 و100');
    const d=await api.cashflowSave({opening:num(g2('cf_open')),lag:Number(g2('cf_lag')),pay:pay==null?null:pay/100,sales}); cache.cf=d; renderCashflow(d); flash('تم حفظ خطة التدفق النقدي',true);},
  async capsave(){const g2=id=>$('#'+id).value; const h=num(g2('cap_head')),hr=num(g2('cap_hours')),u=num(g2('cap_util'));
    if(h==null||h<0||!Number.isInteger(h)) throw new Error('عدد المقدمين رقم صحيح غير سالب'); if(hr==null||hr<0||hr>744) throw new Error('الساعات الشهرية بين 0 و744'); if(u==null||u<0||u>100) throw new Error('الاستغلال بين 0 و100');
    await api.capacitySave({level:g2('cap_level'),head:h,hours:hr,util:u/100}); flash('تم حفظ طاقة '+g2('cap_level'),true); await loadUtil();},
  async loadutil(){await loadUtil();}, async loadbe(){await loadBE();}, async loadcfg(){await loadCfg();},
  async cfgbackup(){const id=await api.cfgBackup($('#c_label').value); flash('تم إنشاء النسخة رقم '+id,true); await loadCfg();},
  async cfgrestore(el){ if(!confirm('سيتم استبدال الإعدادات والخدمات والأسئلة بمحتوى النسخة رقم '+el.dataset.id+'. تؤخذ نسخة تلقائية قبل الاستعادة. هل تتابع؟')) return; const r=await api.cfgRestore(Number(el.dataset.id)); flash('تمت الاستعادة. نسخة الأمان رقم '+r.safety_backup,true); await loadCfg(); },
  async accept(el){const id=await api.accept(el.dataset.rid); $('#q_result').innerHTML=`<div class="card ok">تم إنشاء طلبك رقم ${esc(id)}. سنتواصل معك لتنسيق الدفع والتنفيذ.</div>`;},
  async report(el){const m=num($('#t_'+el.dataset.id).value); if(!m||m<=0) throw new Error('اكتب عدد الدقائق الفعلية'); await api.reportTime(el.dataset.id,m,0); flash('تم تسجيل الوقت',true);},
  async logtime(el){const m=num($('#t_'+el.dataset.id).value); if(!m||m<=0) throw new Error('اكتب دقائق الفترة'); await api.logWork(el.dataset.id,m,'تسجيل من واجهة مقدم الخدمة'); flash('تم تسجيل الفترة وتحديث إجمالي الوقت',true); await view();},
  async deliverable(el){const path=prompt('مسار الملف داخل bucket خاص في Supabase Storage (ارفع الملف أولاً):');if(!path)return;const name=prompt('اسم الملف الظاهر:')||path.split('/').pop();await api.addDeliverable({order:el.dataset.id,path,name,note:''});flash('تم ربط التسليم بالطلب؛ تحقق من صلاحيات bucket الخاص قبل مشاركة رابط الملف',true);},
  async saveavailability(){await api.availabilitySave({type:$('#av_type').value,name:$('#av_name').value,weekday:Number($('#av_day').value),start:$('#av_start').value,end:$('#av_end').value,timezone:$('#av_tz').value});flash('تم حفظ نافذة الإتاحة',true);await view();},
  async removeavailability(el){await api.availabilityRemove(Number(el.dataset.id));flash('تم إيقاف نافذة الإتاحة',true);await view();},
  async createbooking(){const o=$('#b_order').value.trim(),s=$('#b_start').value,e=$('#b_end').value;if(!o||!s||!e)throw new Error('أكمل بيانات الموعد');const id=await api.createBooking({order:o,start:new Date(s).toISOString(),end:new Date(e).toISOString(),timezone:$('#b_tz').value});flash('أُرسل طلب الحجز رقم '+id,true);await view();},
  async bookingaccept(el){await api.bookingDecide(Number(el.dataset.id),true,'مقبول');flash('تم قبول الحجز',true);await view();},
  async bookingdecline(el){await api.bookingDecide(Number(el.dataset.id),false,'غير متاح');flash('تم رفض الحجز',true);await view();},
  async confirmbooking(el){await api.bookingConfirm(Number(el.dataset.id),false);flash('تم تأكيد الحجز',true);await view();},
  async saveprofile(){await api.profileSave({bio:$('#pf_bio').value,portfolio_url:$('#pf_portfolio').value,timezone:$('#pf_tz').value});flash('تم حفظ الملف المهني',true);},
  async saveskill(){const skill=$('#sk_name').value.trim(),years=num($('#sk_years').value)||0;if(!skill)throw new Error('اكتب اسم المهارة');await api.skillSave({skill,years});flash('أضيفت المهارة بانتظار اعتماد الإدارة',true);await view();},
  async loadfinance(){await loadFinanceReport();},
  async savemovement(){const amount=num($('#fm_amount').value);if(amount==null||amount<0)throw new Error('اكتب مبلغاً صحيحاً');await api.recordMovement({reference:$('#fm_ref').value.trim(),order:$('#fm_order').value.trim(),type:$('#fm_type').value,amount,date:$('#fm_date').value,status:'معلق',beneficiary:$('#fm_beneficiary').value,external:$('#fm_external').value,notes:$('#fm_notes').value});flash('سُجلت الحركة بانتظار اعتماد المدير',true);await loadFinanceReport();},
  async approvemovement(el){await api.approveMovement(Number(el.dataset.id),true,'اعتماد من الإدارة');flash('تم اعتماد الحركة',true);await loadFinanceReport();},
  async saverate(){const name=$('#r_name').value; const type=(cache.levelNames||[]).includes(name)?'بالساعة':'بالوحدة'; const pay=num($('#r_pay').value); if(!pay||pay<=0) throw new Error('اكتب الأجر');
    await api.upsertRate({name,type,pay,adjust:$('#r_adj').value,pct:num($('#r_pct').value)||0}); flash('حُفظ الاقتراح وهو بانتظار الاعتماد',true); await view();},
  async savespecial(){const min=num($('#s_min').value); if(!min||min<=0) throw new Error('اكتب الحد الأدنى'); await api.upsertSpecial({name:$('#s_name').value,min,reason:$('#s_reason').value}); flash('حُفظ الاقتراح وهو بانتظار الاعتماد',true); await view();},
  async apprate(el){await api.approveRate(el.dataset.p,el.dataset.n); flash('تم الاعتماد',true); await view();},
  async appspecial(el){await api.approveSpecial(el.dataset.p,el.dataset.n); flash('تم الاعتماد',true); await view();},
  async approveskill(el){await api.approveSkill(el.dataset.p,el.dataset.s);flash('تم اعتماد المهارة',true);await view();},
  async saveorder(el){const id=el.dataset.id; const st=$('#os_'+id).value; const av=num($('#ov_'+id).value); const patch={status:st,approved_value:av};
    if(st==='مسلّم') patch.delivered_at=new Date().toISOString().slice(0,10); await api.updateOrder(id,patch); flash('تم الحفظ',true);},
  async setrole(){await api.setRole($('#u_email').value.trim(),$('#u_role').value); flash('تم تغيير الدور',true);},
  async linkprov(){await api.linkProvider($('#l_prov').value,$('#l_email').value.trim()); flash('تم الربط وصار المستخدم مقدّماً',true);}
};
async function onClick(e){
  const t=e.target.closest('[data-tab]'); if(t){tab=t.dataset.tab; shell(); const b=$('nav button.on'); if(b) b.focus(); return;}
  const a=e.target.closest('[data-action]'); if(!a) return;
  try{flash('');await ACT[a.dataset.action](a);}catch(err){flash(err.message,false);}
}
async function onChange(e){
  try{ if(e.target.id==='q_type'||e.target.id==='q_level') syncType(); if(e.target.id==='q_service') await loadQuestions(); if(e.target.id==='cap_level') fillCap(); if(e.target.id==='av_type'){const list=e.target.value==='بالساعة'?cache.avLevels:cache.avSvcs;const key=e.target.value==='بالساعة'?'skill_level':'service_name';$('#av_name').innerHTML=(list||[]).map(x=>`<option>${esc(x[key])}</option>`).join('');} }catch(err){flash(err.message,false);}
}
g.App={start};
})(typeof window!=='undefined'?window:this);

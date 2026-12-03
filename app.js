(function(g){
const $=(s,r)=>(r||document).querySelector(s);
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const fmt=n=>(n==null||n==='')?'':Number(n).toLocaleString('en-US',{maximumFractionDigits:2});
const num=v=>(v===''||v==null)?null:Number(v);
let sb,api,root,tab=null,me={email:null,role:null},cache={};
const TABS={client:[['quote','طلب جديد'],['orders','طلباتي'],['bookings','الحجوزات']],
  provider:[['porders','طلباتي'],['rates','أسعاري'],['special','حدّي الخاص'],['availability','الإتاحة'],['pbookings','الحجوزات'],['profile','ملفي']],
  admin:[['approvals','الاعتمادات'],['aorders','الطلبات'],['atest','اختبار تسعير'],['users','المستخدمون'],['finance','المالية']]};
const LABELS={status:'الحالة',price:'السعر المقترح',effective_floor:'الحد الأدنى الفعلي',system_floor:'حد النظام',assigned:'المقدّم المُسند',provider_pay:'أجر المقدّم للطلب',
  unit_pay:'أجر الوحدة/الساعة',cost_before_rates:'التكلفة قبل النسب',total_minutes:'إجمالي الدقائق',raw_minutes:'الدقائق قبل المعايرة',calibration:'معامل المعايرة',
  qualified_providers:'المقدّمون المؤهلون',eligible_in_budget:'المؤهلون ضمن الميزانية',margin:'هامش الربح',time_tolerance:'تحمّل زيادة الوقت',missing_fields:'حقول ناقصة',
  scope_text:'نطاق الخدمة',unusual_answers:'إجابات غير معتادة',confidence:'درجة الثقة',mode:'وضع الإسناد',market:'مرجع السوق',budget:'الميزانية',tax_rate:'نسبة الضريبة'};
const flash=(t,ok)=>{const f=$('#flash');if(f)f.innerHTML=t?`<div class="flash ${ok?'s':'e'}">${esc(t)}</div>`:'';};
const table=(cols,rows,extra)=>`<table><tr>${cols.map(c=>`<th>${esc(c[1])}</th>`).join('')}${extra?'<th></th>':''}</tr>`+
  (rows.length?rows.map(r=>`<tr>${cols.map(c=>`<td>${esc(c[2]?c[2](r[c[0]],r):r[c[0]])}</td>`).join('')}${extra?`<td>${extra(r)}</td>`:''}</tr>`).join(''):`<tr><td colspan="${cols.length+(extra?1:0)}">لا توجد بيانات</td></tr>`)+'</table>';

async function start(opts){
  opts=opts||{}; root=document.getElementById('app');
  if(!opts.client){
    if(!g.supabase||!g.APP_CONFIG||/ضع/.test(g.APP_CONFIG.SUPABASE_URL)){root.innerHTML='<div class="card"><b>الموقع غير مُعدّ بعد.</b><p>افتح ملف config.js والصق رابط مشروعك والمفتاح العام (anon) من Supabase.</p></div>';return;}
    sb=g.supabase.createClient(g.APP_CONFIG.SUPABASE_URL,g.APP_CONFIG.SUPABASE_ANON_KEY);
  } else sb=opts.client;
  api=g.makeApi(sb); root.onclick=onClick; root.onchange=onChange;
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
  root.innerHTML=`<nav>${tabs.map(t=>`<button data-tab="${t[0]}" class="${t[0]===tab?'on':''}">${t[1]}</button>`).join('')}</nav><div id="flash"></div><div id="view">جارٍ التحميل…</div>`;
  view();
}
async function view(){
  const v=$('#view'); v.innerHTML='جارٍ التحميل…';
  try{ await ({quote:()=>quoteView(false),atest:()=>quoteView(true),orders:ordersView,porders:pordersView,rates:ratesView,special:specialView,approvals:approvalsView,aorders:aordersView,users:usersView,availability:availabilityView,pbookings:providerBookingsView,bookings:clientBookingsView,profile:profileView,finance:financeView})[tab](v); }
  catch(e){ v.innerHTML=''; flash(e.message,false); }
}
async function quoteView(admin){
  const [svcs,levels,provs]=await Promise.all([api.services(),api.hourly(),admin?[]:api.providers()]);
  cache.svcs=svcs; cache.levels=levels;
  const opt=(a,v,t)=>a.map(x=>`<option value="${esc(x[v])}">${esc(x[t||v])}</option>`).join('');
  $('#view').innerHTML=`<div class="card"><h2>${admin?'اختبار تسعير (نتيجة كاملة للمدير)':'طلب جديد'}</h2>
  <label>نوع الطلب</label><select id="q_type"><option>بالخدمة</option><option>بالساعة</option></select>
  <div id="q_sbox"><label>الخدمة</label><select id="q_service">${opt(svcs,'service_name')}</select>
   <label>الكمية <span id="q_unit" class="note"></span></label><input id="q_qty" type="number" min="0" step="any" value="1"><div id="q_questions"></div></div>
  <div id="q_hbox" hidden><label>مستوى الخبرة</label><select id="q_level">${opt(levels,'skill_level')}</select>
   <label>عدد الساعات</label><input id="q_hours" type="number" min="0" step="any" value="2"><div class="note" id="q_minh"></div></div>
  <label>أقصى ميزانية للطلب كله</label><input id="q_budget" type="number" min="0" step="any">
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
  v.innerHTML=`<div class="card"><h2>حجوزاتي</h2>`+table([['booking_id','الحجز'],['order_id','الطلب'],['provider_name','مقدم الخدمة'],['starts_at','البداية',x=>new Date(x).toLocaleString('ar-EG')],['ends_at','النهاية',x=>new Date(x).toLocaleString('ar-EG')],['timezone','المنطقة الزمنية'],['status','الحالة'],['payment_status','الدفع']],rows,
    r=>r.status==='مقبول'?`<button class="sm" data-action="confirmbooking" data-id="${r.booking_id}">تأكيد</button>`:'')+`</div>
    <div class="card"><h3>طلب موعد لطلب قائم</h3><p class="note">أدخل رقم الطلب وتوقيت البداية والنهاية المحليين. المنطقة الزمنية مطلوبة لتجنب اختلاف التوقيت.</p>
    <label>رقم الطلب</label><input id="b_order"><div class="row"><div><label>البداية</label><input id="b_start" type="datetime-local"></div><div><label>النهاية</label><input id="b_end" type="datetime-local"></div></div>
    <label>المنطقة الزمنية</label><input id="b_tz" value="Africa/Cairo"><button class="go" data-action="createbooking">إرسال طلب الحجز</button></div>`;
}
async function providerBookingsView(v){const rows=await api.providerBookings();
  v.innerHTML=`<div class="card"><h2>طلبات الحجز</h2>`+table([['booking_id','الحجز'],['order_id','الطلب'],['starts_at','البداية',x=>new Date(x).toLocaleString('ar-EG')],['ends_at','النهاية',x=>new Date(x).toLocaleString('ar-EG')],['timezone','المنطقة الزمنية'],['status','الحالة'],['payment_status','الدفع']],rows,
    r=>r.status==='بانتظار رد المقدم'?`<button class="sm" data-action="bookingaccept" data-id="${r.booking_id}">قبول</button> <button class="sm gray" data-action="bookingdecline" data-id="${r.booking_id}">رفض</button>`:'')+`</div>`;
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
const ACT={
  async login(){const r=await sb.auth.signInWithPassword({email:$('#a_email').value.trim(),password:$('#a_pass').value}); if(r.error) throw new Error('بيانات الدخول غير صحيحة'); await start({client:sb});},
  async signup(){const r=await sb.auth.signUp({email:$('#a_email').value.trim(),password:$('#a_pass').value}); if(r.error) throw new Error(r.error.message);
    flash('تم إنشاء الحساب. إن طلب منك Supabase تأكيد البريد فافتح رسالة التأكيد ثم ادخل.',true);},
  async logout(){await sb.auth.signOut(); me={email:null,role:null}; renderAuth();},
  quote:doQuote, aquote:doAQuote,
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
  const t=e.target.closest('[data-tab]'); if(t){tab=t.dataset.tab; shell(); return;}
  const a=e.target.closest('[data-action]'); if(!a) return;
  try{flash('');await ACT[a.dataset.action](a);}catch(err){flash(err.message,false);}
}
async function onChange(e){
  try{ if(e.target.id==='q_type'||e.target.id==='q_level') syncType(); if(e.target.id==='q_service') await loadQuestions(); if(e.target.id==='av_type'){const list=e.target.value==='بالساعة'?cache.avLevels:cache.avSvcs;const key=e.target.value==='بالساعة'?'skill_level':'service_name';$('#av_name').innerHTML=(list||[]).map(x=>`<option>${esc(x[key])}</option>`).join('');} }catch(err){flash(err.message,false);}
}
g.App={start};
})(typeof window!=='undefined'?window:this);

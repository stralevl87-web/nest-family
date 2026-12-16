'use strict';
const $=s=>document.querySelector(s), KEY='nest-v01-data', CFG='nest-v01-config', AUTH='nest-v01-auth';
const owners={a:'Алексей',d:'Диана',g:'Общие'};
function ownerGroup(o){return o==='a'||o==='d'?o:'g'}
const blank=()=>({items:{},queue:{},backup:null});
function read(k,d){try{return JSON.parse(localStorage.getItem(k))??d}catch{return d}}
let diskRaw=null, storageIssue='';
function loadStore(){
 try{
  diskRaw=localStorage.getItem(KEY);if(diskRaw===null)return blank();
  const v=JSON.parse(diskRaw),record=x=>x!==null&&typeof x==='object'&&!Array.isArray(x);
  if(!record(v)||!record(v.items)||!record(v.queue)||(v.backup!=null&&!record(v.backup)))throw Error('invalid store');
  for(const [id,x] of Object.entries(v.items))if(!record(x)||x.id!==id||!['task','event','list','entry'].includes(x.type)||typeof x.title!=='string')throw Error('invalid item');
  for(const [id,q] of Object.entries(v.queue))if(!Object.hasOwn(v.items,id)||!record(q)||!Number.isSafeInteger(q.base)||q.base<0||typeof q.nonce!=='string')throw Error('invalid queue');
  return v;
 }catch(e){storageIssue='Локальные данные не читаются';return blank()}
}
function storageCurrent(){
 if(storageIssue)return false;
 try{if(localStorage.getItem(KEY)!==diskRaw){storageIssue='Данные изменены в другой вкладке';return false}return true}
 catch(e){storageIssue='Локальное хранилище недоступно';return false}
}
function storageWarning(){return storageIssue+'. Закройте другие вкладки и откройте NEST заново. Не очищайте данные Safari.'}
let store=loadStore(), cfg=read(CFG,{}), auth=read(AUTH,null), tab='today', filter='all', listId=null, selected=dateKey(), month=selected.slice(0,7), syncing=false, cloudError='', toastTimer, editing=null;
function dateKey(d=new Date()){return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`}
function fromDate(s){return new Date(s+'T12:00:00')}
function human(s){return s?fromDate(s).toLocaleDateString('ru-RU',{day:'numeric',month:'long'}):'Без срока'}
function esc(s){return String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]))}
function uid(){return crypto.randomUUID?crypto.randomUUID():'10000000-1000-4000-8000-100000000000'.replace(/[018]/g,c=>(Number(c)^crypto.getRandomValues(new Uint8Array(1))[0]&15>>Number(c)/4).toString(16))}
function persist(next){
 if(!storageCurrent()){status();toast(storageWarning());return false}
 try{const raw=JSON.stringify(next);localStorage.setItem(KEY,raw);diskRaw=raw;store=next;return true}
 catch(e){toast('Не удалось сохранить. Освободите место на устройстве.');return false}
}
function toast(s){$('#toast').textContent=s;$('#toast').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('#toast').style.display='none',3200)}
function all(type){return Object.values(store.items).filter(x=>!x.deleted&&(!type||x.type===type)&&(x.type!=='entry'||(store.items[x.parent]?.type==='list'&&!store.items[x.parent].deleted)))}

const repeatLabels={none:'Не повторять',daily:'Каждый день',weekdays:'По будням',weekly:'Каждую неделю',biweekly:'Каждые 2 недели',monthly:'Каждый месяц',yearly:'Каждый год'};
function recurring(x){return !!(x.date&&x.repeat&&x.repeat!=='none'&&Object.hasOwn(repeatLabels,x.repeat))}
function shiftDate(d,n){const t=fromDate(d);t.setDate(t.getDate()+n);return dateKey(t)}
function dayNumber(d){return Date.parse(d+'T00:00:00Z')/86400000}
function occursOn(x,d){
 if(!recurring(x)||d<x.date||(x.repeatUntil&&d>x.repeatUntil))return false;
 const start=fromDate(x.date),cur=fromDate(d),diff=dayNumber(d)-dayNumber(x.date);
 if(!Number.isFinite(diff))return false;
 if(x.repeat==='daily')return true;
 if(x.repeat==='weekdays')return cur.getDay()>=1&&cur.getDay()<=5;
 if(x.repeat==='weekly')return diff%7===0;
 if(x.repeat==='biweekly')return diff%14===0;
 const last=new Date(cur.getFullYear(),cur.getMonth()+1,0).getDate();
 if(cur.getDate()!==Math.min(start.getDate(),last))return false;
 return x.repeat==='monthly'||(x.repeat==='yearly'&&cur.getMonth()===start.getMonth());
}
let calendarView=read('nest-calendar-view','month')==='week'?'week':'month';
function weekStart(d){return shiftDate(d,-((fromDate(d).getDay()+6)%7))}
function weekEnd(d){return shiftDate(weekStart(d),6)}
const reminderOptions=[[0,'В момент начала'],[5,'За 5 минут'],[15,'За 15 минут'],[30,'За 30 минут'],[60,'За 1 час'],[1440,'За сутки']];
function reminderFields(type,x){
 const tz=x.reminderTz||Intl.DateTimeFormat().resolvedOptions().timeZone||'UTC';
 const active=!!(x.reminderTime||x.reminderOffsets?.length);
 const body=type==='task'?field('Время в день задачи','reminderTime','time',x.reminderTime||''):'<div class="option-grid">'+reminderOptions.map(([n,label])=>'<label class="choice"><input type="checkbox" name="reminderOffset" value="'+n+'" '+((x.reminderOffsets||[]).includes(n)?'checked':'')+'>'+label+'</label>').join('')+'</div>';
 return '<details class="editor-section" '+(active?'open':'')+'><summary>Напоминания '+(active?'· включены':'')+'</summary>'+body+'<p class="muted">Часовой пояс: '+esc(tz)+'. Для общих дел — оба родителя. Требуется подключённый сервер и разрешение уведомлений.</p><input type="hidden" name="reminderTz" value="'+esc(tz)+'"></details>';
}
function checklistFields(x){
 const items=Array.isArray(x.subtasks)?x.subtasks:[];
 return '<details class="editor-section" '+(items.length?'open':'')+'><summary>Подзадачи '+(items.length?'· '+items.filter(t=>t.done).length+'/'+items.length:'')+'</summary>'+items.map((t,i)=>'<label class="choice"><input type="checkbox" name="subDone" value="'+i+'" '+(t.done?'checked':'')+'>'+esc(t.title)+'</label>').join('')+'<label for="subtask-text">Список подзадач, одна строка — одна задача</label><textarea name="subtaskText" id="subtask-text" maxlength="3000" placeholder="Добавить подзадачу">'+esc(items.map(t=>t.title).join('\n'))+'</textarea><p class="muted">Для разовых задач. Измените текст или уберите строку, чтобы изменить список.</p></details>';
}
function parseSubtasks(raw,old,done){
 const lines=String(raw||'').split(/\r?\n/).map(t=>t.trim()).filter(Boolean);
 if(lines.length>30||lines.some(t=>t.length>120))throw Error('До 30 подзадач, каждая до 120 символов.');
 if(new Set(lines).size!==lines.length)throw Error('Уберите повторяющиеся названия подзадач.');
 return lines.map(title=>({title,done:done.includes(String(old.findIndex(t=>t.title===title)))}));
}
function searchMatches(q,type='all',owner='all'){
 const terms=q.trim().toLocaleLowerCase('ru').split(/\s+/).filter(Boolean);
 if(!terms.length)return [];
 return all().filter(x=>(type==='all'||x.type===type)&&(owner==='all'||(['task','event'].includes(x.type)?ownerGroup(x.owner):'g')===owner)).filter(x=>terms.every(t=>[x.title,x.notes,owners[ownerGroup(x.owner)],x.date,x.type==='entry'?store.items[x.parent]?.title:'',...(Array.isArray(x.subtasks)?x.subtasks.map(s=>s.title):[])].join(' ').toLocaleLowerCase('ru').includes(t))).sort((a,b)=>(a.title||'').localeCompare(b.title||'','ru'));
}
function search(){
 if(modalBusy||!canDiscard())return;
 modal('Поиск',field('Найти задачу, событие или список','search','search','','autocomplete="off" placeholder="Например, английский"')+'<div class="row search-filters">'+sel('Тип','search-type',{all:'Все',task:'Задачи',event:'События',list:'Списки',entry:'Пункты списков'},'all')+sel('Для кого','search-owner',{all:'Все',...owners},'all')+'</div><div id="search-results"></div>','',()=>{});
 const input=$('#f-search'),results=$('#search-results');
 const update=()=>{
  const found=searchMatches(input.value,$('#f-search-type').value,$('#f-search-owner').value);
  results.innerHTML=input.value.trim()?'<p class="muted">Найдено: '+found.length+'</p>'+found.slice(0,100).map(x=>'<button type="button" class="list-card" data-result="'+esc(x.id)+'"><strong>'+esc(x.title)+'</strong><small>'+esc(({task:'Задача',event:'Событие',list:'Список',entry:'Пункт списка'})[x.type]||'')+(x.date?' · '+esc(human(x.date)):'')+(recurring(x)?' · Серия':'')+(x.done?' · Выполнено':'')+(x.type==='entry'?' · '+esc(store.items[x.parent]?.title||''):'')+'</small></button>').join(''):'<p class="muted">Введите название, имя или часть заметки.</p>';
 };
 input.oninput=update;$('#f-search-type').onchange=update;$('#f-search-owner').onchange=update;
 results.onclick=e=>{const b=e.target.closest('[data-result]');if(!b)return;const x=store.items[b.dataset.result];if(!x||x.deleted){update();return}if(x.type==='list'){close();tab='lists';listId=x.id;render()}else{if(x.type==='entry'){tab='lists';listId=x.parent;render()}edit(x.type,x)}};
 update();input.focus();
}
function instance(x,d){return {...x,date:d,occurrence:d,done:(x.completedDates||[]).includes(d)}}
function visibleItems(type,today){
 return all(type).flatMap(x=>{
  if(!recurring(x))return [x];
  let a,b;
  if(tab==='calendar'){if(calendarView==='week'){a=weekStart(selected);b=weekEnd(selected)}else{a=month+'-01';const t=fromDate(a);b=dateKey(new Date(t.getFullYear(),t.getMonth()+1,0,12))}}
  else if(tab==='today'){a=type==='event'?today:shiftDate(today,-30);b=today}
  else {a=shiftDate(today,-30);b=today}
  const out=[];
  for(let d=a;d<=b;d=shiftDate(d,1)){if(occursOn(x,d))out.push(instance(x,d))}
  if(tab==='tasks'&&type==='task'){
   const first=x.date>today?x.date:today;
   for(let i=0;i<=366;i++){const d=shiftDate(first,i);if(x.repeatUntil&&d>x.repeatUntil)break;if(occursOn(x,d)&&!(x.completedDates||[]).includes(d)){if(!out.some(o=>o.date===d))out.push(instance(x,d));break}}
  }
  return out;
 });
}
function toggleOccurrence(x,d){
 if(!d){return put({...x,done:!x.done})}
 if(!occursOn(x,d)||x.type!=='task')return false;
 const dates=new Set(x.completedDates||[]);
 if(dates.has(d))dates.delete(d);else dates.add(d);
 return put({...x,done:false,completedDates:[...dates].sort()});
}

const PREF_KEY='nest-ui-prefs-v1',SNAP_KEY='nest-local-snapshots-v1';
let prefs=read(PREF_KEY,{theme:'system',compact:false,hideDone:false});
const doneSections=new Map();
function completedOpen(key){return doneSections.has(key)?doneSections.get(key):!prefs.hideDone}
function completedSection(items,key){const open=completedOpen(key);return '<section class="completed-section"><button type="button" class="completed-toggle" data-done-section="'+esc(key)+'" aria-expanded="'+open+'"><span aria-hidden="true">'+(open?'▾':'▸')+'</span> Выполненные · '+items.length+'</button>'+(open?card(items,'Нет выполненных задач'):'')+'</section>'}
function groupedCard(items,key,empty='Пока ничего нет'){const completed=items.filter(x=>x.type==='task'&&x.done);if(!completed.length)return card(items,empty);return card(items.filter(x=>x.type!=='task'||!x.done),empty)+completedSection(completed,key)}
function applyPrefs(){const root=document.documentElement;if(!root)return;root.dataset.theme=['light','dark'].includes(prefs.theme)?prefs.theme:'system';root.dataset.compact=prefs.compact?'yes':'no'}
function savePrefs(p){localStorage.setItem(PREF_KEY,JSON.stringify(p));prefs=p;doneSections.clear();applyPrefs();render()}
function snapshotScope(){return (cfg.account||auth?.email||'local').toLowerCase()}
function snapshots(){const raw=read(SNAP_KEY,[]);return Array.isArray(raw)?raw.filter(x=>x&&x.scope===snapshotScope()&&x.store?.items):[]}
function captureSnapshot(force=false){
 try{
  if(!Object.keys(store.items).length)return false;
  const scope=snapshotScope(),day=dateKey(),raw=read(SNAP_KEY,[]),previous=Array.isArray(raw)?raw:[];
  if(!force&&previous.some(x=>x.scope===scope&&x.day===day))return true;
  const snap={scope,day,at:new Date().toISOString(),store:structuredClone(store)};
  let next=[snap,...previous].slice(0,7);
  while(next.length>1&&JSON.stringify(next).length>750000)next.pop();
  if(JSON.stringify(next).length>750000)return false;
  localStorage.setItem(SNAP_KEY,JSON.stringify(next));return true;
 }catch{return false}
}
function preferences(){
 modal('Внешний вид',sel('Тема','theme',{system:'Как на устройстве',light:'Светлая',dark:'Тёмная'},prefs.theme||'system')+'<label class="choice"><input type="checkbox" name="compact" '+(prefs.compact?'checked':'')+'>Компактные карточки</label><label class="choice"><input type="checkbox" name="hideDone" '+(prefs.hideDone?'checked':'')+'>Сворачивать выполненные задачи</label><p class="muted">По умолчанию скрывает выполненные задачи в разделах «Сегодня», «Задачи» и «Календарь». Нажмите заголовок, чтобы раскрыть их.</p><p class="muted">Настройки действуют только на этом устройстве.</p>','<button class="primary" type="submit">Сохранить</button><button type="button" id="prefs-back">Назад</button>',f=>{savePrefs({theme:f.get('theme'),compact:f.has('compact'),hideDone:f.has('hideDone')});settings()});
 $('#prefs-back').onclick=settings;
}

async function recoveryPlan(raw){
 if(!storageCurrent())throw Error(storageWarning());
 if(syncing)throw Error('Идёт синхронизация. Повторите через несколько секунд.');
 if(cfg.url&&(!auth||!navigator.onLine))throw Error('Для восстановления в семейное облако войдите в аккаунт и подключитесь к интернету.');
 syncing=true;status();
 try{const rows=cfg.url?await rpc('nest_read'):[];return planRecovery(raw,store.items,rows)}
 finally{syncing=false;status()}
}
async function recoveryPreview(raw,serial){
 try{
  const p=await recoveryPlan(raw);
  if(serial!==modalSerial||!$('#modal').open)return;
  const ids=p.items.map(x=>x.id).sort().join(',');
  const counts='<p>Можно добавить: <strong>'+p.items.length+'</strong> · Уже есть: '+p.skipped.existing+' · В корзине: '+p.skipped.deleted+' · Без списка: '+p.skipped.orphan+'</p>';
  modal('Восстановление копии',counts+'<p class="muted">Текущие записи и корзина не перезаписываются. Совпадение определяется по ID, а не названию. Напоминания у восстановленных записей выключены. Используйте только копию вашей семьи.</p>'+p.items.slice(0,30).map(x=>'<div class="item"><div class="body"><strong>'+esc(x.title)+'</strong><small>'+esc(({task:'Задача',event:'Событие',list:'Список',entry:'Пункт списка'})[x.type])+'</small></div></div>').join('')+(p.items.length>30?'<p>И ещё '+(p.items.length-30)+' записей.</p>':'')+(p.items.length?'<label class="choice"><input type="checkbox" name="family-confirm" required>Это копия моей семьи; добавить только отсутствующие записи</label>':''),(p.items.length?'<button type="submit" class="primary">Восстановить</button>':'')+'<button type="button" id="recovery-back">Назад</button>',async data=>{
   if(!data.has('family-confirm'))throw Error('Подтвердите происхождение копии.');
   const startSerial=modalSerial;
   if(syncing)throw Error('Идёт синхронизация. Повторите позже.');
   if(cfg.url&&(!auth||!navigator.onLine))throw Error('Нет подключения к семейному облаку.');
   syncing=true;status();let added=0;
   try{
    const rows=cfg.url?await rpc('nest_read'):[];
    if(startSerial!==modalSerial||!$('#modal').open)return;
    const latest=planRecovery(raw,store.items,rows);
    if(latest.items.map(x=>x.id).sort().join(',')!==ids)throw Error('Состав записей изменился. Вернитесь назад и откройте копию заново.');
    if(!latest.items.length)throw Error('Нет отсутствующих записей.');
    if(Object.keys(store.items).length&&!captureSnapshot(true))throw Error('Не удалось создать защитную копию. Освободите место и повторите.');
    const next=structuredClone(store);
    for(const x of latest.items){next.items[x.id]={...x,rev:0,modified:new Date().toISOString()};if(cfg.url)next.queue[x.id]={base:0,nonce:uid()}}
    if(!persist(next))throw Error('Восстановление не выполнено: недостаточно места.');
    added=latest.items.length;
   }finally{syncing=false;status()}
   if(added){backups();render();toast('Добавлено записей: '+added);sync()}
  });
  $('#recovery-back').onclick=backups;
 }catch(e){if(serial===modalSerial&&$('#modal').open)$('#error').textContent=e.message}
}

function backups(){
 if(storageIssue){modal('Защита локальных данных','<p class="notice">'+esc(storageWarning())+'</p><p>Сохраните исходное содержимое хранилища отдельно. Оно не будет автоматически перезаписано.</p>','<button type="button" id="raw-export">Скачать исходные данные</button><button type="button" id="safe-back">Назад</button>',()=>{});
 $('#raw-export').onclick=()=>{try{const raw=localStorage.getItem(KEY);if(raw===null)throw Error('Нет локального файла');downloadText(raw,'nest-local-original-'+dateKey()+'.json')}catch(e){toast(e.message)}};
 $('#safe-back').onclick=settings;return}
 const list=snapshots();
 modal('Резервные копии','<p class="muted">Локальные снимки перед первым изменением за день. До 7 копий при наличии места. Экспортируйте важные копии отдельно: очистка данных браузера удалит локальные снимки.</p><div class="row"><button type="button" id="snapshot-now">Создать копию</button><button type="button" id="export-current">Экспорт данных</button></div><label for="recovery-file">Восстановить из файла JSON</label><input type="file" id="recovery-file" accept=".json,application/json">'+list.map((x,i)=>'<div class="item"><div class="body"><strong>'+esc(new Date(x.at).toLocaleString('ru-RU'))+'</strong><small>'+Object.keys(x.store.items).length+' записей · '+Object.keys(x.store.queue||{}).length+' в очереди</small></div><button type="button" data-snapshot="'+i+'">Скачать</button><button type="button" data-recover="'+i+'">Восстановить</button></div>').join('')+(list.length?'':'<p class="muted">Снимков пока нет.</p>'),'<button type="button" id="backups-back">Назад</button>',()=>{});
 $('#snapshot-now').onclick=()=>{const ok=captureSnapshot(true);backups();toast(ok?'Копия создана':'Не удалось создать копию: нет данных или места')};
 $('#export-current').onclick=()=>download(store,'nest-backup-'+dateKey()+'.json');
 $('#backups-back').onclick=settings;
 $('#recovery-file').onchange=async e=>{const file=e.target.files?.[0],serial=modalSerial;if(!file)return;try{if(file.size>5*1024*1024)throw Error('Файл больше 5 МБ.');const raw=JSON.parse(await file.text());if(serial===modalSerial)await recoveryPreview(raw,serial)}catch(err){if(serial===modalSerial)$('#error').textContent='Не удалось открыть копию: '+err.message}finally{e.target.value=''}};
 $('#fields').querySelectorAll('[data-recover]').forEach(b=>b.onclick=()=>{const x=list[Number(b.dataset.recover)];if(x)recoveryPreview(x.store,modalSerial)});
 $('#fields').querySelectorAll('[data-snapshot]').forEach(b=>b.onclick=()=>{const x=list[Number(b.dataset.snapshot)];if(x)download(x.store,'nest-snapshot-'+x.at.replace(/[:.]/g,'-')+'.json')});
}
async function notificationHealth(){
 modal('Диагностика уведомлений','<p id="health-state" class="muted">Проверяем облако…</p><div id="health-results"></div>','<button type="button" id="health-back">Назад</button><button type="button" id="health-retry">Обновить</button>',()=>{});
 const state=$('#health-state'),results=$('#health-results');
 $('#health-back').onclick=settings;$('#health-retry').onclick=notificationHealth;
 if(!auth){state.textContent='Войдите в аккаунт.';return}
 try{
  const h=await rpc('nest_health');
  state.textContent='Ответ сервера: '+new Date(h.serverTime).toLocaleString('ru-RU')+' · устройств семьи: '+h.devices+' · ваших: '+h.ownDevices;
  results.innerHTML='<p class="muted">Последние попытки за 7 дней. «Принято» означает приём push-провайдером, а не гарантированную доставку.</p>'+((h.recent||[]).map(x=>'<div class="item"><div class="body"><strong>'+esc(x.title||'Напоминание')+'</strong><small>'+esc(new Date(x.due_at).toLocaleString('ru-RU'))+' · '+esc(owners[x.person]||x.person)+'</small></div><span class="chip">'+esc(({claimed:'В обработке',accepted:'Принято',failed:'Ошибка'})[x.status]||x.status)+'</span></div>').join('')||'<p>Попыток отправки пока нет.</p>');
 }catch(e){state.textContent='Диагностика недоступна: '+e.message}
}
function duplicateDraft(x){
 const y=structuredClone(x);for(const k of ['id','rev','modified','occurrence'])delete y[k];
 y.done=false;y.deleted=false;y.completedDates=[];y.subtasks=(y.subtasks||[]).map(t=>({...t,done:false}));y.reminderTime='';y.reminderOffsets=[];return y;
}
function put(item){if(!storageCurrent()){status();toast(storageWarning());return false}const id=item.id||uid(), old=store.items[id], next=structuredClone(store);next.items[id]={...item,id,rev:old?.rev||0,modified:new Date().toISOString()};if(new TextEncoder().encode(JSON.stringify(next.items[id])).length>23000){toast('Запись слишком большая. Создайте новую серию.');return false}if(cfg.url){const q=next.queue[id];next.queue[id]={base:q?.base??old?.rev??0,nonce:uid()};if(next.backup?.[id]&&activeConflict(id))next.backup[id].local=structuredClone(next.items[id])}captureSnapshot();if(!persist(next))return false;render();sync();return true}
function remove(x){if(!confirm(recurring(x)?'Переместить всю повторяющуюся серию в корзину?':'Переместить в корзину?'))return false;return put({...x,deleted:true})}
function chip(o){return `<span class="chip ${esc(ownerGroup(o))}">${esc(owners[ownerGroup(o)])}</span>`}
function filters(){return `<div class="filters">${[['all','Все'],['a','Алексей'],['d','Диана'],['g','Общие']].map(([v,n])=>`<button data-filter="${v}" class="${filter===v?'active':''}">${n}</button>`).join('')}</div>`}
function match(x){return filter==='all'||(filter==='mine'?x.owner===(cfg.person||'a'):ownerGroup(x.owner)===filter)}
function card(items,empty='Пока ничего нет'){return `<div class="card">${items.length?items.map(itemRow).join(''):`<div class="empty">${empty}</div>`}</div>`}
function itemRow(x){const task=x.type==='task'||x.type==='entry';const due=x.type==='event'?`${x.time||'Весь день'}${x.end?' – '+x.end:''}`:x.date?human(x.date):'';return `<div class="item">${task?`<button class="check ${x.done?'done':''}" data-toggle="${x.id}" ${x.occurrence?`data-occurrence="${esc(x.occurrence)}"`:""} aria-label="${x.done?'Вернуть':'Выполнить'}: ${esc(x.title)}" aria-pressed="${!!x.done}"></button>`:'<span aria-hidden="true">◷</span>'}<div class="body"><button data-edit="${x.id}" class="${x.done?'done-title':''}">${esc(x.title)}</button><small>${esc([due,x.priority==='high'?'Важно':'',x.notes?'Есть заметка':'',x.reminderTime?'🔔 '+x.reminderTime:x.reminderOffsets?.length?'🔔 '+x.reminderOffsets.length+' напом.':'',x.subtasks?.length?x.subtasks.filter(t=>t.done).length+'/'+x.subtasks.length+' подзадач':'',recurring(x)?'↻ '+repeatLabels[x.repeat]:''].filter(Boolean).join(' · '))}</small></div>${x.type==='entry'?'':chip(x.owner)}</div>`}
function sortTasks(a,b){return Number(!!a.done)-Number(!!b.done)||Number(b.priority==='high')-Number(a.priority==='high')||(a.date||'9999').localeCompare(b.date||'9999')||a.title.localeCompare(b.title,'ru')}
function sortEvents(a,b){return ((a.date||'')+(a.time||'')).localeCompare((b.date||'')+(b.time||''))||a.title.localeCompare(b.title,'ru')}
function upcomingAgenda(today,days=7){
 const end=shiftDate(today,days),out=[];
 for(const x of all().filter(x=>['task','event'].includes(x.type)&&match(x))){
  if(recurring(x)){for(let d=shiftDate(today,1);d<=end;d=shiftDate(d,1)){if(occursOn(x,d)){const y=instance(x,d);if(y.type==='event'||!y.done)out.push(y)}}}
  else if(x.date>today&&x.date<=end&&(x.type==='event'||!x.done))out.push(x);
 }
 return out.sort((a,b)=>a.date.localeCompare(b.date)||(a.time||a.reminderTime||'23:59').localeCompare(b.time||b.reminderTime||'23:59'));
}
let upcomingOpen=false;
function upcomingSection(today){
 const rows=upcomingAgenda(today);const dates=[...new Set(rows.map(x=>x.date))];
 return '<details id="upcoming-agenda" class="done-section" '+(upcomingOpen?'open':'')+'><summary>Ближайшие 7 дней · '+rows.length+'</summary>'+dates.map(d=>'<h3>'+esc(human(d))+'</h3>'+card(rows.filter(x=>x.date===d))).join('')+(rows.length?'':'<p class="muted">Нет запланированных дел.</p>')+'</details>';
}
function calendarSwitcher(){return '<div class="row calendar-switch"><button data-view="week" class="'+(calendarView==='week'?'active':'')+'">Неделя</button><button data-view="month" class="'+(calendarView==='month'?'active':'')+'">Месяц</button></div>'}
function render(){const prior=$('#upcoming-agenda');if(prior)upcomingOpen=prior.open;const today=dateKey();let html='';document.querySelectorAll('nav button').forEach(b=>{b.classList.toggle('active',b.dataset.tab===tab);if(b.dataset.tab===tab)b.setAttribute('aria-current','page');else b.removeAttribute('aria-current')});const tasks=visibleItems('task',today).filter(match).sort(sortTasks),events=visibleItems('event',today).filter(match).sort(sortEvents);
 if(tab==='today'){const overdue=tasks.filter(x=>!x.done&&x.date&&x.date<today), current=tasks.filter(x=>x.date===today), upcoming=events.filter(x=>x.date===today);html=`<div class="hero"><p>${esc(new Date().toLocaleDateString('ru-RU',{weekday:'long',day:'numeric',month:'long'}))}</p><h2>Сегодня</h2><p>${current.filter(x=>!x.done).length} открытых задач · ${upcoming.length} событий</p></div>${filters()}${overdue.length?'<h3>Просрочено</h3>'+card(overdue)+(overdue.some(recurring)?'<p class="muted">Повторяющиеся: просрочка за последние 30 дней. Более ранние даты — в календаре.</p>':''):''}<div class="row between"><h3>События</h3><button data-new="event" class="plain">＋</button></div>${card(upcoming,'На сегодня нет событий')}<div class="row between"><h3>Задачи</h3><button data-new="task" class="plain">＋</button></div>${groupedCard(current,'today:'+today,'На сегодня нет открытых задач')}<h3>Без срока</h3>${card(tasks.filter(x=>!x.date&&!x.done),'Нет нераспланированных задач')}${upcomingSection(today)}`}
 if(tab==='tasks'){html=`<div class="row between"><h2>Задачи</h2><button data-new="task">＋</button></div>${filters()}<h3>Открытые · ${tasks.filter(x=>!x.done).length}</h3>${card(tasks.filter(x=>!x.done))}${completedSection(tasks.filter(x=>x.done),'tasks')}${(all('task').some(recurring)?'<p class="muted">Повторяющиеся: история за 30 дней и ближайшее открытое повторение. Все даты — в календаре.</p>':'')}`}
 if(tab==='calendar'&&calendarView==='week'){
  const start=weekStart(selected),end=weekEnd(selected);
  html='<h2>Календарь</h2>'+calendarSwitcher()+filters()+'<div class="card"><div class="row between calendar-head"><button data-week="-1" aria-label="Предыдущая неделя">‹</button><strong>'+esc(human(start)+' – '+human(end))+'</strong><button data-week="1" aria-label="Следующая неделя">›</button></div></div>'+
  Array.from({length:7},(_,i)=>{const d=shiftDate(start,i),dayEvents=events.filter(x=>x.date===d),dayTasks=tasks.filter(x=>x.date===d);
  return '<section class="week-day '+(d===today?'week-today':'')+'"><div class="row between"><button class="plain week-label" data-day="'+d+'">'+esc(fromDate(d).toLocaleDateString('ru-RU',{weekday:'short',day:'numeric',month:'short'}))+'</button><button class="plain" data-add-day="'+d+'" aria-label="Добавить на '+esc(human(d))+'">＋</button></div>'+groupedCard([...dayEvents,...dayTasks],'calendar:'+d,'Нет открытых дел')+'</section>'}).join('')+'<button class="plain" data-today>К сегодняшнему дню</button>';
 }
 if(tab==='calendar'&&calendarView==='month'){let first=fromDate(month+'-01'), days=new Date(first.getFullYear(),first.getMonth()+1,0).getDate(), start=(first.getDay()+6)%7;html=`<h2>Календарь</h2>${calendarSwitcher()}${filters()}<div class="card"><div class="row between" style="padding:8px 10px"><button data-month="-1" aria-label="Предыдущий месяц">‹</button><strong>${esc(first.toLocaleDateString('ru-RU',{month:'long',year:'numeric'}))}</strong><button data-month="1" aria-label="Следующий месяц">›</button></div><div class="month">${['Пн','Вт','Ср','Чт','Пт','Сб','Вс'].map(x=>`<div class="dow">${x}</div>`).join('')}${'<div></div>'.repeat(start)}${Array.from({length:days},(_,i)=>{const d=month+'-'+String(i+1).padStart(2,'0'),n=events.filter(x=>x.date===d).length+tasks.filter(x=>x.date===d&&!x.done).length;return `<button data-day="${d}" class="${d===selected?'active':''} ${d===today?'today-date':''}" aria-label="${human(d)}, дел: ${n}">${i+1}<span class="dots">${'<i class="dot"></i>'.repeat(Math.min(n,3))}</span></button>`}).join('')}</div></div><div class="row between"><h3>${human(selected)}</h3><button data-add-day="${selected}" aria-label="Добавить задачу или событие">＋</button></div>${groupedCard([...events.filter(x=>x.date===selected),...tasks.filter(x=>x.date===selected)],'calendar:'+selected,'Нет открытых дел')}<button class="plain" data-today>К сегодняшнему дню</button>`}
 if(tab==='lists'){const l=store.items[listId];if(l&&!l.deleted){const entries=all('entry').filter(x=>x.parent===l.id).sort(sortTasks);html=`<button class="plain" data-back>‹ Все списки</button><div class="row between"><h2>${esc(l.title)}</h2><button data-edit="${l.id}" aria-label="Изменить список">⋯</button></div><p class="muted">${entries.filter(x=>x.done).length} из ${entries.length} выполнено</p>${card(entries)}<button class="primary" data-new="entry">＋ Добавить пункт</button>`}else{listId=null;const entryGroups=new Map();for(const e of all('entry')){if(!entryGroups.has(e.parent))entryGroups.set(e.parent,[]);entryGroups.get(e.parent).push(e)}html=`<div class="row between"><h2>Списки</h2><button data-new="list">＋</button></div>${all('list').map(x=>{const es=entryGroups.get(x.id)||[];return `<button class="list-card" data-list="${x.id}"><strong>${esc(x.title)}</strong><small>${es.filter(y=>y.done).length} из ${es.length} выполнено</small></button>`}).join('')||'<div class="card empty">Создайте общий список покупок или дел.</div>'}`}}
 $('#main').innerHTML=html;status();}
function status(){const n=Object.keys(store.queue).length;$('#status').textContent=storageIssue?'⚠ '+storageIssue:!cfg.url?'Локально · облако не подключено':!auth?'Облако · войдите в аккаунт':cloudError?`${cloudError}${n?' · '+n+' локально':''}`:syncing?'Синхронизация…':n?`Сохранено локально · ${n} к отправке`:'Облако подключено';}
function field(label,name,type,val='',extra=''){return `<label for="f-${name}">${label}</label><input id="f-${name}" name="${name}" type="${type}" value="${esc(val)}" ${extra}>`}
function sel(label,name,opts,val){return `<label for="f-${name}">${label}</label><select id="f-${name}" name="${name}">${Object.entries(opts).map(([v,n])=>`<option value="${esc(v)}" ${v===val?'selected':''}>${esc(n)}</option>`).join('')}</select>`}
let modalSerial=0,editorBaseline=null,modalBusy=false;
function editorSignature(){return JSON.stringify([...new FormData($('#editor')).entries()])}
function editorDirty(){return editorBaseline!==null&&$('#modal').open&&editorSignature()!==editorBaseline}
function canDiscard(){return !editorDirty()||confirm('Есть несохранённые изменения. Закрыть без сохранения?')}
function modal(title,body,actions,handler){
 const serial=++modalSerial;editorBaseline=null;modalBusy=false;$('#close').disabled=false;
 $('#modal-title').textContent=title;$('#fields').innerHTML=body;$('#actions').innerHTML=actions;$('#error').textContent='';
 $('#editor').onsubmit=async e=>{e.preventDefault();if(modalBusy)return;modalBusy=true;
  const data=new FormData(e.target),buttons=[...e.target.querySelectorAll('button')].map(b=>[b,b.disabled]);buttons.forEach(([b])=>b.disabled=true);
  try{await handler(data)}catch(err){if(serial===modalSerial)$('#error').textContent=err.message}
  finally{if(serial===modalSerial){modalBusy=false;buttons.forEach(([b,was])=>b.disabled=was)}}
 };
 if(!$('#modal').open)$('#modal').showModal()
}
function close(force=false){if(!force&&modalBusy){toast('Идёт сохранение. Закройте окно после завершения.');return false}if(!force&&!canDiscard())return false;modalSerial++;editorBaseline=null;modalBusy=false;if($('#modal').open)$('#modal').close();editing=null;return true}
function requestModalClose(e){if(e){e.preventDefault();e.stopPropagation()}return close()}
window.addEventListener('beforeunload',e=>{if(editorDirty()){e.preventDefault();e.returnValue=''}});
function edit(type,x={}){if(modalBusy||!canDiscard())return;editing=x.id||null;const isTask=type==='task',event=type==='event',basic=isTask||event;const titles={task:'Задача',event:'Событие',list:'Список',entry:'Пункт списка'};modal((x.id?'Изменить: ':'Добавить: ')+titles[type]+(recurring(x)?' · вся серия':''),field('Название','title','text',x.title,'required maxlength="180"')+(basic?sel('Для кого','owner',owners,ownerGroup(x.owner))+field(event?'Дата начала':'Срок / начало серии','date','date',x.date??(tab==='calendar'?selected:dateKey()),event?'required':'')+sel('Повторять','repeat',repeatLabels,x.repeat||'none')+field('Повторять до (необязательно)','repeatUntil','date',x.repeatUntil||'')+(recurring(x)?'<p class="muted">Изменения относятся ко всей серии. Выполнение задач отмечается отдельно на каждую дату.</p>':''):'')+(event?field('Начало (необязательно)','time','time',x.time)+field('Окончание','end','time',x.end):'')+(isTask?sel('Приоритет','priority',{normal:'Обычный',high:'Важно'},x.priority||'normal'):'')+(basic?reminderFields(type,x):'')+(isTask?checklistFields(x):'')+(basic?`<label for="f-notes">Заметка</label><textarea id="f-notes" name="notes" maxlength="3000">${esc(x.notes)}</textarea>`:''),`<button class="primary" type="submit">Сохранить</button>${x.id?'<button class="danger" type="button" id="del">Удалить</button>':''}`,f=>{const v=Object.fromEntries(f);v.title=v.title.trim();if(basic){v.reminderOffsets=event?f.getAll('reminderOffset').map(Number).filter(n=>reminderOptions.some(o=>o[0]===n)):[];v.reminderTime=isTask?(v.reminderTime||''):'';delete v.reminderOffset;if((v.reminderTime||v.reminderOffsets.length)&&!v.date)throw Error('Для напоминания нужна дата.');if(event&&v.reminderOffsets.length&&!v.time)throw Error('Для напоминания о событии укажите время начала.')}if(isTask){v.subtasks=parseSubtasks(v.subtaskText,x.subtasks||[],f.getAll('subDone'));delete v.subtaskText;delete v.subDone;if(v.repeat!=='none'&&v.subtasks.length)throw Error('Подзадачи доступны только для разовых задач. Уберите подзадачи или повторение.')}if(!v.title)throw Error('Введите название.');if(event&&v.end&&(!v.time||v.end<v.time))throw Error('Укажите корректное время окончания.');if(basic&&v.repeat!=='none'&&!v.date)throw Error('Укажите дату начала повторений.');if(basic&&v.repeat!=='none'&&v.repeatUntil&&v.repeatUntil<v.date)throw Error('Дата окончания повторений раньше начала.');if(basic&&v.repeat==='none')v.repeatUntil='';if(x.id&&store.items[x.id]?.modified!==x.modified)throw Error('Запись изменилась на другом устройстве. Закройте и откройте её заново.');const dates=new Set(x.completedDates||[]);if(isTask&&v.repeat&&v.repeat!=='none'&&x.done&&x.date)dates.add(x.date);if(put({...x,...v,type,parent:type==='entry'?(x.parent||listId):null,done:isTask&&v.repeat&&v.repeat!=='none'?false:!!x.done,completedDates:isTask?[...dates].sort():undefined,deleted:false})){close(true);toast('Сохранено')}});editorBaseline=editorSignature();if(x.id){$('#del').onclick=()=>{if(modalBusy)return;const current=store.items[x.id];if(!current||current.deleted||current.modified!==x.modified){toast('Запись изменилась. Откройте её заново.');return}if(!canDiscard())return;if(remove(current))close(true)};if(basic){
 const extra=document.createElement('div');extra.className='row quick-editor-actions';extra.innerHTML='<button type="button" id="duplicate">Копировать</button>'+(!recurring(x)&&isTask&&!x.done?'<button type="button" id="tomorrow">На завтра</button>':'');$('#fields').append(extra);
 $('#duplicate').onclick=()=>edit(type,duplicateDraft(x));
 const tomorrow=$('#tomorrow');if(tomorrow)tomorrow.onclick=()=>{const current=store.items[x.id];if(!current||current.deleted||current.modified!==x.modified){toast('Запись изменилась. Откройте её заново.');return}if(!canDiscard())return;if(confirm('Перенести задачу на завтра? Время напоминания сохранится.')){if(put({...current,date:shiftDate(dateKey(),1)})){close(true);toast('Перенесено на завтра')}}};
 }}}
function chooser(){if(modalBusy||!canDiscard())return;modal('Быстро добавить','<div class="card">'+[['task','Задача'],['event','Событие'],['list','Новый список'],...(listId?[['entry','Пункт списка']]:[])].map(([t,n])=>`<button type="button" data-pick="${t}" class="list-card">${n}</button>`).join('')+'</div>','',()=>{});$('#fields').querySelectorAll('[data-pick]').forEach(b=>b.onclick=()=>edit(b.dataset.pick))}
function download(data,name){downloadText(JSON.stringify(data,null,2),name)}
function downloadText(raw,name){const b=new Blob([raw],{type:'application/json'}),u=URL.createObjectURL(b),a=document.createElement('a');a.href=u;a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(u),1000)}

// Limit stalled network requests, including response body parsing. A timed-out write remains queued.
async function requestJSON(url,options,timeout=20000){
 const controller=new AbortController(),timer=setTimeout(()=>controller.abort(),timeout);
 try{
  const r=await fetch(url,{...options,signal:controller.signal});
  const j=await r.json().catch(err=>{if(r.ok)throw err;return {}});
  return {ok:r.ok,status:r.status,json:async()=>j};
 }catch(err){if(controller.signal.aborted)throw Error('Сервер не ответил вовремя. Повторите позже.');throw err}
 finally{clearTimeout(timer)}
}
async function pushCall(body){
 const t=await token();
 const r=await requestJSON(cfg.url+'/functions/v1/nest-push',{method:'POST',headers:{apikey:cfg.key,Authorization:'Bearer '+t,'Content-Type':'application/json'},body:JSON.stringify(body)});
 const j=await r.json().catch(()=>({}));if(!r.ok)throw Error((j.error||j.message||'Ошибка сервера')+' (HTTP '+r.status+')');return j;
}
function pushKeyBytes(s){if(!/^[A-Za-z0-9_-]{87}$/.test(s))throw Error('Некорректный публичный ключ');return Uint8Array.from(atob(s.replace(/-/g,'+').replace(/_/g,'/')+'='),c=>c.charCodeAt(0))}
const PUSH_META='nest-push-device-v1';
let pushBusy=false;
async function registerPush(sub){
 const id=await rpc('nest_push_register',{p_subscription:sub.toJSON(),p_person:cfg.person||'a',p_timezone:Intl.DateTimeFormat().resolvedOptions().timeZone||'UTC'});
 if(typeof id!=='string')throw Error('Сервер не подтвердил регистрацию');
 localStorage.setItem(PUSH_META,JSON.stringify({endpoint:sub.endpoint,id,email:auth.email}));
 return id;
}
async function disconnectPush(){
 const saved=read(PUSH_META,null);
 const reg='serviceWorker'in navigator?await navigator.serviceWorker.getRegistration():null;
 const sub=reg?.pushManager?await reg.pushManager.getSubscription():null;
 const endpoints=[...new Set([saved?.endpoint,sub?.endpoint].filter(Boolean))];
 for(const endpoint of endpoints)await rpc('nest_push_unregister',{p_endpoint:endpoint});
 if(sub&&!(await sub.unsubscribe()))throw Error('Не удалось отключить подписку. Повторите действие.');
 localStorage.removeItem(PUSH_META);
}
function setupPushUI(){
 const msg=$('#push-state'),enable=$('#push-enable'),disable=$('#push-disable'),alerts=$('#push-alerts');
 if(!msg||!enable||!disable||!alerts)return;
 const say=t=>{msg.textContent=t};
 let registration,key,sub,registered=false,busy=false,alertsReady=false;
 const buttons=()=>{
  enable.textContent=sub?'Зарегистрировать устройство':'Включить уведомления';
  enable.disabled=busy||!registration||!key||registered||Notification.permission==='denied';
  disable.disabled=busy||(!sub&&!read(PUSH_META,null));alerts.disabled=busy||!registered||!alertsReady;
 };
 const work=async(fn)=>{if(busy||pushBusy)return;busy=true;pushBusy=true;try{buttons();await fn()}finally{busy=false;pushBusy=false;buttons()}};
 const loadAlerts=async()=>{try{alerts.checked=await rpc('nest_push_task_alerts',{p_endpoint:sub.endpoint});alertsReady=true}catch(e){alertsReady=false;say('Устройство зарегистрировано, настройка оповещений пока недоступна: '+e.message)}};
 alerts.onchange=()=>work(async()=>{const wanted=alerts.checked;try{alerts.checked=await rpc('nest_push_task_alerts',{p_endpoint:sub.endpoint,p_enabled:wanted});toast('Настройка уведомлений сохранена')}catch(e){alerts.checked=!wanted;say('Не удалось сохранить настройку: '+e.message)}});
 if(!auth||!cfg.url){say('Сначала войдите в семейный аккаунт.');return}
 if(!('serviceWorker'in navigator)||!('PushManager'in window)||!('Notification'in window)){say('На iPhone откройте NEST с экрана «Домой» (iOS 16.4 или новее).');return}
 enable.onclick=()=>work(async()=>{
  if(!registration||!key)return;
  say('Подключение уведомлений…');
  try{
   if(!sub)sub=await registration.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:key});
   await registerPush(sub);registered=true;say('Уведомления на этом устройстве подключены.');await loadAlerts();
  }catch(e){say('Не удалось включить: '+(Notification.permission==='denied'?'разрешите уведомления в настройках устройства':e.message))}
 });
 disable.onclick=()=>work(async()=>{
  try{await disconnectPush();sub=null;registered=false;alertsReady=false;alerts.checked=false;say('Уведомления на этом устройстве отключены.')}
  catch(e){say('Не удалось отключить: '+e.message)}
 });
 work(async()=>{
  try{
   const reg=await navigator.serviceWorker.getRegistration();
   if(!reg||!reg.active){say('Перезапустите NEST после обновления.');return}
   registration=reg;
   sub=await reg.pushManager.getSubscription();
   if(Notification.permission==='denied'){
    if(sub||read(PUSH_META,null))await disconnectPush();
    sub=null;say('Уведомления запрещены в настройках устройства.');return;
   }
   const result=await pushCall({action:'key'});key=pushKeyBytes(result.publicKey);
   if(sub&&sub.options.applicationServerKey){
    const existing=new Uint8Array(sub.options.applicationServerKey);
    if(existing.length!==key.length||existing.some((v,i)=>v!==key[i])){say('Ключ подписки изменился. Отключите и снова включите уведомления.');key=null;return}
   }
   if(sub){await registerPush(sub);registered=true;say('Уведомления на этом устройстве подключены.');await loadAlerts()}
   else {
    if(read(PUSH_META,null))await disconnectPush();
    say('Нажмите «Включить уведомления».');
   }
  }catch(e){say('Не удалось зарегистрировать устройство: '+e.message)}
 });
}

const SHELL_VERSION='nest-shell-v100-rc3';
function publishedShell(source){return typeof source==='string'?source.match(/^const CACHE='(nest-shell-[a-z0-9-]+)';/m)?.[1]||null:null}
function updateCanReload(){return !modalBusy&&!syncing&&!pushBusy&&!editorDirty()&&!refreshInFlight}
function workerShell(worker,timeout=700){
 if(!worker)return Promise.resolve(null);
 return new Promise(resolve=>{
  const channel=new MessageChannel();let timer;
  const done=v=>{clearTimeout(timer);channel.port1.close();resolve(v)};
  timer=setTimeout(()=>done(null),timeout);
  channel.port1.onmessage=e=>done(typeof e.data?.version==='string'?e.data.version:null);
  try{worker.postMessage({type:'NEST_SHELL_VERSION'},[channel.port2])}catch{done(null)}
 });
}
function settingsChanged(){return !!($('#f-password')?.value||$('#f-email')?.value!==(auth?.email||'')||$('#f-person')?.value!==(cfg.person||'a'))}
async function checkAppUpdate(){
 const button=$('#check-update'),msg=$('#update-state'),serial=modalSerial;
 if(!button||!msg||button.disabled)return;
 const say=s=>{if(serial===modalSerial)msg.textContent=s};
 if(!navigator.onLine){say('Нет интернета.');return}
 if(!('serviceWorker'in navigator)){say('Обновление доступно через перезагрузку браузера.');return}
 if(settingsChanged()){say('Сначала сохраните изменения настроек или откройте настройки заново.');return}
 button.disabled=true;say('Проверяем опубликованную версию…');
 try{
  const reg=await navigator.serviceWorker.getRegistration();
  if(!reg){say('Перезапустите NEST для подключения обновлений.');return}
  const ctl=new AbortController(),timer=setTimeout(()=>ctl.abort(),12000);let expected;
  try{const r=await fetch('./sw.js?nest-check='+Date.now(),{cache:'no-store',signal:ctl.signal});if(!r.ok)throw Error('Сервер недоступен');expected=publishedShell(await r.text())}finally{clearTimeout(timer)}
  if(!expected)throw Error('Не удалось определить опубликованную версию');
  await reg.update();
  if(expected===SHELL_VERSION){say('Установлена актуальная версия.');return}
  say('Найдена новая версия. Проверяем готовность…');
  for(let i=0;i<20;i++){
   if(serial!==modalSerial)return;
   if(await workerShell(navigator.serviceWorker.controller)===expected){
    if(serial!==modalSerial)return;
    if(!updateCanReload()||settingsChanged()){say('Обновление готово. Завершите сохранение и нажмите ещё раз.');return}
    if(!confirm('Обновление готово. Перезапустить NEST? Сохранённые данные останутся.')){say('Обновление готово. Перезапустите NEST позже.');return}
    window.location.reload();return;
   }
   await new Promise(resolve=>setTimeout(resolve,500));
  }
  say('Обновление ещё не активировано. Закройте и снова откройте NEST.');
 }catch(e){say('Проверка не завершена: '+e.message)}
 finally{if(serial===modalSerial)button.disabled=false}
}
function settings(){modal('Настройки',sel('Ваш профиль','person',{a:'Алексей',d:'Диана'},cfg.person||'a')+`<h3>Семейная синхронизация</h3><p class="muted">NEST v1.0 RC3 · Войдите в свой семейный аккаунт.</p><input type="hidden" name="url" value="${esc(cfg.url||'https://hpwdogwajcpoirekmnep.supabase.co')}"><input type="hidden" name="key" value="${esc(cfg.key||'sb_publishable_qtMC2CVMVtwSKCcNj1IeZA_CuLflDeF')}">`+field('Email','email','email',auth?.email||'','autocomplete="username"')+field('Пароль','password','password','','autocomplete="current-password"')+`<p class="muted">${auth?'Вход выполнен: '+esc(auth.email):'Вход не выполнен'}</p><h3>Уведомления на устройстве</h3><p class="muted" id="push-state" role="status">Проверяем подключение…</p><div class="row"><button type="button" id="push-enable" disabled>Включить уведомления</button><button type="button" id="push-disable" disabled>Отключить</button></div><label class="choice"><input id="push-alerts" type="checkbox" disabled>Назначение и выполнение задач супругом</label><p class="muted">Напоминания приходят по расписанию, даже когда приложение закрыто.</p><div class="row"><button type="button" id="backup">Резервные копии</button><button type="button" id="appearance">Внешний вид</button><button type="button" id="health">Диагностика</button><button type="button" id="trash">Корзина</button><button type="button" id="logout">Выйти</button></div><h3>Обновление NEST</h3><button type="button" id="check-update">Проверить обновление</button><p class="muted" id="update-state" role="status">Данные и вход сохраняются при обновлении.</p>`, '<button class="primary" type="submit">Сохранить / войти</button><button type="button" id="settings-close">Закрыть</button>',async f=>{if(pushBusy||syncing||refreshInFlight)throw Error('Дождитесь завершения синхронизации.');if(!storageCurrent())throw Error(storageWarning());const v=Object.fromEntries(f),url=v.url.trim().replace(/\/$/,'');if(url&&(!/^https:\/\/[a-z0-9-]+\.supabase\.co$/i.test(url)||!v.key.trim()))throw Error('Нужны URL проекта Supabase и публичный anon key.');if(cfg.url&&url!==cfg.url)throw Error('Смена облачного проекта отключена для защиты данных.');if(url&&!auth&&!v.password)throw Error('Введите email и пароль для первого входа.');let nextCfg={person:v.person,url,key:v.key.trim(),account:cfg.account||auth?.email||''};let newAuth=auth;if(v.password){if(nextCfg.account&&v.email.toLowerCase()!==nextCfg.account.toLowerCase())throw Error('Это устройство связано с другим аккаунтом. Смена аккаунта отключена для защиты семейных данных.');if(!url||!v.email)throw Error('Укажите URL и email.');const r=await requestJSON(url+'/auth/v1/token?grant_type=password',{method:'POST',headers:{apikey:nextCfg.key,'Content-Type':'application/json'},body:JSON.stringify({email:v.email,password:v.password})});const j=await r.json();if(!r.ok)throw Error(j.msg||j.error_description||'Не удалось войти');newAuth={access:j.access_token,refresh:j.refresh_token,email:j.user.email,expires:Date.now()+j.expires_in*1000};nextCfg.account=j.user.email}if(url&&!cfg.url){const n=structuredClone(store);Object.values(n.items).forEach(x=>{n.queue[x.id]={base:0,nonce:uid()}});if(!persist(n))throw Error('Не удалось записать очередь.')}localStorage.setItem(CFG,JSON.stringify(nextCfg));cfg=nextCfg;auth=newAuth;if(auth)localStorage.setItem(AUTH,JSON.stringify(auth));close(true);render();sync();});$('#settings-close').onclick=requestModalClose;$('#check-update').onclick=checkAppUpdate;$('#backup').onclick=backups;$('#appearance').onclick=preferences;$('#health').onclick=notificationHealth;$('#trash').onclick=trash;$('#logout').onclick=async()=>{if(syncing||pushBusy||refreshInFlight){toast('Синхронизация идёт, повторите действие.');return}try{if(auth&&cfg.url){await disconnectPush()}}catch(e){toast('Сначала отключите уведомления: '+e.message);return}auth=null;localStorage.removeItem(AUTH);close();render();toast('Вы вышли из облака. Локальные данные сохранены.')};try{setupPushUI()}catch(e){const state=$('#push-state');if(state)state.textContent='Проверка уведомлений недоступна: '+e.message}}
function trash(){modal('Корзина',Object.values(store.items).filter(x=>x.deleted).map(x=>`<div class="item"><div class="body">${esc(x.title)}</div><button type="button" data-restore="${x.id}">Вернуть</button></div>`).join('')||'<p class="muted">Корзина пуста.</p>','<button type="button" id="backsettings">Назад</button>',()=>{});$('#backsettings').onclick=settings;$('#fields').querySelectorAll('[data-restore]').forEach(b=>b.onclick=()=>{if(put({...store.items[b.dataset.restore],deleted:false}))trash()})}
let refreshInFlight=null;
async function token(){
 if(!auth)throw Error('Войдите в аккаунт');
 if(auth.expires>Date.now()+60000)return auth.access;
 if(!refreshInFlight)refreshInFlight=refreshToken().finally(()=>{refreshInFlight=null});
 return refreshInFlight;
}
async function refreshToken(){if(!auth)throw Error('Войдите в аккаунт');if(auth.expires>Date.now()+60000)return auth.access;const previous=auth;const r=await requestJSON(cfg.url+'/auth/v1/token?grant_type=refresh_token',{method:'POST',headers:{apikey:cfg.key,'Content-Type':'application/json'},body:JSON.stringify({refresh_token:auth.refresh})});if(!r.ok)throw Error('Требуется повторный вход');const j=await r.json();if(auth!==previous)throw Error('Сеанс изменился');if(!j.access_token||!j.refresh_token||j.user?.email?.toLowerCase()!==previous.email?.toLowerCase()||!Number.isFinite(j.expires_in))throw Error('Некорректный ответ авторизации');const next={access:j.access_token,refresh:j.refresh_token,email:j.user.email,expires:Date.now()+j.expires_in*1000};localStorage.setItem(AUTH,JSON.stringify(next));auth=next;return auth.access}
async function rpc(name,body={}){const t=await token(),r=await requestJSON(cfg.url+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:cfg.key,Authorization:'Bearer '+t,'Content-Type':'application/json'},body:JSON.stringify(body)});if(!r.ok){const j=await r.json().catch(()=>({}));throw Error(j.message||'Ошибка сервера '+r.status)}return r.json()}
function validWriteReply(data,id,base){
 if(!data||typeof data.conflict!=='boolean'||!Number.isSafeInteger(data.rev)||data.rev<0)return false;
 if(!data.conflict)return data.rev>base;
 if(data.rev===0)return data.item==null;
 return data.rev!==base&&data.item&&data.item.id===id&&typeof data.item.title==='string'&&['task','event','list','entry'].includes(data.item.type);
}
function activeConflict(id){const q=store.queue[id],b=store.backup?.[id];return !!(q&&b&&b.rev!==q.base)}
async function sync(){if(syncing||!cfg.url||!auth)return;if(!storageCurrent()){status();return}if(!navigator.onLine){cloudError='Нет интернета';status();return}syncing=true;cloudError='';status();const before=JSON.stringify(store.items);try{for(const id of Object.keys(store.queue)){if(!storageCurrent())throw Error(storageWarning());const q=store.queue[id];if(!q)continue;if(activeConflict(id)){cloudError='Есть конфликт';continue}const item=structuredClone(store.items[id]);const data=await rpc('nest_write',{p_id:id,p_base:q.base,p_data:item,p_nonce:q.nonce});if(!storageCurrent())throw Error(storageWarning());if(!validWriteReply(data,id,q.base))throw Error('Некорректный ответ записи');const next=structuredClone(store),current=next.queue[id];if(data.conflict){cloudError='Есть конфликт';next.backup={...next.backup,[id]:{local:next.items[id],remote:data.item,rev:data.rev}};if(!persist(next))throw Error('Не сохранён конфликт');continue}if(!current)continue;next.items[id].rev=data.rev;if(current.nonce===q.nonce){delete next.queue[id];if(next.backup)delete next.backup[id]}else current.base=data.rev;if(!persist(next))throw Error('Не записана синхронизация')}
 const rows=await rpc('nest_read');if(!storageCurrent())throw Error(storageWarning());if(!Array.isArray(rows)||rows.some(row=>!row||typeof row.id!=='string'||!Number.isSafeInteger(row.rev)||row.rev<1||!row.data||typeof row.data!=='object'||Array.isArray(row.data)||row.data.id!==row.id||typeof row.data.title!=='string'||!['task','event','list','entry'].includes(row.data.type)))throw Error('Некорректный ответ облака');if(rows.some(row=>!store.queue[row.id]&&store.items[row.id]&&store.items[row.id].rev!==row.rev))captureSnapshot();const next=structuredClone(store);for(const row of rows){if(!next.queue[row.id]){if(!next.items[row.id]||row.rev>=next.items[row.id].rev)next.items[row.id]={...row.data,id:row.id,rev:row.rev}}else if(next.queue[row.id].base<row.rev){next.backup={...next.backup,[row.id]:{local:next.items[row.id],remote:row.data,rev:row.rev}};cloudError='Есть конфликт'}}if(JSON.stringify(next)!==JSON.stringify(store)&&!persist(next))throw Error('Не записаны облачные данные');}catch(e){cloudError='Облако недоступно';console.warn(e.message)}finally{syncing=false;if(before!==JSON.stringify(store.items))render();else status()}}
function conflicts(){const entries=Object.entries(store.backup||{}).filter(([id])=>activeConflict(id));modal('Конфликт изменений',entries.map(([id,x])=>`<div class="notice"><strong>${esc(x.local.title)}</strong><p>На телефоне: ${esc(x.local.title)} · ${esc(x.local.date)} · ${x.local.done?'выполнено':'не выполнено'}${x.local.deleted?' · удалено':''}</p><p>В облаке: ${esc(x.remote?.title||'нет записи')} · ${esc(x.remote?.date)} · ${x.remote?.done?'выполнено':'не выполнено'}${x.remote?.deleted?' · удалено':''}</p><button type="button" data-resolve="${id}" data-choice="local">Моя версия</button> <button type="button" data-resolve="${id}" data-choice="remote">Облачная</button></div>`).join('')||'<p>Нет конфликтов.</p>','<button type="button" id="exportConflict">Экспорт обеих версий</button>',()=>{});$('#exportConflict').onclick=()=>download(store,'nest-conflicts.json');$('#fields').querySelectorAll('[data-resolve]').forEach(b=>b.onclick=()=>{if(syncing){toast('Синхронизация идёт, повторите действие.');return}const id=b.dataset.resolve,x=store.backup[id],next=structuredClone(store);if(!activeConflict(id)||x.rev!==entries.find(([key])=>key===id)?.[1].rev||JSON.stringify(x.local)!==JSON.stringify(entries.find(([key])=>key===id)?.[1].local)||JSON.stringify(x.remote)!==JSON.stringify(entries.find(([key])=>key===id)?.[1].remote)){conflicts();toast('Конфликт изменился. Проверьте версии заново.');return}if(b.dataset.choice==='remote'){if(x.remote)next.items[id]={...x.remote,id,rev:x.rev};else delete next.items[id];delete next.queue[id]}else{next.items[id].rev=x.rev;next.queue[id]={base:x.rev,nonce:uid()}}if(!captureSnapshot(true)){toast('Не удалось сохранить обе версии. Экспортируйте конфликт и освободите место.');return}delete next.backup[id];
 if(persist(next)){conflicts();render();sync()}})}
$('#status').onclick=()=>{if(storageIssue){backups();return}if(Object.keys(store.backup||{}).some(activeConflict))conflicts();else settings()};$('#settings').onclick=settings;$('#search').onclick=search;$('#quick').onclick=chooser;$('#close').onclick=requestModalClose;$('#modal').addEventListener('cancel',e=>{e.preventDefault();close()});document.querySelector('nav').onclick=e=>{const b=e.target.closest('[data-tab]');if(!b)return;tab=b.dataset.tab;filter='all';listId=null;render()};$('#main').onclick=e=>{const b=e.target.closest('button');if(!b)return;const d=b.dataset;if(d.doneSection){doneSections.set(d.doneSection,!completedOpen(d.doneSection));render()}else if(d.filter){filter=d.filter;render()}else if(d.toggle){const x=store.items[d.toggle];if(x&&!x.deleted)toggleOccurrence(x,d.occurrence)}else if(d.edit){const x=store.items[d.edit];if(x)edit(x.type,x)}else if(d.new)edit(d.new);else if(d.list){listId=d.list;render()}else if('back'in d){listId=null;render()}else if(d.view){calendarView=d.view==='week'?'week':'month';month=selected.slice(0,7);try{localStorage.setItem('nest-calendar-view',JSON.stringify(calendarView))}catch{}render()}else if(d.week){selected=shiftDate(selected,Number(d.week)*7);month=selected.slice(0,7);render()}else if(d.addDay){selected=d.addDay;month=selected.slice(0,7);chooser()}else if(d.day){selected=d.day;month=selected.slice(0,7);render()}else if(d.month){const dt=fromDate(month+'-01');dt.setMonth(dt.getMonth()+Number(d.month));month=dateKey(dt).slice(0,7);selected=month+'-01';render()}else if('today'in d){selected=dateKey();month=selected.slice(0,7);render()}};
window.addEventListener('storage',e=>{if(e.key===KEY||e.key===null){if(!storageCurrent()){status();toast(storageWarning())}}});window.addEventListener('online',sync);window.addEventListener('offline',()=>{cloudError='Нет интернета';status()});document.addEventListener('visibilitychange',()=>{if(!document.hidden){render();sync()}});setInterval(()=>{if(!document.hidden)sync()},12000);applyPrefs();render();sync();if('serviceWorker'in navigator)navigator.serviceWorker.register('./sw.js',{updateViaCache:'none'}).catch(console.warn);
